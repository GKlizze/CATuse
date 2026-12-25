"""Every sound of the cat and its things, made from nothing but sines and noise.
    python3 Art/sound.py [name ...]      writes Sources/CatSound/Resources/sounds/<name><take>.wav
Needs numpy only, so Blender's own python will do as well. The same seed gives the same file."""
import sys, wave, zlib
from pathlib import Path
import numpy as np

SR, TAU = 44100, 2 * np.pi
OUT = Path(__file__).resolve().parent.parent / 'Sources/CatSound/Resources/sounds'


# --- tools

def span(seconds):
    return np.arange(int(round(seconds * SR))) / SR


def curve(t, *points, soft=.030):
    """A line through (time, value) points with its corners rounded over `soft` seconds."""
    y = np.interp(t, *zip(*points))
    k = max(int(soft * SR), 3)
    w = np.hanning(k + 2)[1:-1]
    return np.convolve(np.pad(y, (k // 2, k - 1 - k // 2), 'edge'), w / w.sum(), 'valid')


def filtered(x, gain, loop=False):
    """x through a filter given by its gain over frequency. A loop wraps round its ends."""
    n = len(x) if loop else 2 * len(x)
    return np.fft.irfft(np.fft.rfft(x, n) * gain(np.fft.rfftfreq(n, 1 / SR)), n)[:len(x)]


def band(lo, hi, steep=2):
    return lambda f: 1 / np.sqrt(1 + (lo / np.maximum(f, 1)) ** (2 * steep)) / np.sqrt(1 + (f / hi) ** (2 * steep))


def wander(rng, n, hertz):
    """Slow random drift, about -1 to 1."""
    k = max(int(n / SR * hertz) + 3, 4)
    return np.interp(np.linspace(0, k - 1, n), np.arange(k), rng.normal(0, .5, k))


def db(x):
    return 10 ** (x / 20)


def puff(rng, t, at, attack, decay, lo, hi, steep=2):
    """A breath of noise that rises within `attack` and dies away."""
    u = t - at
    e = np.where(u < 0, 0, np.minimum(u / attack, 1) * np.exp(-np.maximum(u - attack, 0) / decay))
    x = filtered(rng.normal(0, 1, len(t)), band(lo, hi, steep))
    return x / (np.std(x) + 1e-9) * e


def ring(rng, t, at, modes, spread=.02):
    """Something hard is struck: (hertz, decay, loudness) for each way it can ring."""
    u, out = t - at, 0
    for f, d, a in modes:
        f *= 1 + rng.normal(0, spread)
        out = out + np.where(u < 0, 0, a * rng.uniform(.8, 1.2) * np.sin(TAU * f * u + rng.uniform(0, .6)) * np.exp(-np.maximum(u, 0) / d) * np.minimum(np.maximum(u, 0) / .0006, 1))
    return out


def humps(*peaks, lo=70, hi=6000):
    """The colour of a dull thing: broad (hertz, width, loudness) humps."""
    return lambda f: sum(g / (1 + ((f - c) / w) ** 2) for c, w, g in peaks) * band(lo, hi)(f)


def bump(rng, t, at, attack, decay, colour):
    """Something dull is struck: a burst of noise in its colour, always equally strong."""
    m = int(min(.35, attack + 9 * decay) * SR); u = np.arange(m) / SR
    e = np.minimum(u / attack, 1) * np.exp(-np.maximum(u - attack, 0) / decay)
    x = filtered(rng.normal(0, 1, m) * e, colour) * np.minimum((u[-1] - u) / .004, 1)
    out, i = np.zeros(len(t)), int(at * SR)
    x = x[:max(len(t) - i, 0)]; out[i:i + len(x)] = x / np.sqrt((x ** 2).sum() + 1e-12) * 12
    return out


def tract(f, formants):
    """What throat and mouth let through: a chain of resonances (hertz, width)."""
    h = 1
    for F, B in formants:
        h = h * F * F / (F * F - f * f + 1j * f * B)
    return h


def voice(rng, seconds, pitch, mouth, level, breath=.10, rough=0, tilt=1.0, purr=0, drift=.012):
    """A throat. pitch, level, rough and purr are (time, value) points; mouth: four resonances, each (points, width)."""
    t = span(seconds); n = len(t)
    f0 = curve(t, *pitch, soft=.05) * (1 + drift * wander(rng, n, 9) + .003 * wander(rng, n, 70))
    ph = TAU * np.cumsum(f0) / SR
    F = [(curve(t, *p, soft=.05), b) for p, b in mouth]
    lev = curve(t, *level)
    # harmonics: the resonances change slowly, so they are worked out every few samples only
    step = 64; c = np.arange(0, n + step, step).clip(0, n - 1)
    out = np.zeros(n)
    for k in range(1, int(14000 / f0.min()) + 1):
        h = tract(k * f0[c], [(f[c], b) for f, b in F]) * k ** -tilt * (k * f0[c] < 15000)
        out += np.interp(t, t[c], np.abs(h)) * np.cos(k * ph + np.interp(t, t[c], np.unwrap(np.angle(h))))
    # breath takes the same way out
    size, hop = 1024, 256
    x, air, w = rng.normal(0, 1, n + size), np.zeros(n + size), np.hanning(size)
    fr = np.fft.rfftfreq(size, 1 / SR)
    for i in range(0, n, hop):
        j = min(i + size // 2, n - 1)
        air[i:i + size] += np.fft.irfft(np.fft.rfft(x[i:i + size] * w) * np.abs(tract(fr, [(f[j], b * 1.6) for f, b in F])) * np.sqrt(fr / 2000)) * w
    air = air[:n] / (np.std(air) + 1e-9) * np.std(out) * breath * (1 + .5 * np.cos(ph))
    edge = 1 + 1.6 * np.exp(-t / .05) + 1.6 * np.exp(-(seconds - t) / .09)       # more air than voice at both ends
    r = curve(t, *rough) if rough else 0
    out = out * (1 + r * np.cos(ph / 2 + 1.5 * wander(rng, n, 12))) * (1 + .10 * wander(rng, n, 25)) + air * edge
    if purr:
        out *= 1 - curve(t, *purr) * (.5 + .5 * np.cos(TAU * 27 * t * (1 + .02 * wander(rng, n, 4)))) ** 1.5
    out = out / np.abs(out).max()
    return np.tanh(1.5 * out) * lev


def room(rng, x, wet=-25, decay=.045, tail=.12):
    """A small room around it, the same for every sound."""
    t = span(tail)
    e = filtered(rng.normal(0, 1, len(t)), band(350, 5000)) * np.exp(-t / decay) * np.minimum(t / .004, 1)
    e /= np.sqrt((e ** 2).sum())
    n = len(x) + len(t)
    return np.concatenate([x, np.zeros(len(t))]) + db(wet) * np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(e, n), n) * 2


def heard(x, window=.06):
    """Loudness of the loudest moment as the ear weighs it, in dB."""
    def a(f):
        f2 = np.maximum(f, 1) ** 2
        return 1.2589 * 12194 ** 2 * f2 ** 2 / ((f2 + 20.6 ** 2) * np.sqrt((f2 + 107.7 ** 2) * (f2 + 737.9 ** 2)) * (f2 + 12194 ** 2))
    y = filtered(x, a) ** 2
    k = min(int(window * SR), len(y))
    c = np.concatenate([[0], np.cumsum(y)])
    return 10 * np.log10((c[k:] - c[:-k]).max() / k + 1e-12)


# --- the voice of the cat

def mouths(*points, wide=1.0):
    """The way of a mouth through shapes: closed, i, a, o, u at given times."""
    shape = dict(m=(420, 1500, 4300, 6800), i=(700, 3000, 4700, 7000), e=(1150, 2900, 4700, 7100), a=(1650, 2750, 4700, 7200), o=(1150, 1900, 4400, 6900), u=(680, 1350, 4200, 6700))
    return [([(t, shape[s][k] * wide) for t, s in points], b) for k, b in enumerate((210, 300, 480, 750))]


def meow(rng, k):
    """Four ways to say it: plain, asking, plaintive, bright. Each swells twice, like the head of the cat in the clip."""
    T, pitch, way, level, rough = [
        (1.12, [(0, 600), (.12, 745), (.34, 800), (.60, 770), (.85, 690), (1.12, 560)], 'mieaaou', [(0, 0), (.05, .45), (.18, .9), (.34, 1), (.52, .8), (.66, .92), (.86, .55), (1.12, 0)], .10),
        (.98, [(0, 640), (.14, 850), (.36, 905), (.58, 860), (.78, 830), (.98, 760)], 'mieaaou', [(0, 0), (.05, .4), (.20, 1), (.40, .85), (.60, .95), (.78, .5), (.98, 0)], .05),
        (1.26, [(0, 520), (.16, 640), (.44, 735), (.74, 705), (1.0, 600), (1.26, 470)], 'miiaaou', [(0, 0), (.06, .4), (.24, .8), (.46, 1), (.64, .85), (.80, .95), (1.02, .5), (1.26, 0)], .16),
        (.86, [(0, 720), (.10, 930), (.28, 985), (.50, 900), (.68, 790), (.86, 690)], 'mieaaou', [(0, 0), (.04, .5), (.16, 1), (.34, .82), (.50, .9), (.66, .5), (.86, 0)], .08)][k]
    at = np.array([0, .10, .22, .36, .60, .80, 1]) * T
    return voice(rng, T, pitch, mouths(*zip(at, way)), level, breath=.09, rough=[(0, 0), (.25 * T, rough), (.6 * T, rough), (T, 0)], tilt=.85)


def mew(rng, k):
    """Small and short, the same mouth in a hurry."""
    T, top, up, end, way, tilt = [(.47, 850, .78, .70, 'meaou', 1.19), (.50, 783, .71, .85, 'meaou', 1.22), (.40, 853, .75, .85, 'miaou', 1.18), (.49, 867, .82, .63, 'miaou', 1.33)][k]
    return voice(rng, T, [(0, top * up), (.35 * T, top), (.65 * T, top * (1 + end) / 2), (T, top * end)], mouths(*zip(np.array([0, .18, .42, .72, 1]) * T, way), wide=1.06),
                 [(0, 0), (.04, .6), (.35 * T, 1), (.65 * T, .65), (T, 0)], breath=.06, rough=[(0, 0), (.4 * T, .06), (T, 0)], tilt=tilt)


def trill(rng, k):
    """Mrr-ow? Rolled with the mouth shut, then a small question."""
    T, low, top, end = [(.56, 520, 850, .86), (.62, 470, 760, .90), (.54, 500, 815, .82)][k]
    return voice(rng, T, [(0, low), (.36 * T, low * 1.12), (.60 * T, top), (.80 * T, top * .95), (T, top * end)], mouths((0, 'm'), (.38 * T, 'm'), (.50 * T, 'e'), (.68 * T, 'a'), (.86 * T, 'o'), (T, 'u'), wide=1.06),
                 [(0, 0), (.05, .55), (.36 * T, .6), (.58 * T, 1), (.80 * T, .6), (T, 0)], breath=.07, rough=[(0, 0), (.6 * T, .05), (T, 0)], tilt=1.2, purr=[(0, .8), (.32 * T, .75), (.48 * T, .05), (T, 0)])


def yowl(rng, k):
    """Dizzy: the voice goes round and round and slides down."""
    T = .72; t = np.linspace(0, T, 40)
    pitch = [(x, (1010 - 520 * (x / T) ** 1.3) * (1 + .07 * np.sin(TAU * 6.5 * x))) for x in t]
    return voice(rng, T, pitch, mouths((0, 'i'), (.12, 'e'), (.3, 'a'), (.55, 'o'), (T, 'u')), [(0, 0), (.05, .9), (.3, 1), (.55, .6), (T, 0)], breath=.10, rough=[(0, 0), (.3, .2), (T, .1)], tilt=.9)


def mumble(rng, k):
    """A long stretch with the mouth shut."""
    T = [.80, .66][k]
    return voice(rng, T, [(0, 420), (.35 * T, 560 + 40 * k), (.7 * T, 500), (T, 380)], mouths((0, 'm'), (.5 * T, 'i'), (T, 'm')), [(0, 0), (.12, .6), (.5 * T, 1), (T, 0)],
                 breath=.35, tilt=1.6, purr=[(0, .3), (.5 * T, .5), (T, .8)])


CHEST = humps((250, 110, 1), (440, 130, .9), (900, 400, .16), lo=140, hi=700)


def pulses(rng, t, plan, colour, hiss, attack=.007, decay=.014, same=.95):
    """What makes a cat purr: the glottis opens some 26 times a second and lets out a puff each time. Within a breath one puff is much like the next.
    plan: (from, to, puffs a second, loudness, share of hiss). A loop."""
    n = len(t); out, u = np.zeros(n), span(.09)
    e = np.minimum(u / attack, 1) * np.exp(-np.maximum(u - attack, 0) / decay)
    def one(c):
        x = filtered(rng.normal(0, 1, len(u)) * e, c)
        return x / np.sqrt((x ** 2).sum())
    for a, b, rate, loud, share in plan:
        first, last, x = one(colour), one(colour), a + .02
        while x < b - .02:
            w = (x - a) / (b - a); p = first * (1 - w) + last * w
            s = np.sin(np.pi * w) ** .4 * loud * np.exp(rng.normal(0, .10))
            i = (int(x * SR) + np.arange(len(u))) % n
            out[i] += s * (same * p / np.sqrt((p ** 2).sum()) + np.sqrt(1 - same ** 2) * one(colour) + share * one(hiss))
            x += rng.normal(1, .02) / rate
    return out / np.std(out)


def breathing(rng, seconds, cycles, out, back, hiss):
    """Purring all the way out and all the way in: (from, to, puffs a second, loudness, share of hiss) within a cycle. A loop."""
    t = span(seconds); plan, breath, T = [], [], seconds / cycles
    for c in range(cycles):
        for a, b, rate, loud, share in (out, back):
            plan.append((c * T + a, c * T + b, rate + .3 * rng.normal(), loud, share))
            breath += [(c * T + a, .1), (c * T + a + .2, min(loud * 1.15, 1)), (c * T + b - .15, min(loud * 1.15, 1)), (c * T + b, .1)]
    air = filtered(rng.normal(0, 1, len(t)), lambda f: CHEST(f) + .08 * hiss(f), loop=True)
    return pulses(rng, t, plan, CHEST, hiss) + .4 * air / np.std(air) * curve(t, *breath)


def purr(rng, k):
    return breathing(rng, 8.0, 3, (0, 1.44, 25.4, 1, .06), (1.51, 2.62, 27.6, .6, .15), band(1200, 3800, 1))


def sleep(rng, k):
    """Slow breath with a little snore in it."""
    return breathing(rng, 6.4, 2, (.02, 1.50, 24.6, 1, .05), (1.66, 3.05, 23.0, .42, .03), band(700, 2200, 1))


def sniff(rng, k):
    t = span(.12)
    e = np.minimum(t / .045, 1) ** 1.5 * np.clip((.105 - t) / .02, 0, 1)
    return filtered(rng.normal(0, 1, len(t)), lambda f: np.abs(tract(f, [(1300 + 150 * k, 600), (3400 + 300 * k, 900), (6200, 1500)])) * f / 2000) * e


def lick(rng, k):
    """A rough tongue over fur, and a small wet end."""
    t = span(.20); e = np.sin(np.pi * np.clip(t / .15, 0, 1)) ** 1.4
    rasp = .55 + .45 * np.sin(TAU * (68 + 6 * k) * t + wander(rng, len(t), 40) * 2)
    x = filtered(rng.normal(0, 1, len(t)), band(1300, 5200)) * e * rasp
    return x / np.std(x) + 2.2 * ring(rng, t, .145, [(1150 + 200 * k, .007, 1), (2350, .004, .6)])


def crunch(rng, k):
    """Dry food between small teeth, heard through the cheeks: many little cracks at once."""
    t = span(.17); x = np.zeros(len(t))
    for i in range(rng.integers(9, 15)):
        at = .004 + abs(rng.normal(0, .034))
        x += bump(rng, t, at, .0004, rng.uniform(.0012, .0045), humps((rng.uniform(700, 1500), 500, 1), (rng.uniform(2000, 4200), 900, .8), lo=350, hi=5000)) * rng.uniform(.2, 1) ** 1.5
    return x + .5 * bump(rng, t, .004, .004, .022, humps((420, 200, 1), (1100, 500, .4), hi=2500))


# --- its body

PAD = humps((230, 120, 1), (520, 260, .8), (1300, 800, .42), (2600, 1300, .22), lo=110, hi=4200)
MUFF = humps((200, 110, 1), (430, 220, .7), (1000, 600, .22), lo=90, hi=2200)


def pad(rng, t, at, loud=1, soft=1.0):
    """A soft paw on the floor."""
    return loud * (bump(rng, t, at, .0025 * soft, .010 * soft, PAD if soft < 1.4 else MUFF) + .35 * bump(rng, t, at + .010, .006, .030, MUFF))


def pat(rng, k):
    return (lambda t: pad(rng, t, .002) + pad(rng, t, .095 + .012 * k, .12, 1.3))(span(.20))


def pats(rng, k):
    return (lambda t: pad(rng, t, .002) + pad(rng, t, .034 + .008 * k, .9) + pad(rng, t, .15, .12, 1.3))(span(.25))


def step(rng, k):
    return (lambda t: pad(rng, t, .002, 1, 1.5) + .25 * puff(rng, t, .001, .001, .003, 2500, 7000))(span(.10))


def land(rng, k):
    t = span(.26)
    return pad(rng, t, .002, .8, 1.4) + pad(rng, t, .026 + .01 * k, .7, 1.5) + .8 * bump(rng, t, .008, .004, .028, humps((140, 60, 1), (260, 100, .6), hi=700))


def cloth(rng, seconds, points, lo, hi, grain=38):
    t = span(seconds)
    x = filtered(rng.normal(0, 1, len(t)), band(lo, hi, 1)) * (1 + .7 * wander(rng, len(t), grain))
    return x * curve(t, *points)


def rub(rng, k):
    """Paws take hold of something and pull."""
    return cloth(rng, .42, [(0, 0), (.06, .2), (.16, .9), (.26, 1), (.42, 0)], 320, 4200)


def drop(rng, k):
    return (lambda t: pad(rng, t, .002, 1, 1.7) + pad(rng, t, .060, .45, 1.7))(span(.20)) + .25 * cloth(rng, .20, [(0, 0), (.03, 1), (.20, 0)], 400, 2500)


def scratch(rng, k):
    """Claws catch in the rope one after the other while the paw is drawn down, and the hollow post hums along."""
    T = .36; t = span(T); x = np.zeros(len(t)); at = .01
    fibre = band(1000, 4300)
    while at < T - .06:
        x += np.sin(np.pi * np.clip(at / (T - .04), 0, 1)) ** .6 * rng.uniform(.4, 1) * bump(rng, t, at, .0008, rng.uniform(.002, .005), fibre)
        at += rng.exponential(.0035) + .0022
    x /= np.std(x)
    return x + .35 * filtered(x, humps((290, 120, 1), (640, 200, .5), hi=1200)) / .3 * .3 + .7 * cloth(rng, T, [(0, 0), (.06, 1), (.25, 1), (T, 0)], 1000, 4500, 110)


def whoosh(rng, k):
    """Something quick goes past."""
    T = .24; t = span(T); out = np.zeros(len(t)); x = rng.normal(0, 1, len(t))
    for f, a, b in ((500, 0, .20), (900, .02, .19), (1500, .05, .17), (2300, .07, .15)):
        out += filtered(x, band(f * .75, f * 1.35)) * np.sin(np.pi * np.clip((t - a) / (b - a + .04), 0, 1)) ** 2
    return out


def thud(rng, k):
    """The whole cat, flat on its back."""
    t = span(.42)
    return 1.5 * bump(rng, t, .003, .003, .035, humps((120, 60, 1), (220, 90, .8), (420, 180, .35), hi=1000)) + .7 * pad(rng, t, .003, 1, 1.3) + pad(rng, t, .085, .5, 1.6) + pad(rng, t, .135, .3, 1.6)


def tumble(rng, k):
    """A ball of fur rolling: once round, two soft bumps. A loop."""
    T = .5; t = span(T); n = len(t)
    x = filtered(rng.normal(0, 1, n), band(320, 2200, 1), loop=True)
    x = x / np.std(x) * (.42 + .30 * np.cos(TAU * (t / T - .12)) + .20 * np.cos(2 * TAU * (t / T - .12)))
    for at, a in ((.06, 1), (.31, .7)):
        x += np.roll(pad(rng, t, .002, a * .5, 1.7), int(at * SR))
    return x


# --- its things

CERAMIC = [(1180, .020, .7), (2060, .018, 1), (3390, .014, .7), (5150, .009, .4), (7300, .006, .2)]


def pour(rng, k):
    """Dry food falls into a bowl: bright on the bare bottom, duller as it fills."""
    T = 1.05; t = span(T); x = np.zeros(len(t))
    for at in np.sort(np.concatenate([rng.uniform(.02, .74, 120), rng.uniform(.02, .3, 25), rng.uniform(.6, .95, 9)])):
        full = np.clip(at / .45, 0, 1); a = rng.uniform(.25, 1) ** 1.5
        x += a * bump(rng, t, at, .0004, rng.uniform(.0012, .0035), humps((rng.uniform(900, 1900), 600, 1), (rng.uniform(2400, 4800), 1300, 1 - .5 * full), lo=500, hi=7000 - 2500 * full))
        if rng.uniform() > full: x += .55 * a * (1 - full) * ring(rng, t, at, CERAMIC, .012)
    return x


def clink(rng, k):
    """A bowl with food in it is set down."""
    t = span(.26)
    return .8 * ring(rng, t, .002, CERAMIC, .012) + .7 * bump(rng, t, .002, .0006, .008, humps((480, 200, 1), (1100, 400, .7), (2600, 900, .4))) + .3 * bump(rng, t, .055 + .015 * k, .0006, .006, humps((600, 200, 1), (1500, 500, .8), (3000, 900, .5)))


def click(rng, t, at, a=1, size=1.0):
    return a * bump(rng, t, at, .0003, .0016, humps((900 * size, 250, .5), (2100 * size, 500, 1), (4300 * size, 1000, .8), lo=500, hi=9000))


def windup(rng, k):
    """Two turns of a small key."""
    T = .72; t = span(T); x = np.zeros(len(t))
    for turn, a in ((.01, .9), (.37, 1)):
        for i in range(9):
            at = turn + i * .031 + rng.normal(0, .0010)
            x += click(rng, t, at, a * (.7 + .3 * (i % 2)), 1 + .015 * i) + .35 * a * click(rng, t, at + .007, 1, 1.3)
    return x


def clockwork(rng, k):
    """The mouse runs: small wheels tick, plastic feet rattle. A loop."""
    T = 1.0; n = int(T * SR); x = np.zeros(n); u = span(.03)
    for i in range(24):
        for off, a, size in ((0, (1, .6, .8, .55)[i % 4], (1, 1.08, .95)[i % 3]), (.016, .35, 1.35)):
            x[(int(((i + rng.normal(0, .02)) / 24 + off) * SR) + np.arange(len(u))) % n] += click(rng, u, .0003, a * rng.uniform(.85, 1.15), size)
    whirr = filtered(rng.normal(0, 1, n), band(700, 3500, 1), loop=True)
    return x + whirr / np.std(whirr) * .10 * np.std(x) / .3


def wool(rng, k):
    t = span(.14)
    return bump(rng, t, .002, .004, .013, humps((260, 130, 1), (620, 300, .5), lo=120, hi=1800))


def toy(rng, k):
    """The plastic mouse knocks against something."""
    t = span(.12); shell = humps((980, 220, 1), (1900, 400, .8), (3300, 700, .5), lo=400)
    return bump(rng, t, .002, .0006, .005, shell) + .4 * bump(rng, t, .034 + .006 * k, .0006, .004, shell)


POT = humps((180, 70, .7), (400, 90, 1), (880, 160, .8), (1520, 300, .5), (2600, 700, .22))
CLAY = [(395, .014, 1), (860, .012, .9), (1490, .008, .5)]


def clay(rng, k):
    """The pot rocks and comes down on its foot."""
    t = span(.28)
    return bump(rng, t, .002, .0008, .011, POT) + .5 * ring(rng, t, .002, CLAY, .02) + .35 * bump(rng, t, .075 + .02 * k, .0008, .009, POT)


def crash(rng, k):
    """The plant goes over: leaves, the pot, a bounce, and earth all over the floor."""
    T = 1.25; t = span(T)
    leaves = filtered(rng.normal(0, 1, len(t)), band(2200, 8000)) * np.maximum(wander(rng, len(t), 55), 0) * curve(t, (0, 0), (.05, .8), (.14, 1), (.30, .25), (.6, 0), (T, 0))
    x = 2.2 * leaves + 2.2 * bump(rng, t, .10, .0008, .016, POT) + 1.2 * ring(rng, t, .10, CLAY, .02) + 1.2 * bump(rng, t, .10, .003, .035, humps((130, 60, 1), (240, 90, .8), hi=900))
    x += 1.0 * bump(rng, t, .235, .0008, .012, POT) + .5 * bump(rng, t, .33, .0008, .011, POT) + .25 * bump(rng, t, .40, .0008, .010, POT)
    for at in .11 + rng.exponential(.17, 260):
        if at < T - .05: x += rng.uniform(.05, .5) * np.exp(-(at - .11) / .45) * bump(rng, t, at, .0005, rng.uniform(.001, .004), humps((rng.uniform(700, 2500), 700, 1), (3800, 1500, .5), lo=500))
    return x


def card(rng, k):
    """A cardboard box gives a hollow thump."""
    t = span(.26)
    return bump(rng, t, .003, .0015, .016, humps((150, 60, 1), (290, 90, .9), (560, 180, .6), (1300, 600, .3), hi=4000)) + .22 * cloth(rng, .26, [(0, 0), (.02, 1), (.12, .5), (.26, 0)], 900, 5000, 120)


def wood(rng, k):
    t = span(.22); block = humps((170, 60, .8), (390, 80, 1), (720, 140, .7), (1250, 260, .4), (2300, 700, .2))
    return bump(rng, t, .002, .0007, .012, block) + .3 * bump(rng, t, .060, .0007, .009, block)


# name: (how, takes, loudness of the loudest moment). Loops are used as they are, everything else gets the room around it.
LOOPS = {'purr': (purr, -29), 'sleep': (sleep, -39), 'tumble': (tumble, -31), 'clockwork': (clockwork, -34)}
SOUNDS = {
    'meow': (meow, 4, -17), 'mew': (mew, 4, -21), 'trill': (trill, 3, -23), 'yowl': (yowl, 1, -19), 'mumble': (mumble, 2, -31), 'sniff': (sniff, 3, -35), 'lick': (lick, 4, -38), 'crunch': (crunch, 5, -31),
    'pat': (pat, 4, -24), 'pats': (pats, 3, -22), 'step': (step, 5, -38), 'land': (land, 3, -26), 'rub': (rub, 3, -27), 'drop': (drop, 3, -28), 'scratch': (scratch, 5, -27), 'whoosh': (whoosh, 3, -32), 'thud': (thud, 2, -21),
    'pour': (pour, 2, -25), 'clink': (clink, 3, -28), 'windup': (windup, 2, -28), 'wool': (wool, 4, -30), 'toy': (toy, 3, -30), 'clay': (clay, 3, -27), 'crash': (crash, 2, -20), 'card': (card, 4, -26), 'wood': (wood, 2, -25)}


def save(name, x):
    peak = np.abs(x).max()
    if peak > .89: print(f'{name}: held back by {20 * np.log10(peak / .89):.1f} dB'); x = x * .89 / peak
    with wave.open(str(OUT / f'{name}.wav'), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(np.round(x * 32767).astype('<i2').tobytes())


def main(only):
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (make, loud) in LOOPS.items():
        if only and name not in only: continue
        x = make(np.random.default_rng(zlib.crc32(name.encode())), 0)
        x = filtered(x - x.mean(), lambda f: 1 / np.sqrt(1 + (60 / np.maximum(f, 1)) ** 6), loop=True)
        save(name, x * db(loud - heard(x, .4)))
    for name, (make, takes, loud) in SOUNDS.items():
        if only and name not in only: continue
        for k in range(takes):
            rng = np.random.default_rng(zlib.crc32(f'{name}{k}'.encode()))
            x = room(rng, make(rng, k))
            x = filtered(x, lambda f: 1 / np.sqrt(1 + (60 / np.maximum(f, 1)) ** 6))
            n = int(.012 * SR); x[-n:] *= np.linspace(1, 0, n) ** 2; x[:16] *= np.linspace(0, 1, 16)
            save(f'{name}{k + 1}', x * db(loud - heard(x)))


if __name__ == '__main__': main(set(sys.argv[1:]))
