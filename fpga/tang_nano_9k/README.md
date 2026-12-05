# Changeling-alpha-lite on the Sipeed Tang Nano 9K

FPGA port of the `alpha-lite` RTL for bring-up and firmware tests. The tapeout RTL is **not modified**: `patch_rtl.py`
copies `src/rsoc8/rtl` to `build/rtl` and applies two checked replacements (each must match exactly once).

| Change | Why |
|---|---|
| `rlinecells.v`: `rlc_reg` gated clock (latch + AND) → clock-enable flop | same behaviour, no gated clocks in the FPGA |
| `rclock.v`: `clk = gext \| gosc` → `clk = clk_ext` | no analog oscillator macro; `rpe_osc_stub.v` outputs 0, so `ui[3]` (strap) must stay low |
| `sram_fpga.v` (replaces the IHP macro with the same name and ports) | four byte-lane arrays → Gowin BSRAM (4 blocks) |
| Yosys: `async2sync`, `synth_gowin -noalu -nowidelut` | see "Area and timing" |

## Build, load, test

```sh
export PATH=$HOME/tools/oss-cad/bin:$PATH      # OSS CAD Suite: yosys, nextpnr-himbaechel, gowin_pack, openFPGALoader
make                    # build/chip.fs   (about 3 min)
make prog               # load into FPGA SRAM (volatile);  make flash = into the board flash
# host link: 1-wire over the BL702 USB-UART (ttyUSB1 or ttyUSB0, whichever is the UART interface)
python3 ../../sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 id          # expect CA 02
python3 ../../sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 load ../../examples/00_template/build/app.hex --console
```

Simulation of the FPGA variant of the RTL with the project's pin-level cocotb tests (5 of the 6 tests; the internal-oscillator
test needs the analog macro): `. ../../venv/bin/activate; make -C sim`. `tb_check.v` asserts that the core never reads and writes
the SRAM in one cycle (the only behavioural difference between `sram_fpga.v` and the IHP model).

## Pins (tn9k.cst)

| Function | Pins |
|---|---|
| 27 MHz clock | 52 |
| S2 reset (active low), S1 pulls `uio[0]` low | 4, 3 (1.8 V bank) |
| BL702 UART = 1-wire host link `uio[7]` (echo of the PC's own bytes, like the documented TX/RX wiring) | 17 (to PC), 18 (from PC) |
| LED1 heartbeat, LED2..6 = `uo[3]..uo[7]` (active low, 1.8 V bank) | 10, 11, 13, 14, 15, 16 |
| `ui[7:0]` | 25 26 27 28 29 30 33 34 |
| `uo[7:0]` | 40 35 41 42 51 53 54 55 |
| `uio[6:0]` | 56 57 63 48 49 31 32 |

All header pins are 3.3 V pins of J5/J6 (Sipeed schematic). `ui[1]` (CS_N) has a pull-up and `ui[3]` (strap) a pull-down, so no
external wiring is needed for the 1-wire host link. Pins 36-39 (TF card) and 59-62 (flash) are not used.

## Area and timing (what limits this port)

* **Area:** 7803 of 8640 LUT4 (90 %), 1678 FF, 4 BSRAM. With the default Yosys mapping (`-widelut`, ALU carry cells) the design needs
  10.9k LUT4 and does not fit; with `-nowidelut` alone it fits at 96 % but nextpnr's placer does not finish. `-noalu -nowidelut` places and routes in about 3 min.
* **Clock:** the ASIC runs at 60 MHz with two-cycle paths from the SRAM and core state (`src/timing.sdc`, core clock enable ÷2).
  nextpnr checks all paths as single-cycle and reports 16.5 MHz; the longest path (SRAM → instruction decode → core registers) is 57 ns. With the
  two-cycle assumption that allows about 30 MHz, so **60 MHz is not reachable** on this device. The top uses the 27 MHz crystal directly (core at 13.5 MHz,
  74 ns for the two-cycle paths). `-DUSE_PLL` selects a 60 MHz PLL clock for experiments only. Firmware that depends on 60 MHz (1 Mbit/s UART, USB, 10BASE-T)
  does not run unchanged; host link, mailbox, timers, PWM and slow protocols are fine.
* The two-cycle behaviour is not constrained in nextpnr (no multicycle SDC here), so margin is judged from the path length above, not from the reported Fmax.

## Status

* Builds, fits (90 % LUT4), loads. Tested on a board with a GW1NR-9C (idcode 0x0100481b).
* RTL simulation of the FPGA variant: 5 cocotb tests pass.
* **On hardware (27 MHz):** `chload.py id` returns `CA 02`, `examples/00_template` loads, verifies and runs, and the mailbox console
  exchanges data with the firmware (`#n rx=0x48 (72)` for each byte sent). The 1-wire auto-baud sync works at 9600, 57600, 115200, 230400 and 460800 baud (see the BREAK note below).
* `examples/07_rgb_pwm` (hw build) loads and runs; its 60 MHz timing runs about 2.2x slower here.

## Board notes

* **Two silicon variants exist.** The Tang Nano 9K is sold with GW1NR-9C (`make`, the default) and with the older GW1NR-9
  (idcode 0x0100581b, `make FAMILY=GW1N-9`). A bitstream for the wrong one is refused by openFPGALoader (idcode mismatch).
* **Use the second serial port.** The BL702 shows two ports: the first (`ttyUSB0`) is the JTAG interface and answers any byte with `0xFA` plus the
  byte (FTDI MPSSE behaviour); the UART is the second (`ttyUSB1`).
* **BREAK does not reach the chip through the BL702.** pyserial's `break_condition` (what `chload.py` uses to start the 1-wire sync) has no effect
  on the FPGA pin through this USB-UART. A chip that is already synced at the same baud still works (the sync byte is just ignored), but after a reset or a
  baud change `chload.py` fails on the first try (`1-wire RX timeout`) and works on the second, because the garbage of the first try triggers a framing error
  that the chip treats as BREAK. Sending a `0x00` byte instead of the BREAK (9 bit-times low, longer than the 256 clocks the chip needs) syncs on the first try at all of
  the rates above. The sync only moves to a *higher* baud when the new `0x00` is longer than 9.5 bit-times of the old baud, so a switch from a slow to a fast
  baud may need a second try. The ASIC's host link is unchanged; this is a property of the adapter.
* A hung `openFPGALoader` blocks the JTAG interface until the board is replugged.
