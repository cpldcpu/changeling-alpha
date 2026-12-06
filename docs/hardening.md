# Physical Hardening, Floorplan, and LibreLane Flow

Reference notes for Tiny Tapeout physical hardening of Changeling-alpha-lite (`ihp-sg13cmos5l`, `tt_um_cpldcpu_changeling_alpha`, `4x4` tile footprint on branch `alpha-lite`; earlier `8x4` dual-core `integration` history is preserved in Section 3 below).

- Clock macro verification & GDS status: [analog/HANDOVER.md](../analog/HANDOVER.md)
- Digital verification & formal proof summary: [test/report/rpe_verification.pdf](../test/report/rpe_verification.pdf)

## 1. Hardening Setup (`alpha-lite`, `4x4`)

| Parameter | Value |
|---|---|
| Process, library | `ihp-sg13cmos5l`, `sg13cmos5l_stdcell`; LibreLane `3.1.0.dev8` (`openroad 26Q4`), IHP PDK `e73adb4045731ddec21634146d536380057f6a26` |
| Area | `4x4` tiles, die `854.40 x 710.64 µm` |
| Macros | One `RM_IHPSG13_1P_1024x32_c2_bm_bist` unified SRAM (`416.64 x 336.46 µm`, placed at `[25.84, 3.78]`, orientation `FS`); `rpe_clk_analog` (`171.50 x 137.00 µm`, placed at `[660.64, 3.78]`, orientation `N`) |
| Routing layers | `Metal2` to `Metal4` (`Metal3` is the only horizontal routing layer above `Metal1`) |
| Clocking & timing | `60 MHz` (`16.67 ns`). Peripherals and line cells run every cycle; the core runs every second cycle after reset (`CLKCDIV = 1`, 30 MHz core). Second clock `clk_osc` at `rpe_clk_analog`, async to `clk`; `clk_slow` is a third, asynchronous clock (low-frequency wake timer, stop mode); false paths on the oscillator enables and `trim[7:0]`. A library clock gate (`sg13cmos5l_lgcp_1`, `g_sys` in `rclk_src`) follows `u_clk_or`; its enable comes from `STOP`/`sleep_ok` and the always-on wake logic. In `rclock.v`, `u_clk_or` instantiates `sg13cmos5l_or2_2` under `IHP_CELLS` so CTS does not split `clk_osc`/`clk` into redundant `inv_1` leaf inverters. |
| Constraints | [`src/timing.sdc`](../src/timing.sdc): above 40 MHz (`CLOCK_PERIOD < 25`), gives two cycles from the `1` SRAM macro and `42` core/injection flip-flops (`core0.state`, `core0.ir`, `jst`, `jmode`, `jword`, `pm_half`); `24` flip-flops excluded (`tx_next[7:0]`, `tx_hold[7:0]`, `core0.dq[7:0]`). |
| Flow settings | [`src/config.json`](../src/config.json): `DEFAULT_CORNER: nom_slow_1p08V_125C`, `PL_TARGET_DENSITY_PCT: 45`, `PL_TIMING_DRIVEN: true`, `GRT_ADJUSTMENT: 0.25`, `GRT_OVERFLOW_ITERS: 100`, `Metal4` `ROUTING_OBSTRUCTIONS` over both macros, setup margin `1.0 ns`, hold margin `0.15 ns` (post-CTS) / `0.35 ns` (post-GRT), max wire length `300 µm` in repair steps, calibrated `LAYERS_RC`, `RUN_IRDROP_REPORT: false`. |

## 2. Floorplan & Metal3/Metal4 Routing Notes

- `Metal3` is the only horizontal routing layer (`Metal2` and `Metal4` are vertical).
- Placing the unified `1024x32` SRAM macro (`FS`, pins facing north) on the bottom-left (`x = 25.84..442.48`) and `rpe_clk_analog` (`N`, pins facing west) on the bottom-right (`x = 660.64..832.14`) leaves a clear central stdcell channel (`x = 442.48..660.64`, bottom to top) plus the upper half of the die directly under the top-edge signal pins.
- **Macro `Metal4` routing obstructions (`ROUTING_OBSTRUCTIONS`):** The macro LEFs block `Metal1`–`Metal3` but leave gaps on `Metal4`. Without explicit `Metal4` routing obstructions (`[25.84, 3.78, 442.48, 340.24]` and `[660.64, 3.78, 832.14, 140.78]`), detailed routing drops `Metal4` signal tracks between the vertical `VPWR`/`VGND` PDN stripes over the SRAM (`PSM-0043` shorts).
- **`RUN_IRDROP_REPORT: false`:** LibreLane `3.1.0.dev8`'s OpenROAD PSM checker flags `VPWR` stripes crossing the `1024x32` SRAM LEF's `Metal4` `OBS` bridge between `VDD!` and `VDDARRAY!` as `PSM-0043` false positives. The actual GDS connects both rails via [`librelane_plugin_sram_pdn.py`](../librelane_plugin_sram_pdn.py) with `0` LVS errors.
- **Hold margin under `3.1.0.dev8` + calibrated `LAYERS_RC`:** `LAYERS_RC` intentionally overestimates wire capacitance (~3.2× LEF) for slow-corner setup closure. On fast-corner hold (`nom_fast_1p32V_m40C`), post-RCX extraction shifts paths with high capture-clock skew (such as `was_ldf1 -> SRAM A_BM[*]`) down by `~250 ps` relative to GRT estimates, so `GRT_RESIZER_HOLD_SLACK_MARGIN: 0.35` is required to close fast-corner hold cleanly.

