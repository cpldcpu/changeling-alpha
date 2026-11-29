# Physical Hardening, Floorplan, and LibreLane Flow

Reference notes for Tiny Tapeout physical hardening of Changeling-alpha (`ihp-sg13cmos5l`, `tt_um_cpldcpu_changeling_alpha`, `8x4` tile footprint).

- Clock macro verification & GDS status: [analog/HANDOVER.md](../analog/HANDOVER.md)
- Digital verification & formal proof summary: [test/report/rpe_verification.pdf](../test/report/rpe_verification.pdf)

## 1. Hardening Setup

| Parameter | Value |
|---|---|
| Process, library | `ihp-sg13cmos5l`, `sg13cmos5l_stdcell`; LibreLane `3.1.0.dev4` |
| Area | `8x4` tiles, die `1724.16 x 710.64 µm`, core area `1.208 mm²` |
| Macros | Three `RM_IHPSG13_1P_1024x16_c2_bm_bist` (`236.8 x 336.46 µm` each) side-by-side at bottom edge (`x = 700.24` code 0, `947.52` data, `1194.8 µm` code 1); `rpe_clk_analog` (`171.5 x 137 µm`) at `x = 1514.88 µm`. (Until 26 November: code 0 at `3.36`, data at `599.08`.) |
| Routing layers | `Metal2` to `Metal4` (`Metal3` is the only horizontal layer) |
| Clocking & timing | `60 MHz` (`16.67 ns`). Peripherals run every cycle; cores run every second cycle after reset (`CLKCDIV = 1`). Second clock `clk_osc` at `rpe_clk_analog`, async to `clk`; false paths on `clk_slow`, clock enables, and trim pins. |
| Constraints | [`src/timing.sdc`](../src/timing.sdc): two clock cycles from the 3 SRAM macros and 62 core/injection flip-flops; 32 flip-flops excluded (`tx_next[7:0]`, `tx_hold[7:0]`, `core0.dq[7:0]`, `core1.dq[7:0]`). |
| Flow settings | [`src/config.json`](../src/config.json): slow corner default, target density `40`, timing-driven placement, design and timing repair after global routing, setup margin `1 ns`, hold margin `0.3 ns`, max wire length `200 µm` in repair steps, calibrated `LAYERS_RC`. |

## 2. Floorplan & Metal3 Routing Notes

- `Metal3` is the only horizontal routing layer (`Metal2` and `Metal4` are vertical).
- Putting the three SRAM macros side-by-side from `x = 700` to `1432 µm` gives logic a contiguous `690 x 703 µm` region on the left directly under all 43 top-edge signal pins (`x = 30..191 µm`), plus the strip above the macros.
- Macro positions follow the grid aligned to the PDN straps (`x = 3.36 + n * 11.24`, macros `10.48 µm` apart).
- Congestion remains sensitive to small netlist changes in the Metal3 strip above the memories (typically ~50–61% Metal3 track usage there and ~20–55% in the left logic block).

## 3. Hardening Run History (`integration`)

Setup slack values are post-extraction (slow corner `1.08 V, 125 °C`, typical, fast).

