"""Reactions: SpinAndFall, PurrAndTurn, Meow, Roll."""
from rig import rx
from .common import *


def tread(yaw, steps, lift):
    """Feet that stay where they are set down while the body turns over them.
    yaw: heading per frame; steps: leg -> [(lifted at frame, down at frame, dx, dz)], d: away from the usual place."""
    n, out = len(yaw), [{} for _ in yaw]
    for leg in LEGS:
        home = np.array([STAND[leg + '.x'], STAND[leg + '.z']])
        plan = steps[leg]
        spots = [(home, yaw[0])]
        for k, (_, down, dx, dz) in enumerate(plan):
            last = k == len(plan) - 1
            spots.append((home + (dx, dz), yaw[-1] if last else yaw[(down + plan[k + 1][0]) // 2]))
        k = 0
        for i in range(n):
            while k < len(plan) and i >= plan[k][1]:
                k += 1
            (p, a), y, pitch = spots[k], 0., 0.
            if k < len(plan) and i > plan[k][0]:
                s = (i - plan[k][0]) / (plan[k][1] - plan[k][0])
                e = s * s * (3 - 2 * s)
                p, a = p + (spots[k + 1][0] - p) * e, a + (spots[k + 1][1] - a) * e
                y, pitch = lift * np.sin(np.pi * s), 30 * np.sin(np.pi * min(1.4 * s, 1))
            d = np.radians(a - yaw[i]); c, s = np.cos(d), np.sin(d)
            out[i].update({leg + '.x': p[0] * c + p[1] * s, leg + '.y': y, leg + '.z': p[1] * c - p[0] * s, leg + '.p': pitch})
    return out


def beats(clock, count, air, order):
    """Steps in time with a clock given as (phase, frame) keys; order: phase of hind.L, front.L, hind.R, front.R."""
    at = lambda p: int(round(np.interp(p, *zip(*clock))))
    return {leg: [(at(k + o), at(k + o + air), 0, 0) for k in range(count)]
            for leg, o in zip(('hind.L', 'front.L', 'hind.R', 'front.R'), order)}


def turned(speed, seconds, degrees):
    """Heading per frame for a turning speed given as (time, weight) keys."""
    t = np.arange(int(round(seconds * FPS)) + 1) / FPS
    w = np.interp(t, *zip(*speed))
    w = np.convolve(np.pad(w, 4, 'edge'), np.hanning(11)[1:-1] / np.hanning(11).sum(), 'valid')
    a = np.concatenate([[0], np.cumsum((w[1:] + w[:-1]) / 2)])
    return a * degrees / a[-1]


def trail(frames, keys, hertz, damping, hold=.2):
    """Lets some controls swing after their keyed values like springs; the last `hold` seconds return to the keys."""
    n, h = len(frames), 1 / FPS / 8
    for k in keys:
        goal = [c[k] for c in frames]
        x, v = goal[0], 0.
        w = TAU * hertz
        for i in range(n):
            for _ in range(8):
                v += (w * w * (goal[i] - x) - 2 * damping * w * v) * h
                x += v * h
            left = min((n - 1 - i) / FPS / hold, 1)
            frames[i][k] = goal[i] + (x - goal[i]) * left * left * (3 - 2 * left)


# Three moments of the roll-over, fitted to the outlines in the video: on its side with the paws on the floor,
# almost over with one pair of legs up, and flat on its back with the head upside down on the ears.
SIDE = {**dict(hx=.056, hy=.225, hz=-.125, by=-31, bp=1, br=72, sp=-3, sq=1.05, hw=-4, hp=-22, hr=-12, fl=1,
               tp=19, ty=-22, tc=32, ts=50, eLp=-8, eRp=-9, eLr=5, eRr=9),
        **feet(fl=(-.07, -.04, .08, 38), fr=(.03, -.01, .07, 13), hl=(-.06, -.11, 0, 31), hr=(.03, 0, -.04, 15))}
OVER = {**dict(hx=.044, hy=.215, hz=-.193, by=-30, bp=-2, br=104, sy=15, sp=-3, sq=1.27, hw=-18, hp=-31, hr=-7, ny=-.013, nz=-.025, fl=1,
               tp=-26, ty=4, tc=16, ts=-8, eLp=-8, eRp=8, eLr=-8, eRr=10),
        **feet(fl=(0, .01, -.10, 10), fr=(-.08, -.10, .06, 0), hl=(.09, .03, 0, 42), hr=(0, -.06, -.01, 45))}
BACK = {**dict(hx=-.091, hy=.159, hz=-.192, by=-32, bp=7.5, br=174, sy=4.5, sp=-7, sq=1.14, hw=-43, hp=-44, hr=-8, ny=-.15, nz=.04, fl=1,
               tp=-57, ty=-5, tc=-17, ts=-11, eLp=-1, eRp=-14, eLr=13, eRr=18),
        **feet(fl=(-.02, -.05, .06, 12), fr=(.04, -.11, .08, 18), hl=(-.05, -.14, -.01, 16), hr=(0, -.18, .03, 16))}


def spin_and_fall():
    """Three turns on quick feet, a stagger, flat on its back, then up again with a shake of the head."""
    T = 3.1
    yaw = turned([(0, 0), (.02, -.10), (.10, -.10), (.13, 0), (.26, 1), (.60, .95), (1.06, 0), (T, 0)], T, 1080)
    steps = beats([(0, 8), (5, 38), (8, 62)], 7, .67, (0, .5, .5, 0))
    for leg, more in {'front.R': [(60, 67, -.02, .13), (77, 84, -.02, .02)], 'hind.L': [(65, 72, .02, -.03)],
                      'front.L': [(70, 77, .02, .03)], 'hind.R': [(72, 79, -.03, .01)]}.items():
        steps[leg] += more
    planted = tread(yaw, steps, .055)
    whirl = mix(STAND, hy=.335, hx=.03, br=-8, hw=-20, hp=5, tp=-28, ty=-22, ts=-70, tc=15, eLp=9, eRp=9, eLr=9, eRr=9)
    hop = feet(fl=(.02, .05, .05, 20), fr=(0, .06, .03, 20), hl=(.02, .05, 0, 25), hr=(0, .06, .03, 25))
    tilt = dict(br=48, by=-20, hz=-.16, **feet(fl=(-.03, .04, .06, 30), fr=(.02, .07, .05, 15), hl=(-.03, .02, 0, 28), hr=(.02, .08, -.02, 18)))
    keys = [(0, STAND),
            (.10, mix(STAND, hy=.315, hw=-14, hp=-5, tp=34, ts=22, sq=.95)),
            (.24, whirl), (.60, add(whirl, hy=-.01, hx=.015, br=-4, hw=6, hp=4)),
            (.98, mix(STAND, hy=.325, hx=.055, br=-15, hw=18, hr=8, ty=16, ts=40, tp=0, tc=40, eLp=4, eRp=4)),
            (1.14, mix(STAND, hy=.300, hz=-.13, hx=.03, br=-6, bp=-13, sp=-3, hp=2, hw=10, hr=-8, tp=2, tc=8, ts=15, eLp=8, eRp=8)),
            (1.34, mix(STAND, hy=.335, hz=-.21, hx=-.01, br=6, bp=5, hp=9, hw=-2, hr=8, tp=30, tc=60, ts=-20)),
            (1.44, mix({**STAND, **hop}, hy=.33, hz=-.21, hx=-.05, br=22, bp=9, sp=3, hp=12, hw=-6, hr=6, tp=30, tc=95, ts=-10, by=-4, fl=.3)),
            (1.49, mix(SIDE, tilt, hy=.29)), (1.535, SIDE), (1.60, add(OVER, hy=.008)),
            (1.625, {**mix(OVER, BACK), 'br': 138, 'hy': .285, 'hr': -2, 'hw': -32}),       # high enough for the ear to pass
            (1.665, add(BACK, br=5, hy=-.006)),
            (1.73, add(BACK, br=-3, hy=.012, hr=-3, **{leg + '.y': -.03 for leg in LEGS})),
            (1.84, BACK), (2.36, BACK),
            (2.45, add(BACK, br=-36, hy=.095, hr=6, hw=10)), (2.50, add(OVER, hy=.012)), (2.55, SIDE), (2.58, mix(SIDE, tilt, br=44, hy=.292, tp=8)),
            (2.61, mix({**STAND, **hop}, hy=.30, hz=-.20, hx=-.01, br=12, by=-3, bp=-4, hp=4, tp=0, tc=30, fl=.3)),
            (2.67, mix(STAND, hy=.28, hz=-.20, br=-5, bp=-8, hp=2, tp=5, tc=30)),
            (2.82, mix(STAND, hy=.356)), (2.94, STAND), (T, STAND)]
    out = keyed(T, keys)
    for i, c in enumerate(out):
        t = i / FPS
        c['ry'], c['hl'] = yaw[i], 1
        if t < 1.40:
            c.update(planted[i])
        lying = smooth(1.62, 1.75, t) - smooth(2.25, 2.35, t)
        for k, leg in enumerate(LEGS):         # dazed legs sag and paddle a little
            c[leg + '.z'] += lying * .018 * np.sin(TAU * 1.3 * t + 1.3 * k)
            c[leg + '.y'] += lying * .008 * (1 + np.sin(TAU * .9 * t + 1.3 * k))
        c['hw'] += lying * 5 * np.sin(TAU * 1.1 * t)
        shake = smooth(2.64, 2.72, t) - smooth(2.85, 3.02, t)
        c['hw'] += shake * 20 * np.sin(TAU * 7 * (t - 2.64)); c['hr'] += shake * 9 * np.sin(TAU * 7 * (t - 2.64) - 1)
    trail(out, ('eLp', 'eRp', 'eLr', 'eRr'), 6, .3)
    return out


def smooth(a, b, t):
    s = min(max((t - a) / (b - a), 0), 1)
    return s * s * (3 - 2 * s)


def purr_and_turn():
    """Once around on the spot in small steps, rubbing its head on the air, tail up with a trembling tip."""
    T = 2.1
    yaw = turned([(0, 0), (.12, 0), (.55, 1), (1.5, 1), (1.98, 0), (T, 0)], T, 360)
    walk = tread(yaw, beats([(0, 7), (1, 28), (5, 98), (5.8, 116)], 5, .45, (0, .25, .5, .75)), .048)
    out = []
    for i, feet_now in enumerate(walk):
        t = i / FPS
        on = smooth(0, .35, t) - smooth(1.65, T, t)
        a, b = TAU * t / T, TAU * i / 18.5
        c = {**DEFAULT, **STAND, **feet_now, 'ry': yaw[i]}
        c.update(hy=.35 + on * (.006 * np.cos(2 * b) - .008), hx=on * (.010 * np.sin(b) + .0035 * np.sin(TAU * 15 * t)),
                 br=on * 2 * np.sin(b), sy=on * 7, hw=on * (12 + 5 * np.sin(2 * a)), hr=on * (4 + 13 * np.sin(2 * a - .6)),
                 hp=on * (7 + 6 * np.sin(2 * a + .9)), nz=on * .012 * np.sin(2 * a + .9),
                 tp=22 + on * 8, tc=42 - on * 14, ty=-on * 6, ts=on * (-14 + 9 * np.sin(a * 3) + 9 * np.sin(TAU * 12 * t)),
                 eLp=on * 2, eRp=on * 2, eLr=on * 6, eRr=on * 6)
        out.append(c)
    return out


def meow():
    """A breath, then the head goes up and back with the mouth wide open, a second push, and a soft end."""
    breath = mix(STAND, hy=.342, hz=-.198, bp=-2, hp=-9, ny=-.012, nz=-.012, tp=28, tc=52, eLp=-6, eRp=-6)
    up = mix(STAND, hy=.352, hz=-.183, bp=5, sp=2, hp=13, hw=6, hr=-5, ny=.012, nz=.012, tp=20, tc=38, eLp=18, eLr=28, eRp=8, eRr=6)
    peak = add(up, hp=6, ny=.012, bp=2, eLr=6, eLp=6, tc=-8)
    keys = [(0, STAND), (.10, breath), (.24, peak), (.36, up), (.62, add(up, hp=-1.5, ny=-.004)),
            (.76, add(peak, hp=1)), (.92, up), (1.36, add(up, hp=-2, bp=-1, ny=-.004)), (1.56, mix(STAND, hp=-3, hy=.347)), (1.7, STAND)]
    out = keyed(1.7, keys)
    for i, c in enumerate(out):
        on = smooth(.2, .3, i / FPS) - smooth(1.3, 1.5, i / FPS)
        c['hp'] += on * .7 * np.sin(TAU * 9 * i / FPS)     # the voice trembles
    trail(out, ('eLp', 'eRp', 'eLr', 'eRr'), 5, .35)
    trail(out, ('tp', 'tc', 'ts'), 2.6, .45)
    return out


def roll():
    """A ball with the ears outside, rolling forward once. The runtime scrubs this clip with the scroll wheel."""
    # every part ends about R from the middle, and the tail falls back and tucks in under the belly
    ball = {**DEFAULT, **dict(sp=-28, sq=.65, hl=1, hp=18, ny=-.20, nz=-.075, fl=1, tp=-170, tc=-170, eLr=3, eRr=3),
            **feet(fl=(.035, .18, -.05, 0), fr=(-.035, .18, -.05, 0), hl=(.045, .17, .08, 10), hr=(-.045, .17, .08, 10))}
    n, R, out = round(32 / 30 * FPS), .33, []          # R is CatFrame.ballRadius
    for i in range(n + 1):
        bp = 48 - 360 * i / n
        _, up, ahead = rx(bp) @ np.array([0, .05, .16])        # middle of the ball, seen from the hips
        out.append({**ball, 'bp': bp, 'hy': R - up, 'hz': -ahead})
    return out
