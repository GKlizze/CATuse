"""Clips for the cat's own life: Eat, Sniff, Groom, Scratch, Push, Stalk, Pounce, Jump, Carried.
The distances to things and the moments of contact are repeated in EffectsLife.swift."""
from .common import *
from .rest import SIT, act, bump, shake
from .paws import key, lift, planted, late

BOWL, POST, POT = .58, .42, .50        # how far in front of the root these things stand
POUNCE = dict(off=.20, land=.46)       # leaves the floor, comes down with both paws at REACH
JUMP = dict(off=.26, land=.60)
PUSH = 1.30                            # the pot gets the last, long push


def loop_of(base, seconds, change):
    """A loop: base pose plus what change(angle, seconds) adds."""
    out = []
    for a in cycle(seconds):
        t = a / TAU * seconds
        out.append({**DEFAULT, **add(base, **change(a, t))})
    return out


EAT = key({'front.L': (.125, 0, .205, 0), 'front.R': (-.125, 0, .180, 0)}, hy=.365, hz=-.135, bp=-17, sp=-6, sq=1.06,
          hp=-36, ny=-.075, nz=.115, tp=30, tc=26, eLp=8, eRp=8, eLr=5, eRr=5)


def eat():
    """Head in the bowl: quick bites, a chew with the head a little up, and on."""
    def change(a, t):
        bite = np.sin(TAU * 3.125 * t) * (1 - bump(t, 2.0, 3.0))
        chew = bump(t, 1.9, 3.1)
        return dict(hp=5 * bite + 13 * chew + 2.5 * chew * np.sin(TAU * 5 * t), ny=.010 * bite + .045 * chew, nz=-.012 * chew, bp=.8 * bite + 2 * chew,
                    hr=5 * np.sin(a) + 4 * chew, hw=4 * np.sin(2 * a), ty=10 * np.sin(a), ts=14 * np.sin(a - 1), tc=8 * np.sin(2 * a),
                    eLp=10 * bump(t, 2.3, 2.55), hx=.006 * np.sin(a))
    return loop_of(EAT, 3.2, change)


def sniff():
    """Stretches the neck towards a thing, sniffs three times, thinks."""
    out = key({'front.L': (.10, 0, .21, 0), 'front.R': (-.10, 0, .13, 0)}, hy=.345, hz=-.165, bp=-9, sp=-3, sq=1.05, hp=-15, ny=-.055, nz=.06, tp=6, tc=60, eLp=-8, eRp=-8)
    near = add(out, hz=.012, nz=.02, hp=-3, ny=-.012)
    back = add(STAND, hp=5, hr=9, hw=6, eLp=-6, eRp=-6)
    clip = act(1.7, [(0, STAND), (.30, out), (.55, near), (.95, near), (1.25, back), (1.45, back), (1.7, STAND)],
               [('front.L', .05, .27, out, .03), ('front.L', 1.0, 1.24, STAND, .03)])
    for i, c in enumerate(clip):
        s = np.sin(TAU * 5.5 * i / FPS) * bump(i / FPS, .30, 1.05)
        c['hp'] += 2.6 * s; c['nz'] += .007 * s; c['mz'] += .004 * s
    return clip


def groom():
    """Sits, licks a front paw, then wipes the cheek and the ear with it."""
    base = add(SIT, hp=-9, hw=-14, hr=-5)
    out = []
    for a in cycle(4.8):
        t = a / TAU * 4.8
        wipe = bump(t, 2.3, 3.4) + bump(t, 3.4, 4.5)
        up = bump(t, 2.2, 4.6) ** .5
        lick = np.sin(TAU * 2.5 * t) * (1 - up)
        c = {**DEFAULT, **add(base, hp=7 * lick - 9 * up + 5 * wipe, hr=-12 * wipe - 4 * up, hw=8 * up, ny=.007 * lick - .012 * up, bp=.8 * lick, sq=.008 * np.sin(2 * a),
                              tw=5 * np.sin(a), ts=8 * bump(t, 1, 1.6), eLp=30 * wipe, eLr=12 * wipe)}
        # the near paw: in front of the mouth while licking, over the cheek up to the ear while wiping
        joints, turns = solve(c)
        h = INDEX['head']
        at = joints[h] + turns[h] @ (np.array([.040, -.085 + .020 * lick, .262]) * (1 - up) + np.array([.190 - .02 * wipe, -.045 + .20 * wipe, .235 - .03 * wipe]) * up)
        pitch = np.radians(-c['by'])
        x, z = at[0] * np.cos(pitch) + at[2] * np.sin(pitch), -at[0] * np.sin(pitch) + at[2] * np.cos(pitch)
        c.update({'front.L.x': x, 'front.L.y': at[1] - .055, 'front.L.z': z, 'front.L.p': -46 - 20 * up})
        out.append(c)
    return out


