"""Walk, Run, Sprint and the clips searched by Motion Matching."""
from .common import *
from rig import J, FOOT_H, pchip


def lerp_table(v, table):
    k = [a for a, _ in table]
    return np.interp(v, k, [b for _, b in table])


# by speed. Walk (.9), Run (4.5) and Sprint (9) last a whole number of frames
PERIOD = [(0, .60), (.5, .57), (.75, 33 / 60), (.9, 32 / 60), (1.2, .48), (2, .38), (3.2, .32), (4.5, .30), (6.5, .29), (9, 17 / 60), (13, .25)]
DUTY = [(0, .70), (.5, .64), (.75, .62), (1.2, .56), (2, .46), (3.2, .37), (4.5, .32), (6.5, .24), (9, .16), (13, .12)]
OFFS = {'hind.L': [(0, 0), (9, 0)], 'front.L': [(0, .25), (1, .25), (1.8, .5), (3, .5), (4, .48), (9, .48)],
        'hind.R': [(0, .5), (2.4, .5), (3.6, .15), (6, .14), (9, .07)],
        'front.R': [(0, .75), (1, .75), (1.8, 1.0), (2.4, 1.0), (3.6, .63), (6, .62), (9, .57)]}
# standing it is the tail of Idle; walking it leans back at the root and curls forward; running it streams out
TAIL_BASE = [(0, 4), (.8, -10), (4, -26)]
TAIL_CURL = [(0, 46), (.8, 74), (2.2, 46), (4, 14)]
EXTENDED = .28                             # phase of the longest gallop pose; the gathered one is half a cycle later


def beat(*keys):
    """Smooth curve over one cycle through (phase, value) keys."""
    k = np.array([a + n for n in (-1, 0, 1) for a, _ in keys]); v = np.array([b for _ in range(3) for _, b in keys])
    p = np.linspace(0, 1, 241)
    table = pchip(p, k, v)
    return lambda x: np.interp(x % 1, p, table)


def over(*keys):
    """Smooth curve through keys between 0 and 1."""
    k, v = zip(*keys)
    s = np.linspace(0, 1, 121)
    table = pchip(s, k, v)
    return lambda x: np.interp(x, s, table)


REACH = .24, .24                           # a paw goes this far from its rest place freely, then at most this much further
STRETCH = .05                              # the front paws of a sprint reach out in front of the face: this is added to both
EARLY = dict(hind=1, front=1.16)           # they also get there early and hang for a while before they come down
TOE = .06                                  # from the ankle to the ball of the paw
FOLD = .12, .15                            # shortest leg, hip to ankle, walking and running
LONG = .44, .11                            # a leg gets this long freely, then at most this much longer
SWAY = TAU * 3.2                           # how fast the body rocks after a start or a stop
BRACE = dict(hind=.10, front=.13)
# the front and hind paws are set apart: a long stance in a walk, and no knot of paws under the belly in a run
APART = dict(hind=-.09, front=.07)
APART_BY = [(.2, 0), (.8, .6), (2.2, .5), (3.8, 1)]
ROLL = 28                                  # the heel is this far up when the toes leave the ground
# paws in the air, 0 = lift-off, 1 = landing: pitch (+ toes down), and for a sprint the height too
# a running hind paw kicks up behind, a front paw comes up in front: under the belly both hang low and show
RUN_LIFT = {'hind': over((0, 0), (.22, 1), (.55, .55), (.85, .4), (1, 0)), 'front': over((0, 0), (.2, .4), (.5, .7), (.75, 1), (1, 0))}
STEP_TILT = over((0, ROLL), (.22, 46), (.62, 0), (.85, -14), (1, 0))
SPRINT_PAW = {'hind': (over((0, 0), (.14, .13), (.5, .21), (.87, .15), (1, 0)), over((0, ROLL), (.2, 75), (.5, 45), (.8, -12), (1, 0))),
              'front': (over((0, 0), (.14, .12), (.45, .15), (.8, .24), (1, 0)), over((0, ROLL), (.25, 100), (.55, 70), (.82, 0), (1, 0)))}
