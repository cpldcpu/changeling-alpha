<!---
This file is the Tiny Tapeout project page. The Tiny Tapeout docs workflow converts it to the project
datasheet, together with the pin table of info.yaml. It is kept short on purpose; the full documentation
is in the datasheet (docs/) and specification/report PDFs linked below.

Images in this folder: each below 512 kB, all together below 1 MB.
-->

## How it works

Changeling-alpha-lite (`4×4` tile variant) is a programmable protocol emulator. An 8-bit AVR-like RISC core (`rcore8d`) runs firmware out of a **unified 4 KB (`1024×32`) single-port SRAM** shared between program memory (`0x4000..0x4FFF`) and data/stack (`0x0040..0x0FFF`). One full hardware line-cell pair (Pair 0: `LC_R0` receive and `LC_T0` transmit) handles bit-level framing for demanding protocols (bit stuffing, NRZI/Manchester/differential line codes, `SYNC` hunting, edge capture, half-duplex blanking `HDX`, first-frame CRC skip `CSKIP`, RX start/stop framing `SS`, Active-J/`TP_IDL` end sequences `EOPJ`, double-buffered variable frame length/`NOSTUFF`, and TX sample-point bus monitoring `MON`/`ARB`), while a merged lightweight cell (`rlc_lite` on Pair 1) handles UART TX/RX (2-byte RX queue), synchronous SPI/SWD/JTAG/I2C master (`LL_SPI`/`LL_LEN`, 1–8 bit frames, `OEM_DDR`), and WS2812 LED signaling. Firmware configures the cells and handles frames, so a new protocol is a new program and a new set of register values. A 16-bit timer (`OCRA` + `ICR`), 3-channel unbuffered 8-bit PWM, a 2-bit/step CRC-16 + fixed IEEE 802.3 Ethernet CRC-32 unit (`CRCLEN[4]=1`), 16 event flags, a hardened dual-oscillator analog clock macro (`rpe_clk_analog`: ~60 MHz trimmed ring + ~98.6 kHz relaxation oscillator), Stop-mode clock gating (`LPCTL`/`LFCMP`/`LPSTAT` with low-frequency timer, `PCMSK` pin wake, and SPI/1-wire host-link wake), and a host link complete the chip.

Programs are compiled with `avr-gcc` and loaded through a dual-mode host link: either a 4-pin SPI slave (`ui[0]` SCK, `ui[1]` CS\_N, `ui[2]` MOSI, `uo[0]` MISO — freeing `uo[0]` for `PORTC[0]` whenever `CS_N` is high) or an auto-baud open-drain 1-wire UART on `uio[7]` (active while `ui[1]` is high after a `BREAK` + `0x55` sync). Either interface can be deactivated by firmware after boot via `HOSTCTL` (`0x3F5A`). The host link also provides a chip ID command (`0x9F` returning `0xCA 0x02`), full-duplex mailbox exchange (`0x0C`), halt, single step, instruction injection, and memory/register access.

Documentation (the specification and the reports cover the full baseline `alpha` architecture; the datasheet below is the `alpha-lite` edition, and [`docs/hardening.md`](https://github.com/cpldcpu/changeling-alpha/blob/main/docs/hardening.md) has the `alpha-lite` hardening notes):

| Document | Content |
|---|---|
| [Changeling-α-lite datasheet](https://github.com/cpldcpu/changeling-alpha/blob/main/docs/changeling_alpha_lite_datasheet.pdf) | blocks, memory map, instruction set with cycle counts, registers, configuration examples with timing diagrams, code examples |
| [Verification report](https://github.com/cpldcpu/changeling-alpha/blob/main/test/report/rpe_verification.pdf) | methods, results, faults found, location of every test, known gaps |
| [Architecture specification](https://github.com/cpldcpu/changeling-alpha/blob/main/src/rsoc8/doc/pdf/rpe_spec.pdf) | rules of every block, design decisions, review history |
| [Design & die-size report](https://github.com/cpldcpu/changeling-alpha/blob/main/src/report/rpe_design_report.pdf) | implementation summary, per-block area breakdown, Tiny Tapeout and standalone ASIC die-size estimates |
| [Analog clock macro report](https://github.com/cpldcpu/changeling-alpha/blob/main/analog/report/analog_clock_report.pdf) | ring oscillator and relaxation oscillator: circuits, layout, simulation after extraction, DRC and LVS |

## How to test

1. Apply the 60 MHz clock (the core starts at `CLKCDIV = 1`, divider 2 = 30 MHz core clock) and reset. Keep `ui[3]` low (external clock).
2. Load a program into the unified code/data SRAM (`0x4000`, little-endian 16-bit words):
   - **4-pin SPI** (`ui[0]` SCK, `ui[1]` CS\_N, `ui[2]` MOSI, `uo[0]` MISO): send `0x02 0x40 0x00`, then the
     program bytes.
   - **1-wire UART** (`uio[7]` with pull-up, `ui[1]` tied high): send `BREAK` + `0x55`, then `0x02 0x40 0x00` +
     `(len - 1)` + program bytes.
   - Or run `python3 sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 load examples/00_template/build/app.hex`
     (use `--mode spi` for SPI).
3. Release the core reset with the control command: `0x04 0x00`.
4. With the example `test/fw/uart_echo_lite.hex` the chip echoes every 1 Mbit/s 8N1 UART character on Pair 0 (`uio[4]` RX → `uio[5]` TX) and on `rlc_lite` Pair 1 (`uio[2]` RX → `uio[3]` TX).

The host link commands are in the datasheet, chapter "Host link, mailbox and debug". The cocotb suite in
`test/test.py` runs 6 pin-level tests (UART echo, `CLKCDIV=2`, `rlc_lite` WS2812, internal ring/relax oscillators, CRC-16 + PWM, and `rlc_lite` synchronous SPI/partial-bit master). Status and memory can be read through the host link while the core reset is still set, so a loaded program can be checked before it runs.

## External hardware

None for the chip itself. Depending on the protocol:

- I2C: pull-up resistors on the two bus lines.
- 1-wire host link: a pull-up resistor (4.7–10 kOhm) on `uio[7]` (plus a 1 kOhm series resistor on TX when using
  a standard USB-UART adapter), and `ui[1]` tied high.
- Low-speed USB: a 1.5 kOhm pull-up on D- to 3.3 V and series resistors.
- 10BASE-T: line driver or transformer for transmit, a comparator or receiver for receive.
- WS2812: level shifter to the supply of the LEDs, if that is 5 V.

Level shifters, pull-ups and transceivers belong on a Pmod.
