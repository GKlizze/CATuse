"""All clips by name. The clips themselves live in anim/."""
from anim.common import FPS
from anim.gaits import motion_set, one_cycle, sprint
from anim.rest import idle, sit, loading, lie_down, sleep, wake_up, stretch
from anim.paws import paw, both_paws, drag
from anim.moods import spin_and_fall, purr_and_turn, meow, roll
from anim.life import eat, sniff, groom, scratch, push, stalk, pounce, jump, carried


def actions():
    """name -> (frames, loops). Order follows the Mechanism page in the reference."""
    return {
        'Idle': (idle(), True), 'Walk': (one_cycle(.9), True), 'Run': (one_cycle(4.5), True), 'Sprint': (sprint(), True),
        'Sit': (sit(), True), 'Loading': (loading(), True), 'LieDown': (lie_down(), False),
        'Sleep': (sleep(), True), 'WakeUp': (wake_up(), False), 'LeftPaw': (paw(1), False),
        'RightPaw': (paw(-1), False), 'BothPaws': (both_paws(), False),
        'SpinAndFall': (spin_and_fall(), False), 'PurrAndTurn': (purr_and_turn(), False),
        'Stretch': (stretch(), False), 'Meow': (meow(), False), 'Roll': (roll(), True),
        'DragHold': (drag(False), True), 'DragWalk': (drag(True), True),
        'Eat': (eat(), True), 'Sniff': (sniff(), False), 'Groom': (groom(), True), 'Scratch': (scratch(), True), 'Push': (push(), False),
        'Stalk': (stalk(), True), 'Pounce': (pounce(), False), 'Jump': (jump(), False), 'Carried': (carried(), True),
    }
