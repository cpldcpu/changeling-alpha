![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/regression/badge.svg)

# Changeling-alpha (`alpha-lite`)

<!-- TEMPLATE. Headings and placeholders only. The introduction is written by Tim S. B. -->

## Introduction

<!-- TODO (Tim): introduction for the competition. -->

## What the chip is

<!-- TODO: five lines. Single 8-bit RISC core (`rsingle`), unified 4 KB (`1024x32`) SRAM, Pair 0 full line cells + Pair 1 merged `rlc_lite`, CRC-16/CRC-32 + timer + PWM, dual-mode SPI/1-wire host link, `rpe_clk_analog` ring/relax clock macro. Block diagram. -->

## Protocols

<!-- TODO: table protocol / roles / rates / how verified / status. Source: datasheet and verification report. -->

## Toolchain and example programs

<!-- TODO: compiler and options, header file, how to build and load, list of the examples in src/rsoc8/fw/examples. -->

## Verification

<!-- TODO: summary of methods and results with a link to the verification report. -->

## How AI tools were used

<!-- TODO: required by the competition rules. -->

## Documentation

| Document | Content |
|---|---|
| [Changeling-α datasheet](docs/changeling_alpha_datasheet.pdf), [Changeling-α-lite datasheet](docs/changeling_alpha_lite_datasheet.pdf) | user documentation of the two variants from one source: blocks, instruction set, registers, examples |
| [Verification report](test/report/rpe_verification.pdf) | methods, results, location of every test |
| [Architecture specification](src/rsoc8/doc/pdf/rpe_spec.pdf) | rules, design decisions, review history |
| [Design & die-size report](src/report/rpe_design_report.pdf) | implementation summary, Yosys block area breakdown, Tiny Tapeout & standalone ASIC die estimates |
| [Tiny Tapeout project page](docs/info.md) | short description, how to test, external hardware |

## Repository map

| Path | Content |
|---|---|
| `src/rsoc8/` | the design: RTL (`rtl/`), firmware, headers and examples (`fw/`), area synthesis script (`syn/`), architecture specification (`doc/`). See [src/rsoc8/README.md](src/rsoc8/README.md) |
| `src/report/` | [design & die-size estimation report](src/report/rpe_design_report.pdf) (LaTeX source and PDF) |
| `sdk/` | shared hardware SDK: C/asm-safe headers (`include/`), freestanding `avrtiny` startup (`crt/`), small C library (`lib/`), protocol & `mbx_printf` drivers (`drivers/`), GNU Make rules (`mk/`), and SPI/1-wire programmer [`tools/chload.py`](sdk/tools/README.md). See [sdk/README.md](sdk/README.md) |
| `examples/` | standalone numbered example applications (`00_template/` through `21_dmx512_fixture/`: firmware, pin-level SPI & 1-wire simulations, host CLIs, Makefile). See [examples/README.md](examples/README.md) |
| `fpga/` | FPGA bring-up ports ([`tang_nano_9k/`](fpga/tang_nano_9k/README.md): `alpha-lite` on GW1NR-9/9C at 27 MHz with OSS CAD Suite) |
| `src/tt_um_cpldcpu_changeling_alpha.v`, `src/sram_bb.v`, `src/rpe_clk_analog_bb.v`, `src/timing.sdc`, `src/config.json`, `src/pdn_cfg.tcl` | Tiny Tapeout top module, shared SRAM (`1024×32` & `1024×16`) & analog clock blackboxes, active flow configuration |
| `variants/`, `scripts/select_variant.py` | Saved Tiny Tapeout configuration sets (`info.yaml`, `config.json`, `timing.sdc`, `info.md`) for `alpha-lite` and `alpha`, switched or checked via `python3 scripts/select_variant.py` |
| `librelane_plugin_sram_pdn.py`, `odb_stripes.py` | power connection of the SRAM macro, from the Tiny Tapeout CMOS5L SRAM example |
| `info.yaml`, `docs/` | Tiny Tapeout project data, [project page](docs/info.md), [Changeling-α datasheet](docs/changeling_alpha_datasheet.pdf), [Changeling-α-lite datasheet](docs/changeling_alpha_lite_datasheet.pdf), and [hardening notes](docs/hardening.md) |
| `test/` | verification suites (`tests/`, `tb/`, `model/`, `blocks/`, `formal/`), cocotb tests through the pins (`test.py`), [verification report](test/report/rpe_verification.pdf) and [plan](test/report/verification_plan.md). See [test/README.md](test/README.md) |
| `analog/` | clock macro `rpe_clk_analog` (ring oscillator, relaxation oscillator): schematics, layout generator, simulation results, [report](analog/report/analog_clock_report.pdf); status in [analog/HANDOVER.md](analog/HANDOVER.md) |
| `docs/hardening.md` | [hardening setup, floorplan notes, run history, and local LibreLane flow](docs/hardening.md) |
| `.github/workflows/` | Tiny Tapeout flow (gds, precheck, gate-level test, docs, fpga), `regression` and `doc` |