| Run | Commit / Change | Result |
|---|---|---|
| 1 (`45008538404`) | First configuration | Failed `PDN-0179`: rows between macros without power stripe |
| 2 (`45008997433`) | Macros `10.48 µm` apart, density `60` | Detailed routing did not converge (overflow `12,608`), cancelled |
| 3 (`45021839569`) | Density `40` | Routed, LVS/hold clean; slow `-10.47 ns`, typ `-0.51 ns`, fast `+5.37 ns` |
| 4 (`45026958748`) | `SYNTH_STRATEGY` DELAY 4 | Identical to run 3; setting removed |
| A (`45032707393`) | Two-cycle exception via kept nets | Exception without effect; routing stuck (overflow `4,238`) |
| B (`45045076268`) | Exception from code memories, macros spread | 0 DRC/LVS, hold clean; slow `-9.57 ns` (588 ep), typ `+0.24 ns`, fast `+5.70 ns` |
| C (`45050602329`) | Slow default corner, exception also from data SRAM | Slow `-7.29 ns` (461 ep), typ `+1.57 ns` |
| D (`45057749114`) | Repair after global routing | Slow `-5.87 ns` (357 ep), typ `+2.44 ns`; overflow `16` |
| E (`45062757331`) | Setup margin `3 ns` | 50 min post-GR timing repair (`297` ep), cancelled |
| F (`45069729945`) | `rdual`/`rcore8d` timing fix (`4b4bd2c`), 62 FFs, `1 ns` margin | Pre-GR setup closed; GR overflow `1,857`, WL `2.23 m`, cancelled |
| `45146827928` | Data SRAM between code SRAMs, timing-driven (`f4fb731`, `fe8c981`) | Failed |
| `45253505420` | Calibrated `LAYERS_RC`, `200 µm` wire limit, `ca_flops` (`d00342a`) | Failed |
| `45510873906` | Clock macro `rpe_clk_analog` integrated (`c7f1d06`) | **Pass:** slow `+1.75 ns`, typ `+5.38 ns`, fast `+5.19 ns`, overflow `0`, WL `1.32 m` |
| `45851982161` | `jbusy`/`jto` fixes in `rdual.v` (`6ad43b1`), old floorplan | 6 h timeout in detailed routing (`357` violations, GR overflow `1,347`) |
| `45905736124` | Three SRAMs side-by-side (`cca98f4`) | **Pass** (`2h 37m`): slow `+2.76 ns`, typ `+5.62 ns`, fast `+5.36 ns`, hold `+0.15 ns`, 0 DRC/LVS, `28,251` cells (`409,044 µm²`), WL `1.37 m` |
| `46205821333` | Draft 0.38 RTL: 1-wire auto-baud UART host link + `HOSTCTL` (`35781d2`) | **Pass:** `gds`, `precheck`, `gl_test`, and `viewer` all pass |

## 4. Open Technical Items & Timing Boundaries

1. **Formal exception scope ([`test/formal/`](../test/formal/)):** Proved for core dividers `2..4` on `rdual.v` + `rcore8d.v`. Not formally proved on `rhost.v`, `rclock.v`, dividers `> 4`, or SDF-annotated post-layout timing.
2. **Core divider 1 (`CLKCDIV = 0`):** Cores are not covered by 60 MHz STA above `30 MHz` core clock; nothing in hardware prevents setting divider 1.
3. **Max ring frequency:** `rpe_clk_analog` reaches `70.5 MHz` typical (`81.7 MHz` fast corner) at `OSCTRIM = 255`, above the `60 MHz` digital timing target; nothing in hardware caps `OSCTRIM`.
4. **Slow clock sleep / relax accuracy:** There is no slow-clock sleep mode in digital logic. Relaxation oscillator spans `83.6..115.4 kHz` across extracted PVT corners (`97.60 ± 5.62 kHz` 40-seed MC in [`analog/results/clk_macro_mc.csv`](../analog/results/clk_macro_mc.csv)) and requires per-chip calibration against an external reference for accurate timing.
5. **Unimplemented line-cell extensions:** Specification sections C1–C6 (and planned verification extensions in [`test/report/verification_plan.md`](../test/report/verification_plan.md)) remain deferred.

## 5. Local Hardening Flow

Follows [`.github/workflows/gds.yaml`](../.github/workflows/gds.yaml) (`TinyTapeout/tt-gds-action@ttihp27a`):

```sh
git clone -b integration https://github.com/cpldcpu/changeling-alpha
cd changeling-alpha
git clone https://github.com/TinyTapeout/tt-support-tools tt
python3.11 -m venv venv && . venv/bin/activate
pip install -r tt/requirements.txt
pip install librelane==3.1.0.dev4
./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l
./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
```

- Output directory: `runs/wokwi/` (timing: `*-openroad-stapostpnr/summary.rpt` & `nom_slow_1p08V_125C/max.rpt`, metrics: `final/metrics.json`).
- Inspect interactively with `./tt/tt_tool.py --open-in-openroad` or `--open-in-klayout`.
- `src/timing.sdc` logs two `[INFO] Changeling-alpha:` lines per STA step and aborts the flow if it does not find exactly 3 memories, 32 excluded flip-flops, and 62 two-cycle flip-flops (`tx_next`/`tx_hold`/`dq` keep attributes in `rhost.v` and `rcore8d.v`).
- Include `[skip ci]` in commit messages when skipping GitHub Actions CI.
