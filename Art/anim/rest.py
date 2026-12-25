"""Calm clips: Idle, Sit, Loading, LieDown, Sleep, WakeUp, Stretch."""
from .common import *
from rig import pchip, ry

# the four feet stand side by side along the front of the belly: together they read as one flat base
SIT = {**dict(hx=.04, hy=.135, hz=-.23, by=-15, bp=61.5, sp=-16.5, sq=1.35, hp=-3, hw=38, hr=6, nz=.075, ny=-.012, tp=-83, ty=-55.5, tc=77, tw=-32),
       **feet(fl=(.077, 0, .015), fr=(.067, 0, .067), hl=(.14, 0, .256), hr=(.165, 0, .419))}

# the tail bends upwards along its length, so it meets the floor without a corner
LIE = {**dict(hy=.176, hz=-.13, bp=13, sp=-8, sq=1.05, hp=1, hw=8, hr=8, ny=-.09, tp=-93, ty=-63, tc=48, tw=-46),
       **feet(fl=(-.02, 0, .12, -6), fr=(.02, 0, .15, -6), hl=(.09, 0, .30), hr=(.0, 0, .36))}

# the paws are folded under the belly; the near front one fills the gap between cheek and belly, so the base is one line
SLEEP = {**dict(hx=.055, hy=.185, hz=-.30, by=-37, sy=30, bp=15.5, sp=-26.5, sq=1.04, hp=3.5, hw=23, hr=15.5, ny=-.123, nz=.066,
                tp=-110, ty=-90, tw=-150, eLp=5, eRp=5, eLr=3, eRr=3),
         **feet(fl=(-.057, .003, -.148), fr=(.153, .006, -.226), hl=(-.042, .035, .065), hr=(.164, 0, .066))}

BOW = {**dict(hx=-.01, hy=.40, hz=-.275, bp=-22, sp=1.5, sq=1.07, hp=-3, hw=6, hr=-2, nz=.06, ny=-.03, tp=-15, ty=-5, tc=36),
       **feet(fl=(.02, 0, .32, -8), fr=(.04, 0, .33, -8))}

# seconds by which a part trails the body
LATE = {**dict.fromkeys(('hp', 'hw', 'hr'), .05), **dict.fromkeys(('eLp', 'eLr', 'eRp', 'eRr'), .09),
        **dict.fromkeys(('tp', 'ty'), .05), **dict.fromkeys(('tc', 'ts', 'tw'), .13)}


def act(seconds, keys, steps):
    """Body from key poses, feet from steps [(leg, start, end, pose to step into, lift)]. A foot never moves between its steps."""
    t = np.arange(int(round(seconds * FPS)) + 1) / FPS
    keys = [(k, {**DEFAULT, **p}) for k, p in keys]
    late = np.clip((seconds - t) / .3, 0, 1)            # everybody arrives in time
    c = {n: pchip(t - LATE.get(n, 0) * late, [k for k, _ in keys], [p[n] for _, p in keys]) for n in KEYS}

    def spot(p, leg):
        x, _, z = ry(p['by']) @ [p[leg + '.x'], 0, p[leg + '.z']]
        return np.array([x, p[leg + '.y'], z, p[leg + '.p']])
    for leg in LEGS:
        at = spot(keys[0][1], leg)
        path = np.tile(at, (len(t), 1))
        for _, a, b, goal, lift in (s for s in steps if s[0] == leg):
            u = np.clip((t - a) / (b - a), 0, 1)
            v = np.clip(u * 1.24 - .12, 0, 1)           # first up, then forward, then down
            to = spot({**DEFAULT, **goal}, leg)
            path += (to - at) * (v**3 * (10 - 15 * v + 6 * v * v))[:, None]
            path[:, 1] += lift * 16 * (u * (1 - u))**2
            at = to
        for i, by in enumerate(c['by']):                # the solver turns the feet with the body
            path[i, [0, 2]] = (ry(-by) @ [path[i, 0], 0, path[i, 2]])[[0, 2]]
        for k, n in enumerate('xyzp'):
            c[f'{leg}.{n}'] = path[:, k]
    return [{n: c[n][i] for n in KEYS} for i in range(len(t))]


def bump(t, a, b):
    """Smooth 0-1-0 between the times a and b."""
    u = np.clip((t - a) / (b - a), 0, 1)
    return 16 * (u * (1 - u))**2


