# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Behavioural model of the program protection (PMCR, PMLIM, write enable of unified code memory).
Written from the alpha-lite specification: PMCR = {lock, 6'd0, pwe}, PMLIM protects words < 8*PMLIM."""
from collections import Counter


class Prot:
    def __init__(s):
        s.lock = 0; s.pwe = 0; s.lim = 0; s.cov = Counter()

    def step(self, addr=0, we=0, wd=0, host=0, unlock=0, pm_addr=0, pm_we=0, pm_host=0):
        c = self.cov
        prot = int(addr in (0x158, 0x159))
        rd = 0
        if addr == 0x158: rd = (self.lock << 7) | self.pwe
        if addr == 0x159: rd = self.lim
        below = (pm_addr >> 3) < self.lim
        allowed = int(bool(pm_we) and (pm_host or (not self.lock and not below and self.pwe)))
        if pm_we:
            if pm_host: c['host_write_%s' % ('allowed_although_blocked' if (self.lock or below or not self.pwe) else 'allowed')] += 1
            else:
                why = 'lock' if self.lock else 'below_limit' if below else 'no_enable' if not self.pwe else 'allowed'
                c['core_write_%s' % why] += 1
                if allowed and (pm_addr >> 3) == self.lim: c['core_write_at_limit_allowed'] += 1
                if (not allowed) and (not self.lock) and self.pwe and (pm_addr >> 3) == self.lim - 1: c['core_write_just_below_limit_blocked'] += 1
        out = (rd, prot, allowed)
        if we and addr in (0x158, 0x159):
            if unlock or host:
                c['write_%03x_accepted' % addr] += 1
                if addr == 0x158:
                    if self.lock and not (wd >> 7) & 1: c['lock_clear_attempt_ignored'] += 1
                    if wd & 0x7E: c['pmcr_reserved_bits_written'] += 1
                    self.lock |= (wd >> 7) & 1; self.pwe = wd & 1
                else: self.lim = wd
            else: c['write_%03x_rejected_no_unlock' % addr] += 1
        return out