SPRINT_SIDE = dict(hind=.4, front=-.3)     # the hind paws overtake the front ones on the outside
# the body of a sprint: hind legs drive (.05), extended flight (.28), front legs carry (.54), gathered flight (.82)
SPRINT = dict(hy=beat((.05, .36), (.28, .48), (.54, .38), (.82, .56)),
              bp=beat((.05, 5), (.28, 5), (.54, -6), (.82, 8)),
              sp=beat((.05, -12), (.28, 7), (.54, -3), (.82, -28)),
              sq=beat((.05, .94), (.28, 1.22), (.54, 1.04), (.82, .82)),
              hz=beat((.05, -.175), (.28, -.21), (.54, -.19), (.82, -.15)),
              tail=beat((.12, 18), (.40, 28), (.65, 22), (.92, 12)),       # angle of the tail base above the horizon
              tc=beat((.05, -108), (.33, -100), (.60, -114), (.85, -126)))


def tilt(a, v):
    """(height, depth) of a vector pitched nose up by a degrees."""
    a = np.radians(a)
    return np.array([v[1] * np.cos(a) + v[2] * np.sin(a), v[2] * np.cos(a) - v[1] * np.sin(a)])


def chest(c):
    """Height, depth and pitch of the chest."""
    at = np.array([c['hy'], c['hz']]) + (tilt(c['bp'], J['spine'] - J['hips']) + tilt(c['bp'] + c['sp'], J['chest'] - J['spine'])) * c['sq']
    return at, c['bp'] + 2 * c['sp']


def head_to(c, y, z):
    """Neck controls that put the head at a height and distance in root space, whatever the body does."""
    at, a = chest(c)
    at = at + tilt(a, J['neck'] - J['chest'])
    d = tilt(-(a + c['hp']) / 2, np.array([0, y - at[0], z - at[1]]))
    rest = J['head'] - J['neck']
    c['ny'], c['nz'] = d[0] - rest[1], d[1] - rest[2]


def fit(c, leg, fold):
    """Keeps a paw in the air at a fair distance from its shoulder or hip: too far and the leg is drawn out thin,
    too close under it and the leg folds up completely."""
    at, a = chest(c) if leg[0] == 'f' else (np.array([c['hy'], c['hz']]), c['bp'])
    top = at + tilt(a, J[leg.replace('.', '1.')] - J['chest' if leg[0] == 'f' else 'hips'])
    p, h = np.radians(c[leg + '.p']), FOOT_H[leg]
    way = np.array([c[leg + '.y'] + h * np.cos(p), c[leg + '.z'] + h * np.sin(p)]) - top
    far = np.linalg.norm(way)
    if far > LONG[0]:
        less = way * ((LONG[0] + LONG[1] * np.tanh((far - LONG[0]) / LONG[1])) / far - 1)
        c[leg + '.y'] += less[0]; c[leg + '.z'] += less[1]
    aside = c[leg + '.z'] + h * np.sin(p) - top[1]
    over = c[leg + '.y'] + h * np.cos(p) - (top[0] - np.sqrt(max(fold ** 2 - aside ** 2, 0)))
    c[leg + '.y'] = max(c[leg + '.y'] - .02 * np.logaddexp(0, over / .02), 0)


