"""Joins the sounds of the acts and lays a little tune of plucked strings and wood under them.
usage: trailer_sound.py out.wav act act …   (reads act.rgba.wav)"""
import sys
import wave

import numpy as np

R = 44100


def read(p):
    with wave.open(p) as w:
        d = np.frombuffer(w.readframes(w.getnframes()), {2: np.int16, 4: np.int32}[w.getsampwidth()]).reshape(-1, w.getnchannels())
        return d.astype(np.float64) / np.iinfo(d.dtype).max


def note(f, s, kind):
    t = np.arange(int(s * R)) / R
    if kind == "wood":                      # marimba: the bar rings at 1, 4 and about 10
        return (np.sin(2 * np.pi * f * t) * np.exp(-t * 5.5) + 0.28 * np.sin(2 * np.pi * 3.93 * f * t) * np.exp(-t * 16) + 0.08 * np.sin(2 * np.pi * 9.6 * f * t) * np.exp(-t * 45)) * np.minimum(1, t / 0.002)
    if kind == "pluck":
        return sum(np.sin(2 * np.pi * k * f * t * (1 + 0.0002 * k * k)) * np.exp(-t * (4 + 2.2 * k)) / k ** 1.3 for k in range(1, 9)) * np.minimum(1, t / 0.003)
    return (np.sin(2 * np.pi * f * t) + 0.35 * np.sin(4 * np.pi * f * t) * np.exp(-t * 6)) * np.exp(-t * 3.2) * np.minimum(1, t / 0.006)       # bass


def hz(m): return 440 * 2 ** ((m - 69) / 12)


def tune(seconds, bpm=116):
    """F, Dm, Bb, C: eight bars that change a little each time."""
    beat = 60 / bpm; out = np.zeros((int((seconds + 3) * R), 2)); rng = np.random.default_rng(4)

    def put(at, m, gain, kind, pan, length=1.4):
        i = int(at * R); x = note(hz(m), length, kind) * gain
        n = min(len(x), len(out) - i)
        if n > 0: out[i:i + n, 0] += x[:n] * np.cos((pan + 1) * np.pi / 4); out[i:i + n, 1] += x[:n] * np.sin((pan + 1) * np.pi / 4)
    chords = [(41, (65, 69, 72)), (38, (62, 65, 69)), (46, (62, 65, 70)), (36, (64, 67, 72))]
    lines = [[(0, 77), (0.75, 81), (1.5, 84), (2.5, 81), (3, 79)], [(0, 77), (0.75, 81), (1.5, 74), (3, 77)], [(0, 74), (0.75, 77), (1.5, 82), (2.5, 81), (3, 77)], [(0, 79), (1, 76), (1.5, 79), (2.5, 84)],
             [(0, 84), (0.75, 81), (1.5, 77), (2.5, 79), (3, 81)], [(0, 81), (0.75, 77), (1.5, 74), (2.5, 77)], [(0, 82), (0.75, 81), (1.5, 77), (2.5, 74), (3.5, 77)], [(0, 76), (0.75, 79), (1.5, 84), (3, 72)]]
    bars = int(np.ceil(seconds / beat / 4))
    for b in range(bars):
        root, tones = chords[b % 4]; t0 = b * 4 * beat; full = 2 <= b < bars - 1
        for at, up in ((0, 0), (1.5, 12), (2, 7), (3, 0)) if full else ((0, 0),): put(t0 + at * beat, root + up, 0.34, "bass", 0, 1.2)
        for k in range(8):
            if k % 2 == 1 or not full: put(t0 + k * beat / 2, tones[k % 3], 0.085 * (1 if full else 0.8), "pluck", -0.45 if k % 4 < 2 else 0.45, 0.8)
        if b >= 1:
            for at, m in lines[(b - 1) % 8]: put(t0 + at * beat + rng.uniform(0, 0.006), m, 0.20 if full else 0.15, "wood", 0.15)
        if full:                                                       # a brush on every second beat
            for at in (1, 3):
                i = int((t0 + at * beat) * R); n = int(0.09 * R); x = rng.normal(0, 1, n) * np.exp(-np.arange(n) / R * 55); x = np.diff(x, prepend=0) * 0.045
                if i + n < len(out): out[i:i + n] += x[:, None]
    # a small room
    for d, g in ((0.031, 0.16), (0.047, 0.12), (0.073, 0.08), (0.109, 0.05)): k = int(d * R); out[k:, 0] += out[:-k, 1] * g; out[k:, 1] += out[:-k, 0] * g
    return out


voices = np.concatenate([read(a + ".rgba.wav") for a in sys.argv[2:]]); n = len(voices)
music = tune(n / R)[:n]; music *= 0.20 / np.abs(music).max()
t = np.arange(n) / R; music *= (np.minimum(1, t / 0.3) * np.minimum(1, (n / R - t) / 2.5))[:, None]
# the tune steps back when the cat speaks
w = int(0.05 * R); loud = np.sqrt(np.convolve((voices ** 2).max(axis=1), np.ones(w) / w, "same")); duck = 1 - 0.55 * np.clip(loud / 0.05, 0, 1)
k = int(0.25 * R); duck = np.convolve(duck, np.ones(k) / k, "same")
mix = voices * 0.95 + music * duck[:, None]; mix *= min(1, 0.89 / np.abs(mix).max())
with wave.open(sys.argv[1], "wb") as o:
    o.setnchannels(2); o.setsampwidth(2); o.setframerate(R); o.writeframes((mix * 32767).astype(np.int16).tobytes())
print(f"{n / R:.2f} s, cat {np.abs(voices).max():.2f}, music {np.abs(music).max():.2f}")