def shake(t, a, b, hz):
    """A short shudder that swells and dies away."""
    return bump(t, a, b) * np.sin(TAU * hz * (t - a))


def idle():
    out = []
    for a in cycle(4):
        t = a / TAU * 4
        flick = bump(t, 1.15, 1.32) + .7 * bump(t, 1.34, 1.5)
        out.append({**DEFAULT, **STAND, 'hx': .007 * np.sin(a), 'br': .9 * np.sin(a), 'hy': .35 + .004 * np.sin(2 * a),
                    'bp': .6 * np.sin(2 * a), 'hp': 1.3 * np.sin(2 * a - .7), 'hw': 2 * np.sin(a - .5), 'hr': -1.5 * np.sin(a - .4),
                    'tp': 4 + 7 * np.cos(a), 'ty': 6 * np.sin(a), 'tc': 46 + 24 * np.cos(a - .6), 'ts': 15 * np.sin(a - 1),
                    'eLp': 16 * flick, 'eLr': 14 * flick, 'eRr': 5 * bump(t, 2.9, 3.15)})
    return out


def sit():
    out = []
    for a in cycle(4):
        t = a / TAU * 4
        flick = bump(t, 2.5, 2.67) + .6 * bump(t, 2.69, 2.85)
        out.append({**DEFAULT, **add(SIT, sq=.010 * np.sin(2 * a), bp=.7 * np.sin(2 * a), hp=1.2 * np.sin(2 * a - .8), hr=3 * np.sin(a - .3),
                                     tw=5 * np.sin(a), tc=8 + 10 * np.sin(a - .9), ts=10 * bump(t, 3, 3.5), eRp=14 * flick, eRr=14 * flick)})
    return out


def loading():
    """Waits with a curious tilt of the head; the tail tip taps now and then."""
    out = []
    for a in cycle(4):
        t = a / TAU * 4
        tilt = bump(t, .2, 2.6)
        tap = bump(t, .5, .95) + .8 * bump(t, .95, 1.4) + bump(t, 2.6, 3.1)
        out.append({**DEFAULT, **add(SIT, sq=.010 * np.sin(2 * a), bp=.7 * np.sin(2 * a), hr=9 * tilt, hp=3 + 1.2 * np.sin(2 * a - .8),
                                     hw=-3 * tilt - 13 * bump(t, 2.5, 3.8), tc=30 * tap, tw=5 * np.sin(a) + 10 * tap,
                                     eLr=5 * tilt, eRp=8 * bump(t, 2.5, 3.8))})
    return out


def lie_down():
    """Sits, lowers the chest onto the forearms, tucks paw after paw, the tail closes the circle, the head sinks last.
    The runtime enters at .6 s, from Sit."""
    dip = mix(STAND, hy=.30, hz=-.17, bp=14, sq=1.05, hp=-3, hw=12, tp=-80, tc=50, ty=-45)
    crouch = mix(SIT, hy=.186, hz=-.17, bp=30, sp=-13, sq=1.08, hp=-6, hw=18, ny=-.03, nz=.03, tp=-90, tc=62, tw=-40)
    nod = mix(LIE, bp=10, hp=-6, hr=5, ny=-.115, tw=-60)
    curl = mix(SLEEP, hx=.035, hy=.19, by=-20, sy=18, bp=11, sp=-18, hp=-3, hw=16, hr=9, ny=-.115, nz=.04, tw=-150, ty=-115, tp=-116, eLp=0, eRp=0)
    down = add(SLEEP, ny=-.012, hp=-2, bp=-1)
    return act(2.8, [(0, STAND), (.26, dip), (.55, SIT), (.66, SIT), (.95, crouch), (1.22, LIE), (1.42, nod), (1.58, add(LIE, hp=2)),
                     (1.86, curl), (2.35, down), (2.8, SLEEP)],
               [('hind.R', .03, .28, SIT, .028), ('front.R', .14, .37, SIT, .025), ('hind.L', .08, .52, SIT, .027), ('front.L', .34, .56, SIT, .025),
                ('front.R', .66, .90, LIE, .04), ('front.L', .78, 1.04, LIE, .028), ('front.R', 1.56, 1.88, SLEEP, .015), ('front.L', 1.66, 2.02, SLEEP, .02),
                ('hind.L', 1.74, 2.10, SLEEP, .02), ('hind.R', 1.84, 2.18, SLEEP, .03)])


