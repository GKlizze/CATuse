"""Cat skeleton, pose controls and solver.

Cat space: x = cat's left, y = up, z = forward. 1 unit = height of the ear tips.
A pose is a dict of scalar controls; solve() turns it into joint positions and
world rotations (relative to the rest pose, where every rotation is identity).
"""
import numpy as np

J = {}        # joint -> rest position
PARENT = {}   # joint -> parent
TIP = {}      # leaf joint -> rest tip position


def _add(name, parent, pos, tip=None):
    J[name] = np.array(pos, float)
    PARENT[name] = parent
    if tip is not None:
        TIP[name] = np.array(tip, float)


_add('root', None, (0, 0, 0), (0, 0, .1))
_add('hips', 'root', (0, .35, -.19))
_add('spine', 'hips', (0, .345, -.02))
_add('chest', 'spine', (0, .36, .14))
_add('neck', 'chest', (0, .46, .20))
_add('head', 'neck', (0, .58, .225), (0, .80, .225))
_add('muzzle', 'head', (0, .565, .40), (0, .565, .46))
for s, sx in (('L', 1), ('R', -1)):
    _add(f'ear1.{s}', 'head', (.142 * sx, .72, .240))
    _add(f'ear2.{s}', f'ear1.{s}', (.148 * sx, .85, .228), (.154 * sx, .97, .215))
    _add(f'front1.{s}', 'chest', (.10 * sx, .31, .16))
    _add(f'front2.{s}', f'front1.{s}', (.10 * sx, .19, .135))
    _add(f'front3.{s}', f'front2.{s}', (.10 * sx, .075, .165), (.10 * sx, .035, .225))
    _add(f'hind1.{s}', 'hips', (.10 * sx, .30, -.19))
    _add(f'hind2.{s}', f'hind1.{s}', (.105 * sx, .19, -.13))
    _add(f'hind3.{s}', f'hind2.{s}', (.10 * sx, .09, -.215), (.10 * sx, .035, -.15))

TAIL_N = 12
TAIL_SEG = .055
TAIL_DIR = np.array([0, np.sin(np.radians(60)), -np.cos(np.radians(60))])
for i in range(TAIL_N):
    p = np.array([0, .375, -.31]) + TAIL_DIR * TAIL_SEG * i
    _add(f'tail{i + 1:02d}', 'hips' if i == 0 else f'tail{i:02d}', p,
         p + TAIL_DIR * TAIL_SEG if i == TAIL_N - 1 else None)

NAMES = list(J)
INDEX = {n: i for i, n in enumerate(NAMES)}
LEGS = ['front.L', 'front.R', 'hind.L', 'hind.R']


def leg_joints(leg):
    k, s = leg.split('.')
    return [f'{k}{i}.{s}' for i in (1, 2, 3)]


FOOT_REST = {leg: J[leg_joints(leg)[2]] * np.array([1, 0, 1]) for leg in LEGS}
FOOT_H = {leg: J[leg_joints(leg)[2]][1] for leg in LEGS}

# ---------------------------------------------------------------- controls
DEFAULT = dict(
    rx=0, rz=0, ry=0,                      # root: ground position and heading
    hx=0, hy=.35, hz=-.19,                 # hips position in root space
    bp=0, by=0, br=0,                      # body pitch (+ nose up), yaw, roll
    sp=0, sy=0,                            # spine bend, applied at spine and chest
    sq=1,                                  # body length factor, for squash and stretch
    hp=0, hw=0, hr=0,                      # head pitch (+ up), yaw, roll
    hl=0,                                  # 0: head level with ground, 1: follows chest
    nz=0, ny=0,                            # head shift forward / up
    mz=0, my=0,                            # muzzle pulled forward / up, in head space
    fl=0,                                  # 0: feet on the ground, 1: feet carried by the body
    tp=22, ty=0, tc=42, ts=0,              # tail: base pitch / yaw, total curl up / sideways
    tw=0,                                  # tail curl about the vertical, for a tail on the floor
    eLp=0, eLr=0, eRp=0, eRr=0,            # ears: pitch (+ back), roll (+ outwards)
    es=0,                                  # ears drawn into the skull, 1: only low flaps remain
)
for _l in LEGS:
    DEFAULT[_l + '.x'] = FOOT_REST[_l][0]
    DEFAULT[_l + '.y'] = 0.
    DEFAULT[_l + '.z'] = FOOT_REST[_l][2]
    DEFAULT[_l + '.p'] = 0.                # + toes down
