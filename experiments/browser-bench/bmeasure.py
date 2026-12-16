#!/usr/bin/env python3
# One browser run, measured the browsers.md way: window, settle, CPU 60-90 s, PSS/RSS and a screenshot at 90 s.
# The window time is the first new top-level window; for Falkon use wtrace.sh instead (README).
# usage: bmeasure.py LABEL NAMEPAT URL -- CMD...
import os, re, subprocess, sys, time

label, namepat, url = sys.argv[1:4]
cmd = sys.argv[sys.argv.index("--") + 1:] + [url]
HZ = os.sysconf("SC_CLK_TCK")
env = dict(os.environ, DISPLAY=":0")
pat = re.compile(namepat)

def wins():
    out = subprocess.run(["xwininfo", "-root", "-tree"], env=env,
                         capture_output=True, text=True).stdout
    return set(l.split()[0] for l in out.splitlines()
               if re.search(r'^\s+0x[0-9a-f]+ "', l) and re.search(r'\d+x\d+\+', l)
               and not re.search(r' 1x1\+|10x10\+', l))

def procs():
    p = {}
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        try:
            st = open(f"/proc/{d}/stat").read()
            name = st[st.index("(") + 1:st.rindex(")")]
            f = st[st.rindex(")") + 2:].split()
            p[int(d)] = (int(f[1]), name, int(f[11]) + int(f[12]))
        except Exception:
            pass
    return p

tree = set()
def tree_cpu(root):
    p = procs()
    tree.add(root)
    changed = True
    while changed:
        changed = False
        for pid, (pp, name, _) in p.items():
            if pid not in tree and (pp in tree or pat.search(name)):
                tree.add(pid); changed = True
    return sum(p[x][2] for x in tree if x in p)

def mem():
    pss = rss = 0
    for x in list(tree):
        try:
            for l in open(f"/proc/{x}/smaps_rollup"):
                if l.startswith("Pss:"): pss += int(l.split()[1])
                if l.startswith("Rss:"): rss += int(l.split()[1])
        except Exception:
            pass
    return pss // 1024, rss // 1024

def avail():
    for l in open("/proc/meminfo"):
        if l.startswith("MemAvailable:"):
            return int(l.split()[1]) // 1024

base = wins()
a0 = avail()
t0 = time.monotonic()
pr = subprocess.Popen(cmd, env=env, stdout=open(f"/tmp/r151/{label}.log", "w"),
                      stderr=subprocess.STDOUT)
win = settled = None
hist = []
c60 = None
while True:
    t = time.monotonic() - t0
    c = tree_cpu(pr.pid)
    hist.append((t, c))
    if win is None and (wins() - base):
        win = t
    if settled is None and win is not None:
        old = [h for h in hist if h[0] <= t - 3.0]
        if old and (c - old[-1][1]) / HZ / (t - old[-1][0]) < 0.10:
            settled = t
    if c60 is None and t >= 60:
        c60 = (t, c)
    if t >= 90:
        break
    if pr.poll() is not None and win is None:
        break
    time.sleep(0.25)
t90 = time.monotonic() - t0
cpu6090 = (c - c60[1]) / HZ / (t90 - c60[0]) * 100 if c60 else None
pss, rss = mem()
a1 = avail()
subprocess.run(f"xwd -root -silent > /tmp/r151/{label}.xwd", shell=True, env=env)
alive = pr.poll() is None
for x in tree:
    try: os.kill(x, 15)
    except Exception: pass
time.sleep(3)
for x in tree:
    try: os.kill(x, 9)
    except Exception: pass
f = lambda v: "never" if v is None else f"{v:.1f}"
print(f"{label}: window={f(win)}s settled={f(settled)}s cpu60-90={f(cpu6090)}% "
      f"pss={pss}MiB rss={rss}MiB availdrop={a0 - a1}MiB alive90={alive} exit={pr.poll()}")