## 3. Hardening Run History

Setup and hold slack values are post-extraction (`OpenROAD.RCX` + multi-corner `STAPostPNR`).

### `alpha-lite` (`4x4`, single `1024x32` SRAM + `rpe_clk_analog`)

| Commit / Run | Change | Result |
|---|---|---|
| `0eb1d8e` / `bff144f` | Initial `4x4` `alpha-lite` (`30 MHz` single-cycle) | **Pass:** `gds`, `precheck`, `gl_test`, `viewer`, and regressions pass |
| `bd28312` (`46837111607`) | Target `60 MHz` with `CLKCDIV=1` half-rate core + `timing.sdc` (`1` SRAM / `24` / `42` FFs) | **Pass:** all 4 CI workflows green |
| `8d8cac5`..`27ae35a` | Added fixed Ethernet CRC-32 to `rtimers.v`; fixed `Metal3` clock-OR congestion (`sg13cmos5l_or2_2`), `Metal4` macro `ROUTING_OBSTRUCTIONS`, `IRDropReport` false positive, while CI bumped `ttihp27a` to LibreLane `3.1.0.dev8` + PDK `e73adb40` | Reached 0 DRC/LVS/setup; failed `nom_fast_1p32V_m40C` hold (`-0.0508 ns` on `was_ldf1 -> SRAM A_BM[16]`) |
| `5c7da0c` | Raised `GRT_RESIZER_HOLD_SLACK_MARGIN` to `0.35` (verified locally & CI on `3.1.0.dev8` + PDK `e73adb40`) | **Pass:** 0 DRC/LVS, stdcell util `56.94%`, setup slow `+4.45 ns` / typ `+5.69 ns` / fast `+5.41 ns`, hold fast `+0.102 ns` / typ `+0.287 ns` / slow `+0.579 ns`, all 7 CI checks green |
| `alpha_lite_lc2` | Line Cell extensions (`HDX`, `CSKIP`, RX `SS`, `EOPJ`, double-buffered `LEN`/`NOSTUFF`, `MON`/`ABRT`/`ARB`), `rlc_lite` SPI/SWD/JTAG master (`LL_SPI`/`LL_LEN`/2-byte RX queue), and 2-bit/step `CRCIN` | **Pass:** 0 lint/DRC/LVS/antenna (`6` diodes), stdcell util `60.27%` (`16,486` cells, `1,605` FFs, `260,962 um^2`), setup slow `+3.124 ns` / typ `+5.400 ns` / fast `+5.213 ns`, hold fast `+0.092 ns` / typ `+0.266 ns` / slow `+0.538 ns`, GL sim `6/6 PASS` |
| Pending (`alpha-lite` + Stop mode) | Added Stop mode (`g_sys` ICG, `rclk_lf` on `clk_slow`, `WKOW`/`ow_active` hold, and `clk_slow` transition constraints) | RTL regressions pass; needs a fresh `4x4` GDS hardening run for final signoff |

### Earlier `integration` Baseline (`8x4`, three `1024x16` SRAMs + `rpe_clk_analog`)

| Run | Commit / Change | Result |
|---|---|---|
| 1–F (`45008538404`..`45069729945`) | Initial `8x4` floorplan bring-up, two-cycle `timing.sdc`, slow default corner, post-GRT repair | Iterated macro placement and two-cycle constraints until setup closed pre-GRT |
| `45510873906` | Clock macro `rpe_clk_analog` integrated (`c7f1d06`) | **Pass:** slow `+1.75 ns`, typ `+5.38 ns`, fast `+5.19 ns`, overflow `0`, WL `1.32 m` |
| `45905736124` | Three `1024x16` SRAMs side-by-side (`cca98f4`) | **Pass** (`2h 37m`): slow `+2.76 ns`, typ `+5.62 ns`, fast `+5.36 ns`, hold `+0.15 ns`, 0 DRC/LVS, `28,251` cells, WL `1.37 m` |
| `46205821333` | Draft 0.38 RTL: 1-wire auto-baud UART host link + `HOSTCTL` (`35781d2`) | **Pass:** `gds`, `precheck`, `gl_test`, and `viewer` all pass |

### Pending: `alpha` with 4 KB data memory and two CRC units (not hardened yet)