def locomotion(dur, speed, turn, start_phase=0., bob=1., sprints=True):
    """Plan footfalls in world space along a root path given speed(t), turn(t) in rad/s."""
    sub = 4
    dt = 1 / (FPS * sub)
    extra = 1.2
    n = int((dur + extra) / dt) + 1
    t = np.arange(n) * dt
    v = np.array([speed(x) for x in t]); w = np.array([turn(x) for x in t])
    th = np.concatenate([[0], np.cumsum((w[1:] + w[:-1]) / 2 * dt)])
    x = np.concatenate([[0], np.cumsum(v[:-1] * np.sin(th[:-1]) * dt)])
    z = np.concatenate([[0], np.cumsum(v[:-1] * np.cos(th[:-1]) * dt)])
    act = np.abs(v) + np.abs(w) * .16
    moving = act > .15
    flat = np.clip((v - 6) / 2.5, 0, 1) * sprints; flat = flat * flat * (3 - 2 * flat)       # run -> sprint

    def smooth(a, k):
        k = max(int(k / dt), 1)
        pad = np.pad(a, (k, k), 'edge')
        return np.convolve(pad, np.hanning(2 * k + 1) / np.hanning(2 * k + 1).sum(), 'valid')[:len(a)]
    vs, ws = smooth(v, .08), smooth(w, .08)
    acc = smooth(np.gradient(vs, dt), .06)
    push = np.tanh(acc / 20)                         # -1 braking hard .. 1 taking off
    pace = act + .08 * np.abs(acc)                   # quick little steps while the speed changes

    def neutral(leg, i, lead=0.):
        i = min(max(i, 0), n - 1)
        fx, _, fz = FOOT_REST[leg]
        fx *= 1 - .25 * min(v[i] / 5, 1)       # narrower track when running
        fz += lead
        return np.array([x[i] + fx * np.cos(th[i]) + fz * np.sin(th[i]),
                         z[i] - fx * np.sin(th[i]) + fz * np.cos(th[i])])

    state, beats = {}, {}                            # what each leg does, and its own place in the cycle
    phase = start_phase
    track = {l: np.zeros((n, 4)) for l in LEGS}     # x, y, z, pitch in world
    phases = np.zeros(n)
    for leg in LEGS:
        T, D = lerp_table(act[0], PERIOD), lerp_table(act[0], DUTY)
        ph = beats[leg] = (phase + lerp_table(act[0], OFFS[leg])) % 1
        ahead = np.array([np.sin(th[0]), np.cos(th[0])]) * v[0] * T
        if moving[0] and ph >= D:
            state[leg] = ['swing', neutral(leg, 0) - ahead * (D / 2 + ph - D), (ph - D) / (1 - D), None]
        else:                              # already part way through a stance
            state[leg] = ['stance', neutral(leg, 0) + ahead * (D / 2 - ph) * moving[0], 0, None]
    for i in range(n):
        T, D = lerp_table(pace[i], PERIOD), lerp_table(act[i], DUTY)
        lift = np.interp(act[i], [0, 1, 3, 7], [.05, .075, .09, .10])
        for leg in LEGS:
            st, ph = state[leg], beats[leg]
            if st[0] == 'stance':
                off = np.linalg.norm(st[1] - neutral(leg, i))
                due = D <= ph < D + .8 * (1 - D) if moving[i] else off > .035
                nearby = sum(state[l][0] == 'swing' for l in LEGS)
                if (due and (moving[i] or nearby == 0)) or off > .42:
                    state[leg] = st = ['swing', st[1], 0., None]
            if st[0] == 'swing':
                # land together with the beat, also while the beat changes
                left = max((1 - ph) * T if moving[i] and ph >= D else (1 - st[2]) * .10, dt)
                st[2] += (1 - st[2]) * dt / left
                s = 1 if left <= dt else st[2]
                brace = BRACE[leg[:-2]] * max(-push[i], 0)       # paws reach ahead to stop the body
                brace += APART[leg[:-2]] * lerp_table(act[i], APART_BY) * (1 - flat[i])
                aim = neutral(leg, i + int((left + T * D / 2) / dt), brace) if moving[min(i + int(left / dt), n - 1)] \
                    else neutral(leg, i + int((left + .25) / dt), brace)
                st[3] = aim = aim if st[3] is None else st[3] + (aim - st[3]) * dt / .025
                e = s * s * (3 - 2 * s)
                u = min(s * EARLY[leg[:-2]], 1)
                e += (u ** 3 * (6 * u * u - 15 * u + 10) - e) * .55 * flat[i]      # a sprint hangs in its long poses
                pos = st[1] * (1 - e) + aim * e
                y = np.sin(np.pi * s) ** .8
                y = lift * (y + (RUN_LIFT[leg[:-2]](s) - y) * np.clip((act[i] - 1.5) / 1.5, 0, 1))
                pitch = STEP_TILT(s) * min(act[i] / .5, 1)
                high, tilt = SPRINT_PAW[leg[:-2]]
                side = FOOT_REST[leg][0] * SPRINT_SIDE[leg[:-2]] * np.sin(np.pi * s) * flat[i]
                track[leg][i] = [pos[0] + side * np.cos(th[i]), y + (high(s) - y) * flat[i], pos[1] - side * np.sin(th[i]), pitch + (tilt(s) - pitch) * flat[i]]
                if s >= 1:
                    state[leg] = ['stance', pos, 0, None]
            else:
                late = np.clip(ph / D * 2 - 1, 0, 1) * moving[i] * (ph < D)
                track[leg][i] = [st[1][0], 0, st[1][1], ROLL * late * late * (3 - 2 * late) * min(act[i] / .5, 1)]
        phases[i] = phase
        if moving[i]:
            phase += dt / T
            for leg in LEGS:               # a new footfall pattern is taken up over a stride, never at once
                late = (phase + lerp_table(act[i], OFFS[leg]) - beats[leg] + .5) % 1 - .5
                beats[leg] = (beats[leg] + dt / T * (1 + np.clip(3 * late, -.4, .7))) % 1
    # ---- body
    flat = smooth(flat, .06)
    lean, rate = np.zeros(n), 0.                               # follows the push like a weight on a spring
    for i in range(1, n):
        rate += (SWAY ** 2 * (push[i] - lean[i - 1]) - .9 * SWAY * rate) * dt
        lean[i] = lean[i - 1] + rate * dt
    out = []
    for i in range(0, int(dur / dt) + 1, sub):
        a = TAU * phases[i]
        s, q = vs[i], flat[i]
        run = np.clip((s - 2.2) / 1.6, 0, 1)            # trot -> gallop
        walk = np.clip(s / .6, 0, 1) * (1 - run)
        long = np.cos(a - TAU * EXTENDED)               # 1: extended, -1: gathered
        c = dict(DEFAULT)
        c['rx'], c['rz'], c['ry'] = x[i], z[i], np.degrees(th[i])
        big = np.clip(s / 5, .5, 1.1)
        c['hy'] = .35 + bob * (walk * .012 * np.cos(2 * a) - run * big * .045 * long) - .006 * walk + .032 * run
        c['bp'] = walk * 1.5 * np.sin(2 * a + .5) + run * big * 5 * np.cos(a - TAU * .36)
        c['sp'] = run * big * (6 * long - 5)
        c['sq'] = 1 + .07 * run * big * long
        c['hz'] = DEFAULT['hz'] - run * big * .02 * long
        c['tp'] = lerp_table(s, TAIL_BASE) + run * 9 * np.cos(a - TAU * .30)
        c['tc'] = lerp_table(s, TAIL_CURL) + run * 26 * np.cos(a - TAU * .52) + walk * 10 * np.cos(a)
        p = phases[i]
        for k in ('hy', 'bp', 'sp', 'sq', 'hz', 'tc'):
            c[k] += (SPRINT[k](p) - c[k]) * q
        c['tp'] += (SPRINT['tail'](p) - 60 + c['bp'] - c['tp']) * q
        off, brake = max(lean[i], 0), max(-lean[i], 0)       # squat into the start, sit back into the stop
        c['bp'] += 7 * off + 8 * brake
        c['hy'] -= .02 * off + .055 * brake
        c['hz'] -= .05 * brake
        c['br'] = -np.clip(ws[i] * s * .55, -14, 14) + walk * 2.0 * np.sin(a)
        c['by'] = walk * 2.5 * np.sin(a + .8)
        c['sy'] = np.clip(np.degrees(ws[i]) * .035, -14, 14) - walk * 2.0 * np.sin(a + .8)
        c['hw'] = np.clip(np.degrees(ws[i]) * .06, -24, 24)
        c['hp'] = -1.5 * walk
        c['hx'] = walk * .010 * np.sin(a) + .35 * np.sin(np.radians(-c['br']))
        c['ty'] = np.clip(-np.degrees(ws[i]) * .06, -25, 25) + walk * 8 * np.sin(a)
        c['ts'] = np.clip(-np.degrees(ws[i]) * .15, -60, 60) + walk * 38 * np.sin(a - .9)
        c['mz'] = .11 * q
        c['eLp'] = c['eRp'] = 16 * run + (50 - 16 * run + 3 * np.sin(2 * a)) * q
        c['eLr'] = c['eRr'] = 60 * q
        c['es'] = .3 * q
        head_to(c, .58 - .08 * q + .012 * run * np.cos(a - TAU * .4) * (1 - q) + .015 * q * np.cos(2 * a - TAU * .6), .225 + .02 * run + .05 * q)
        ct, st_ = np.cos(th[i]), np.sin(th[i])
        for leg in LEGS:
            fx, fy, fz, fp = track[leg][i]
            dx, dz = fx - x[i], fz - z[i]
            lx, lz = dx * ct - dz * st_, dx * st_ + dz * ct
            far = lz - FOOT_REST[leg][2]               # no leg reaches further than this
            near, more = np.array(REACH) + STRETCH * q * (leg[0] == 'f' and far > 0)
            lz += (np.sign(far) * (near + more * np.tanh((abs(far) - near) / more)) - far) * (abs(far) > near)
            r = np.radians(max(fp, 0))                 # the foot rolls over its toes, not its heel
            lz += TOE * (1 - np.cos(r)); fy += TOE * np.sin(r)
            b = np.radians(c['by'])                    # solver re-applies body yaw to the feet
            c[leg + '.x'] = lx * np.cos(b) - lz * np.sin(b)
            c[leg + '.z'] = lx * np.sin(b) + lz * np.cos(b)
            c[leg + '.y'], c[leg + '.p'] = fy, fp
            if track[leg][i][1] > 0:
                fit(c, leg, np.interp(s, [1, 4], FOLD))
        out.append(c)
    return out


