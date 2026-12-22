#!/usr/bin/env python3
"""Random search over balance settings using trials.gd. Candidates are scored on some seeds, the best again on others.
usage: tune.py <godot binary> <project folder> [seconds=40] [workers=8]"""
import random, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

GODOT, PROJECT = sys.argv[1], sys.argv[2]
SECONDS = float(sys.argv[3]) if len(sys.argv) > 3 else 40
WORKERS = int(sys.argv[4]) if len(sys.argv) > 4 else 8
RANGE = dict(step_time=(.22, .36), capture_gain=(.5, 2.0), step_reach=(.65, .85), step_overshoot=(0, .08), step_lift=(.07, .14),
             swing_damping=(.02, .05), damping=(.06, .14), trunk_stiffness=(200, 900), trunk_damping=(30, 160), spine_upright=(0, .8),
             cost_residual=(.5, 3), cost_growth=(0, 2.5), cost_travel=(0, .8), stiffness=(.8, 1.4))
BASE = dict(step_time=.258, capture_gain=1.0, step_reach=.758, step_overshoot=0, step_lift=.122, swing_damping=.036, damping=.086,
            trunk_stiffness=503, trunk_damping=110, spine_upright=.1, cost_residual=1.466, cost_growth=.572, cost_travel=.383, stiffness=1.0)

def run(p, seed, dirs=8):
    out = subprocess.run([GODOT, '--headless', '--path', PROJECT, '--fixed-fps', '120', '-s', 'res://experiments/active_ragdoll/tools/trials.gd', '--',
                          'J=40,60,80', f'dirs={dirs}', f'seed={seed}', 'secs=4'] + [f'{k}={v:.4f}' for k, v in p.items()], capture_output=True, text=True, timeout=60).stdout
    a = re.search(r'survived (\d+)/(\d+)', out); b = re.search(r'stood ([\d.]+)', out)
    return (int(a[1]) / int(a[2]), float(b[1])) if a and b else (0, 99)

def score(r): return r[0] - 0.03 * r[1]

random.seed(7); start = time.time(); done = []
def propose():
    if not done or random.random() < .15: return {k: random.uniform(*v) for k, v in RANGE.items()}
    p = dict(random.choice(sorted(done, key=lambda d: -d[1])[:6])[0])
    for k in random.sample(list(RANGE), 4):
        lo, hi = RANGE[k]; p[k] = min(hi, max(lo, p[k] + random.gauss(0, .2) * (hi - lo)))
    return p
def worker(i):
    first = i == 0
    while time.time() - start < SECONDS:
        p = BASE if first else propose(); first = False
        done.append((p, score(run(p, random.choice([1, 2])))))
with ThreadPoolExecutor(WORKERS) as ex: list(ex.map(worker, range(WORKERS)))
top = [BASE] + [d[0] for d in sorted(done, key=lambda d: -d[1])[:5]]
jobs = [(i, s) for i in range(len(top)) for s in (11, 12, 13, 14)]
with ThreadPoolExecutor(WORKERS) as ex: res = list(ex.map(lambda j: (j[0], run(top[j[0]], j[1])), jobs))
print(f'{len(done)} candidates, {time.time() - start:.0f} s')
for i, p in enumerate(top):
    r = [x for j, x in res if j == i]
    print('BASE' if i == 0 else 'best', 'fresh seeds: survived %.3f, steps %.2f |' % (sum(x[0] for x in r) / 4, sum(x[1] for x in r) / 4), ' '.join(f'{k}={v:.3f}' for k, v in p.items()))
