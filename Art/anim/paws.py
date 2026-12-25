"""Paw clips: LeftPaw, RightPaw, BothPaws and dragging.
Effects.hit and Effects.reach in EffectsPaws.swift repeat HIT and REACH."""
from rig import FOOT_H, J, rx, ry, unit
from .common import *

HIT = dict(one=.25, both=.30)     # the moment a paw touches the floor
REACH = .50                       # its distance in front of the root
ARM = sum(np.linalg.norm(J[f'front{i + 1}.L'] - J[f'front{i}.L']) for i in (1, 2))


def planted(frames):
    """Feet are given in root space: undo the body yaw, which the solver also applies to them."""
    out = []
    for f in frames:
        a = np.radians(f['by']); f = dict(f); out.append(f)
        for leg in LEGS:
            x, z = f[leg + '.x'], f[leg + '.z']
            f[leg + '.x'], f[leg + '.z'] = x * np.cos(a) - z * np.sin(a), x * np.sin(a) + z * np.cos(a)
    return out


def late(frames, **lag):
    """Follow-through: controls whose name starts with the key run some seconds behind the body."""
    out = [dict(f) for f in frames]
    for head, sec in lag.items():
        for c in KEYS:
            if c.startswith(head):
                v = np.array([f[c] for f in frames])
                t = np.arange(len(v)) - sec * FPS
                for f, x in zip(out, np.interp(t, np.arange(len(v)), v)):
                    f[c] = float(x)
    return out


def key(foot={}, **c):
    """STAND with some controls and some feet (x, y, z, pitch) changed."""
    out = {**STAND, **c}
    for leg, v in foot.items():
        out.update(zip((leg + '.x', leg + '.y', leg + '.z', leg + '.p'), v))
    return out


def lift(pose, *arms):
    """Raise front paws: (leg, outwards, up, forward, length in legs). Measured from the shoulder in the turned
    body, so the arm stays short and thick; the hand hangs a little."""
    pose = {**DEFAULT, **pose}
    joints, turn = solve(pose)[0], ry(pose['by'])
    for leg, out, up, fwd, long in arms:
        d = unit(np.array([out if leg[-1] == 'L' else -out, up, fwd]))
        nose = np.degrees(np.arctan2(d[1], d[2])) - 1       # 34 in line with the arm, less keeps the wrist thick
        ankle = joints[INDEX['front1.' + leg[-1]]] + turn @ d * ARM * long
        x, y, z = ankle - turn @ rx(nose) @ np.array([0, FOOT_H[leg], 0])
        pose.update({leg + '.x': x, leg + '.y': y, leg + '.z': z, leg + '.p': -nose})
    return pose


def paw(s):
    """Rear up on three legs with one paw high, slap it down in front. s: 1 left, -1 right."""
    me = 'front.L' if s > 0 else 'front.R'
    # the usual view shows the left side of the cat: the left arm goes out across the flank, the right one past the face
    high, turn = ((me, 1, .48, .22), 5) if s > 0 else ((me, .76, .54, .66), 2)
    dip = key({me: (.12 * s, .045, .22, 20)}, hy=.325, hz=-.20, bp=-2, hp=-4, hx=-.01 * s, br=2 * s, tp=26)
    swing = lift(key(hy=.31, hz=-.19, hx=-.015 * s, bp=12, by=turn * .5, br=6 * s, hr=-6 * s, tp=24),
                 (me, .55, -.05, .75, .85))
    up = lift(key(hy=.305, hz=-.19, hx=-.01 * s, bp=21, by=turn, br=13 * s, sp=2, hp=2, hr=-11 * s,
                  tp=26, ty=-10 * s, tc=38, eLp=-4, eRp=-4), high + (1.17,))
    top = lift(add(up, bp=2, hy=.006), high + (1.22,))
    over = lift(key(hy=.34, hz=-.175, hx=-.01 * s, bp=10, by=turn * .3, br=4 * s, hp=-6, hr=-5 * s, tp=14, tc=40, sq=1.04),
                (me, .25, .35, .9, 1.2))
    hit = key({me: (.03 * s, 0, REACH, -4)}, hy=.34, hz=-.15, bp=-10, by=-4 * s, br=-3 * s, sp=-3, hp=-12, hr=2 * s, sq=1.08,
              tp=4, ty=-6 * s, tc=42, eLp=12, eRp=12)
    squash = add(hit, hy=-.018, bp=-3, hp=-3, ny=-.01)
    rebound = add(hit, hy=.01, bp=4, hp=5, eLp=-14, eRp=-14)
    rest = add(hit, hy=.004, bp=2, hp=2, eLp=-10, eRp=-10)
    back = key({me: (.07 * s, .06, .34, 20)}, hy=.347, hz=-.182, bp=-3, hp=-5, sq=1.02)
    set_down = {**STAND, me + '.y': .016, 'hy': .345, 'bp': -1}      # over its place before it lands
    return planted(late(keyed(.85, [(0, STAND), (.045, dip), (.085, swing), (.13, up), (.17, top), (.217, over), (HIT['one'], hit),
                                    (.285, squash), (.35, rebound), (.43, rest), (.53, back),
                                    (.61, set_down), (.66, {**STAND, 'hy': .346, 'bp': -.5}), (.73, STAND), (.85, STAND)]), t=.03, e=.035))


