"""Builds the cat: mesh, armature, weights and every clip. Run:
   Blender -b --python Art/build_cat.py -- [--fast]
Writes Art/cat.blend and Sources/CatCore/Resources/cat.glb
"""
import os, sys, time
import bpy
import numpy as np
import openvdb as vdb
from mathutils import Matrix

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import rig, clips
from rig import J, PARENT, TIP, NAMES, INDEX, TAIL_N, TAIL_SEG, TAIL_DIR

ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, 'Sources', 'CatCore', 'Resources', 'cat.glb')
FAST = '--fast' in sys.argv
B = np.array([[1, 0, 0], [0, 0, -1], [0, 1, 0]], float)      # cat space -> Blender (Z up, facing -Y)

# ------------------------------------------------------------------ mesh from signed distances
H = .0088
lo, hi = np.array([-.28, -.03, -.68]), np.array([.28, 1.05, .52])
G = np.stack(np.meshgrid(*[np.arange(l, h, H, dtype=np.float32) for l, h in zip(lo, hi)], indexing='ij'), -1)
SIDES = (('L', 1), ('R', -1))


def ellipsoid(p, c, r):
    q = (p - np.array(c, np.float32)) / np.array(r, np.float32)
    k = np.linalg.norm(q, axis=-1)
    g = np.linalg.norm(q / np.array(r, np.float32), axis=-1)
    return k * (k - 1) / np.maximum(g, 1e-6)


def cone(p, a, b, ra, rb, flat=(1, 1, 1), swell=0):
    """Two balls and the cone that touches both, a little fuller in the middle."""
    f = np.array(flat, np.float32)
    a, b = np.array(a, np.float32) / f, np.array(b, np.float32) / f
    q, d = p / f - a, b - a
    l, s = np.linalg.norm(d), (ra - rb) / np.linalg.norm(d)
    y = q @ d / l
    x = np.sqrt(np.maximum((q * q).sum(-1) - y * y, 0))
    c = np.sqrt(1 - s * s)
    y = np.clip(y - x * s / c, 0, l)       # foot of the slanted perpendicular
    return (np.linalg.norm(np.stack([x, (q @ d) / l - y], -1), axis=-1) - (ra - s * y) - swell * 4 * y / l * (1 - y / l)) * min(f)


def smin(k, *ds):
    """Smooth union; cubic, so that the outline has no kink where two shapes meet."""
    out = ds[0]
    for d in ds[1:]:
        h = np.maximum(k - np.abs(out - d), 0) / k
        out = np.minimum(out, d) - h * h * h * k / 6
    return out


def parts(p):
    """Flesh around the bones: name -> distance."""
    wide = np.concatenate([np.maximum(np.abs(p[..., :1]) - .035, 0), p[..., 1:]], -1)      # flattens the back
    d = {
        'torso': smin(.10, cone(wide, (0, .338, -.180), (0, .335, .125), .144, .176, (.80, 1, 1)),
                      ellipsoid(p, (0, .362, .176), (.145, .155, .141))),
        'neck': cone(p, (0, .40, .182), (0, .53, .262), .143, .138),
        'head': ellipsoid(p, (0, .598, .258), (.223, .178, .205)),
        'tail': cone(p, J['tail01'] - TAIL_DIR * .02, J['tail12'] + TAIL_DIR * TAIL_SEG, .046, .019),
    }
    ears = []
    for s, x in SIDES:
        at = np.array([.12 * x, .72, .20])              # turned a little outwards
        e = (p - at) @ rig.ry(14 * x) + at
        ears.append(cone(e, (.127 * x, .655, .256), (.146 * x, .955, .226), .122, .021, (1, 1, .74), .012))
        d[f'front.{s}'] = smin(.05, cone(p, (.084 * x, .32, .165), (.091 * x, .19, .163), .100, .080),
                               cone(p, (.091 * x, .19, .163), (.096 * x, .075, .166), .080, .070),
                               ellipsoid(p, (.097 * x, .053, .197), (.066, .055, .097)))
        d[f'hind.{s}'] = smin(.05, cone(p, (.080 * x, .300, -.166), (.093 * x, .19, -.160), .096, .077),
                              cone(p, (.093 * x, .19, -.160), (.098 * x, .085, -.182), .077, .064),
                              ellipsoid(p, (.098 * x, .053, -.174), (.066, .055, .097)))
    d['head'] = smin(.16, d['head'], smin(.055, *ears))
    return d


def field(p):
    d = parts(p)
    out = smin(.03, smin(.10, d['torso'], d['neck']), d['head'])
    for k, web in (('front', .12), ('hind', .08)):
        out = smin(.11, out, smin(web, d[f'{k}.L'], d[f'{k}.R']))
    return smin(.12, out, d['tail'])


def slope(p, e=2e-3):
    return np.stack([field(p + np.eye(3)[k] * e) - field(p - np.eye(3)[k] * e) for k in range(3)], -1) / (2 * e)


