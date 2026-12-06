#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Builds the register tables and the instruction table of the datasheet.
Sources: the register map section of rpe_spec.tex (bit tables and field tables), and the lists in this file.
Output: ds_gen/alpha/*.tex for the two-core variant and ds_gen/lite/*.tex for alpha-lite, included by the
chapter files of the datasheet. The alpha-lite tables follow the RTL (rsingle.v, *_lite.v, rlc_lite in
rlinecells.v). Run in the directory of the documents."""
import re, os
for d in ('ds_gen/alpha', 'ds_gen/lite'): os.makedirs(d, exist_ok=True)
OUT = 'ds_gen/alpha'
GEN = {}                                    # name -> text written for alpha
spec = open('rpe_spec.tex').read()
m = spec[spec.index("\\section{Register map}"):spec.index("\\section{Behaviour of the other blocks}")]
def tables(s): return re.findall(r'\\begin\{table\}.*?\\end\{table\}', s, flags=re.S)
def rows(t): return [l for l in t.split('\n') if l.rstrip().endswith('\\\\') or l.rstrip().endswith('\\hline')]
def bycap(start):
    for t in tables(m):
        if '\\caption{' + start in t: return t
    raise Exception(start)
def clean(s): return s.replace(" Same positions as in \\texttt{rperiph}", "")

# ---- parse
fast = {}                                   # name -> (addr, access, reset, percore, function)
for l in rows(bycap('Fast I/O tier')):
    c = [x.strip() for x in re.split(r'\s*&\s*', l.rstrip().rstrip('\\').rstrip())]
    if len(c) == 6 and c[0].startswith('\\texttt{0x'):
        for nm in re.findall(r'\\reg\{(\w+)\}', c[1]): fast[nm] = (c[0], c[2], c[3], c[4], c[5], c[1])
bits = {}                                   # register name -> row of a bit table
for cap in ('Bit assignment of the fast', 'Provisional pin positions', 'Clocking registers', 'Timer, PWM and CRC registers', 'System and program protection registers'):
    for l in rows(bycap(cap)):
        mm = re.match(r'\\texttt\{([^}]*)\} & ', l)
        if mm and mm.group(1) != 'Register': bits[mm.group(1)] = l
mean = {}                                   # register -> rows of the fast meaning table
cur = None
for l in rows(bycap('Meaning of the fast')):
    mm = re.match(r'\\reg\{(\w+)\} & ', l)
    if mm: cur = mm.group(1)
    if cur and ' & ' in l and not l.startswith('Register'): mean.setdefault(cur, []).append(clean(l))
def frows(cap): return [l for l in rows(bycap(cap)) if l.startswith('\\reg')]
# the transmit status has ARB in bit 4 (rlc_tx: stat = {0, TXE, BUSY, ARB, 0000})
bits['LTnSTAT'] = re.sub(r'\\texttt\{BUSY\} & \\multicolumn\{5\}\{c\|\}\{(.*?)\} \\\\',
                         lambda q: '\\texttt{BUSY} & \\texttt{ARB} & \\multicolumn{4}{c|}{%s} \\\\' % q.group(1), bits['LTnSTAT'])
assert '{ARB}' in bits['LTnSTAT']
clk_f, tim_f, sys_f = frows('Clocking fields'), frows('Timer, PWM and CRC fields'), frows('System and program protection fields')

HDR = "\\rowcolor{fillA}\\textbf{Register} & \\textbf{Addr.} & \\textbf{7} & \\textbf{6} & \\textbf{5} & \\textbf{4} & \\textbf{3} & \\textbf{2} & \\textbf{1} & \\textbf{0} \\\\ \\hline"
def bittab(names, page=False, src=None):
    src = src or bits
    o = ["{\\centering\\footnotesize\\setlength{\\tabcolsep}{3pt}", "\\begin{tabular}{@{}ll|*{8}{>{\\centering\\arraybackslash}p{12.2mm}|}@{}}", "\\hline", HDR]
    for n in names:
        r = src[n]
        if page: r = re.sub(r'& \\texttt\{0x([0-9A-F]{2})([^}]*)\}', lambda q: '& \\texttt{0x3F%s%s}' % (q.group(1), q.group(2)), r, count=1)
        o.append(r)
    return '\n'.join(o) + "\n\\end{tabular}\\par}\n"
def reglist(items):
    o = ["{\\small\\begin{tabularx}{\\linewidth}{@{}llllL@{}}", "\\toprule", "Address & Name & Access & Reset & Function \\\\", "\\midrule"]
    for it in items:
        if isinstance(it, str):
            a, acc, rst, pc, fn, nm = fast[it]
            if pc: fn += {'yes': '. One per core', 'view': '. Each core has its own view', 'owner': '. Owner core of the pair only', 'write': '. The written value is per core'}.get(pc, '. Per core: ' + pc)
            o.append("%s & %s & %s & %s & %s \\\\" % (a, nm, acc, rst, fn))
        else: o.append("\\texttt{%s} & \\reg{%s} & %s & %s & %s \\\\" % it)
    return '\n'.join(o) + "\n\\bottomrule\n\\end{tabularx}\\par}\n"
def fieldtab(lines, head="Register & Bits & Meaning", cols="llL"):
    return "{\\small\\begin{tabularx}{\\linewidth}{@{}%s@{}}\n\\toprule\n%s \\\\\n\\midrule\n" % (cols, head) + '\n'.join(lines) + "\n\\bottomrule\n\\end{tabularx}\\par}\n"
def pick(lst, *keys): return [l for l in lst if any(k in l.split(' & ')[0] for k in keys)]
def w(name, s):
    s = s.replace(' (the RTL treats it like 0)', '')
    if OUT.endswith('alpha'): GEN[name] = s
    open('%s/%s.tex' % (OUT, name), 'w').write(s)
V = "\n\\vspace{4pt}\n"
RSV = "\\textcolor{black!45}{--}"

def bitstrip(bit_rows):
    """Render an 8-bit register bit strip. bit_rows is [(label, [(span, text), ...]), ...].
    text None renders a grey reserved '--' field."""
    o = [
        "{\\centering\\footnotesize\\setlength{\\tabcolsep}{2pt}%",
        "\\begin{tabular}{@{}|>{\\centering\\arraybackslash}p{12mm}|*{8}{>{\\centering\\arraybackslash}p{16.9mm}|}@{}}",
        "\\hline",
        "\\rowcolor{fillD}\\textbf{Bit} & \\textbf{7} & \\textbf{6} & \\textbf{5} & \\textbf{4} & \\textbf{3} & \\textbf{2} & \\textbf{1} & \\textbf{0} \\\\ \\hline",
    ]
    for lbl, spans in bit_rows:
        assert sum(s for s, _ in spans) == 8, (lbl, spans)
        cells = []
        for s, txt in spans:
            inner = RSV if txt is None else f"\\texttt{{{txt}}}"
            cells.append(inner if s == 1 else f"\\multicolumn{{{s}}}{{c|}}{{{inner}}}")
        o.append(f"{lbl} & " + " & ".join(cells) + " \\\\ \\hline")
    o.append("\\end{tabular}\\par}")
    return "\n".join(o)

def regblock(name, addr, access, reset, bit_rows, fields, extra=None):
    """Render a self-contained register card: header bar + 8-bit strip + bit-field table."""
    lines = [
        "\\par\\vspace{5pt}\\noindent\\begin{minipage}{\\linewidth}",
        f"\\reghead{{{name}}}{{{addr}}}{{{access}}}{{{reset}}}",
    ]
    if bit_rows:
        lines += ["\\vspace{2pt}", bitstrip(bit_rows)]
    if fields:
        lines += [
            "\\vspace{2pt}",
            "{\\small\\begin{tabularx}{\\linewidth}{@{}llL@{}}",
            "\\toprule",
            "Bits & Field & Description \\\\",
            "\\midrule",
        ]
        for b, fld, desc in fields:
            fcol = f"\\reg{{{fld}}}" if fld else RSV
            lines.append(f"\\texttt{{{b}}} & {fcol} & {desc} \\\\")
        lines += ["\\bottomrule", "\\end{tabularx}\\par}"]
    if extra:
        lines.append(extra)
    lines.append("\\end{minipage}\\par")
    return "\n".join(lines)

def simple_reg(name, addr, access, reset, desc):
    """Render a compact whole-byte or multi-byte register card without a redundant bit box."""
    return "\n".join([
        "\\par\\vspace{5pt}\\noindent\\begin{minipage}{\\linewidth}",
        f"\\reghead{{{name}}}{{{addr}}}{{{access}}}{{{reset}}}",
        "\\vspace{2pt}",
        f"{{\\small\\noindent {desc}\\par}}",
        "\\end{minipage}\\par",
    ])

# configuration page registers: (address, name, access, reset, function)
CFG = {
 'clock': [('0x3F20', 'CLKCTL', 'R/W, protected', 'strap', 'Source request, oscillator enables, loop, reference selection'),
           ('0x3F21', 'OSCTRIM', 'R/W', '\\texttt{0x80}', 'Trim value of the oscillator'),
           ('0x3F22', 'CLKCDIV', 'R/W, protected', '\\texttt{0x01}', 'Core clock divider minus one'),
           ('0x3F23', 'CLKPDIV', 'R/W', '\\texttt{0x00}', 'Peripheral clock divider minus one'),
           ('0x3F24', 'TRINT', 'R/W', '\\texttt{0x00}', 'Start of a measurement, reference periods per measurement'),
           ('0x3F25', 'TRCNTL', 'R', '\\texttt{0x00}', 'Count of the last measurement, low byte'),
           ('0x3F26', 'TRCNTH', 'R', '\\texttt{0x00}', 'Count of the last measurement, high byte'),
           ('0x3F27', 'TRTGTL', 'R/W', '\\texttt{0x00}', 'Target count, low byte'),
           ('0x3F28', 'TRTGTH', 'R/W', '\\texttt{0x00}', 'Target count, high byte'),
           ('0x3F29', 'TRWIN', 'R/W', '\\texttt{0x00}', 'Window for a valid measurement, in units of 64 counts'),
           ('0x3F2A', 'CLKOUT', 'R/W', '\\texttt{0x00}', 'Clock output enable and divider'),
           ('0x3F2B', 'LPCTL', 'R/W, protected', '\\texttt{0x10}', 'Stop mode: stop request, low-frequency timer, wake sources'),
           ('0x3F2C', 'LFCMPL', 'R/W', '\\texttt{0x00}', 'Low-frequency timer compare value, low byte'),
           ('0x3F2D', 'LFCMPH', 'R/W', '\\texttt{0x00}', 'Low-frequency timer compare value, high byte'),
           ('0x3F2E', 'LPSTAT', 'R/W1C', '\\texttt{0x00}', 'Wake flag of the low-frequency timer')],
 'timer': [('0x3F30', 'TCR', 'R/W', '\\texttt{0x00}', 'Run, restart at compare A, prescaler'),
           ('0x3F31', 'TCAP', 'R/W', '\\texttt{0x00}', 'Capture source and edge'),
           ('0x3F32', 'OCRAL', 'R/W', '\\texttt{0x00}', 'Compare value A, low byte'), ('0x3F33', 'OCRAH', 'R/W', '\\texttt{0x00}', 'Compare value A, high byte'),
           ('0x3F34', 'OCRBL', 'R/W', '\\texttt{0x00}', 'Compare value B, low byte'), ('0x3F35', 'OCRBH', 'R/W', '\\texttt{0x00}', 'Compare value B, high byte')],
 'pwm':   [('0x3F38', 'PWMC', 'R/W', '\\texttt{0x00}', 'Channel enables and prescaler'), ('0x3F39', 'PWMTOP', 'R/W', '\\texttt{0x00}', 'Period minus one'),
           ('0x3F3A', 'PWM0', 'R/W', '\\texttt{0x00}', 'High time of channel 0'), ('0x3F3B', 'PWM1', 'R/W', '\\texttt{0x00}', 'High time of channel 1'), ('0x3F3C', 'PWM2', 'R/W', '\\texttt{0x00}', 'High time of channel 2')],
 'crc':   [('0x3F40', 'CRCCTL', 'R/W', '\\texttt{0x00}', 'CRC unit 0: enable, shift direction, bit source'), ('0x3F41', 'CRCLEN', 'R/W', '\\texttt{0x00}', 'CRC unit 0: fixed Ethernet CRC-32, width of the CRC minus one'),
           ('0x3F42--43', 'CRCPOLY0..1', 'R/W', '\\texttt{0x00}', 'CRC unit 0: polynomial, low byte first'), ('0x3F46--49', 'CRCVAL0..3', 'R/W', '\\texttt{0x00}', 'CRC unit 0: CRC value, low byte first'),
           ('0x3F4A--4B', 'CRCREF0..1', 'R/W', '\\texttt{0x00}', 'CRC unit 0: reference value, low byte first')],
 'crc1':  [('0x3F80', 'CRC1CTL', 'R/W', '\\texttt{0x00}', 'CRC unit 1: enable, shift direction, bit source'), ('0x3F81', 'CRC1LEN', 'R/W', '\\texttt{0x00}', 'CRC unit 1: fixed Ethernet CRC-32, width of the CRC minus one'),
           ('0x3F82--83', 'CRC1POLY0..1', 'R/W', '\\texttt{0x00}', 'CRC unit 1: polynomial, low byte first'), ('0x3F86--89', 'CRC1VAL0..3', 'R/W', '\\texttt{0x00}', 'CRC unit 1: CRC value, low byte first'),
           ('0x3F8A--8B', 'CRC1REF0..1', 'R/W', '\\texttt{0x00}', 'CRC unit 1: reference value, low byte first')],
 'sys':   [('0x3F50', 'ARB', 'R/W, protected', '\\texttt{0x00}', 'Arbiter mode'), ('0x3F51', 'LCOWN', 'R/W, protected', '\\texttt{0x02}', 'Owner core of each pair of line cells'),
           ('0x3F52', 'DBGSEL', 'R/W', '\\texttt{0x00}', 'Debug pin enable and signal selection'), ('0x3F53', 'ODE', 'R/W', '\\texttt{0x00}', 'Open-drain enable per pin of the bidirectional port'),
           ('0x3F54', 'PCMSK', 'R/W', '\\texttt{0x00}', 'Pin-change mask per pin of the bidirectional port'),
           ('0x3F58', 'PMCR', 'R/W, protected', '\\texttt{0x00}', 'Write enables and lock of the code memories'), ('0x3F59', 'PMLIM', 'R/W, protected', '\\texttt{0x00}', 'Write-protected part of the code memories'),
           ('0x3F5A', 'HOSTCTL', 'R/W, protected', '\\texttt{0x00}', 'Host link disable bits (1-wire UART and SPI)')],
}
def cfg(block, *names): return [r for r in CFG[block] if not names or r[1] in names]

# ---- chapter tables (per-register cards: bit strips + field descriptions for bitfields, compact cards for whole-byte registers)
w('core', "\n\n".join([
    simple_reg('CCP', '0x3C', 'W, per core', '--',
               'Signature for protected writes: writing \\texttt{0xD8} allows a core to write a protected register within the next four instructions'),
    simple_reg('SPL', '0x3D', 'R/W, per core', '\\texttt{0x3F}',
               'Stack pointer, low byte (bits 7 to 0)'),
    regblock('SPH', '0x3E', 'R/W, per core', '\\texttt{0x08}/\\texttt{0x04}',
             [("\\textbf{Field}", [(4, None), (4, "SP[11:8]")])],
             [("3:0", "SPH", "Stack pointer, high bits (bits 11 to 8; resets to \\texttt{0x08} on core 0, \\texttt{0x04} on core 1)")]),
    regblock('SREG', '0x3F', 'R/W, per core', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"I"),(1,"T"),(1,"H"),(1,"S"),(1,"V"),(1,"N"),(1,"Z"),(1,"C")])],
             [
                 ("7", "I", "Global interrupt enable (set by \\texttt{SEI}/\\texttt{RETI}, cleared on interrupt entry or \\texttt{CLI})"),
                 ("6", "T", "Bit copy storage (used by \\texttt{BST} and \\texttt{BLD})"),
                 ("5", "H", "Half-carry flag (unimplemented in this revision, reads as 0; \\texttt{HAS\\_H = 0})"),
                 ("4", "S", "Sign flag ($N \\oplus V$)"),
                 ("3", "V", "Two's complement overflow flag"),
                 ("2", "N", "Negative flag"),
                 ("1", "Z", "Zero flag"),
                 ("0", "C", "Carry flag"),
             ]),
]))

w('twocore', "\n\n".join([
    regblock('CORECTL', '0x0E', 'R/W (bit 7 per core)', '\\texttt{0x01}',
             [("\\textbf{Field}", [(1,"ID"),(1,None),(1,"WAIT1"),(1,"WAIT0"),(2,None),(1,"EN1"),(1,"EN0")])],
             [
                 ("7", "ID", "Number of the core that reads the register (0 or 1). Read only"),
                 ("5:4", "WAIT1, WAIT0", "The core is waiting (1 while executing \\texttt{SLEEP}). Read only"),
                 ("1:0", "EN1, EN0", "Core enable. Setting a bit starts that core at word 0 of its code memory; clearing it stops the core"),
             ]),
    regblock('LOCK', '0x05', 'R/W (per-core view)', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"OTH3"),(1,"OTH2"),(1,"OTH1"),(1,"OTH0"),(1,"LK3"),(1,"LK2"),(1,"LK1"),(1,"LK0")])],
             [
                 ("7:4", "OTH3..OTH0", "Read only: 1 when the other core holds lock $n$ ($n=0..3$)"),
                 ("3:0", "LK3..LK0", "Read: 1 when the reading core holds lock $n$. Write 1 to take the lock if free; write 0 to release it if held by the writing core"),
             ]),
    regblock('ARB', '0x3F50', 'R/W, protected', '\\texttt{0x00}',
             [("\\textbf{Field}", [(6,None),(2,"MODE")])],
             [
                 ("1:0", "MODE", "Bus arbitration when both cores request the shared bus: 0 alternating (first collision after reset goes to core 0), 1 always core 0, 2 always core 1, 3 reserved"),
             ]),
]))

w('mem', "\n\n".join([
    regblock('PMCR', '0x3F58', 'R/W, protected', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"LOCK"),(5,None),(1,"XWE"),(1,"PWE")])],
             [
                 ("7", "LOCK", "Blocks all program writes by the cores until the next reset; can be set but not cleared. Host link writes are unaffected"),
                 ("1", "XWE", "Stores by a core to the other core's code memory are accepted"),
                 ("0", "PWE", "Stores by a core to its own code memory are accepted"),
             ]),
    simple_reg('PMLIM', '0x3F59', 'R/W, protected', '\\texttt{0x00}',
               'Stores to word addresses below $4 \\times \\mathtt{PMLIM}$, in either code memory, are ignored'),
]))

w('clock', "\n\n".join([
    regblock('CLKSTAT', '0x0F', 'R', '--',
             [("\\textbf{Field}", [(1,"STRAP"),(1,None),(1,"MVALID"),(1,"MDONE"),(1,"TRIMD"),(1,"EXTP"),(1,"OSCRUN"),(1,"SRC")])],
             [
                 ("7", "STRAP", "Level of the clock source strap pin"),
                 ("5", "MVALID", "The last completed measurement fell inside the target window"),
                 ("4", "MDONE", "The last trim measurement is complete"),
                 ("3", "TRIMD", "Copy of \\reg{CLKCTL.TRIMD}, set by whoever trimmed the oscillator"),
                 ("2", "EXTP", "Edges were seen on the external clock pin"),
                 ("1", "OSCRUN", "The internal ring oscillator is running"),
                 ("0", "SRC", "Active system clock source: 0 external clock, 1 internal ring oscillator"),
             ]),
    regblock('CLKCTL', '0x3F20', 'R/W, protected', 'strap',
             [("\\textbf{Field}", [(1,"RELAXEN"),(1,"REFCELL"),(2,"REFSEL"),(1,"TRIMD"),(1,"LOOP"),(1,"OSCEN"),(1,"SRC")])],
             [
                 ("7", "RELAXEN", "Enables the internal $\\sim$100\\,kHz relaxation oscillator (reset 0)"),
                 ("6", "REFCELL", "Receive cell supplying the line-cell reference event (0 or 1; reset 0)"),
                 ("5:4", "REFSEL", "Trim reference: 0 host link clock, 1 reference pin, 2 line cell reference event, 3 relaxation oscillator (reset 0)"),
                 ("3", "TRIMD", "Free status flag set by firmware/host once the oscillator has been trimmed (reset 0)"),
                 ("2", "LOOP", "Closed trim loop enable: after each valid measurement \\reg{OSCTRIM} steps by 1 towards \\reg{TRTGT} (reset 0)"),
                 ("1", "OSCEN", "Enables the internal ring oscillator (reset = strap). Also forced on while it is the active or requested source"),
                 ("0", "SRC", "Requested clock source: 0 external, 1 internal ring (reset = strap). Switchover executes once target edges are seen"),
             ]),
    simple_reg('OSCTRIM', '0x3F21', 'R/W', '\\texttt{0x80}',
               '8-bit trim value of the internal ring oscillator. A higher value gives a higher frequency'),
    simple_reg('CLKCDIV', '0x3F22', 'R/W, protected', '\\texttt{0x01}',
               'Core clock divider minus one: cores advance in 1 of every $\\mathtt{CDIV}+1$ source cycles (1 to 256). Value 0 is allowed only for a source clock of 30\\,MHz or less'),
    simple_reg('CLKPDIV', '0x3F23', 'R/W', '\\texttt{0x00}',
               'Peripheral clock divider minus one: peripherals advance in 1 of every $\\mathtt{PDIV}+1$ source cycles (1 to 256)'),
    regblock('TRINT', '0x3F24', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"MEAS"),(7,"INT")])],
             [
                 ("7", "MEAS", "Write 1 to start a single measurement against host link, reference pin, or relaxation oscillator (\\reg{REFSEL} = 0, 1, 3) and clear \\reg{MDONE}. Reads 1 while waiting/running; reads 0 for line-cell reference"),
                 ("6:0", "INT", "Reference periods per measurement, minus one (1 to 128). Not used with a line-cell reference, which runs from one event to the next"),
             ]),
    simple_reg('TRCNTL, TRCNTH', '0x3F25, 0x3F26', 'R', '\\texttt{0x00}',
               'Source clock cycles counted in the last measurement; saturates at \\texttt{0xFFFF}. Reading \\reg{TRCNTL} latches \\reg{TRCNTH} (one shared latch)'),
    simple_reg('TRTGTL, TRTGTH', '0x3F27, 0x3F28', 'R/W', '\\texttt{0x00}',
               '16-bit target count corresponding to the nominal clock frequency'),
    simple_reg('TRWIN', '0x3F29', 'R/W', '\\texttt{0x00}',
               'Validity window in units of 64 counts ($|\\mathtt{TRCNT}-\\mathtt{TRTGT}| < 64\\times\\mathtt{TRWIN}$); 0 accepts every measurement. With a line-cell ref $>0$, events before target$-$window are ignored'),
    regblock('CLKOUT', '0x3F2A', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"EN"),(4,None),(3,"DIV")])],
             [
                 ("7", "EN", "Enable the divided source clock output on pin \\reg{CKO}"),
                 ("2:0", "DIV", "Clock output divider: source clock divided by $2^{\\mathtt{DIV}+1}$ (2 to 256)"),
             ]),
    regblock('LPCTL', '0x3F2B', 'R/W, protected', '\\texttt{0x10}',
             [("\\textbf{Field}", [(1,"STOP"),(1,"LFRUN"),(1,"WKOW"),(1,"WKHOST"),(1,None),(3,"LFPS")])],
             [
                 ("7", "STOP", "Stop request. While it is set and every core waits (no event or interrupt that ends a wait is present), the system clock is gated off. Cleared by hardware at the first wake by a pin change or the timer. Writing 1 while a wake is pending does not stop the clock"),
                 ("6", "LFRUN", "Low-frequency timer runs (enables the relaxation oscillator). A 0 resets the timer"),
                 ("5", "WKOW", "A low level on \\texttt{uio[7]} or an active one-wire host link transaction keeps the clock running, and for 4 clock cycles after it finishes"),
                 ("4", "WKHOST", "\\texttt{CS\\_N} low keeps the clock running, and for 4 clock cycles after it goes high (reset 1)"),
                 ("2:0", "LFPS", "Timer prescaler: $2^{\\mathtt{LFPS}}$ periods of the relaxation oscillator per tick (1 to 128). \\reg{LFPS} and \\reg{LFCMP} must not change while \\reg{LFRUN} = 1"),
             ]),
    simple_reg('LFCMPL, LFCMPH', '0x3F2C, 0x3F2D', 'R/W', '\\texttt{0x00}',
               '16-bit compare value of the low-frequency timer: it wakes the chip after $(\\mathtt{LFCMP}+1)\\cdot 2^{\\mathtt{LFPS}}$ periods of the relaxation oscillator (10.1\\,\\textmu s typical, up to 85\\,s), and again after the same time'),
    simple_reg('LPSTAT', '0x3F2E', 'R/W1C', '\\texttt{0x00}',
               'Bit 0 \\reg{LF}: the low-frequency timer has woken the chip (also sets the event flag \\reg{TRIM}). While it is set the clock does not stop; write 1 to clear'),
]))

w('ports', "\n\n".join([
    simple_reg('PINR, DDR, PORT', '0x00, 0x01, 0x02', 'R / R/W', '-- / \\texttt{0x00}',
               'Bit $k$ corresponds to bidirectional pin $k$. \\reg{PINR}: synchronised pin input levels (R). \\reg{DDR}: direction, 1 = output. \\reg{PORT}: output value (when not overridden by a line cell or PWM)'),
    regblock('PINB', '0x03', 'R', '--',
             [("\\textbf{Field}", [(1,"IN7"),(1,"IN6"),(1,"IN5"),(1,"REF"),(1,"STRAP"),(1,"HMOSI"),(1,"HCS"),(1,"HSCK")])],
             [
                 ("7:5", "IN7..IN5", "Synchronised levels of dedicated input pins \\texttt{ui\\_in[7:5]}"),
                 ("4", "REF", "Reference clock input pin (\\texttt{ui\\_in[4]})"),
                 ("3", "STRAP", "Clock source strap input pin (\\texttt{ui\\_in[3]})"),
                 ("2:0", "HMOSI, HCS, HSCK", "Host link data in, chip select and clock pins (\\texttt{ui\\_in[2:0]})"),
             ]),
    regblock('PORTC', '0x04', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"OUT7"),(1,"OUT6"),(1,"OUT5"),(1,"OUT4"),(1,"OUT3"),(1,"DBG"),(1,"CKO"),(1,"OUT0")])],
             [
                 ("7:3", "OUT7..OUT3", "Dedicated output pins \\texttt{uo\\_out[7:3]} (overridden when PWM is enabled on \\texttt{OUT5..7})"),
                 ("2", "DBG", "Debug pin \\texttt{uo\\_out[2]} when \\reg{DBGSEL.EN} = 0"),
                 ("1", "CKO", "Clock output pin \\texttt{uo\\_out[1]} when \\reg{CLKOUT.EN} = 0"),
                 ("0", "OUT0", "Output pin \\texttt{uo\\_out[0]} when SPI \\reg{HCS} is high or \\reg{HOSTCTL.SPIDIS} = 1; otherwise host link \\reg{HDO}"),
             ]),
    simple_reg('ODE, PCMSK', '0x3F53, 0x3F54', 'R/W', '\\texttt{0x00}',
               '\\reg{ODE}: open-drain enable per pin (bit $k=1$: driven low only, high releases the pin). \\reg{PCMSK}: pin-change mask (edges on unmasked pins set \\reg{IFRL.PC})'),
]))

w('events', "\n\n".join([
    regblock('IFRL (and IERL, WAITL)', '0x06 (0x22, 0x20)', 'W1C / R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"DLY"),(1,"TRIM"),(1,"MBX"),(1,"OVF"),(1,"OCB"),(1,"OCA"),(1,"CAPT"),(1,"PC")])],
             [
                 ("7", "DLY", "Shared time base reached the reading core's wake-up time (per core). Cleared by writing a new wake-up time to \\reg{DLYL/H}"),
                 ("6", "TRIM", "Trim counter completed a measurement inside the target window, or the low-frequency timer has woken the chip. Latched, W1C"),
                 ("5", "MBX", "Host mailbox holds an unread byte from the host. Level, follows \\reg{MBSTAT.RXF}"),
                 ("4", "OVF", "16-bit timer overflow. Latched, W1C"),
                 ("3:2", "OCB, OCA", "16-bit timer compare B and compare A match. Latched, W1C"),
                 ("1", "CAPT", "16-bit timer input capture. Latched, W1C"),
                 ("0", "PC", "Pin change on an unmasked bidirectional pin (\\reg{PCMSK}). Latched, W1C"),
             ],
             extra="\\noindent{\\footnotesize\\reg{IERL} (\\texttt{0x22}) enables interrupts and \\reg{WAITL} (\\texttt{0x20}) sets the wait mask for the same bit positions (one register per core); writing \\reg{WAITL} starts the wait.}"),
    regblock('IFRH (and IERH, WAITH)', '0x07 (0x23, 0x21)', 'mixed / R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"SW3"),(1,"SW2"),(1,"SW1"),(1,"SW0"),(1,"LT1"),(1,"LR1"),(1,"LT0"),(1,"LR0")])],
             [
                 ("7:4", "SW3..SW0", "Software flags shared by both cores (R/W; set with \\texttt{SBI}, cleared with \\texttt{CBI})"),
                 ("3:0", "LT1..LR0", "Line-cell event flags (a status bit selected in \\reg{LCEVM} is set). Level; visible only to the pair's owner core (\\reg{LCOWN})"),
             ],
             extra="\\noindent{\\footnotesize\\reg{IERH} (\\texttt{0x23}) and \\reg{WAITH} (\\texttt{0x21}) use the same bit positions per core.}"),
    simple_reg('DLYL, DLYH', '0x24, 0x25', 'R / W (per core)', '\\texttt{0x00}',
               "Read returns the shared 16-bit free-running peripheral time base. Write sets this core's wake-up time and clears \\reg{IFRL.DLY}"),
]))

w('timer', "\n\n".join([
    simple_reg('TCNTL, TCNTH', '0x26, 0x27', 'R/W', '\\texttt{0x00}',
               '16-bit timer counter. Counts peripheral clock cycles divided by $2^{\\mathtt{PS}}$ while \\reg{TCR.RUN} = 1'),
    simple_reg('ICRL, ICRH', '0x28, 0x29', 'R', '\\texttt{0x00}',
               'Input capture value: receives a copy of \\reg{TCNT} and sets \\reg{IFRL.CAPT} on the edge configured in \\reg{TCAP}'),
    regblock('TCR', '0x3F30', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"RUN"),(1,"CTC"),(3,None),(3,"PS")])],
             [
                 ("7", "RUN", "Timer enable: 1 counter runs, 0 counter stops (retains value)"),
                 ("6", "CTC", "Clear timer on compare A: count resets to 0 after matching \\reg{OCRA} (period = \\reg{OCRA}+1)"),
                 ("2:0", "PS", "Clock prescaler: divides the peripheral clock by $2^{\\mathtt{PS}}$ (1 to 128)"),
             ]),
    regblock('TCAP', '0x3F31', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"CEDGE"),(2,"CSRC"),(2,None),(3,"CPIN")])],
             [
                 ("7", "CEDGE", "Pin capture edge when \\reg{CSRC} = 0: 0 rising edge, 1 falling edge"),
                 ("6:5", "CSRC", "Capture source: 0 bidirectional pin \\reg{CPIN}, 1 accepted edge of receive cell \\reg{CPIN} (0 or 1), 2 reference event of receive cell \\reg{CPIN}, 3 off"),
                 ("2:0", "CPIN", "Bidirectional pin (0 to 7) when \\reg{CSRC} = 0, or receive cell number (0 or 1) when \\reg{CSRC} = 1 or 2"),
             ]),
    simple_reg('OCRAL/H, OCRBL/H', '0x3F32/33, 0x3F34/35', 'R/W', '\\texttt{0x00}',
               '16-bit compare registers. Matching \\reg{TCNT} sets \\reg{IFRL.OCA} or \\reg{IFRL.OCB}'),
]))

w('pwm', "\n\n".join([
    regblock('PWMC', '0x3F38', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,None),(3,"PPS"),(1,None),(1,"PEN2"),(1,"PEN1"),(1,"PEN0")])],
             [
                 ("6:4", "PPS", "PWM prescaler: divides the peripheral clock by $2^{\\mathtt{PPS}}$ (1 to 128)"),
                 ("2:0", "PEN2..PEN0", "Channel enables for PWM0, PWM1, PWM2 on dedicated outputs \\reg{OUT5}, \\reg{OUT6}, \\reg{OUT7}"),
             ]),
    simple_reg('PWMTOP', '0x3F39', 'R/W', '\\texttt{0x00}',
               'Common period minus one: shared counter wraps from \\reg{PWMTOP} to 0 (period = $\\mathtt{PWMTOP}+1$ ticks)'),
    simple_reg('PWM0..PWM2', '0x3F3A--3C', 'R/W', '\\texttt{0x00}',
               'High time of channels 0 to 2 in timer ticks (output is high while counter $<$ \\reg{PWMn})'),
]))

def crc_cards(alpha):
    """Register cards of the CRC unit; the same unit on both variants (two of them on alpha)."""
    if alpha:
        srcs = '0 \\reg{CRCIN}, 1 receive cell 0, 2 transmit cell 0, 3 receive cell 1, 4 transmit cell 1 (stuffed bits excluded); other values give no input'
        fend = 'last bit of a frame of the selected receive cell'
    else:
        srcs = '0 \\reg{CRCIN}, 1 receive cell 0, 2 transmit cell 0 (stuffed bits excluded); other values give no input'
        fend = 'last bit of a frame of receive cell 0'
    cards = [
    regblock('CRCIN (W) / CRCST (R)', '0x2A', 'W (IN) / R (ST)', '\\texttt{0x00}',
             [("\\texttt{Write}", [(8,"data byte")]), ("\\texttt{Read}", [(1,"EQF"),(1,"EQ"),(1,"BUSY"),(5,None)])],
             [
                 ("7:0 (W)", "CRCIN", "Write one data byte to feed the CRC unit (two bits per clock cycle, four cycles per byte); accepted while \\reg{EN} = 1 and \\reg{CSRC} = 0"),
                 ("7 (R)", "EQF", "Latched equality comparison at the last frame boundary (" + fend + ", or last step of a \\reg{CRCIN} byte)"),
                 ("6 (R)", "EQ", "Comparison now: \\reg{CRCVAL0..1} with \\reg{CRCREF0..1} (with left shift only the low \\reg{CRCLEN}+1 bits); with \\reg{ETH32} \\reg{CRCVAL0..3} with \\texttt{0xDEBB20E3}"),
                 ("5 (R)", "BUSY", "1 while a byte written to \\reg{CRCIN} is being processed (4 clock cycles). Read only"),
             ]),
    regblock('CRCCTL', '0x3F40', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"EN"),(1,"RIGHT"),(3,"CSRC"),(1,None),(1,"BUSY"),(1,None)])],
             [
                 ("7", "EN", "CRC unit enabled"),
                 ("6", "RIGHT", "Shift direction for \\reg{ETH32} = 0: 0 left (towards MSB), 1 right (towards LSB)"),
                 ("5:3", "CSRC", "Bit source: " + srcs),
                 ("1", "BUSY", "Same busy flag as \\reg{CRCST.BUSY}. Read only"),
             ]),
    regblock('CRCLEN', '0x3F41', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(3,None),(1,"ETH32"),(4,"width minus one")])],
             [
                 ("4", "ETH32", "Fixed Ethernet CRC-32: polynomial \\texttt{0xEDB88320} (reflected), right shift, 32-bit \\reg{CRCVAL}, residual \\texttt{0xDEBB20E3} for \\reg{EQ}/\\reg{EQF}. \\reg{RIGHT}, \\reg{CRCPOLY} and \\reg{CRCREF} are not used"),
                 ("3:0", "CRCLEN", "CRC width minus one for \\reg{ETH32} = 0 (0 to 15, giving widths of 1 to 16 bits)"),
             ]),
    simple_reg('CRCPOLY0..1, CRCVAL0..3, CRCREF0..1', '0x3F42--43, 0x3F46--49, 0x3F4A--4B', 'R/W', '\\texttt{0x00}',
               '\\reg{CRCPOLY} (\\texttt{0x3F42..43}): 16-bit generator polynomial. \\reg{CRCVAL} (\\texttt{0x3F46..49}): initial/current CRC state; a 16-bit CRC uses \\reg{CRCVAL0..1}, \\reg{ETH32} all four bytes. \\reg{CRCREF} (\\texttt{0x3F4A..4B}): expected 16-bit residual. \\texttt{0x3F44..45} and \\texttt{0x3F4C..4D} read 0'),
    ]
    if alpha:
        cards.append(simple_reg('CRC1IN/CRC1ST, CRC1CTL \\ldots\\ CRC1REF1', '0x2B, 0x3F80--8B', 'as unit 0', '\\texttt{0x00}',
               'CRC unit 1: the same registers as unit 0, with its byte port and status at fast address \\texttt{0x2B} and its configuration block at \\texttt{0x3F80} (\\reg{CRC1CTL} at \\texttt{0x3F80}, \\reg{CRC1LEN} at \\texttt{0x3F81}, \\reg{CRC1POLY0..1}, \\reg{CRC1VAL0..3}, \\reg{CRC1REF0..1} at the same offsets)'))
    return "\n\n".join(cards)

w('crc', crc_cards(True))

w('host', "\n\n".join([
    regblock('MBSTAT', '0x0C', 'R', '\\texttt{0x40}',
             [("\\textbf{Field}", [(1,"RXF"),(1,"TXE"),(6,None)])],
             [
                 ("7", "RXF", "1 while an unread byte from the host is waiting in \\reg{MBDATA}"),
                 ("6", "TXE", "1 when the outgoing mailbox is empty (host has read the last byte written by a core)"),
             ]),
    simple_reg('MBDATA', '0x0D', 'R/W', '--',
               'Read: receives a byte written by the host (clears \\reg{RXF}). Write: sends a byte to the host (clears \\reg{TXE})'),
    regblock('HOSTCTL', '0x3F5A', 'R/W, protected', '\\texttt{0x00}',
             [("\\textbf{Field}", [(6,None),(1,"SPIDIS"),(1,"OWDIS")])],
             [
                 ("1", "SPIDIS", "Disable SPI host link when 1 (frees \\reg{HDO} / \\texttt{uo\\_out[0]} for \\reg{PORTC.OUT0})"),
                 ("0", "OWDIS", "Disable 1-wire auto-baud UART host link on \\texttt{uio[7]} when 1"),
             ]),
    regblock('DBGSEL', '0x3F52', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"EN"),(3,None),(4,"SEL")])],
             [
                 ("7", "EN", "Enables routing the selected internal debug signal to pin \\reg{DBG} (\\texttt{uo\\_out[2]}, one clock cycle latency)"),
                 ("3:0", "SEL", "Debug signal: 0/1 sample point R0/R1, 2/3 TX bit T0/T1, 4/5 accepted edge R0/R1, 6/7 ref event R0/R1, 8/9 core 0/1 enable, 10 \\texttt{bus\\_hold}, 11 peripheral CKE, 12 core CKE, 13 trim measurement active, 14 valid measurement, 15 synchronised relaxation oscillator"),
             ]),
]))

# ---- appendix: complete register list of the configuration page and all bit tables
LCN = ['LCCTRL', 'LCPIN', 'LCOUT', 'LCCLK', 'LCTIM', 'LCA', 'LCB', 'LCC', 'LCDEC', 'LCENC', 'LCSH', 'LCMATCH', 'LCRUN', 'LCEVM', 'LCCS']
ap = ["\\begin{longtable}{@{}llllp{0.47\\linewidth}@{}}", "\\caption{Configuration page, all registers.}\\\\", "\\toprule", "Address & Name & Access & Reset & Function \\\\", "\\midrule", "\\endfirsthead",
      "\\toprule", "Address & Name & Access & Reset & Function \\\\", "\\midrule", "\\endhead", "\\bottomrule", "\\endfoot"]
def lcblock(base, cell, kind):
    for i, n in enumerate(LCN):
        if kind == 'R' and n in ('LCOUT', 'LCENC'): continue
        if kind == 'T' and n in ('LCDEC', 'LCMATCH'): continue
        ap.append("\\texttt{0x%04X} & \\texttt{%s} & R/W & \\texttt{0x00} & %s, section~\\ref{sec:lcregs} \\\\" % (base + i, 'LCEC' if (kind == 'R' and n == 'LCC') else n, cell))
    ap.append("\\texttt{0x%04X} & \\texttt{LCX} & R/W & \\texttt{0x00} & %s, section~\\ref{sec:lcregs} \\\\" % (base + 15, cell))
lcblock(0x3F00, 'Receive cell 0', 'R'); ap.append('\\midrule'); lcblock(0x3F10, 'Transmit cell 0', 'T'); ap.append('\\midrule')
for blk in ('clock', 'timer', 'pwm', 'crc', 'sys'):
    for a, n, acc, rst, fn in CFG[blk]:
        if blk == 'sys' and n == 'PMCR':
            ap.append('\\midrule')
        ap.append("\\texttt{%s} & \\texttt{%s} & %s & %s & %s \\\\" % (a, n.replace('_', '\\_'), acc, rst, fn))
    ap.append('\\midrule')
lcblock(0x3F60, 'Receive cell 1', 'R'); ap.append('\\midrule'); lcblock(0x3F70, 'Transmit cell 1', 'T'); ap.append('\\midrule')
for a, n, acc, rst, fn in CFG['crc1']:
    ap.append("\\texttt{%s} & \\texttt{%s} & %s & %s & %s \\\\" % (a, n.replace('_', '\\_'), acc, rst, fn))
ap.append("\\end{longtable}")
order = sorted(range(len(ap)), key=lambda i: i)   # kept in block order; pair 1 follows the system registers by address
w('app_cfg', '\n'.join(ap) + '\n')
ft = bycap('Fast I/O tier').replace('\\begin{table}[H]', '\\begin{table}[H]')
ft = ft.replace('\\reg{SPL} & R/W & \\texttt{0x00}', '\\reg{SPL} & R/W & \\texttt{0x3F}')
ft = ft.replace('\\reg{SPH} & R/W & \\texttt{0x00}', '\\reg{SPH} & R/W & \\texttt{0x08}/\\texttt{0x04}')
w('app_fast', ft + '\n')
w('app_bits', "\\paragraph{Fast I/O registers.}\n\n" + bittab(['LOCK', 'IFRL', 'IFRH', 'LRnSTAT', 'LTnSTAT', 'MBSTAT', 'CORECTL', 'CLKSTAT', 'SREG', 'PINB', 'PORTC'])
  + "\n\\paragraph{Configuration page} (addresses are offsets from \\texttt{0x3F00}).\n\n" + bittab(['CLKCTL', 'OSCTRIM', 'CLKCDIV', 'CLKPDIV', 'TRINT', 'TRCNTL/H', 'TRTGTL/H', 'TRWIN', 'CLKOUT', 'LPCTL', 'LFCMPL/H', 'LPSTAT', 'TCR', 'TCAP', 'OCRAL/H', 'OCRBL/H', 'PWMC', 'PWMTOP', 'PWM0..2', 'CRCCTL', 'CRCLEN', 'CRCPOLY0..1', 'CRCVAL0..3', 'CRCREF0..1', 'ARB', 'LCOWN', 'DBGSEL', 'ODE', 'PCMSK', 'PMCR', 'PMLIM', 'HOSTCTL'])
  + "\n\\noindent CRC unit 1 (\\texttt{0x80} to \\texttt{0x8B}, \\reg{CRC1IN}/\\reg{CRC1ST} at \\texttt{0x2B}) has the bit fields of CRC unit 0.\n")

# ---- instruction table
I = []
def grp(t): I.append(('G', t))
def ins(mn, ops, op, fl, enc, cyc): I.append((mn, ops, op, fl, enc, cyc))
grp('Arithmetic and logic')
for mn, op, fl, e in (('ADD', 'Rd $\\leftarrow$ Rd + Rr', 'Z C N V', '0000 1111'), ('ADC', 'Rd $\\leftarrow$ Rd + Rr + C', 'Z C N V', '0001 1111'), ('SUB', 'Rd $\\leftarrow$ Rd $-$ Rr', 'Z C N V', '0001 1011'),
                      ('SBC', 'Rd $\\leftarrow$ Rd $-$ Rr $-$ C', 'Z C N V', '0000 1011'), ('AND', 'Rd $\\leftarrow$ Rd and Rr', 'Z N V', '0010 0011'), ('OR', 'Rd $\\leftarrow$ Rd or Rr', 'Z N V', '0010 1011'),
                      ('EOR', 'Rd $\\leftarrow$ Rd xor Rr', 'Z N V', '0010 0111'), ('CP', 'Rd $-$ Rr', 'Z C N V', '0001 0111'), ('CPC', 'Rd $-$ Rr $-$ C', 'Z C N V', '0000 0111')):
    ins(mn, 'Rd, Rr', op, fl, e + ' dddd rrrr', '1')
for mn, op, fl, e in (('SUBI', 'Rd $\\leftarrow$ Rd $-$ K', 'Z C N V', '0101'), ('SBCI', 'Rd $\\leftarrow$ Rd $-$ K $-$ C', 'Z C N V', '0100'), ('ANDI', 'Rd $\\leftarrow$ Rd and K', 'Z N V', '0111'),
                      ('ORI', 'Rd $\\leftarrow$ Rd or K', 'Z N V', '0110'), ('CPI', 'Rd $-$ K', 'Z C N V', '0011')):
    ins(mn, 'Rd, K', op, fl, e + ' KKKK dddd KKKK', '1')
for mn, op, fl, e in (('COM', 'Rd $\\leftarrow$ not Rd', 'Z C N V', '0000'), ('NEG', 'Rd $\\leftarrow$ 0 $-$ Rd', 'Z C N V', '0001'), ('INC', 'Rd $\\leftarrow$ Rd + 1', 'Z N V', '0011'), ('DEC', 'Rd $\\leftarrow$ Rd $-$ 1', 'Z N V', '1010'),
                      ('LSR', 'shift right, bit 7 $\\leftarrow$ 0, C $\\leftarrow$ bit 0', 'Z C N V', '0110'), ('ROR', 'shift right, bit 7 $\\leftarrow$ C, C $\\leftarrow$ bit 0', 'Z C N V', '0111'),
                      ('ASR', 'shift right, bit 7 kept, C $\\leftarrow$ bit 0', 'Z C N V', '0101'), ('SWAP', 'exchange the two halves of Rd', '--', '0010')):
    ins(mn, 'Rd', op, fl, '1001 0101 dddd ' + e, '1')
grp('Data transfer')
ins('MOV', 'Rd, Rr', 'Rd $\\leftarrow$ Rr', '--', '0010 1111 dddd rrrr', '1')
ins('LDI', 'Rd, K', 'Rd $\\leftarrow$ K', '--', '1110 KKKK dddd KKKK', '1')
for p, e in (('X', '1001 00s1 dddd 1100'), ('X+', '1001 00s1 dddd 1101'), ('$-$X', '1001 00s1 dddd 1110'), ('Y', '1000 00s1 dddd 1000'), ('Y+', '1001 00s1 dddd 1001'), ('$-$Y', '1001 00s1 dddd 1010'),
             ('Z', '1000 00s1 dddd 0000'), ('Z+', '1001 00s1 dddd 0001'), ('$-$Z', '1001 00s1 dddd 0010')):
    ins('LD', 'Rd, ' + p, 'Rd $\\leftarrow$ (%s)' % p, '--', e.replace('s', '0'), '2 \\textsuperscript{a}')
    ins('ST', p + ', Rr', '(%s) $\\leftarrow$ Rr' % p, '--', e.replace('s', '1').replace('dddd', 'rrrr'), '1 \\textsuperscript{b}')
ins('LDS', 'Rd, k', 'Rd $\\leftarrow$ (k), k = \\texttt{0x40} to \\texttt{0xBF}', '--', '1010 0kkk dddd kkkk', '2')
ins('STS', 'k, Rr', '(k) $\\leftarrow$ Rr', '--', '1010 1kkk rrrr kkkk', '1')
ins('IN', 'Rd, A', 'Rd $\\leftarrow$ I/O(A), A = 0 to 63', '--', '1011 0AA1 dddd AAAA', '1')
ins('OUT', 'A, Rr', 'I/O(A) $\\leftarrow$ Rr', '--', '1011 1AA1 rrrr AAAA', '1')
ins('PUSH', 'Rr', '(SP) $\\leftarrow$ Rr, SP $\\leftarrow$ SP $-$ 1', '--', '1001 0011 rrrr 1111', '1')
ins('POP', 'Rd', 'SP $\\leftarrow$ SP + 1, Rd $\\leftarrow$ (SP)', '--', '1001 0001 dddd 1111', '2')
grp('Bits and flags')
ins('SBI', 'A, b', 'I/O(A) bit b $\\leftarrow$ 1, A = 0 to 31', '--', '1001 1010 AAAA Abbb', '1')
ins('CBI', 'A, b', 'I/O(A) bit b $\\leftarrow$ 0', '--', '1001 1000 AAAA Abbb', '1')
ins('BST', 'Rd, b', 'T $\\leftarrow$ Rd bit b', 'T', '1111 1011 dddd 0bbb', '1')
ins('BLD', 'Rd, b', 'Rd bit b $\\leftarrow$ T', '--', '1111 1001 dddd 0bbb', '1')
ins('BSET', 's', 'flag s $\\leftarrow$ 1 (SEC, SEZ, SEN, SEV, SET, SEI)', 'flag s', '1001 0100 0sss 1000', '1')
ins('BCLR', 's', 'flag s $\\leftarrow$ 0 (CLC, CLZ, CLN, CLV, CLT, CLI)', 'flag s', '1001 0100 1sss 1000', '1')
grp('Jumps, calls and skips')
ins('RJMP', 'k', 'PC $\\leftarrow$ PC + 1 + k, k = $-$2048 to 2047', '--', '1100 kkkk kkkk kkkk', '2')
ins('IJMP', '', 'PC $\\leftarrow$ Z', '--', '1001 0100 0000 1001', '2')
ins('RCALL', 'k', 'push PC + 1; PC $\\leftarrow$ PC + 1 + k', '--', '1101 kkkk kkkk kkkk', '2')
ins('ICALL', '', 'push PC + 1; PC $\\leftarrow$ Z', '--', '1001 0101 0000 1001', '2')
ins('RET', '', 'pop PC', '--', '1001 0101 0000 1000', '3')
ins('RETI', '', 'pop PC, I $\\leftarrow$ 1', 'I', '1001 0101 0001 1000', '3')
ins('BRBS', 's, k', 'if flag s = 1: PC $\\leftarrow$ PC + 1 + k, k = $-$64 to 63', '--', '1111 00kk kkkk ksss', '1 / 2')
ins('BRBC', 's, k', 'if flag s = 0: PC $\\leftarrow$ PC + 1 + k', '--', '1111 01kk kkkk ksss', '1 / 2')
ins('CPSE', 'Rd, Rr', 'skip the next instruction if Rd = Rr', '--', '0001 0011 dddd rrrr', '1 / 2')
ins('SBRC', 'Rr, b', 'skip if Rr bit b = 0', '--', '1111 1101 rrrr 0bbb', '1 / 2')
ins('SBRS', 'Rr, b', 'skip if Rr bit b = 1', '--', '1111 1111 rrrr 0bbb', '1 / 2')
ins('SBIC', 'A, b', 'skip if I/O(A) bit b = 0, A = 0 to 31', '--', '1001 1001 AAAA Abbb', '1 / 2')
ins('SBIS', 'A, b', 'skip if I/O(A) bit b = 1', '--', '1001 1011 AAAA Abbb', '1 / 2')
grp('Control')
ins('NOP', '', 'no operation', '--', '0000 0000 0000 0000', '1')
ins('SLEEP', '', 'wait for the events of the wait mask', '--', '1001 0101 1000 1000', '1')
ins('BREAK', '', 'halt the core for the host link', '--', '1001 0101 1001 1000', '1')
o = ["{\\small\\begin{longtable}{@{}llp{0.36\\linewidth}lll@{}}", "\\caption{Instruction set. Rd, Rr: registers r16 to r31, coded as register number minus 16. K: 8-bit constant. Cycles: clock cycles in which the core is enabled; ``1 / 2'': not taken or not skipped / taken or skipped.}\\label{tab:instr}\\\\",
     "\\toprule", "Mnemonic & Operands & Operation & Flags & Code (bit 15 to 0) & Cycles \\\\", "\\midrule", "\\endfirsthead", "\\toprule", "Mnemonic & Operands & Operation & Flags & Code (bit 15 to 0) & Cycles \\\\", "\\midrule", "\\endhead", "\\bottomrule", "\\endfoot"]
for r in I:
    if r[0] == 'G': o.append("\\multicolumn{6}{@{}l}{\\rule{0pt}{2.6ex}\\textbf{%s}} \\\\" % r[1])
    else: o.append("\\texttt{%s} & %s & %s & %s & \\texttt{%s} & %s \\\\" % r)
o.append("\\end{longtable}}")
w('instr', '\n'.join(o) + '\n')
print('instructions:', sum(1 for r in I if r[0] != 'G'))

# =====================================================================================================
# alpha-lite: one core, unified 4 KB SRAM, pair 0 plus the merged lite cell (rlc_lite) at 0x3F60.
# Tables that are the same on both variants are copied; the others are written from the RTL.
OUT = 'ds_gen/lite'
w('ports', GEN['ports'])
# single-port SRAM: a store to the data memory also refetches the instruction word (measured on rsingle.v)
LITE_CYC = {'STS': '2', 'PUSH': '2', 'RCALL': '3', 'ICALL': '3'}
def lite_cyc(l):
    m = re.match(r'\\texttt\{(\w+)\} & ', l)
    if m and m.group(1) in LITE_CYC:
        c = l.rsplit(' & ', 1)
        l = c[0] + ' & ' + LITE_CYC[m.group(1)] + ' \\\\'
    return l
w('instr', '\n'.join(lite_cyc(l) for l in GEN['instr'].split('\n')))

w('core', "\n\n".join([
    simple_reg('CCP', '0x3C', 'W', '--',
               'Signature for protected writes: writing \\texttt{0xD8} allows the core to write a protected register within the next four instructions'),
    simple_reg('SPL', '0x3D', 'R/W', '\\texttt{0x3F}',
               'Stack pointer, low byte (bits 7 to 0)'),
    regblock('SPH', '0x3E', 'R/W', '\\texttt{0x08}',
             [("\\textbf{Field}", [(4, None), (4, "SP[11:8]")])],
             [("3:0", "SPH", "Stack pointer, high bits (bits 11 to 8). \\reg{SP} resets to \\texttt{0x083F}, the top of the data memory")]),
    GEN['core'].split('\n\n')[-1].replace('R/W, per core', 'R/W'),          # SREG
]))

w('corectl', "\n\n".join([
    regblock('CORECTL', '0x0E', 'R/W', '\\texttt{0x01}',
             [("\\textbf{Field}", [(1,"ID"),(4,None),(1,"WAIT"),(1,None),(1,"EN")])],
             [
                 ("7", "ID", "Number of the core; reads 0. Read only"),
                 ("2", "WAIT", "The core is waiting (wait mask or \\texttt{SLEEP}). Read only; the core itself always reads 0, the host sees the state in the status command"),
                 ("0", "EN", "Core enable. Writing 0 stops the core until the next core reset by the host; host writes to \\reg{CORECTL} are ignored"),
             ]),
    regblock('LOCK', '0x05', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(4,None),(1,"LK3"),(1,"LK2"),(1,"LK1"),(1,"LK0")])],
             [
                 ("3:0", "LK3..LK0", "Four bits that read back as written (\\texttt{SBI}, \\texttt{CBI} or a byte write). With one core a lock is always free, so code that takes and releases locks runs unchanged. Host writes are ignored"),
             ]),
]))

w('mem', "\n\n".join([
    regblock('PMCR', '0x3F58', 'R/W, protected', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"LOCK"),(6,None),(1,"PWE")])],
             [
                 ("7", "LOCK", "Blocks all program writes by the core until the next reset; can be set but not cleared. Host link writes are unaffected"),
                 ("0", "PWE", "Stores by the core to the code addresses \\texttt{0x4000} to \\texttt{0x4FFF} are accepted"),
             ]),
    simple_reg('PMLIM', '0x3F59', 'R/W, protected', '\\texttt{0x00}',
               'Stores through the code addresses to word addresses below $8 \\times \\mathtt{PMLIM}$ (byte addresses below $\\mathtt{0x4000} + 16 \\times \\mathtt{PMLIM}$) are ignored. Stores to the data addresses \\texttt{0x0840} to \\texttt{0x0FFF}, which reach the same SRAM bytes, are not checked (section~\\ref{sec:mem})'),
]))

w('clock', GEN['clock'].replace('cores advance in 1 of every', 'the core advances in 1 of every').replace(
    '"Receive cell supplying the line-cell reference event (0 or 1; reset 0)"'.strip('"'),
    'Receive cell supplying the line-cell reference event: 0 receive cell 0. Value 1 selects the missing receive cell 1 and gives no reference events (reset 0)'))
assert 'missing receive cell 1' in open(OUT + '/clock.tex').read()

w('events', "\n\n".join([
    regblock('IFRL (and IERL, WAITL)', '0x06 (0x22, 0x20)', 'W1C / R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"DLY"),(1,"TRIM"),(1,"MBX"),(1,"OVF"),(1,"OCB"),(1,"OCA"),(1,"CAPT"),(1,"PC")])],
             [
                 ("7", "DLY", "The time base reached the wake-up time. Cleared by writing a new wake-up time to \\reg{DLYL/H}"),
                 ("6", "TRIM", "Trim counter completed a measurement inside the target window. Latched, W1C"),
                 ("5", "MBX", "Host mailbox holds an unread byte from the host. Level, follows \\reg{MBSTAT.RXF}"),
                 ("4", "OVF", "16-bit timer overflow. Latched, W1C"),
                 ("3", "OCB", "Always 0: this variant has no compare value B"),
                 ("2", "OCA", "16-bit timer compare A match. Latched, W1C"),
                 ("1", "CAPT", "16-bit timer input capture. Latched, W1C"),
                 ("0", "PC", "Pin change on an unmasked bidirectional pin (\\reg{PCMSK}). Latched, W1C"),
             ],
             extra="\\noindent{\\footnotesize\\reg{IERL} (\\texttt{0x22}) enables interrupts and \\reg{WAITL} (\\texttt{0x20}) sets the wait mask for the same bit positions; writing \\reg{WAITL} starts the wait.}"),
    regblock('IFRH (and IERH, WAITH)', '0x07 (0x23, 0x21)', 'mixed / R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"SW3"),(1,"SW2"),(1,"SW1"),(1,"SW0"),(1,"LT1"),(1,"LR1"),(1,"LT0"),(1,"LR0")])],
             [
                 ("7:4", "SW3..SW0", "Software flags (R/W; set with \\texttt{SBI}, cleared with \\texttt{CBI})"),
                 ("3:2", "LT1, LR1", "Transmit and receive events of the lite cell (a condition selected in \\reg{LL\\_EVM} is true). Level"),
                 ("1:0", "LT0, LR0", "Events of transmit cell 0 and receive cell 0 (a status bit selected in \\reg{LCEVM} is set). Level"),
             ],
             extra="\\noindent{\\footnotesize\\reg{IERH} (\\texttt{0x23}) and \\reg{WAITH} (\\texttt{0x21}) use the same bit positions.}"),
    simple_reg('DLYL, DLYH', '0x24, 0x25', 'R / W', '\\texttt{0x00}',
               "Read returns the 16-bit free-running peripheral time base. Write sets the wake-up time and clears \\reg{IFRL.DLY}"),
]))

tparts = GEN['timer'].split('\n\n')
w('timer', "\n\n".join(tparts[:3] + [
    regblock('TCAP', '0x3F31', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"CEDGE"),(2,"CSRC"),(2,None),(3,"CPIN")])],
             [
                 ("7", "CEDGE", "Pin capture edge when \\reg{CSRC} = 0: 0 rising edge, 1 falling edge"),
                 ("6:5", "CSRC", "Capture source: 0 bidirectional pin \\reg{CPIN}, 1 accepted edge of receive cell 0, 2 reference event of receive cell 0, 3 off"),
                 ("2:0", "CPIN", "Bidirectional pin (0 to 7) when \\reg{CSRC} = 0; not used otherwise"),
             ]),
    simple_reg('OCRAL, OCRAH', '0x3F32, 0x3F33', 'R/W', '\\texttt{0x00}',
               '16-bit compare register. Matching \\reg{TCNT} sets \\reg{IFRL.OCA}; with \\reg{TCR.CTC} the count restarts at 0. \\texttt{0x3F34} and \\texttt{0x3F35} (compare B on the two-core variant) read 0'),
]))

w('pwm', "\n\n".join(GEN['pwm'].split('\n\n')[:1] + [
    simple_reg('PWMTOP', '0x3F39', 'R/W', '\\texttt{0x00}',
               'Common period minus one: the counter restarts at 0 after it has reached \\reg{PWMTOP} (period = $\\mathtt{PWMTOP}+1$ ticks). A counter above a newly written, smaller value restarts at the next tick'),
    simple_reg('PWM0..PWM2', '0x3F3A--3C', 'R/W', '\\texttt{0x00}',
               'High time of channels 0 to 2 in ticks (output is high while counter $<$ \\reg{PWMn}). Not buffered: a write takes effect in the current period'),
]))

w('crc', crc_cards(False))

hparts = GEN['host'].replace('the last byte written by a core', 'the last byte written by the core').split('\n\n')
w('host', "\n\n".join(hparts[:3] + [
    regblock('DBGSEL', '0x3F52', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"EN"),(3,None),(4,"SEL")])],
             [
                 ("7", "EN", "Enables routing the selected internal debug signal to pin \\reg{DBG} (\\texttt{uo\\_out[2]}, one clock cycle latency)"),
                 ("3:0", "SEL", "Debug signal: 0 sample point R0, 2 TX bit T0, 4 accepted edge R0, 6 ref event R0, 8 core enable, 10 \\texttt{bus\\_hold} (core held for an SRAM refetch), 11 peripheral CKE, 12 core CKE, 13 trim measurement active, 14 valid measurement, 15 synchronised relaxation oscillator; 1, 3, 5, 7 and 9 (second cell or core of the two-core variant) give 0"),
             ]),
]))

# the lite cell (rlc_lite in rlinecells.v)
w('litecell', "\n\n".join([
    regblock('LR1STAT', '0x10', 'mixed', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"RXF"),(1,"FERR"),(3,None),(1,"OVR"),(1,"BUSY"),(1,None)])],
             [
                 ("7", "RXF", "Level: the receive queue holds one or two bytes"),
                 ("6", "FERR", "Latched: a UART stop bit was low. Cleared by writing 1"),
                 ("2", "OVR", "Latched: a byte was lost because both queue places were full. Cleared by writing 1"),
                 ("1", "BUSY", "Level: the receiver is inside a UART frame, or (\\reg{SPIEN} = 1) a transfer is running"),
             ]),
    simple_reg('LR1DATA', '0x11', 'R', '--',
               'Oldest received byte; reading removes it. In SPI mode the \\reg{LL\\_LEN} received bits are right-aligned'),
    regblock('LT1STAT', '0x12', 'R', '\\texttt{0x40}',
             [("\\textbf{Field}", [(1,None),(1,"TXE"),(1,"BUSY"),(5,None)])],
             [
                 ("6", "TXE", "Level: the frame buffer is empty; set again when the frame moves to the shift register"),
                 ("5", "BUSY", "Level: a frame is being sent"),
             ]),
    simple_reg('LT1DATA', '0x13', 'W', '--',
               'Frame to transmit. A write while \\reg{TXE} = 0 is ignored. In SPI mode the frame length \\reg{LL\\_LEN} is stored with the byte'),
    regblock('LL\\_CTRL', '0x3F60', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"TXEN"),(1,"RXEN"),(1,"CMP"),(1,"LSBF"),(1,"IDLE"),(3,"PRE")])],
             [
                 ("7", "TXEN", "Transmitter enable. Claims the output pin \\reg{OUTSEL} (and with \\reg{SPIEN} the clock pin \\reg{CLKSEL}) and drives the \\reg{IDLE} level between frames. Clearing it stops a frame and empties the buffer"),
                 ("6", "RXEN", "Receiver enable. Clearing it empties the queue and clears \\reg{FERR} and \\reg{OVR}"),
                 ("5", "CMP", "Compare mode (pulse-width code, WS2812): each bit is high for \\reg{LL\\_A} (one) or \\reg{LL\\_C} (zero) time units of a bit of \\reg{LL\\_B} units; no start and stop bits, frames follow without a gap"),
                 ("4", "LSBF", "Least significant bit first (UART: 1)"),
                 ("3", "IDLE", "Output level while idle. A UART stop bit has this level and the start bit the inverse (UART: 1, WS2812: 0)"),
                 ("2:0", "PRE", "Time unit: $2^{\\mathtt{PRE}}$ peripheral clock cycles (1 to 128)"),
             ]),
    regblock('LL\\_PIN', '0x3F61', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(3,"OUTSEL"),(1,"INV"),(3,"INSEL"),(1,None)])],
             [
                 ("7:5", "OUTSEL", "Pin of the data output (P0 to P7)"),
                 ("4", "INV", "Inverts the receive input"),
                 ("3:1", "INSEL", "Pin of the receive input (P0 to P7)"),
             ]),
    simple_reg('LL\\_B, LL\\_A, LL\\_C', '0x3F62, 0x3F63, 0x3F64', 'R/W', '\\texttt{0x00}',
               '\\reg{LL\\_B}: bit time in time units, 1 to 256 (0 = 256); in SPI mode half the clock period. \\reg{LL\\_A}, \\reg{LL\\_C}: in compare mode the high time of a one and of a zero bit in time units (0 = 256)'),
    regblock('LL\\_EVM', '0x3F65', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(1,"TXE"),(1,"IDLE"),(3,None),(1,"RXF"),(1,"FERR"),(1,"OVR")])],
             [
                 ("7:6", "TXE, IDLE", "Event \\reg{LT1} while the frame buffer is empty, or while the transmitter is not busy"),
                 ("2:0", "RXF, FERR, OVR", "Event \\reg{LR1} while the corresponding bit of \\reg{LR1STAT} is set"),
             ]),
    regblock('LL\\_SPI', '0x3F66', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(3,"CLKSEL"),(1,"SPIEN"),(1,"CPOL"),(1,"CPHA"),(1,"OEM\\_DDR"),(1,None)])],
             [
                 ("7:5", "CLKSEL", "Pin of the clock output in SPI mode (P0 to P7)"),
                 ("4", "SPIEN", "Synchronous master mode (SPI, SWD, JTAG): each frame of \\reg{LL\\_LEN} bits is sent with a clock, and with \\reg{RXEN} one bit is received per clock"),
                 ("3", "CPOL", "Clock level while idle"),
                 ("2", "CPHA", "0: data changes at the start of a bit and is sampled at the first clock edge; 1: the first clock edge is at the start of the bit and data is sampled at the second"),
                 ("1", "OEM\\_DDR", "With \\reg{SPIEN}: the data output is driven only while its bit in \\reg{DDR} is set (turn-around of SWDIO, three-wire SPI)"),
             ]),
    regblock('LL\\_LEN', '0x3F67', 'R/W', '\\texttt{0x00}',
             [("\\textbf{Field}", [(5,None),(3,"LEN")])],
             [
                 ("2:0", "LEN", "Bits per SPI frame, 1 to 7; 0 gives 8. Stored with each write to \\reg{LT1DATA}, so frames of different lengths can be queued. Most significant bit first sends bits \\reg{LEN}$-$1 to 0"),
             ]),
]))

# appendix: fast I/O tier without the per-core column
ftl = GEN['app_fast'].replace('\\begin{tabularx}{\\linewidth}{@{}lllllL@{}}', '\\begin{tabularx}{\\linewidth}{@{}llllL@{}}')
LITE_FAST = {'LOCK': 'Four lock bits; with one core a lock is always free',
             'CORECTL': 'Core enable and wait state',
             'IFRH': 'Event flags, high byte',
             'LR1STAT': 'Lite cell: receive status', 'LR1DATA': 'Lite cell: oldest received byte; reading removes it',
             'LT1STAT': 'Lite cell: transmit status', 'LT1DATA': 'Lite cell: frame to transmit',
             'DLYL': 'Read: time base, low byte. Write: wake-up time, low byte; sets the time and clears \\reg{DLY}'}
def ftrow(l):
    c = [x.strip() for x in re.split(r'\s*&\s*', l.rstrip().rstrip('\\').rstrip())]
    if len(c) != 6: return l
    nm = re.findall(r'\\reg\{(\w+)\}', c[1])
    if nm and nm[0] in LITE_FAST: c[5] = LITE_FAST[nm[0]]
    if c[1] == '\\reg{SPH}': c[3] = '\\texttt{0x08}'
    del c[4]
    return ' & '.join(c) + ' \\\\'
ftl = '\n'.join(ftrow(l) for l in ftl.split('\n') if '\\reg{CRC1IN}' not in l).replace('36 of 64 are used', '35 of 64 are used')
w('app_fast', ftl)

# appendix: configuration page
LITECFG = {
 'timer': cfg('timer', 'TCR', 'TCAP', 'OCRAL', 'OCRAH'),
 'pwm':   cfg('pwm'),
 'crc':   [('0x3F40', 'CRCCTL', 'R/W', '\\texttt{0x00}', 'Enable, shift direction, bit source'), ('0x3F41', 'CRCLEN', 'R/W', '\\texttt{0x00}', 'Fixed Ethernet CRC-32, width of the CRC minus one'),
           ('0x3F42--43', 'CRCPOLY0..1', 'R/W', '\\texttt{0x00}', 'Polynomial, low byte first'), ('0x3F46--49', 'CRCVAL0..3', 'R/W', '\\texttt{0x00}', 'CRC value, low byte first'),
           ('0x3F4A--4B', 'CRCREF0..1', 'R/W', '\\texttt{0x00}', 'Reference value, low byte first')],
 'sys':   [r for r in CFG['sys'] if r[1] not in ('ARB', 'LCOWN')],
}
LITECFG['sys'] = [(a, n, acc, rst, 'Write enable and lock of the code area' if n == 'PMCR' else 'Write-protected part of the code area' if n == 'PMLIM' else fn)
                  for a, n, acc, rst, fn in LITECFG['sys']]
ap = ap[:12]
lcblock(0x3F00, 'Receive cell 0', 'R'); ap.append('\\midrule'); lcblock(0x3F10, 'Transmit cell 0', 'T'); ap.append('\\midrule')
for blk in ('clock', 'timer', 'pwm', 'crc', 'sys'):
    for a, n, acc, rst, fn in (CFG[blk] if blk == 'clock' else LITECFG[blk]):
        if blk == 'sys' and n == 'PMCR':
            ap.append('\\midrule')
        ap.append("\\texttt{%s} & \\texttt{%s} & %s & %s & %s \\\\" % (a, n.replace('_', '\\_'), acc, rst, fn))
    ap.append('\\midrule')
for i, (n, fn) in enumerate((('LL_CTRL', 'Enables, compare mode, bit order, idle level, prescaler'), ('LL_PIN', 'Output pin, input inversion, input pin'),
                             ('LL_B', 'Bit time'), ('LL_A', 'High time of a one (compare mode)'), ('LL_C', 'High time of a zero (compare mode)'),
                             ('LL_EVM', 'Event selection'), ('LL_SPI', 'Clock pin and SPI mode'), ('LL_LEN', 'Bits per SPI frame'))):
    ap.append("\\texttt{0x%04X} & \\texttt{%s} & R/W & \\texttt{0x00} & Lite cell: %s, section~\\ref{sec:lite} \\\\" % (0x3F60 + i, n.replace('_', '\\_'), fn))
ap.append("\\end{longtable}")
w('app_cfg', '\n'.join(ap) + '\n')

# appendix: bit tables
def bitrow(name, addr, spans):
    cells = []
    for s_, t in spans:
        inner = RSV if t is None else "\\texttt{%s}" % t
        cells.append(inner if s_ == 1 else "\\multicolumn{%d}{c|}{%s}" % (s_, inner))
    return "\\texttt{%s} & \\texttt{%s} & %s \\\\ \\hline" % (name, addr, ' & '.join(cells))
lb = dict(bits)
lb.update({
 'LOCK':     bitrow('LOCK', '0x05', [(4, None), (1, 'LK3'), (1, 'LK2'), (1, 'LK1'), (1, 'LK0')]),
 'LR0STAT':  bits['LRnSTAT'].replace('\\texttt{LRnSTAT} & \\texttt{0x08, 0x10}', '\\texttt{LR0STAT} & \\texttt{0x08}'),
 'LT0STAT':  bits['LTnSTAT'].replace('\\texttt{LTnSTAT} & \\texttt{0x0A, 0x12}', '\\texttt{LT0STAT} & \\texttt{0x0A}'),
 'LR1STAT':  bitrow('LR1STAT', '0x10', [(1, 'RXF'), (1, 'FERR'), (3, None), (1, 'OVR'), (1, 'BUSY'), (1, None)]),
 'LT1STAT':  bitrow('LT1STAT', '0x12', [(1, None), (1, 'TXE'), (1, 'BUSY'), (5, None)]),
 'CORECTL':  bitrow('CORECTL', '0x0E', [(1, 'ID'), (4, None), (1, 'WAIT'), (1, None), (1, 'EN')]),
 'CRCCTL':   bitrow('CRCCTL', '0x40', [(1, 'EN'), (1, 'RIGHT'), (3, 'CSRC'), (1, None), (1, 'BUSY'), (1, None)]),
 'CRCLEN':   bitrow('CRCLEN', '0x41', [(3, None), (1, 'ETH32'), (4, 'width minus one')]),
 'CRCPOLY0..1': bitrow('CRCPOLY0..1', '0x42-43', [(8, 'polynomial, 16 bits')]),
 'CRCREF0..1':  bitrow('CRCREF0..1', '0x4A-4B', [(8, 'reference value, 16 bits')]),
 'PMCR':     bitrow('PMCR', '0x58', [(1, 'LOCK'), (6, None), (1, 'PWE')]),
 'LL_CTRL':  bitrow('LL\\_CTRL', '0x60', [(1, 'TXEN'), (1, 'RXEN'), (1, 'CMP'), (1, 'LSBF'), (1, 'IDLE'), (3, 'PRE')]),
 'LL_PIN':   bitrow('LL\\_PIN', '0x61', [(3, 'OUTSEL'), (1, 'INV'), (3, 'INSEL'), (1, None)]),
 'LL_B..C':  bitrow('LL\\_B, A, C', '0x62-64', [(8, 'bit time, high times')]),
 'LL_EVM':   bitrow('LL\\_EVM', '0x65', [(1, 'TXE'), (1, 'IDLE'), (3, None), (1, 'RXF'), (1, 'FERR'), (1, 'OVR')]),
 'LL_SPI':   bitrow('LL\\_SPI', '0x66', [(3, 'CLKSEL'), (1, 'SPIEN'), (1, 'CPOL'), (1, 'CPHA'), (1, 'OEM\\_DDR'), (1, None)]),
 'LL_LEN':   bitrow('LL\\_LEN', '0x67', [(5, None), (3, 'LEN')]),
})
w('app_bits', "\\paragraph{Fast I/O registers.}\n\n" + bittab(['LOCK', 'IFRL', 'IFRH', 'LR0STAT', 'LT0STAT', 'LR1STAT', 'LT1STAT', 'MBSTAT', 'CORECTL', 'CLKSTAT', 'SREG', 'PINB', 'PORTC'], src=lb)
  + "\n\\paragraph{Configuration page} (addresses are offsets from \\texttt{0x3F00}).\n\n" + bittab(['CLKCTL', 'OSCTRIM', 'CLKCDIV', 'CLKPDIV', 'TRINT', 'TRCNTL/H', 'TRTGTL/H', 'TRWIN', 'CLKOUT', 'TCR', 'TCAP', 'OCRAL/H', 'PWMC', 'PWMTOP', 'PWM0..2', 'CRCCTL', 'CRCLEN', 'CRCPOLY0..1', 'CRCVAL0..3', 'CRCREF0..1', 'DBGSEL', 'ODE', 'PCMSK', 'PMCR', 'PMLIM', 'HOSTCTL', 'LL_CTRL', 'LL_PIN', 'LL_B..C', 'LL_EVM', 'LL_SPI', 'LL_LEN'], src=lb))
print('alpha-lite tables written')