KEYS = list(DEFAULT)


# ---------------------------------------------------------------- maths
def rx(a):
    """Nose-up rotation (about -x), degrees."""
    a = np.radians(-a); c, s = np.cos(a), np.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def ry(a):
    """Turn towards the cat's left, degrees."""
    a = np.radians(a); c, s = np.cos(a), np.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def rz(a):
    """Roll about the forward axis, degrees."""
    a = np.radians(a); c, s = np.cos(a), np.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def orth(m):
    u, _, vt = np.linalg.svd(m)
    return u @ vt


def blend(a, b, t):
    return a if t <= 0 else b if t >= 1 else orth(a * (1 - t) + b * t)


def unit(v):
    return v / max(np.linalg.norm(v), 1e-9)


def hinge(d, axis):
    """Orthonormal frame along d whose last column is the knee axis."""
    n = unit(axis - d * (axis @ d))
    return np.stack([d, np.cross(n, d), n], 1)


def ik(a0, b0, c0, A, C, axis, bend):
    """Two-bone IK with stretch. The joint folds about `axis`; bend -1 folds forward, 1 back."""
    la, lb = np.linalg.norm(b0 - a0), np.linalg.norm(c0 - b0)
    d = np.linalg.norm(C - A)
    full = (la + lb) * .998
    k = max(1., d / full)
    la, lb = la * k, lb * k
    u = unit(C - A)
    d = min(max(d, abs(la - lb) + .02), la + lb)
    side = hinge(u, axis)[:, 1] * bend
    ca = np.clip((la * la + d * d - lb * lb) / (2 * la * d), -1, 1)
    B = A + u * la * ca + side * la * np.sqrt(1 - ca * ca)
    x = np.array([1., 0, 0])
    r1 = hinge(unit(B - A), axis) @ hinge(unit(b0 - a0), x).T
    r2 = hinge(unit(C - B), axis) @ hinge(unit(c0 - b0), x).T
    return B, r1, r2


