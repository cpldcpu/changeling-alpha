#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Timing diagrams of the datasheet, drawn from simulation.
Input: build/wave/w1.txt .. w5.txt of the rsys package (firmware fw/fwwave.c, testbench option +wave=).
Output: wave_1.json .. wave_5.json (WaveDrom, one character per clock cycle). Usage: gen_waves.py <dir with the logs> <output dir>
The JSON files are rendered to PDF by src/rsoc8/doc/waves/render.py."""
import sys, json
src, dst = sys.argv[1], sys.argv[2]
SYNC = 2          # clock cycles from a pin to the internal strobes (input synchroniser)

def load(n):
    L = [l.split() for l in open('%s/w%d.txt' % (src, n)) if not l.startswith('#')]
    col = lambda i, f=int: [f(l[i]) for l in L]
    pins = [int(l[1], 16) for l in L]
    d = dict(n=len(L), pins=pins,
             r0acc=col(2), r0smp=col(3), r0stat=[int(l[5], 16) for l in L], t0stat=[int(l[6], 16) for l in L],
             r1acc=col(7), r1smp=col(8), r1stat=[int(l[10], 16) for l in L],
             t0we=col(12), r0re=col(13), r1re=col(15))
    return d
def pin(d, k): return [(p >> k) & 1 for p in d['pins']]
def bit(v, m): return [1 if x & m else 0 for x in v]
def ev(v, shift=0): return [i - shift for i, x in enumerate(v) if x]
def edges(v, c0, c1): return [c for c in range(max(c0, 1), c1) if v[c] != v[c - 1]]

class Fig:
    """One WaveDrom diagram over the clock cycles c0 .. c1-1."""
    def __init__(s, c0, c1):
        s.c0, s.c1, s.n, s.sig, s.edge, s.nodes = c0, c1, c1 - c0, [], [], 0
    def _w(s, chars):                                   # repeated characters become '.'
        o, p = '', None
        for c in chars:
            o += '.' if (c == p and c not in '=3456789') else c
            p = c
        return o
    def level(s, name, v, driven=None):
        s.sig.append({"name": name, "wave": s._w(['z' if (driven is not None and not driven[c]) else str(v[c]) for c in range(s.c0, s.c1)])})
    def events(s, name, cyc):
        v = [0] * (s.c1 + 1)
        for c in cyc:
            if s.c0 <= c < s.c1: v[c] = 1
        s.level(name, v)
    def bricks(s, name, segs):
        """segs: (first cycle, end cycle, label[, colour 3..9]); other cycles are drawn as undefined."""
        ch, data = ['x'] * s.n, []
        for seg in sorted(segs):
            a, b, t = max(seg[0], s.c0), min(seg[1], s.c1), seg[2]
            if a >= b: continue
            ch[a - s.c0] = str(seg[3]) if len(seg) > 3 else '='
            for c in range(a + 1, b): ch[c - s.c0] = '.'
            data.append(t)
        w = ''
        for i, c in enumerate(ch): w += '.' if (c == 'x' and i > 0 and ch[i - 1] == 'x') else c
        s.sig.append({"name": name, "wave": w, "data": data})
    def dims(s, dl, name=''):
        """A lane without a wave that carries dimension arrows: dl = [(from cycle, to cycle, text), ...].
        Node names are upper case, which WaveDrom does not print."""
        nd = ['.'] * s.n
        def node(c):
            if nd[c - s.c0] == '.':
                nd[c - s.c0] = chr(ord('A') + s.nodes); s.nodes += 1
            return nd[c - s.c0]
        for a, b, t in dl: s.edge.append('%s<->%s %s' % (node(a), node(b), t))
        s.sig.append({"name": name, "node": ''.join(nd)})
    def gap(s): s.sig.append({})
    def write(s, n):
        for g in s.sig:
            if g.get('wave'): assert len(g['wave']) == s.n, (n, g['name'], len(g['wave']), s.n)
        src = {"signal": s.sig, "edge": s.edge, "config": {"skin": "narrower"},
               "foot": {"text": "clock cycles", "tick": 0, "every": 10}}
        json.dump(src, open('%s/wave_%d.json' % (dst, n), 'w'), indent=1)

# ---- 1: UART, 8 cycles per bit ----
d = load(1); f = Fig(16, 122); p = pin(d, 0)
st = edges(p, 16, 122)[0]                               # falling edge of the start bit at the pin
f.events('write LTnDATA', ev(d['t0we']))
f.level('TXE', bit(d['t0stat'], 0x40)); f.level('BUSY', bit(d['t0stat'], 0x20))
f.gap()
f.dims([(st + 16, st + 24, 'B = 8')], 'transmit')
f.bricks('bit', [(st + 8 * i, st + 8 * i + 8, t) for i, t in enumerate(['start'] + ['%d' % ((0x53 >> k) & 1) for k in range(8)] + ['stop'])])
f.level('pin', p)
smp = ev(d['r0smp'], SYNC)
f.events('pin sampled', smp)
f.dims([(st, smp[0], 'A = 12'), (smp[0], smp[1], 'B = 8')], 'receive')
f.level('RXF', bit(d['r0stat'], 0x80)); f.events('read LRnDATA', ev(d['r0re']))
f.write(1)

# ---- 2: SPI master ----
d = load(2); f = Fig(16, 106); mo = pin(d, 0); ck = pin(d, 1)
st = edges(mo, 16, 106)[0]
smp = ev(d['r0smp'], SYNC); re = edges(ck, 16, 106)[2]
f.events('write LTnDATA', ev(d['t0we']))
f.level('BUSY', bit(d['t0stat'], 0x20))
f.gap()
f.dims([(st + 8, st + 12, '4')], 'B'); f.dims([(st + 24, st + 32, '8')], 'one bit')
f.level('SCK', ck)
f.bricks('bit', [(st + 8 * i, st + 8 * i + 8, '%d' % ((0xA6 >> (7 - i)) & 1)) for i in range(8)])
f.level('MOSI', mo)
f.events('input sampled', smp)
f.dims([(smp[1], re, '4')])
f.level('RXF', bit(d['r0stat'], 0x80)); f.events('read LRnDATA', ev(d['r0re']))
f.write(2)

# ---- 3: compare mode ----
d = load(3); f = Fig(14, 134); p = pin(d, 0)
st = edges(p, 14, 134)[0]
f.events('write LTnDATA', ev(d['t0we']))
f.level('BUSY', bit(d['t0stat'], 0x20))
f.gap()
f.bricks('bit', [(st + 20 * i, st + 20 * i + 20, '%d' % ((0xB0 >> (7 - i)) & 1)) for i in range(5)])
f.level('pin', p)
f.dims([(st, st + 12, 'A = 12'), (st + 20, st + 25, 'C = 5'), (st + 40, st + 60, 'B = 20')])
f.write(3)

# ---- 4: Manchester, two phases ----
d = load(4); p = pin(d, 0); busy = bit(d['t0stat'], 0x20)
st = edges(p, 20, 190)[0] - 3                          # start of the first bit: its first half has the idle level
f = Fig(st + 30, st + 164)
f.events('write LTnDATA', ev(d['t0we']))
f.level('BUSY', busy)
f.gap()
f.bricks('field', [(st, st + 48, 'preamble', 3), (st + 48, st + 96, 'match pattern 0xD5', 4), (st + 96, st + 144, 'data byte 0x4B', 5)])
bits = [(b >> k) & 1 for b in (0x55, 0xD5, 0x4B) for k in range(8)]
f.bricks('bit', [(st + 6 * i, st + 6 * i + 6, '%d' % b) for i, b in enumerate(bits)])
f.level('pin', p)
f.dims([(st + 60, st + 66, '6')])
f.events('edge accepted', ev(d['r1acc'], SYNC)); f.events('pin sampled', ev(d['r1smp'], SYNC))
f.level('MATCH', bit(d['r1stat'], 0x08)); f.level('RXF', bit(d['r1stat'], 0x80)); f.level('IDLE', bit(d['r1stat'], 0x10))
f.events('read LRnDATA', ev(d['r1re']))
f.write(4)

# ---- 5: NRZI, bit stuffing, end sequence ----
d = load(5); f = Fig(14, 150); dp = pin(d, 0); dm = pin(d, 1); busy = bit(d['t0stat'], 0x20)
st = [c for c in range(1, d['n']) if dp[c] != dp[c - 1]][0]
drv = [1 if st <= c < st + 110 else 0 for c in range(d['n'])]
f.events('write LTnDATA', ev(d['t0we']))
f.level('BUSY', busy)
f.gap()
f.dims([(st + 10, st + 20, 'B = 10')])
f.bricks('bit', [(st + 10 * i, st + 10 * i + 10, t, 3) if i == 7 else (st + 10 * i, st + 10 * i + 10, t)
                 for i, t in enumerate(['0', '1', '1', '1', '1', '1', '1', 'stuffed', '1'])]
         + [(st + 90, st + 110, 'end of packet', 4)])
f.level('true output', dp, driven=drv); f.level('second output', dm, driven=drv)
f.dims([(st + 90, st + 110, '2 bit times')], 'both low')
f.write(5)
print("ok")