def both_paws():
    """Hop up with both paws thrown out, then both slam down."""
    def on(x, y, z, p):
        return {'front.L': (x, y, z, p), 'front.R': (-x, y, z, p)}

    def arms(pose, out, up, fwd, long, open=0):      # open: the near arm further back, the far one further forward
        return lift(pose, ('front.L', out, up, fwd - open, long), ('front.R', out, up, fwd + open, long))

    def tuck(y, z):                    # hind feet off the floor, drawn in under the hips
        return {leg: (FOOT_REST[leg][0], y, z, 12) for leg in ('hind.L', 'hind.R')}
    dip = key(on(.11, .05, .20, 15), hy=.295, hz=-.20, bp=-4, hp=-4, tp=28)
    swing = arms(key(hy=.33, hz=-.17, bp=26, by=12, nz=.02, sq=.95, tp=32, ty=8, tc=34), .7, .05, .6, .9)
    up = arms(key(tuck(.11, -.15), hy=.365, hz=-.13, bp=42, sp=2, by=24, hp=4, nz=.05, sq=.88, tp=36, ty=22, tc=30), 1, .65, .10, 1.17, .12)
    top = arms(key(tuck(.15, -.14), hy=.40, hz=-.125, bp=44, sp=2, by=24, hp=4, nz=.05, sq=.86, tp=36, ty=24, tc=28), 1, .78, .08, 1.25, .12)
    over = arms(key(tuck(.05, -.18), hy=.37, hz=-.145, bp=20, by=8, hp=-6, nz=.02, tp=8, tc=40), .38, .35, .85, 1.2)
    hit = key(on(.096, 0, REACH, -4), hy=.34, hz=-.15, bp=-12, sp=-3, hp=-12, sq=1.08, tp=3, tc=44, eLp=13, eRp=13)
    squash = add(hit, hy=-.022, bp=-3, hp=-3, ny=-.01)
    rebound = add(hit, hy=.012, bp=5, hp=6, eLp=-15, eRp=-15)
    rest = add(hit, hy=.004, bp=2, hp=2, eLp=-10, eRp=-10)
    back = key(on(.098, .06, .34, 20), hy=.347, hz=-.182, bp=-4, hp=-5, sq=1.02)
    set_down = {**STAND, 'front.L.y': .016, 'front.R.y': .016, 'hy': .345, 'bp': -1}
    return planted(late(keyed(.90, [(0, STAND), (.055, dip), (.10, swing), (.155, up), (.205, top), (.262, over), (HIT['both'], hit),
                                    (.335, squash), (.40, rebound), (.48, rest), (.57, back), (.66, set_down),
                                    (.71, {**STAND, 'hy': .346, 'bp': -.5}), (.78, STAND), (.90, STAND)]), t=.03, e=.035))


STANCE, STRIDE = .56, .625         # part of a step on the floor; root travel per cycle in CatSim (1 / 1.6)


def hind_step(u):
    """Offset z, height and pitch of a hind foot at phase u: carried back with the floor, then lifted forward."""
    u, s = u % 1, STANCE * STRIDE
    if u < STANCE:
        w = u / STANCE
        return .135 - s * w, 0, 34 * max(w - .6, 0) / .4
    w = (u - STANCE) / (1 - STANCE)
    v = -STRIDE * (1 - STANCE)                     # leaves and meets the floor at floor speed
    z = (.135 - s) * (2 * w**3 - 3 * w**2 + 1) + v * (w**3 - 2 * w**2 + w) + .135 * (3 * w**2 - 2 * w**3) + v * (w**3 - w**2)
    return z, .07 * np.sin(np.pi * w) ** 1.2, 34 * (1 - w) ** 2 - 14 * np.sin(np.pi * w) * w


def drag(moving):
    """Front paws press the thing to the floor, chest low, rump up; when it moves the hind legs step after it."""
    base = {**DEFAULT, **key({'front.L': (.09, 0, REACH + .01, -6), 'front.R': (-.09, 0, REACH - .01, -6)},
                             hy=.36, hz=-.155, bp=-10, sp=-3, hp=-2, nz=-.04, sq=1.06, tp=10, tc=42)}
    out = []
    for a in cycle(.4 if moving else 2.4):
        c = dict(base)
        if moving:
            for leg, o in (('hind.L', 0), ('hind.R', .5)):
                z, y, p = hind_step(a / TAU + o)
                c[leg + '.z'], c[leg + '.y'], c[leg + '.p'] = FOOT_REST[leg][2] + z, y, p
            b = a - 1.2                            # the left hip leads while the left leg carries
            c.update(hx=.016 * np.sin(b), br=4 * np.sin(b), by=5 * np.cos(a), sy=-2.5 * np.cos(a),
                     ty=-14 * np.sin(b - .5), ts=16 * np.sin(b - 1.2))
            c['hy'] += .014 * np.cos(2 * b); c['bp'] += 2.5 * np.cos(2 * b + .6); c['hp'] += 3 * np.cos(2 * b - 1.2)
        else:
            c['hind.L.z'] = c['hind.R.z'] = FOOT_REST['hind.L'][2] - .03
            c.update(hx=.010 * np.sin(a), br=1.5 * np.sin(a), ty=8 * np.sin(a - .6), ts=30 * np.sin(a - 1.2))
            c['hy'] += .004 * np.sin(2 * a); c['bp'] += .7 * np.sin(2 * a); c['hp'] += 1.2 * np.sin(2 * a - .8)
        out.append(c)
    return planted(out)
