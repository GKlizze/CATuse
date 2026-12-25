"""Shared by every clip: helpers and the standing pose every action starts and ends with."""
import numpy as np
from rig import DEFAULT, FOOT_REST, LEGS, KEYS, keyed, solve, INDEX

FPS = 60
TAU = 2 * np.pi


def cycle(seconds):
    """Angles of one loop, first and last frame alike."""
    return TAU * np.linspace(0, 1, int(round(seconds * FPS)) + 1)


def feet(**kw):
    """feet(fl=(x, y, z, pitch)) offsets from the rest stance; keys fl fr hl hr."""
    names = dict(fl='front.L', fr='front.R', hl='hind.L', hr='hind.R')
    out = {}
    for k, v in kw.items():
        leg = names[k]
        v = tuple(v) + (0,) * (4 - len(v))
        out[leg + '.x'] = FOOT_REST[leg][0] + v[0]
        out[leg + '.y'] = v[1]
        out[leg + '.z'] = FOOT_REST[leg][2] + v[2]
        out[leg + '.p'] = v[3]
    return out


def mix(a, b=None, **kw):
    out = {**a, **(b or {})}
    out.update(kw)
    return out


def add(pose, **kw):
    base = {**DEFAULT, **pose}
    return {**pose, **{k: base[k] + v for k, v in kw.items()}}


STAND = {**feet(fl=(0, 0, .035), fr=(0, 0, -.02), hl=(0, 0, -.02), hr=(0, 0, .03))}
