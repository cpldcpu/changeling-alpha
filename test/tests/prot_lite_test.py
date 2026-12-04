#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Program protection (rprot): directed checks of the model against the specification, then random comparison of RTL and
model.  usage: prot_test.py [first_seed last_seed]   Environment: RTLDIR, TAG, NODIRECTED, FIRST, COV"""
import os, random, subprocess, sys
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
sys.path.insert(0, os.path.join(ROOT, 'model'))
from prot_lite import Prot
from collections import Counter
RTLDIR = os.environ.get('RTLDIR', os.path.join(ROOT, '..', 'src', 'rsoc8', 'rtl')); TAG = os.environ.get('TAG', 'prot_lite')
KEYS = ('addr', 'we', 'wd', 'host', 'unlock', 'pa', 'pw', 'ph')
DEF = dict(addr=0, we=0, wd=0, host=0, unlock=0, pa=0, pw=0, ph=0)

class Seq:
    def __init__(s): s.m = Prot(); s.stim = []; s.out = []
    def cyc(s, **k):
        d = dict(DEF); d.update(k); s.stim.append(d)
        o = s.m.step(d['addr'], d['we'], d['wd'], d['host'], d['unlock'], d['pa'], d['pw'], d['ph'])
        s.out.append(o); return o
    def wr(s, a, v, **k): return s.cyc(addr=a, we=1, wd=v, **k)
    def rd(s, a, **k): return s.cyc(addr=a, **k)[0]

def build():
    os.makedirs(f'{ROOT}/build', exist_ok=True)
    subprocess.run(['iverilog', '-g2005', '-o', f'{ROOT}/build/tb_{TAG}.vvp', f'{ROOT}/tb/tb_prot_lite.v', f'{RTLDIR}/rhost_lite.v'], check=True)

def run_rtl(seq, name):
    fin, fout = f'{ROOT}/build/{name}.in', f'{ROOT}/build/{name}.out'
    with open(fin, 'w') as f:
        for d in seq.stim: f.write(' '.join('%x' % d[k] for k in KEYS) + '\n')
    subprocess.run(['vvp', '-n', f'{ROOT}/build/tb_{TAG}.vvp', f'+in={fin}', f'+out={fout}'], check=True, stdout=subprocess.DEVNULL)
    got = [l.split() for l in open(fout)]
    assert len(got) == len(seq.out)
    for i, (g, o) in enumerate(zip(got, seq.out)):
        exp = ['%02x' % o[0], str(o[1]), str(o[2])]
        if g != exp: return f'cycle {i}: rtl {g} model {exp} stim {seq.stim[i]}'
    return None

def directed():
    errs = []; s = Seq()
    def chk(c, m):
        if not c: errs.append(m)
    chk(s.rd(0x158) == 0 and s.rd(0x159) == 0, 'reset values')
    o = s.cyc(pa=100, pw=1); chk(o[2] == 0, 'store without PWE ignored')
    s.wr(0x158, 0x01); chk(s.rd(0x158) == 0, 'protected: write without unlock ignored')
    s.wr(0x158, 0x01, unlock=1)
    o = s.cyc(pa=100, pw=1); chk(o[2] == 1, 'PWE: write accepted')
    s.wr(0x159, 10, host=1)
    chk(s.cyc(pa=79, pw=1)[2] == 0 and s.cyc(pa=80, pw=1)[2] == 1, 'PMLIM: below 8*10 words ignored, 80 accepted')
    s.wr(0x158, 0x81, unlock=1); chk(s.rd(0x158) == 0x81, 'LOCK set')
    chk(s.cyc(pa=500, pw=1)[2] == 0, 'LOCK: no program write'); chk(s.cyc(pa=5, pw=1, ph=1)[2] == 1, 'host write unaffected by lock and limit')
    s.wr(0x158, 0x01, unlock=1); chk(s.rd(0x158) == 0x81, 'LOCK cannot be cleared')
    e = run_rtl(s, 'prot_dir')
    if e: errs.append('RTL differs from model: ' + e)
    return errs, len(s.stim)

def rand_seq(seed, n=3000):
    r = random.Random(seed); s = Seq(); m = s.m
    for _ in range(n):
        d = dict(unlock=int(r.random() < 0.5), host=int(r.random() < 0.1), ph=int(r.random() < 0.08))
        d['addr'] = r.choice([0x158, 0x158, 0x159, 0x159, 0x150, 0x157, 0x15A, 0x058, 0x000])
        if r.random() < 0.25:
            v = r.getrandbits(8)
            if d['addr'] == 0x158: v = r.choice([0, 1, 2, 3, 0x80, 0x81, 0x83, 0x03, v]) if r.random() < 0.9 else v
            if d['addr'] == 0x159: v = r.choice([0, 1, 5, 20, 255, 255, v])
            if d['addr'] == 0x158 and (v & 0x80) and r.random() < 0.985: v &= 0x7F
            d.update(we=1, wd=v)
        lim8 = m.lim * 8
        d['pa'] = r.choice([lim8, lim8 - 1, lim8 + 1, max(0, lim8 - 8), r.randrange(2048), 0, 2047]) & 0x7FF
        d['pw'] = int(r.random() < 0.5)
        s.cyc(**d)
    return s

if __name__ == '__main__':
    build()
    errs, n = ([], 0) if os.environ.get('NODIRECTED') else directed()
    print(f'directed: {n} cycles, {len(errs)} errors'); [print('  ', e) for e in errs]
    lo, hi = (int(sys.argv[1]), int(sys.argv[2])) if len(sys.argv) > 2 else (0, 100)
    bad = 0; cov = Counter(); cyc = 0
    for seed in range(lo, hi):
        q = rand_seq(seed); cyc += len(q.stim); cov.update(q.m.cov)
        e = run_rtl(q, TAG + '_rand')
        if e:
            bad += 1
            if bad <= 3: print('  seed', seed, e[:300])
            if os.environ.get('FIRST'): break
    print(f'random: seeds {lo}..{hi - 1}, {cyc} cycles, {bad} mismatching')
    if os.environ.get('COV'):
        for k in sorted(cov): print('  cov %-44s %d' % (k, cov[k]))
    sys.exit(1 if errs or bad else 0)