def ramp(points):
    k = [p[0] for p in points]; val = [p[1] for p in points]
    def f(t):
        if t <= k[0]: return val[0]
        if t >= k[-1]: return val[-1]
        i = np.searchsorted(k, t, 'right') - 1
        s = (t - k[i]) / (k[i + 1] - k[i])
        return val[i] + (val[i + 1] - val[i]) * s * s * (3 - 2 * s)
    return f


def const(v):
    return lambda t: v


def chase(start, a, b):
    """Speed of a root that hangs on the pointer by the spring of CatSim when the pointer changes from speed a to b."""
    y = 2 * np.log(2) / .10
    def f(t):
        s = max(t - start, 0) * y
        return b + (a - b) * (1 + s) * np.exp(-s)
    return f


def one_cycle(v, cycles=1):
    """Exact loop in place for the viewer."""
    T = lerp_table(v, PERIOD) * cycles
    warm = np.ceil(1.0 / T) * T
    frames = int(round(T * FPS))
    sp = 1.0
    long = locomotion(warm + T + .1, const(v), const(0))
    a = int(round(warm * FPS))
    out = [dict(c) for c in long[a:a + frames + 1]]
    z0 = out[0]['rz']
    for c in out:
        c['rz'] -= z0
    for k in KEYS:                       # hide the tiny seam caused by rounding to frames
        if k == 'rz':
            continue
        d = out[-1][k] - out[0][k]
        for i, c in enumerate(out):
            c[k] -= d * i / frames
    return out


