"""Finds technical faults in clips without Blender. Takes a few seconds:
   /Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 Art/check.py [Name ...]
Lists: joints under the floor, sliding feet, pops (sudden acceleration), loops that do not close."""
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import clips, rig
from rig import INDEX, LEGS, FOOT_H, leg_joints

names = sys.argv[1:]
every = {**clips.actions(), **({k: (v, False) for k, v in clips.motion_set().items()} if any(n.startswith('mm') for n in names) else {})}
for name, (frames, loop) in every.items():
    if names and not any(name.startswith(n) for n in names):
        continue
    P = np.array([rig.solve(c)[0] for c in frames])
    n, dt, say = len(P), 1 / clips.FPS, []
    low = P[:, 1:, 1].min(0); k = int(low.argmin())
    if low[k] < .012:
        say.append(f'{rig.NAMES[k + 1]} sinks to y={low[k]:.3f} at frame {int(P[:, k + 1, 1].argmin())}')
    Q = np.concatenate([P[:-1], P[:2] + (P[-1, 0] - P[0, 0])]) if loop else P
    A = np.linalg.norm(Q[2:] - 2 * Q[1:-1] + Q[:-2], axis=2)           # units per frame squared
    med = np.median(A, 0) + .004
    f, j = np.unravel_index((A / med).argmax(), A.shape)
    worst = np.unravel_index(A.argmax(), A.shape)
    say.append(f'largest jerk {A.max():.3f} ({rig.NAMES[worst[1]]}, frame {worst[0] + 1}); most out of character {rig.NAMES[j]} x{A[f, j] / med[j]:.0f} at frame {f + 1}')
    if loop:
        gap = np.abs((P[-1] - P[-1, 0]) - (P[0] - P[0, 0])).max()
        if gap > .004: say.append(f'loop does not close: {gap:.3f}')
    for leg in LEGS:
        i = INDEX[leg_joints(leg)[2]]
        down = P[:, i, 1] < FOOT_H[leg] + .006
        v = np.linalg.norm(np.diff(P[:, i][:, [0, 2]], axis=0), axis=1)[down[1:] & down[:-1]]
        if len(v) and v.max() > .012: say.append(f'{leg} slides {v.max():.3f} per frame while on the floor')
    print(f'{name:<16}{n - 1:>4} frames {(n - 1) * dt:.2f} s  ' + '; '.join(say))