# ---------------------------------------------------------------- solver
def solve(c):
    """controls -> (positions [N,3], rotations [N,3,3]) in clip space."""
    P, R = {}, {}
    P['root'] = np.array([c['rx'], 0, c['rz']])
    R['root'] = ry(c['ry'])
    body = ry(c['by']) @ rx(c['bp']) @ rz(c['br'])
    bend = ry(c['sy']) @ rx(c['sp'])
    W = {'hips': body, 'spine': body @ bend, 'chest': body @ bend @ bend}
    X = {'hips': np.array([c['hx'], c['hy'], c['hz']])}
    X['spine'] = X['hips'] + W['hips'] @ (J['spine'] - J['hips']) * c['sq']
    X['chest'] = X['spine'] + W['spine'] @ (J['chest'] - J['spine']) * c['sq']
    level = ry(c['by'] + 2 * c['sy'])
    look = ry(c['hw']) @ rx(c['hp']) @ rz(c['hr'])
    W['head'] = blend(level, W['chest'], c['hl']) @ look
    W['neck'] = blend(W['chest'], W['head'], .5)
    X['neck'] = X['chest'] + W['chest'] @ (J['neck'] - J['chest'])
    X['head'] = X['neck'] + W['neck'] @ (J['head'] - J['neck'] + np.array([0, c['ny'], c['nz']]))
    W['muzzle'] = W['head']
    X['muzzle'] = X['head'] + W['head'] @ (J['muzzle'] - J['head'] + np.array([0, c['my'], c['mz']]))
    for s, sx in (('L', 1), ('R', -1)):
        e1, e2 = f'ear1.{s}', f'ear2.{s}'
        q = rz(-sx * c[f'e{s}r']) @ rx(c[f'e{s}p'])
        half = rz(-sx * c[f'e{s}r'] * .4) @ rx(c[f'e{s}p'] * .4)
        X[e1] = X['head'] + W['head'] @ (J[e1] - J['head'] - c['es'] * np.array([0, .11, .03]))
        W[e1] = W['head'] @ half
        X[e2] = X[e1] + W[e1] @ (J[e2] - J[e1]) * (1 - .35 * c['es'])
        W[e2] = W['head'] @ q
    for leg in LEGS:
        a, b, f = leg_joints(leg)
        base = 'chest' if leg.startswith('front') else 'hips'
        X[a] = X[base] + W[base] @ (J[a] - J[base])
        foot = np.array([c[leg + '.x'], c[leg + '.y'], c[leg + '.z']])
        yaw = ry(c['by'] if base == 'hips' else c['by'] + 2 * c['sy'])
        rot = yaw @ rx(-c[leg + '.p'])
        pivot = ry(c['by']) @ foot
        target = pivot + rot @ np.array([0, FOOT_H[leg], 0])
        if c['fl'] > 0:
            carried = X[base] + W[base] @ (foot + rx(-c[leg + '.p']) @ np.array([0, FOOT_H[leg], 0]) - J[base])
            target = target * (1 - c['fl']) + carried * c['fl']
            rot = blend(rot, W[base] @ rx(-c[leg + '.p']), c['fl'])
        axis = blend(yaw, W[base], .6) @ np.array([1., 0, 0])
        X[b], W[a], W[b] = ik(J[a], J[b], J[f], X[a], target, axis, 1 if base == 'chest' else -1)
        X[f], W[f] = target, rot
    rot = W['hips'] @ ry(c['ty']) @ rx(-c['tp'])
    pos = X['hips'] + W['hips'] @ (J['tail01'] - J['hips'])
    step = ry(c['ts'] / TAIL_N) @ rx(-c['tc'] / TAIL_N)
    wrap = ry(c['tw'] / TAIL_N)
    for i in range(TAIL_N):
        n = f'tail{i + 1:02d}'
        d = rot @ TAIL_DIR
        rad = .042 - .02 * i / TAIL_N
        low = (rad - pos[1]) / TAIL_SEG
        if d[1] < low:                     # keep the tail on the floor
            low = min(low, .95)
            flat = unit(np.array([d[0], 0, d[2]]) + 1e-6)
            nd = flat * np.sqrt(1 - low * low) + np.array([0, low, 0])
            ax = np.cross(d, nd); sn = np.linalg.norm(ax); cs = d @ nd
            if sn > 1e-6:
                ax /= sn
                K = np.array([[0, -ax[2], ax[1]], [ax[2], 0, -ax[0]], [-ax[1], ax[0], 0]])
                rot = (np.eye(3) + sn * K + (1 - cs) * K @ K) @ rot
        X[n], W[n] = pos, rot
        pos = pos + rot @ TAIL_DIR * TAIL_SEG
        rot = wrap @ rot @ step
    for n in W:
        P[n] = P['root'] + R['root'] @ X[n]
        R[n] = R['root'] @ W[n]
    return np.array([P[n] for n in NAMES]), np.array([R[n] for n in NAMES])


# ---------------------------------------------------------------- keyframes
def pchip(t, k, v):
    """Monotone cubic interpolation, no overshoot."""
    k, v = np.asarray(k, float), np.asarray(v, float)
    if len(k) == 1:
        return np.full_like(t, v[0])
    h = np.diff(k); d = np.diff(v) / h
    m = np.zeros(len(k))
    for i in range(1, len(k) - 1):
        if d[i - 1] * d[i] > 0:
            w1, w2 = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])
    i = np.clip(np.searchsorted(k, t, 'right') - 1, 0, len(k) - 2)
    s = np.clip((t - k[i]) / h[i], 0, 1)
    return ((2 * s**3 - 3 * s**2 + 1) * v[i] + (s**3 - 2 * s**2 + s) * h[i] * m[i]
            + (-2 * s**3 + 3 * s**2) * v[i + 1] + (s**3 - s**2) * h[i] * m[i + 1])


def keyed(duration, keys, fps=60, loop=False):
    """keys: [(time, pose dict)], each pose complete or partial over DEFAULT."""
    n = int(round(duration * fps)) + 1
    t = np.arange(n) / fps
    ks = [k for k, _ in keys]
    out = {c: pchip(t, ks, [{**DEFAULT, **p}[c] for _, p in keys]) for c in KEYS}
    return [{c: out[c][i] for c in KEYS} for i in range(n)]