def around(v):
    """Mean of each vertex's neighbours."""
    return np.stack([np.bincount(edges[:, 0], v[edges[:, 1], k], len(V)) + np.bincount(edges[:, 1], v[edges[:, 0], k], len(V))
                     for k in range(v.shape[1])], 1) / deg


t0 = time.time()
grid = vdb.FloatGrid(1.0)
grid.copyFromArray(field(G).astype(np.float32))
pts, tris, quads = grid.convertToPolygons(0.0, 0.0)
V = lo + np.asarray(pts, float) * H
F = [tuple(int(i) for i in q) for q in quads] + [tuple(int(i) for i in q) for q in tris]
edges = np.unique(np.sort(np.concatenate([np.stack([f, np.roll(f, -1, 1)], -1).reshape(-1, 2)
                                          for f in (np.asarray(quads, int), np.asarray(tris, int).reshape(-1, 3))]), axis=1), axis=0)
deg = np.maximum(np.bincount(edges.ravel(), minlength=len(V)), 1)[:, None]
# the grid leaves small steps: even the vertices out and pull them back onto the exact surface
for _ in range(8):
    V = .4 * V + .6 * around(V)
    g = slope(V)
    V -= g * (field(V) / np.maximum((g * g).sum(1), 1e-6))[:, None]
NRM = slope(V)
NRM /= np.maximum(np.linalg.norm(NRM, axis=1, keepdims=True), 1e-9)
print(f'mesh: {len(V)} vertices, {len(F)} faces, {time.time() - t0:.1f}s')


# ------------------------------------------------------------------ weights
def ramp(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def chain(t, knots, width):
    """Share of each link of a chain at t: link i runs from knot i to knot i + 1 and blends over +- width."""
    up = [np.ones_like(t)] + [ramp(t, k - width, k + width) for k in knots] + [np.zeros_like(t)]
    return [up[i] - up[i + 1] for i in range(len(knots) + 1)]


X, Y, Z = V.T
soft = dict(torso=.045, neck=.045, tail=.022, front=.022, hind=.024)
flesh = parts(V)
skull = 1 - ramp(flesh.pop('head'), .002, .060 + .030 * ramp(-Z, -.24, -.10))      # never bends, soft at the nape
share = {n: np.exp(-np.maximum(d, -.02) / soft[n.split('.')[0]]) for n, d in flesh.items()}
for s, x in SIDES:
    for k in ('front', 'hind'):            # legs own what is below the belly, the body owns the back
        share[f'{k}.{s}'] *= ramp(X * x, 0, .08) * (1 - .97 * ramp(Y, .16, .36))
share['torso'] *= ramp(Y, .04, .15)
share['neck'] *= ramp(Y, .34, .50)
whole = sum(share.values())
share = {n: w / whole * (1 - skull) for n, w in share.items()}
share['head'] = skull
W = {n: np.zeros(len(V)) for n in NAMES}
for n, w in zip(('hips', 'spine', 'chest'), chain(Z, (J['spine'][2], J['chest'][2] - .02), .12)):
    W[n] += share['torso'] * w
W['neck'] += share['neck']
t = (V - J['tail01']) @ TAIL_DIR
W['hips'] += share['tail'] * (1 - ramp(t, -.02, .05))
for i, w in enumerate(chain(t / TAIL_SEG, range(1, TAIL_N), .75)):
    W[f'tail{i + 1:02d}'] += share['tail'] * w * ramp(t, -.02, .05)
for s, _ in SIDES:
    for k in ('front', 'hind'):
        for i, w in enumerate(chain(-Y, (-J[f'{k}2.{s}'][1] - .01, -J[f'{k}3.{s}'][1] - .02), .065)):
            W[f'{k}{i + 1}.{s}'] += share[f'{k}.{s}'] * w
# head: ears hinge above the skull, the muzzle draws the whole face out into a wedge
snout = ramp(Z, .20, .47) * (1 - ramp(Y, .60, .80)) * ramp(Y, .36, .46)
W['muzzle'] = share['head'] * snout
W['head'] = share['head'] * (1 - snout)
for s, x in SIDES:
    a, b = J[f'ear1.{s}'], J[f'ear2.{s}']
    t = (V - a) @ (b - a) / ((b - a) @ (b - a))
    ear = ramp(t, -.20, .75) * ramp(X * x, .0, .06)
    tip = ramp(t, .55, 1.35)
    W[f'ear1.{s}'] = W['head'] * ear * (1 - tip)
    W[f'ear2.{s}'] = W['head'] * ear * tip
    W['head'] = W['head'] * (1 - ear)
Wt = np.stack([W[n] for n in NAMES], 1)
for _ in range(12):
    Wt = .4 * Wt + .6 * around(Wt)
np.put_along_axis(Wt, np.argsort(-Wt, axis=1)[:, 4:], 0, 1)
Wt /= Wt.sum(1, keepdims=True)

# ------------------------------------------------------------------ Blender objects
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = clips.FPS
me = bpy.data.meshes.new('Cat')
me.from_pydata((V @ B.T).tolist(), [], F)
me.polygons.foreach_set('use_smooth', [True] * len(me.polygons))
me.normals_split_custom_set_from_vertices((NRM @ B.T).tolist())
mat = bpy.data.materials.new('Fur'); mat.use_nodes = True
mat.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (.003, .003, .003, 1)
me.materials.append(mat)
cat = bpy.data.objects.new('Cat', me)
scene.collection.objects.link(cat)
for n in NAMES:
    vg = cat.vertex_groups.new(name=n)
    w = Wt[:, INDEX[n]]
    for i in np.nonzero(w > 1e-4)[0]:
        vg.add([int(i)], float(w[i]), 'REPLACE')

# ------------------------------------------------------------------ flat layout for painted coats
bpy.context.view_layer.objects.active = cat
cat.select_set(True)
bpy.ops.object.mode_set(mode='EDIT')
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=np.radians(80), margin_method='FRACTION', island_margin=.004, area_weight=0, correct_aspect=False, scale_to_bounds=False)
bpy.ops.uv.select_all(action='SELECT')
bpy.ops.uv.average_islands_scale()
bpy.ops.uv.pack_islands(rotate=True, scale=True, margin_method='FRACTION', margin=.006, shape_method='CONCAVE')
bpy.ops.object.mode_set(mode='OBJECT')
cat.select_set(False)