def scratch():
    """Up on the hind legs, both front paws on the post, claws drawn down in turn."""
    base = key(hy=.352, hz=-.150, bp=50, sp=3, sq=1.12, hp=12, ny=.01, nz=-.02, tp=-26, tc=64, eLp=10, eRp=10)
    out = []
    for a in cycle(.9):
        l, r = np.sin(a), np.sin(a + np.pi)
        c = {**DEFAULT, **add(base, hy=.010 * np.cos(2 * a), br=3.5 * l, hr=-5 * l, hp=2.5 * np.cos(2 * a), bp=1.6 * np.cos(2 * a), ts=22 * np.sin(a - 1), ty=9 * np.sin(a - .4))}
        for leg, side, s, v in (('front.L', 1, l, np.cos(a)), ('front.R', -1, r, np.cos(a + np.pi))):
            c.update({leg + '.x': .058 * side, leg + '.y': .700 + .085 * s, leg + '.z': POST - .088 - .030 * max(v, 0), leg + '.p': -74 + 10 * max(v, 0)})
        out.append(c)
    return out


def push():
    """The well known one: a slow paw, two taps to try, and then over it goes."""
    me = 'front.L'
    def paw(z, y, p=-14, **c):
        return key({me: (.030, y, z, p)}, **{**dict(hy=.348, hz=-.165, bp=-1, br=2, hp=-7, hr=4, tp=16, tc=58), **c})
    raise_, tap, off = paw(.24, .16, -30), paw(.325, .15, hz=-.158), paw(.27, .165, -24)
    far = paw(.43, .13, 0, hy=.342, hz=-.125, bp=-5, sq=1.07, hp=-9, hr=8, ts=16)
    stare = paw(.26, .15, -24, hw=-34, hp=2, hr=-4)
    return planted(late(keyed(2.1, [(0, STAND), (.20, raise_), (.34, tap), (.46, off), (.58, tap), (.72, off), (.80, stare), (1.02, stare), (1.14, off), (PUSH, far),
                                    (1.48, far), (1.66, paw(.27, .10, 10)), (1.82, {**STAND, me + '.y': .014}), (1.90, STAND), (2.1, STAND)]), t=.05, e=.04))


STALK = key({'front.L': (.115, 0, .235, 0), 'front.R': (-.115, 0, .155, 0), 'hind.L': (.115, 0, -.115, 0), 'hind.R': (-.115, 0, -.045, 0)},
            hy=.232, hz=-.19, bp=-3, sp=-2, sq=1.13, hp=3, ny=-.095, nz=.05, tp=-72, tc=22, eLp=-7, eRp=-7)


def stalk():
    """Flat on the floor, all eyes. The rump wiggles, the tip of the tail flicks."""
    def change(a, t):
        w = bump(t, .5, 1.7) * np.sin(TAU * 4.5 * t)
        return dict(hx=.026 * w, br=3.4 * w, by=2.2 * w, hw=-2.2 * w, hy=.010 * bump(t, .4, 1.8) + .003 * np.sin(a), ty=9 * np.sin(2 * a), ts=34 * np.sin(2 * a - 1), hp=1.2 * np.sin(a))
    return planted(loop_of(STALK, 2, change))


def air(z=0, **c):
    """Off the floor: front legs reaching out, hind legs streaming behind."""
    return key({'front.L': (.09, .10, .43 + z, 6), 'front.R': (-.09, .10, .41 + z, 6), 'hind.L': (.10, .085, -.40 + z, 62), 'hind.R': (-.10, .085, -.38 + z, 62)}, **c)


