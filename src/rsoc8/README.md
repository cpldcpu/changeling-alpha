# rsoc8: the design, independent of the implementation flow

This folder holds the flow-independent design sources: RTL, firmware and examples, area synthesis script, and
the specification and datasheet. The verification suites, testbenches, behavioural models, formal checks, and
verification report live in [`test/`](../../test/README.md). Another flow needs this folder, a top module that
instantiates `rpe_chip`, and its own macro and clock set-up.

| Path | Content |
|---|---|
| `rtl/` | `rcore8d.v` core, `rsingle.v` single core with unified 4 KB SRAM (`alpha-lite`), `rdual.v` two cores with arbiter and locks (`alpha`), `rlinecells.v` (`rlc_rx`, `rlc_tx`, `rlc_lite`), shared `rclock.v` clocking, full `alpha` modules (`rlcports.v`, `revents.v`, `rtimers.v`, `rhost.v`, `rpe_top.v`) alongside `alpha-lite` counterparts (`rlcports_lite.v`, `revents_lite.v`, `rtimers_lite.v`, `rhost_lite.v`, `rpe_top_lite.v`), `rpe_osc_stub.v` placeholder |
| `fw/` | compatibility header `rpe.h` (delegates to [`../../sdk/include/changeling.h`](../../sdk/include/changeling.h)), firmware of the tests, protocol libraries, build scripts `build*.sh`, `examples/` |
| `syn/` | synthesis scripts (`syn_top.ys` for full `alpha`, `syn_top_lite.ys` for `alpha-lite`) for area estimates with yosys |
| `doc/` | LaTeX source of specification (`rpe_spec.tex`), shared figures/tables/generators (`figs/`, `ds_gen/`, `build_ds.py`) used by [`docs/changeling_alpha_datasheet.tex`](../../docs/changeling_alpha_datasheet.tex) (both variants; `docs/changeling_alpha_lite_datasheet.tex` selects `alpha-lite`), `pdf/` built specification, `history/` records of the development |

Generated files go to `test/build/` (not committed).

## Running the tests

Needed: Icarus Verilog, Python 3, GCC for the core (`gcc-avr` and `binutils-avr` on Debian and Ubuntu; version
7.3.0 was used). No C library is needed: all firmware is built freestanding with the startup code and the small C
library of the SDK (`sdk/crt/crt0.S`, `sdk/lib/`).

```
sh test/tests/ci.sh [alpha|alpha-lite|all]         # CI regression (auto-detects active variant if omitted)
sh test/tests/run_fw.sh                          # base regression of the whole chip, about 15 minutes
sh test/tests/run_models.sh                      # five blocks against their Python models
sh test/tests/run_uart.sh                        # UART against the independent model
sh test/tests/spii2c.sh                          # SPI and I2C, all parts
sh test/tests/run_eth.sh                         # 10BASE-T endpoint; the tolerance sweeps take long
sh test/tests/run_waitirq.sh                     # interrupt during a wait, about 25 minutes
sh test/blocks/linecells/tests/run_all.sh
sh test/blocks/dual/tests/run_all.sh
sh test/blocks/dual/tests/run_arb.sh             # arbitration matrix, about 1.5 hours
sh test/formal/run.sh                            # formal check of the two-cycle exception (needs Yosys)
```

The verification report ([`test/report/rpe_verification.pdf`](../../test/report/rpe_verification.pdf)) lists
every test with its files and results. Its folder table uses the earlier package names: `rsys` is `test/`,
`rdual` is `test/blocks/dual`, `linecells` is `test/blocks/linecells`.

## Library cells

When `IHP_CELLS` is defined:
- `rtl/rlinecells.v` instantiates the library clock gate `sg13cmos5l_lgcp_1` (or `sg13g2_lgcp_1` when `IHP_SG13G2` is also defined).
- `rtl/rclock.v` instantiates `sg13cmos5l_or2_2` (`u_clk_or`, or `sg13g2_or2_2` when `IHP_SG13G2` is defined) for the glitch-free clock mux output so synthesis/CTS does not split `clk_osc`/`clk` into `inv_1` leaf inverters.

Without `IHP_CELLS`, behavioural logic is used (simulation). On `alpha-lite` (`info.yaml`), `rtl/rpe_top.v` instantiates the unified 4 KB SRAM macro `RM_IHPSG13_1P_1024x32_c2_bm_bist` (`rsingle.v`); dual-core `alpha` uses two `RM_IHPSG13_1P_1024x16_c2_bm_bist` macros for the code memories and one `RM_IHPSG13_1P_1024x32_c2_bm_bist` for the 4 KB shared data memory (`rdual.v`, `rpe_dmem` in `rpe_top.v`).

## Documents

```
cd src/rsoc8/doc
python3 build_ds.py                           # regenerates ds_gen/alpha/ and ds_gen/lite/ (specification register map + RTL of alpha-lite)
latexmk -pdf rpe_spec.tex
cd ../../../docs
latexmk -pdf changeling_alpha_datasheet.tex
latexmk -pdf changeling_alpha_lite_datasheet.tex
cd ../test/report
latexmk -pdf rpe_verification.tex
cd ../../src/report
latexmk -pdf rpe_design_report.tex
```

The settings tables in `doc/figs/lcex_*.tex` and the timing diagrams in `doc/waves/` are generated from
simulation logs by `test/tests/gen_lcex.py` and `test/tests/gen_waves.py` (see `doc/history/change_log.md`, last
section). The timing diagrams are WaveDrom files: `wave_1..5.json` from the logs (one column per clock cycle),
`wave_*_*.json` drawn by hand for "How a line cell works". `doc/waves/render.py` turns them into the PDFs that the
datasheet includes (needs node: `npm install` in `doc/waves/`, and `cairosvg`):