def sleep():
    out = []
    for a in cycle(6.4):
        t = a / TAU * 6.4
        b = np.sin(2 * a + .45 * np.sin(2 * a))         # in quickly, out slowly
        out.append({**DEFAULT, **add(SLEEP, hy=.009 * b, bp=1.6 * b, sp=-1.4 * b, ny=-.008 * b, hr=.8 * np.sin(2 * a - .9),
                                     tw=5 * np.sin(a) * np.sin(a / 2)**2, eLp=16 * bump(t, 4.3, 4.5), eLr=12 * bump(t, 4.3, 4.5))})
    return out


def wake_up():
    """Lifts the head, blinks, rises into a long bow with the rump high, then pulls itself forward and shakes the sleep off."""
    lift = mix(SLEEP, bp=15.5, hp=5, hw=12, hr=5, ny=-.122, eLp=0, eRp=0, eLr=0, eRr=0)
    look = mix(lift, hp=6, hw=5, hr=0, ny=-.114, bp=16)
    push = mix(LIE, hx=.03, hy=.205, hz=-.215, by=-12, sy=11, bp=11, sp=-6, hp=0, hw=6, hr=1, tp=-118, ty=-111, tc=50, tw=-90)
    crouch = mix(STAND, hy=.295, hz=-.21, bp=-1, sp=-1, ny=-.03, hp=-2, hw=3, tp=-44, ty=-30, tc=-10, tw=-30)
    bow = mix(BOW, hy=.415, bp=-32, hp=8, hw=0, ny=-.04, tp=-12, tc=60, ts=13)
    deep = add(bow, bp=-2, hz=-.012, hp=3, tc=20, eLp=10, eRp=10)
    pull = mix(STAND, hy=.355, hz=-.15, bp=2, hp=10, ny=.01, nz=.02, tp=4, tc=64)
    out = act(2.6, [(0, SLEEP), (.27, lift), (.44, look), (.54, lift), (.72, push), (.95, crouch), (1.20, bow), (1.48, deep), (1.60, deep),
                    (1.90, pull), (2.16, STAND), (2.6, STAND)],
              [('front.R', .50, .74, STAND, .03), ('front.L', .62, .83, STAND, .03), ('hind.L', .63, 1.06, STAND, .025), ('hind.R', .64, 1.06, STAND, .04),
                ('front.L', .85, 1.11, bow, .06), ('front.R', 1.00, 1.40, bow, .05), ('front.R', 1.66, 2.03, STAND, .045), ('front.L', 1.84, 2.12, STAND, .058)])
    for i, c in enumerate(out):
        t = i / FPS
        s = shake(t, 1.92, 2.50, 5)
        c['hr'] += 15 * s; c['hw'] += 7 * shake(t, 1.88, 2.46, 5); c['br'] += 3 * shake(t, 1.98, 2.54, 5)
        c['eLr'] += 16 * s; c['eRr'] -= 16 * s; c['ts'] += 14 * shake(t, 2.02, 2.58, 5)
    return out


def stretch():
    """Leans back, walks the paws far forward, trembles with the eyes shut, rolls forward out of it and shakes."""
    back = mix(STAND, hy=.34, hz=-.215, bp=3, hp=-5, ny=-.02, tp=14, tc=50)
    deep = add(BOW, hz=-.012, bp=-2, hp=2, tp=-8, tc=-34, eLp=12, eRp=12)
    pull = mix(STAND, hy=.36, hz=-.15, bp=3, hp=9, ny=.01, nz=.02, tp=2, tc=70)
    out = act(2.4, [(0, STAND), (.16, back), (.52, BOW), (1.05, deep), (1.45, add(deep, hz=-.004, tc=-6)), (1.80, pull), (2.05, STAND), (2.4, STAND)],
              [('front.L', .07, .36, BOW, .035), ('front.R', .20, .54, BOW, .036), ('front.R', 1.54, 1.90, STAND, .034), ('front.L', 1.70, 2.00, STAND, .034)])
    for i, c in enumerate(out):
        t = i / FPS
        tense, s = shake(t, .75, 1.6, 11), shake(t, 1.84, 2.36, 5)
        c['br'] += 1.0 * tense + 2 * s; c['hp'] += .9 * tense; c['ts'] += 9 * tense + 10 * s
        c['hr'] += 9 * s; c['eLr'] += 12 * s; c['eRr'] -= 12 * s
    return out