## Status and known limitations

- **Unified `main` branch (`alpha-lite` active at root, `4×4` tiles, `ihp-sg13cmos5l`, 60 MHz):** Both the single-core `alpha-lite` (`rsingle` + `*_lite.v`, Chip ID `0xCA 0x02`) and dual-core `alpha` (`rdual`, Chip ID `0xCA 0x01`) designs live together on `main`. Active Tiny Tapeout root configs target `alpha-lite` (`ttihp27a`), where full RTL/firmware/formal/gate-level regressions and physical hardening (`gds`, `precheck`, `gl_test`, `viewer`, `test`, `regression`, `docs`) pass cleanly under LibreLane `3.1.0.dev8` + IHP PDK `e73adb40`. Run `python3 scripts/select_variant.py alpha` (or `alpha-lite`) to switch the active Tiny Tapeout target files (`info.yaml`, `src/config.json`, `src/timing.sdc`, `docs/info.md`).
- **`alpha-lite` vs full `alpha` (`8×4` tiles):** `alpha-lite` trades the second core and full Pair 1 line cells for a `4×4` footprint: single `rcore8d` core + unified 4 KB `1024×32` SRAM, Pair 0 full line cells (`LC_R0`/`LC_T0`) + merged lightweight Pair 1 `rlc_lite` (UART TX/RX, SPI/SWD/JTAG/I2C master & WS2812 TX), one CRC unit (CRC-16, 2 bits per clock from `CRCIN`, or fixed IEEE 802.3 Ethernet CRC-32; full `alpha` has two of these units and 4 KB of shared data memory), Stop-mode clock gating with a ~98.6 kHz relaxation-oscillator wake timer (`LPCTL`/`LFCMP`/`LPSTAT`), and unbuffered 3-channel PWM. Examples `00`–`02`, `04`–`11`, `13`–`17`, and `20`–`21` build and simulate on both `ARCH=alpha-lite` and `ARCH=alpha`; dual-core `03_eth_ws2812`, `12_usb_eth_bridge`, `18_dual_sync`, and `19_dual_xmem` target `ARCH=alpha`.

## Licence and credits

Apache-2.0, see [LICENSE](LICENSE). The SRAM integration (`src/pdn_cfg.tcl`, `librelane_plugin_sram_pdn.py`,
`odb_stripes.py` and the SRAM section of `src/config.json`) is taken from the Tiny Tapeout example
[ttcodebot/ttihp-cmos5l-sram-example](https://github.com/ttcodebot/ttihp-cmos5l-sram-example), which is adapted
from Ken Pettit's CMOS5L SRAM design. The behavioural SRAM models are from the IHP Open PDK. Files from other projects and the notices for
the compiled firmware images are listed in [NOTICE](NOTICE). Source files of this project carry an SPDX tag.
