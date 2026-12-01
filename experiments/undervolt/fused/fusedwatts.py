#!/usr/bin/env python3
"""Analyse fusedwatts.csv: per phase, block means (first 15 s of each block
dropped; the warm-up block is skipped), A (fused) minus B (stock) over the
blocks, and the step at each switch (45 s before against 15-60 s after)."""
import csv, statistics as st, sys

rows = list(csv.DictReader(open(sys.argv[1] if len(sys.argv) > 1 else 'fusedwatts.csv')))
for r in rows:
    r['W'] = -int(r['uA']) * int(r['uV']) / 1e12

for phase in dict.fromkeys(r['phase'] for r in rows if r['phase'] != '-'):
    pr = [r for r in rows if r['phase'] == phase]
    blocks = []
    for r in pr:
        if not blocks or blocks[-1][0] != r['arm']:
            blocks.append((r['arm'], []))
        blocks[-1][1].append(r)
    blocks = blocks[1:]  # warm-up
    pin = st.mode(r['khz'] for r in pr)  # the switches pin one step away for a moment
    print(f'== {phase}')
    means = {'A': [], 'B': []}
    for arm, b in blocks:
        s = b[15:]
        if not s:
            continue
        w = st.mean(x['W'] for x in s)
        top = sum(1 for x in s if x['khz'] == pin) / len(s)
        means[arm].append(w)
        print(f"  {arm} {len(s):4d}s {w:.3f} W  cpu {st.mean(int(x['cpu_mC']) for x in s)/1000:.1f} C"
              f"  rail {st.mode(x['rail_uv'] for x in s)}  at-pin {top:.0%}")
    if means['A'] and means['B']:
        d = st.mean(means['A']) - st.mean(means['B'])
        print(f"  A-B block means: {d:+.3f} W  (A {st.mean(means['A']):.3f}, B {st.mean(means['B']):.3f})")
    steps = []
    for i in range(1, len(blocks)):
        (pa, pb), (na, nb) = blocks[i - 1], blocks[i]
        if pa == na or len(pb) < 45 or len(nb) < 60:
            continue
        before = st.mean(x['W'] for x in pb[-45:])
        after = st.mean(x['W'] for x in nb[15:60])
        steps.append((after - before) * (1 if na == 'A' else -1))
    if steps:
        sd = st.stdev(steps) if len(steps) > 1 else 0
        print(f"  steps (as A-B): {' '.join(f'{s:+.3f}' for s in steps)}  mean {st.mean(steps):+.3f}"
              f"  sd {sd:.3f}  t {st.mean(steps)/(sd/len(steps)**.5) if sd else float('nan'):.1f}")
