# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Behavioural model of the event flags, interrupt enable masks, time base and wake-up times.
Written from the specification text: sections Events and timers, register map (IFR, IER, DLY),
rules D1-D4 (time base and wake-up time), E1-E5 (event flags), Q1 and Q4 (interrupt request, flags
cleared on entry), and the conventions for 16-bit registers.

One call of step() is one clock cycle. It returns what the block shows in that cycle (read data,
the event flags, the interrupt requests) and then updates the state at the clock edge.
Not modelled here: the wait mask (it is in rsingle).
"""
from collections import Counter

LATCHED = (0, 1, 2, 3, 4)      # PC CAPT OCA OCB OVF in IFRL bits 0..4; TRIM is bit 6 (also latched)
M16 = 0xFFFF


class Events:
    def __init__(s):
        s.lat = 0          # IFRL bits 0..4 and bit 6 (TRIM) as a mask over IFRL
        s.sw = 0           # IFRH bits 7:4
        s.dly = 0
        s.ier = 0
        s.wake = 0
        s.tbase = 0
        s.wtmp = 0         # high byte last written to DLYH
        s.rtmp = 0         # high byte latched by the last read of DLYL
        s.cov = Counter()

    def ifr(s, mbx, lc):
        lo = s.lat | (mbx << 5) | (s.dly << 7)
        hi = (lc & 0x0F) | (s.sw << 4)
        return lo | (hi << 8)

    def step(s, ptick=1, addr=0, re=0, we=0, wd=0, wm=0xFF, pc=0, capt=0, oca=0, ocb=0, ovf=0, trim=0,
             mbx=0, lc=0, ack=0):
        c = s.cov
        tb0 = s.tbase
        f = s.ifr(mbx, lc)
        evt = f
        irq = f & s.ier
        # ---- read data
        rd = 0
        if addr == 0x06: rd = f & 0xFF
        elif addr == 0x07: rd = f >> 8
        elif addr == 0x22: rd = s.ier & 0xFF
        elif addr == 0x23: rd = s.ier >> 8
        elif addr == 0x24: rd = s.tbase & 0xFF
        elif addr == 0x25: rd = s.rtmp
        # ---- hardware events: pulses set latched flags (bit 0..4 and 6 of IFRL)
        setm = pc | (capt << 1) | (oca << 2) | (ocb << 3) | (ovf << 4) | (trim << 6)
        clr = 0
        # clearing by a write of ones (E1)
        if we and addr == 0x06: clr |= wd & wm & 0x5F
        # clearing when the interrupt is taken (Q4): the five timer and pin-change flags only
        ackm = ack & 0x1F
        clr |= ackm
        both = setm & clr
        for b in range(7):
            if (both >> b) & 1:
                c['lat_set_vs_%s_b%d' % ('w1c' if (we and addr == 0x06 and (wd & wm) >> b & 1) else 'ack', b)] += 1
        s.lat = (s.lat & ~clr) | setm
        for b in range(7):
            if (setm >> b) & 1: c['event_b%d' % b] += 1
            if (clr >> b) & 1: c['clear_b%d' % b] += 1
        # ---- software flags: masked write, bits 7:4 of IFRH
        if we and addr == 0x07:
            m = wm & 0xF0
            s.sw = (s.sw & ~(m >> 4)) | ((wd & m) >> 4)
            for b in range(4):
                if (m >> (4 + b)) & 1: c['sw%d_write%d' % (b, (wd >> (4 + b)) & 1)] += 1
            if wm & 0x0F: c['ifrh_write_level_bits'] += 1
        # ---- interrupt enable
        if we and addr == 0x22:
            s.ier = (s.ier & ~wm & 0xFF) | (wd & wm) | (s.ier & 0xFF00)
            for b in range(8):
                if (wm >> b) & 1: c['ierl_b%d_write%d' % (b, (wd >> b) & 1)] += 1
        if we and addr == 0x23:
            hi = (s.ier >> 8)
            hi = (hi & ~wm & 0xFF) | (wd & wm)
            s.ier = (s.ier & 0xFF) | (hi << 8)
            for b in range(8):
                if (wm >> b) & 1: c['ierh_b%d_write%d' % (b, (wd >> b) & 1)] += 1
        # ---- time base, wake-up times (D1-D3)
        if re: c['read_%02x' % addr] += 1
        if we: c['write_%02x' % addr] += 1
        tb_n = (s.tbase + 1) & M16
        if ptick:
            s.tbase = tb_n
            if tb_n == s.wake:
                s.dly = 1
                c['dly_set_by_time_base'] += 1
        if re and addr == 0x24:
            s.rtmp = tb0 >> 8
            c['dlyl_read'] += 1
        if we and addr == 0x25:
            s.wtmp = wd
            c['dlyh_write'] += 1
        if we and addr == 0x24:
            old = tb0
            new = (s.wtmp << 8) | wd
            d = (new - old) & M16
            past = d == 0 or d >= 0x8000 or (ptick and d == 1)
            old_wake = s.wake
            s.wake = new
            s.dly = int(past)
            key = 'dlyl_write_diff0' if d == 0 else 'dlyl_write_diff1_tick' if (d == 1 and ptick) else \
                  'dlyl_write_diff1_notick' if d == 1 else 'dlyl_write_diff8000' if d == 0x8000 else \
                  'dlyl_write_diff7fff' if d == 0x7FFF else 'dlyl_write_past' if d > 0x8000 else 'dlyl_write_future'
            c[key] += 1
            if ptick and tb_n == old_wake: c['dlyl_write_in_cycle_of_old_match'] += 1
        for b in range(5):
            if (ack >> b) & 1: c['ack_flag%d' % b] += 1
        return rd, evt, irq