def pounce():
    """Springs from the crouch and pins the prey under both paws."""
    o, l = POUNCE['off'], POUNCE['land']
    wind = add(STALK, hy=-.030, hz=-.035, hp=-3)
    go = key({'front.L': (.09, .13, .33, 20), 'front.R': (-.09, .13, .31, 20), 'hind.L': (.10, .01, -.27, 48), 'hind.R': (-.10, .01, -.24, 48)}, hy=.38, hz=-.06, bp=20, sq=1.12, hp=-6, tp=-12, tc=20)
    top = air(hy=.375, hz=-.10, bp=6, sq=1.17, hp=-12, tp=-4, tc=26, eLp=16, eRp=16)
    hit = key({'front.L': (.082, 0, .50, -4), 'front.R': (-.082, 0, .50, -4), 'hind.L': (.10, .05, -.10, 24), 'hind.R': (-.10, .05, -.08, 24)}, hy=.385, hz=-.13, bp=-19, sp=-3, hp=-14, sq=1.04, tp=26, tc=40, eLp=8, eRp=8)
    pin_ = key({'front.L': (.082, 0, .50, -4), 'front.R': (-.082, 0, .50, -4), 'hind.L': (.11, 0, -.075, 0), 'hind.R': (-.11, 0, -.055, 0)}, hy=.315, hz=-.135, bp=-13, sp=-3, hp=-16, ny=-.03, sq=1.06, tp=20, tc=54)
    look = add(pin_, hy=.012, hp=-4, hr=9)
    back = key({'front.L': (.10, .05, .33, 16), 'front.R': (-.082, 0, .47, -4)}, hy=.34, hz=-.165, bp=-6, hp=-6)
    half = key({'front.R': (-.10, .05, .27, 16)}, hy=.346, hz=-.18, bp=-2)
    return planted(late(keyed(1.25, [(0, STALK), (.10, wind), (o, go), ((o + l) / 2, top), (l, hit), (l + .09, pin_), (.72, look), (.86, look), (.97, back), (1.08, half), (1.16, STAND), (1.25, STAND)]), t=.04, e=.04))


def jump():
    """Up and over, down on all fours; for the box."""
    o, l = JUMP['off'], JUMP['land']
    look = add(STAND, hp=9, ny=.02, hz=-.02)
    wind = key(hy=.255, hz=-.225, bp=9, hp=5, tp=-20, tc=30)
    go = key({'front.L': (.09, .20, .27, 24), 'front.R': (-.09, .20, .25, 24), 'hind.L': (.10, .01, -.25, 46), 'hind.R': (-.10, .01, -.23, 46)}, hy=.42, hz=-.09, bp=36, sq=1.10, hp=0, tp=-20, tc=24)
    top = key({'front.L': (.09, .15, .30, 20), 'front.R': (-.09, .15, .28, 20), 'hind.L': (.10, .13, -.21, 40), 'hind.R': (-.10, .13, -.19, 40)}, hy=.38, hz=-.15, bp=7, hp=-10, tp=2, tc=30, eLp=10, eRp=10)
    down = key({'front.L': (.09, .02, .24, -6), 'front.R': (-.09, .02, .22, -6), 'hind.L': (.10, .10, -.17, 22), 'hind.R': (-.10, .10, -.15, 22)}, hy=.40, hz=-.17, bp=-13, hp=-4, tp=34, tc=36)
    soak = key(hy=.272, hz=-.175, bp=-3, hp=-5, ny=-.02, tp=26, tc=52)
    return planted(late(keyed(1.05, [(0, STAND), (.08, look), (.19, wind), (o, go), ((o + l) / 2, top), (l, down), (l + .10, soak), (.88, add(STAND, hy=.006)), (1.05, STAND)]), t=.04, e=.04))


def carried():
    """Held by the scruff: everything hangs and gives in."""
    base = {**DEFAULT, **dict(hy=.16, hz=-.10, bp=66, sp=-7, sq=1.16, hp=-4, ny=.01, fl=1, tp=-74, tc=78, eLp=16, eRp=16, eLr=8, eRr=8),
            **{'front.L.x': .10, 'front.L.y': .045, 'front.L.z': .275, 'front.L.p': 30, 'front.R.x': -.10, 'front.R.y': .035, 'front.R.z': .265, 'front.R.p': 34,
               'hind.L.x': .115, 'hind.L.y': .055, 'hind.L.z': -.10, 'hind.L.p': 20, 'hind.R.x': -.115, 'hind.R.y': .045, 'hind.R.z': -.11, 'hind.R.p': 24}}
    def change(a, t):
        k = bump(t, 1.3, 1.7) + bump(t, 1.6, 2.0)
        return {'hp': 2 * np.sin(a), 'hr': 3 * np.sin(a - .5), 'bp': 1.2 * np.sin(2 * a), 'ts': 16 * np.sin(a - 1), 'front.L.z': .012 * np.sin(2 * a), 'front.R.z': .012 * np.sin(2 * a - .8),
                'hind.L.z': .05 * k, 'hind.R.z': .03 * bump(t, 1.5, 1.95), 'hind.L.p': 14 * k}
    return loop_of(base, 2.4, change)