arm = bpy.data.armatures.new('CatRig')
rigo = bpy.data.objects.new('CatRig', arm)
scene.collection.objects.link(rigo)
bpy.context.view_layer.objects.active = rigo
bpy.ops.object.mode_set(mode='EDIT')
children = {n: [c for c in NAMES if PARENT[c] == n] for n in NAMES}
main_child = {'hips': 'spine', 'chest': 'neck', 'head': 'muzzle'}
for n in NAMES:
    eb = arm.edit_bones.new(n)
    eb.head = B @ J[n]
    if n in TIP:
        tip = TIP[n]
    else:
        tip = J[main_child.get(n, children[n][0])]
    eb.tail = B @ tip
    if PARENT[n]:
        eb.parent = arm.edit_bones[PARENT[n]]
bpy.ops.object.mode_set(mode='OBJECT')
cat.parent = rigo
cat.modifiers.new('Armature', 'ARMATURE').object = rigo
rest = {n: np.array(arm.bones[n].matrix_local) for n in NAMES}
rest_rel_inv = {n: np.linalg.inv(np.linalg.inv(rest[PARENT[n]]) @ rest[n] if PARENT[n] else rest[n]) for n in NAMES}
for pb in rigo.pose.bones:
    pb.rotation_mode = 'QUATERNION'


def bake(name, frames):
    solved = [rig.solve(c) for c in frames]
    n = len(frames)
    pose = {}
    for b in NAMES:
        i = INDEX[b]
        m = np.zeros((n, 4, 4)); m[:, 3, 3] = 1
        R = np.array([s[1][i] for s in solved]); P = np.array([s[0][i] for s in solved])
        m[:, :3, :3] = B @ R @ B.T @ rest[b][:3, :3]
        m[:, :3, 3] = P @ B.T
        pose[b] = m
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    rigo.animation_data_create()
    rigo.animation_data.action = act
    co = np.empty(n * 2); co[0::2] = np.arange(n)
    for b in NAMES:
        basis = rest_rel_inv[b] @ (np.linalg.inv(pose[PARENT[b]]) @ pose[b] if PARENT[b] else pose[b])
        q = np.array([Matrix(m).to_quaternion() for m in basis])
        for k in range(1, n):
            if q[k] @ q[k - 1] < 0:
                q[k] = -q[k]
        for path, vals in (('location', basis[:, :3, 3]), ('rotation_quaternion', q)):
            for c in range(vals.shape[1]):
                fc = act.fcurve_ensure_for_datablock(rigo, f'pose.bones["{b}"].{path}', index=c)
                fc.keyframe_points.add(n)
                co[1::2] = vals[:, c]
                fc.keyframe_points.foreach_set('co', co)
                fc.keyframe_points.foreach_set('interpolation', [1] * n)
                fc.update()
    act.use_frame_range = True
    act.frame_start, act.frame_end = 0, n - 1
    return n


t0 = time.time()
total = 0
for name, (frames, loop) in clips.actions().items():
    total += bake(name + ('_loop' if loop else ''), frames)
if not FAST:
    for name, frames in clips.motion_set().items():
        total += bake(name, frames)
print(f'clips: {len(bpy.data.actions)}, frames: {total}, {time.time() - t0:.1f}s')
rigo.animation_data.action = bpy.data.actions['Idle_loop']

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, 'cat.blend'), compress=True)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
t0 = time.time()
bpy.ops.export_scene.gltf(filepath=OUT, export_format='GLB', export_animations=True,
                          export_animation_mode='ACTIONS', export_force_sampling=True, export_frame_range=False,
                          export_optimize_animation_size=False, export_anim_slide_to_zero=True,
                          export_skins=True, export_morph=False, export_yup=True, export_def_bones=False,
                          export_materials='EXPORT', export_texcoords=True)
print(f'export: {os.path.getsize(OUT) / 1e6:.1f} MB, {time.time() - t0:.1f}s')
