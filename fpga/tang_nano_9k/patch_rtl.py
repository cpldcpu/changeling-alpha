#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Copy the alpha-lite RTL to a build directory and apply the two FPGA-only changes.

The tapeout sources are never modified. Each replacement must match exactly once, otherwise the script
stops (so a changed RTL file cannot silently build a different design).

  rlinecells.v  rlc_reg: gated clock (latch + AND) -> clock enable on the flop. Same behaviour:
                the gate samples `we` while clk is low, so the register loads on the edge where we=1.
  rclock.v      rclk_src: system clock = clk_ext directly instead of gext | gosc. The oscillator macro
                does not exist on the FPGA (rpe_osc_stub), the strap must select the external clock.
"""
import pathlib, sys

PATCHES = {
    "rlinecells.v": [(
"""    wire gclk;
    reg [7:0] r;
    rlc_cg cg (.clk(clk), .en(we), .gclk(gclk));
    always @(posedge gclk or negedge rst_n)
        if (!rst_n) r <= RST; else r <= d & MASK;
""",
"""    reg [7:0] r;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) r <= RST; else if (we) r <= d & MASK;
""")],
    "rclock.v": [(
"    rlc_cg g_sys (.clk(clk_pre), .en(run), .gclk(clk));\n",
"    assign clk = clk_ext;\n")],
}

def main(src, dst):
    src, dst = pathlib.Path(src), pathlib.Path(dst)
    dst.mkdir(parents=True, exist_ok=True)
    for f in sorted(src.glob("*.v")):
        text = f.read_text()
        for old, new in PATCHES.get(f.name, []):
            if text.count(old) != 1:
                sys.exit(f"patch_rtl: expected one match in {f.name}, found {text.count(old)}")
            text = text.replace(old, new)
        (dst / f.name).write_text(text)

if __name__ == "__main__":
    main(*sys.argv[1:3])
