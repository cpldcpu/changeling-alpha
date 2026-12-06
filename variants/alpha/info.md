<!---
This file is the Tiny Tapeout project page. The Tiny Tapeout docs workflow converts it to the project
datasheet, together with the pin table of info.yaml. It is kept short on purpose; the full documentation
is in the datasheet (docs/) and specification/report PDFs linked below.

Images in this folder: each below 512 kB, all together below 1 MB.
-->

## How it works

Changeling-alpha is a programmable protocol emulator. Two 8-bit RISC cores run firmware from two code
memories of 1024 words each and share 4 KB of data memory. Four line cells (two receive cells and two
transmit cells) do the bit-level work of a serial protocol in hardware: timing, line code, bit stuffing,
framing with parity or a ninth bit, start/stop RX framing (`SS`), start and stop conditions of a two-wire bus, half-duplex RX blanking (`HDX`), first-frame CRC skip (`CSKIP`), Active-J/`TP_IDL` end sequences (`EOPJ`), double-buffered variable frame length/`NOSTUFF`, and TX sample-point bus monitoring (`MON`/`ARB`). The firmware configures
the cells and handles frames, so a new protocol is a new program and a new set of register values.
A 16-bit timer, three PWM outputs, two CRC units (each a programmable CRC of up to 16 bits or the fixed Ethernet
CRC-32, fed by software or by any line cell), 16 event flags, Stop-mode clock gating (`LPCTL`/`LFCMP`/`LPSTAT` with relaxation-oscillator timer, pin wake, and SPI/1-wire host-link wake), and a host link complete the chip.

The cores are programmed in C with GCC. Programs are loaded through a dual-mode host link: either a 4-pin SPI
slave (`ui[0]` SCK, `ui[1]` CS\_N, `ui[2]` MOSI, `uo[0]` MISO — freeing `uo[0]` for `PORTC[0]` whenever `CS_N`
is high) or an auto-baud open-drain 1-wire UART on `uio[7]` (active while `ui[1]` is high after a `BREAK` +
`0x55` sync). Either interface can be deactivated by firmware after boot via `HOSTCTL` (`0x3F5A`). The host link
also provides a chip ID command (`0x9F` returning `0xCA 0x01`), full-duplex mailbox exchange (`0x0C`), halt, single
step, instruction injection, and memory/register access.

Documentation:

| Document | Content |
|---|---|
| [Changeling-α datasheet](https://github.com/cpldcpu/changeling-alpha/blob/main/docs/changeling_alpha_datasheet.pdf) | blocks, memory map, instruction set with cycle counts, registers, configuration examples with timing diagrams, code examples |
| [Verification report](https://github.com/cpldcpu/changeling-alpha/blob/main/test/report/rpe_verification.pdf) | methods, results, faults found, location of every test, known gaps |
| [Architecture specification](https://github.com/cpldcpu/changeling-alpha/blob/main/src/rsoc8/doc/pdf/rpe_spec.pdf) | rules of every block, design decisions, review history |
| [Design & die-size report](https://github.com/cpldcpu/changeling-alpha/blob/main/src/report/rpe_design_report.pdf) | implementation summary, per-block area breakdown, Tiny Tapeout and standalone ASIC die-size estimates |
| [Analog clock macro report](https://github.com/cpldcpu/changeling-alpha/blob/main/analog/report/analog_clock_report.pdf) | ring oscillator and relaxation oscillator: circuits, layout, simulation after extraction, DRC and LVS |

## How to test

1. Apply the 60 MHz clock and reset. Keep `ui[3]` low (external clock).
2. Load a program into the code memory of core 0 (`0x4000`, core 1 is at `0x4800`, little-endian 16-bit words):
   - **4-pin SPI** (`ui[0]` SCK, `ui[1]` CS\_N, `ui[2]` MOSI, `uo[0]` MISO): send `0x02 0x40 0x00`, then the
     program bytes.
   - **1-wire UART** (`uio[7]` with pull-up, `ui[1]` tied high): send `BREAK` + `0x55`, then `0x02 0x40 0x00` +
     `(len - 1)` + program bytes.
   - Or run `python3 sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 load examples/00_template/build/app.hex`
     (use `--mode spi` for SPI).
3. Release the core reset with the control command: `0x04 0x00`.
4. With the example `test/fw/uart_echo.hex` the chip returns every UART character received on `uio[4]` on
   `uio[5]` (1 Mbit/s, 8 data bits, 1 stop bit).

The host link commands are in the datasheet, chapter "Host link, mailbox and debug". The cocotb test in
`test/test.py` performs the steps above in simulation. Status and memory can be read through the host link while
the core reset is still set, so a loaded program can be checked before it runs.

## External hardware

None for the chip itself. Depending on the protocol:

- I2C: pull-up resistors on the two bus lines.
- 1-wire host link: a pull-up resistor (4.7–10 kOhm) on `uio[7]` (plus a 1 kOhm series resistor on TX when using
  a standard USB-UART adapter), and `ui[1]` tied high.
- Low-speed USB: a 1.5 kOhm pull-up on D- to 3.3 V and series resistors.
- 10BASE-T: line driver or transformer for transmit, a comparator or receiver for receive.
- WS2812: level shifter to the supply of the LEDs, if that is 5 V.

Level shifters, pull-ups and transceivers belong on a Pmod.