def sprint():
    """Flat-out gallop: gathered flight, hind legs drive, extended flight, front legs carry."""
    return one_cycle(9.)


def motion_set():
    """Clips searched by Motion Matching, prefixed mm_. The runtime plays mm_sprint_ clips only while it sprints."""
    from .rest import idle
    out = {'mm_idle': [dict(c) for c in idle()] + [dict(c) for c in idle()[1:]]}
    bends = (0, 1.6, -1.6, 3.4, -3.4)
    for v in (.35, .55, .8, 1.4, 2.2, 3.2, 4.6, 5.5, 6.4, 8.8):
        for w in bends:
            out[f'mm_go_{v}_{w:+}'] = locomotion(1.4 if v < 4 else 1.2, const(v), const(w), .13, sprints=False)
    for w in (1.2, -1.2):                  # shuffling round to a pointer that creeps past
        out[f'mm_go_0.15_{w:+}'] = locomotion(1.4, const(.15), const(w), .13)
    for v in (9, 12.5):
        for w in bends:
            out[f'mm_sprint_go_{v}_{w:+}'] = locomotion(1.1, const(v), const(w), .13)
    for v in (.8, 2.2, 4.6, 6.4):
        out[f'mm_start_{v}'] = locomotion(1.0, chase(.1, 0, v), const(0), sprints=False)
        out[f'mm_stop_{v}'] = locomotion(1.3, chase(.3, v, 0), const(0), .3, sprints=False)
    out['mm_sprint_start'] = locomotion(1.0, chase(.1, 0, 9), const(0))
    for p in (.1, .4, .7):                 # into the sprint and out of it, from different places in the stride
        out[f'mm_sprint_faster_{p}'] = locomotion(.95, chase(.1, 4.6, 9), const(0), p)
        out[f'mm_brake_{p}'] = locomotion(.95, chase(.1, 9, 4.6), const(0), p)
        out[f'mm_halt_{p}'] = locomotion(1.2, chase(.1, 9, 0), const(0), p)
    for deg, T in ((60, .28), (120, .36), (180, .42)):
        for s in (1, -1):
            w = np.radians(deg) * s / (T * .75)
            shape = ramp([(.15, 0), (.15 + T * .25, w), (.15 + T * .75, w), (.15 + T, 0)])
            out[f'mm_turn_{deg * s:+}'] = locomotion(1.1, const(0), shape)
            out[f'mm_turn_go_{deg * s:+}'] = locomotion(1.2, ramp([(.15 + T * .4, 0), (.45 + T * .6, 3.4)]), shape)
            out[f'mm_pivot_{deg * s:+}'] = locomotion(
                1.3, ramp([(.2, 4.2), (.38, 1.0), (.38 + T * .5, 1.0), (.7 + T * .5, 4.2)]),
                ramp([(.25, 0), (.25 + T * .25, w), (.25 + T * .75, w), (.25 + T, 0)]), .4)
    return out
