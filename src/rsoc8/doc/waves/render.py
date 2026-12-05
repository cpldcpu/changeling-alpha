#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Renders the WaveDrom timing diagrams (*.json in this directory) to PDF for the datasheet.
wave_1..5.json come from simulation (test/tests/gen_waves.py); wave_*_*.json are drawn by hand.
Needs node with the pinned wavedrom package (npm install in this directory) and cairosvg.
The text size is set from the width of each diagram so that all diagrams print with the same text size
when they are scaled to the text width of the datasheet.
Usage: python3 render.py [file.json ...]   (default: all)"""
import glob, os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
CLI = os.path.join(HERE, 'node_modules', 'wavedrom', 'bin', 'cli.js')
TEXTWIDTH = 455.0      # pt, text width of the datasheet (160 mm)
PRINT_PT = 6.5         # printed text size in pt
WD_FONT = 14.67        # px, WaveDrom's own text size (11pt), used for its layout
PAD = 16               # px added on the right for the last tick number
# datasheet palette: accent for lane names and arrows, fillB / fillA / fillC for data bricks 3 / 4 / 5
COLOURS = {'#0041c4': '#1D5C8A', '#ffffb4': '#F3EDE2', '#ffe0b9': '#E6EEF5', '#b9e0ff': '#E8F1E6'}

def render(js):
    base = js[:-5]
    svg = subprocess.run(['node', CLI, '-i', js], check=True, capture_output=True, text=True).stdout
    for a, b in COLOURS.items(): svg = svg.replace(a, b)
    svg = svg.replace('font-family:Helvetica', 'font-family:Helvetica,Arial,sans-serif')
    w0 = float(re.search(r'width="([\d.]+)" viewBox', svg).group(1))
    xg = float(re.search(r'translate\(([\d.]+),0\.5\)" id="lanes_0"', svg).group(1))
    # text size and the wider name column depend on each other: two rounds are enough
    px = WD_FONT
    for _ in range(3):
        dx = (xg - 10) * (px / WD_FONT - 1)
        px = max(WD_FONT, PRINT_PT * (w0 + dx + PAD) / TEXTWIDTH)
    k = px / WD_FONT
    svg = re.sub(r'text\{font-size:\d+pt', 'text{font-size:%.1fpx' % px, svg, count=1)
    # arrow labels: WaveDrom writes them at 11px with a white box behind them
    def lab(m):
        x, y, w, h, fs = (float(v) for v in m.groups())
        return ('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" style="fill:white;"/><text text-anchor="middle" y="%.1f" style="font-size:%.1fpx;">'
                % (x * k * 1.3, y * k * 1.3, w * k * 1.3, h * k * 1.3, 3 * k * 1.3, fs * k * 1.3))
    svg = re.sub(r'<rect x="([-\d.]+)" y="([-\d.]+)" width="([\d.]+)" height="([\d.]+)" style="fill:white;"/><text text-anchor="middle" y="3" style="font-size:([\d.]+)px;">', lab, svg)
    # wider name column on the left, room for the last tick number on the right
    svg = svg.replace('translate(%g,0.5)" id="lanes_0"' % xg, 'translate(%.1f,0.5)" id="lanes_0"' % (xg + dx), 1)
    w = w0 + dx + PAD
    svg = re.sub(r'width="%g" viewBox="0 0 %g ' % (w0, w0), 'width="%.1f" viewBox="0 0 %.1f ' % (w, w), svg, count=1)
    svg = re.sub(r'<rect width="%g" height' % w0, '<rect width="%.1f" height' % w, svg, count=1)
    # grid: in long diagrams (one column per clock cycle) only every tenth line, at the tick numbers
    marks = re.findall(r'<line id="gmark_(\d+)_0"[^>]*/>', svg)
    if len(marks) > 40:
        svg = re.sub(r'<line id="gmark_(\d+)_0"[^>]*/>', lambda m: m.group(0) if int(m.group(1)) % 10 == 0 else '', svg)
    open(base + '.svg', 'w').write(svg)
    subprocess.run(['cairosvg', base + '.svg', '-o', base + '.pdf'], check=True)
    print('%s.pdf  text %.1f px' % (os.path.basename(base), px))

if __name__ == '__main__':
    if not os.path.exists(CLI): sys.exit('wavedrom missing: run "npm install" in ' + HERE)
    for js in (sys.argv[1:] or sorted(glob.glob(os.path.join(HERE, '*.json')))):
        if os.path.basename(js) != 'package.json': render(os.path.abspath(js))