```
cd test                                            # logs: build/wave/w1.txt .. w5.txt
for n in 1 2 3 4 5; do ARCH_DEFS=-DSCEN=$n sh ../src/rsoc8/fw/build.sh fwwave && cp build/fwwave.hex build/wave/fwwave$n.hex
  vvp -n build/tb_sys.vvp +hex=build/wave/fwwave$n.hex +wave=build/wave/w$n.txt +pd=03; done   # tb_sys.vvp as in tests/run_fw.sh
python3 tests/gen_waves.py build/wave ../src/rsoc8/doc/waves
python3 ../src/rsoc8/doc/waves/render.py
```

The line cell figures of the datasheet are `doc/figs/lc_*.tex` (styles in `lc_style.tex`); the specification still
uses `fig_pair.tex`, `fig_rx.tex` and `fig_tx.tex`.

## RTL changes after specification draft 0.36 (drafts 0.37 and 0.38)

Changes made in this repository since specification draft 0.36:

| Change | File | Reason |
|---|---|---|
| Chip level module renamed from `tt_um_cpldcpu_rpe` to `rpe_chip` | `rtl/rpe_top.v` | the Tiny Tapeout top module is a separate file outside this folder |
| Instance `clocking` renamed to `u_clock` | `rtl/rpe_top.v` | `clocking` is a SystemVerilog keyword |
| Clock gate cell `sg13cmos5l_lgcp_1` with `IHP_CELLS` | `rtl/rlinecells.v` | library of the target process |
| The output register of the dedicated outputs is reset by the system reset, no longer by the core reset | `rtl/rlcports.v`, `rtl/rpe_top.v` | the data output of the host link was held at zero during the core reset, so status and memory could not be read back before a program was started. Found by the cocotb test; the system testbench (`+spiload`) and the cocotb test now read in the core reset |
| Reset value of the core divider `CLKCDIV` is 1 (divider 2) instead of 0 | `rtl/rclock.v`, `rtl/rlinecells.v` (`rlc_reg` with a reset value) | at 60 MHz the paths from the code memories into the cores need two clock cycles at the slow corner; with divider 2 the cores have them. The testbench writes divider 1 where the tests assume it (`+cdiv`, `+cdivreset`) |
| Keep attribute on the registers `tx_next`, `tx_hold` and on `dq` of the cores | `rtl/rhost.v`, `rtl/rcore8d.v` | names for the timing constraints in `src/timing.sdc`: these registers take a host read of a code memory after one cycle and are excluded from the two-cycle exception |
| Injection state (`jst`, `jmode`, `jcore`, `jword`) changes only in cycles with the core clock enable; an injection command in another cycle is held in `jreq` | `rtl/rdual.v` | condition of the two-cycle timing exception; with a divider above 1 an injection starts up to divider − 1 clock cycles later |
| The read that restores a code memory output after a host access takes place only in a cycle with the core clock enable | `rtl/rdual.v` | the restored output is then stable for a full core period before a core takes it |
| `dq` of the cores takes the data memory output in the cycle after a read without regard to `cen` | `rtl/rcore8d.v` | removes the path from the code memory through `cen` to `dq`; the value the core uses is unchanged |
| Keep attribute on `state`, `ir` of the cores and on the injection registers | `rtl/rcore8d.v`, `rtl/rdual.v` | names for the timing constraints; the state encoding stays binary |
| `RELAXEN` (bit 7 of `CLKCTL`), input `clk_slow` with synchroniser, `REFSEL` = 3, debug signal 15; second enable and second clock output at the oscillator | `rtl/rclock.v`, `rtl/rpe_top.v`, `rtl/rpe_osc_stub.v` | relaxation oscillator of the macro `rpe_clk_analog` as a reference of the trim counter (specification draft 0.37) |
| Status `inj_busy` and `h_quiet` from the new register `jbusy` and from `jreq`, not from `jst`; `jto` changes only in cycles with the core clock enable | `rtl/rdual.v` | findings of the formal check of the timing exception (`formal/README.md`). The status stays active one enabled cycle longer after an injection |
| Dual-mode 1-wire auto-baud open-drain UART host link (`uio[7]`, `BREAK` + `0x55`), `0x9F` chip ID (`CA 01` on `alpha`, `CA 02` on `alpha-lite`), `0x0C` full-duplex mailbox exchange, `miso_oe` sharing `uo_out[0]` with `PORTC[0]`, and CCP-protected `HOSTCTL` (`0x3F5A`, `OWDIS`/`SPIDIS`) | `rtl/rhost.v`, `rtl/rpe_top.v` | 1-pin host link option alongside 4-pin SPI with `uo_out[0]` output reclamation and runtime interface lockout (specification draft 0.38) |
| **`alpha-lite` `4×4` variant:** single core with unified 4 KB SRAM (`rsingle.v`), merged UART/WS2812 Pair 1 cell (`rlc_lite` at `0x3F60`), unbuffered 3-ch PWM, CRC-16 (2 bits per clock from `CRCIN`, like `alpha`) + fixed IEEE 802.3 Ethernet CRC-32 (`CRCLEN[4]=1`), explicit `sg13cmos5l_or2_2` clock mux gate | `rtl/rsingle.v`, `rtl/*_lite.v`, `rtl/rlinecells.v`, `rtl/rclock.v` | fits in `4×4` tiles at 60 MHz (`CLKCDIV=1` = 30 MHz core) with `1` `1024x32` SRAM macro, clean `Metal3` clock-tree routing, and hardware Ethernet CRC-32 support; coexists alongside full `alpha` via [`variants/`](../../variants/) |

Side effect of the change of the output register: the clock output and the debug signal, whose enables belong to the clocking
block, are no longer forced low while the core reset is set.