The dual-core RTL now has a 4 KB shared data memory (one `RM_IHPSG13_1P_1024x32_c2_bm_bist`, the macro of `alpha-lite`,
in place of the third `1024x16`) and two CRC units of the `alpha-lite` type in `rtimers.v`. RTL regressions pass; the
`8x4` flow has not been run with this RTL. `variants/alpha/config.json` places the macros at `x = 520.40` (`m_code0`),
`767.68` (`m_data`, `1024x32`) and `1194.80` (`m_code1`), all on the `3.36 + n x 11.24 um` grid with `10.48 um` gaps, and
takes over two settings that `alpha-lite` needed for the `1024x32` macro: a `Metal4` routing obstruction over it and
`RUN_IRDROP_REPORT = false` (PSM-0043 false shorts). Yosys with the SG13CMOS5L cells (`syn/syn_top.ys` flow): `rtimers` `31,346 -> 39,634 um^2` (`+26 %`, `+54` flip-flops),
whole chip logic `233,752 -> 242,984 um^2` (`+3.9 %`, `2,173 -> 2,228` flip-flops); the macro row grows by `180 um`. Local LibreLane CTS + post-CTS STA on `alpha` (`review_cts`, including Stop mode `g_sys` + `clk_slow` + `ow_active`) closed `nom_slow_1p08V_125C` cleanly with `0` setup violations (`+1.056 ns`, `fmax 64.04 MHz`, `clk_slow` skew `0.062 ns`) and `0` hold violations (`+0.321 ns`); full routing, RCX extraction, DRC, and LVS remain to be run.

## 4. Open Technical Items & Timing Boundaries

1. **Formal exception scope ([`test/formal/`](../test/formal/)):** Proved for core dividers `2..4` on `rdual.v` + `rcore8d.v` (dual-core `alpha`). Not separately re-run on `rsingle.v`, nor proved on `rhost.v`, `rclock.v`, dividers `> 4`, or SDF-annotated post-layout timing.
2. **Core divider 1 (`CLKCDIV = 0`):** Core paths are not covered by 60 MHz STA above `30 MHz` core clock; nothing in hardware prevents setting divider 1.
3. **Max ring frequency:** `rpe_clk_analog` reaches `70.5 MHz` typical (`81.7 MHz` fast corner) at `OSCTRIM = 255`, above the `60 MHz` digital timing target; nothing in hardware caps `OSCTRIM`.
4. **Slow clock sleep / relax accuracy:** There is no slow-clock sleep mode in digital logic. Relaxation oscillator spans `83.6..115.4 kHz` across extracted PVT corners (`97.60 ± 5.62 kHz` 40-seed MC in [`analog/results/clk_macro_mc.csv`](../analog/results/clk_macro_mc.csv)) and requires per-chip calibration against an external reference for accurate timing.
5. **Unimplemented line-cell extensions:** Specification sections C1–C6 (and planned verification extensions in [`test/report/verification_plan.md`](../test/report/verification_plan.md)) remain deferred. Dual-core `alpha` Yosys synthesis with the same Line Cell extensions (`alpha_lc2_syn`) measures `19,997` cells (`2,203` FFs, `+122` FFs) and `291,755 um^2`.

## 5. Local Hardening & Gate-Level Verification Flow

Follows [`.github/workflows/gds.yaml`](../.github/workflows/gds.yaml) (`TinyTapeout/tt-gds-action@ttihp27a`):

```sh
git clone -b alpha-lite https://github.com/cpldcpu/changeling-alpha
cd changeling-alpha
git clone https://github.com/TinyTapeout/tt-support-tools tt
python3.11 -m venv venv && . venv/bin/activate
pip install -r tt/requirements.txt
pip install librelane==3.1.0.dev8
# Or via Nix (provides openroad 26Q4, yosys 0.70, klayout 0.30.13, iverilog 13.0, ciel 3.3.0):
# nix profile add github:librelane/librelane/3.1.0.dev8
# ciel enable --pdk-family ihp-sg13 e73adb4045731ddec21634146d536380057f6a26
./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l
PYTHONPATH=. ./tt/tt_tool.py --harden --no-docker --pdk ihp-sg13cmos5l
```

- Output directory: `runs/wokwi/` (timing: `*-openroad-stapostpnr/summary.rpt` & `nom_fast_1p32V_m40C/min.rpt`, metrics: `final/metrics.json`).
- Inspect interactively with `./tt/tt_tool.py --open-in-openroad` or `--open-in-klayout`.
- `src/timing.sdc` logs two `[INFO] Changeling-alpha-lite:` lines per STA step and aborts the flow if it does not find `1` SRAM macro, `24` single-cycle flip-flops (`tx_next`/`tx_hold`/`core0.dq`), and `42` two-cycle flip-flops (`state`/`ir`/`jst`/`jmode`/`jword`/`pm_half`).
- Gate-level simulation (`make -C test -B GATES=yes PDK=ihp-sg13cmos5l PDK_ROOT=...` with `runs/wokwi/final/nl/tt_um_cpldcpu_changeling_alpha.nl.v` copied to `test/gate_level_netlist.v`) requires **Icarus Verilog 13.0** (`sg13cmos5l_stdcell.v` relies on `$setuphold`/`$recrem` `delayed_CLK`/`delayed_D` propagation, which Icarus Verilog 12.0 leaves undriven).
- Include `[skip ci]` in commit messages when skipping GitHub Actions CI.
