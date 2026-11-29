# 01_microwire — USB-to-WS2812 Controller

Re-implementation of [`cpldcpu/u-wire`](https://github.com/cpldcpu/u-wire) (an ATtiny10 USB-to-WS2812 controller speaking the Little-Wire v1.2 vendor protocol) for Changeling-alpha. Unlike the ATtiny10 original—which bit-banged both V-USB and WS2812 waveforms in software—this version offloads both protocols to Changeling-alpha's **Line Cells** using **a single core (Core 0)** clocked at the **12.000 MHz minimum dual-exact frequency**, fitting in **981 bytes total binary size** (`850 B` code + `131 B` descriptor/cell tables — smaller than the 1 KiB ATtiny10 Flash limit).

> **Attribution & License Note:**  
> The USB device identity (`VID 0x1781`, `PID 0x0C9F`, `bcdDevice 0x0012`) and Little-Wire v1.2 WS2812 vendor request protocol (`bRequest = 34`, `bRequest = 54`) originate from [`cpldcpu/u-wire`](https://github.com/cpldcpu/u-wire) (GPLv3). All Changeling-alpha implementation files in this directory carry `SPDX-License-Identifier: Apache-2.0`. Host software written for `u-wire` / `littleWire` (including `blink_ws2812`, `fade_ws2812`, or [`host/uwire_cli.py`](host/uwire_cli.py)) communicates with this firmware directly.

---

## Architecture Overview

### Why a Single Core Is Sufficient

Changeling-alpha features two 8-bit cores, but `01_microwire` intentionally keeps **Core 1 halted** (`host_control(8'h02)`) and runs entirely on **Core 0**:

1. **Line Cell Pair 0 (`LC_R0` / `LC_T0`)** handles USB 1.5 Mbit/s Low-Speed NRZI decoding/encoding, bit stuffing/unstuffing, `SYNC (0x80)` hunting, and `SE0` EOP detection in hardware (`LC_USB_RX` / `LC_USB_TX` presets from [`sdk/include/changeling_lc.h`](../../sdk/include/changeling_lc.h)).
2. **Hardware CRC Unit** checks incoming token CRC-5 and data CRC-16 in parallel with reception, while **16-bit Timer Input Capture (`ICRL`)** timestamps each packet's `SE0` so [`sdk/drivers/usb_ls.S`](../../sdk/drivers/usb_ls.S) hits the USB turnaround window (`USB_T_ANS = 33` cycles = 4.125 bit times) deterministically.
3. **Line Cell `LC_T1`** (reassigned from Core 1's default ownership to Core 0 via `lc_set_owner(0)`) generates WS2812 waveforms autonomously in hardware compare mode (`LC_WS2812_TX`), streaming preloaded GRB bytes **after** the USB Status IN stage has finished—so LED updates never collide with USB packet turnaround deadlines.

### Minimum Clock Derivation (12.000 MHz)

**12.000 MHz** is the lowest frequency that is an exact integer multiple of both wire rates:

| Interface | Wire Rate | Multiplier | Timing at 12.000 MHz (83.33 ns / tick) |
|---|---|---|---|
| **USB Low-Speed** | 1.500 Mbit/s (666.67 ns / bit) | `8` ticks/bit (`USB_CPB = 8`) | Half-bit center sample `LCA = 4`, full-bit period `LCB = 8` (0% bit-rate error; 192 core cycles between 3-byte token arrival and turnaround) |
| **WS2812 LEDs** | 800 kHz (1250 ns / bit) | `15` ticks/bit (`LCB = 15`) | `T0H = 5` ticks (**416.7 ns**), `T1H = 9` ticks (**750.0 ns**), `Tbit = 15` ticks (**1250.0 ns**), `reset = 55 us` (`220 × 3` cycles) |

Because `12 MHz <= 30 MHz`, Changeling-alpha allows `CLKCDIV = 0` (`1:1` core clock divider, 12 MIPS).

Three clock build configurations are provided, all producing **12.000 MHz** core and peripheral clocks:

| `CLK_MODE` | Input Clock | `CLKCDIV` / `CLKPDIV` | Core & Peripheral Clock | Notes |
|---|---|---|---|---|
| `EXT12` (default) | 12 MHz external `clk` | `0` / `0` (÷1) | 12.000 MHz | Minimum external clock rate (`clk_use_ext(0, 0)`) |
| `EXT60` | 60 MHz external `clk` | `4` / `4` (÷5) | 12.000 MHz | Standard Tiny Tapeout demo board clock (`clk_use_ext(4, 4)`) |
| `INT36` | Crystal-less internal ring oscillator | `2` / `2` (÷3) | 12.000 MHz | `clk_use_int_ring(88, 2, 2)` + `clk_trim_usb_keepalive(...)` against USB 1 ms Keep-Alive `SE0` pulses (`TRTGT = 36000`), verified across `oscerr = 0.90..1.10` (±10%) |

---

## Pinout & Wiring

| Changeling-alpha Pin | Direction | Signal | External Hardware Connection |
|---|---|---|---|
| `ui_in[0]` | Input | `HOST_SCK` | Host Link SPI clock (programming during reset) |
| `ui_in[1]` | Input | `HOST_CS_N` | Host Link SPI chip select (active low) |
| `ui_in[2]` | Input | `HOST_MOSI` | Host Link SPI MOSI |
| `uo_out[0]` | Output | `HOST_MISO` | Host Link SPI MISO |
| `ui_in[3]` | Input | `CLK_STRAP` | `0` for `EXT12`/`EXT60`, `1` (or `0` switched by FW) for `INT36` |
| `uio[0]` | Bidir | USB `D+` | Series 22–47 Ω resistor to USB Type-A/C `D+`, optional 15 kΩ pull-down |
| `uio[1]` | Bidir | USB `D-` | Series 22–47 Ω resistor to USB `D-`, **1.5 kΩ pull-up to 3.3 V** (Low-Speed device signaling) |
| `uio[2]` | Output | `WS2812_OUT` (default) | Logical Little-Wire pin `0` → `WS2812 DI` (5 V level shifter recommended if strip runs at 5 V) |
| `uio[3..7]` | Output | Optional alt `WS2812_OUT` | Passing `--pin 3..7` routes `LC_T1` to `uio[3..7]` dynamically |

---

## Source Layout & Resource Usage

```text
examples/01_microwire/
├── Makefile                 Includes ../../sdk/mk/changeling.mk (USE_USB_LS=1, USB_CPB=8, EP0-only)
├── firmware/
│   ├── gen_desc.py          Generates minimal pre-packetized USB LS tables (iManufacturer=0, iProduct=0)
│   ├── uwire_desc.h         Auto-generated chunks: [wire_len, PID, payload..., crc16_lo, crc16_hi]
│   └── main.c               SDK clock init, Line Cell setup, Little-Wire v1.2 handler, WS2812 driver
├── sim/
│   └── tb_microwire.v       Pin-level testbench: Host SPI loader, USB LS Host BFM, WS2812 analyzer
└── host/
    └── uwire_cli.py         PyUSB host control CLI (--version, --color, --strip)
```

Startup (`sdk/crt/crt0.S`), USB engine (`sdk/drivers/usb_ls.{h,S}`), hardware definitions (`sdk/include/changeling.h`), and Make build/RTL lists (`sdk/mk/changeling.mk`) come from the shared SDK.

Measured memory footprint (`avr-gcc -mmcu=attiny40 -Os`, Core 0 Code Memory limit = 2048 B, shared SRAM = 2048 B):

| `CLK_MODE` | `.text` | `.text + .rodata` (`microwire.bin`) | SRAM (`.bss`) | Code Memory 0 Headroom |
|---|---|---|---|---|
| `EXT12` | 850 B (41.5%) | **981 B** (47.9%) | 65 B | 1067 B free |
| `EXT60` | 852 B (41.6%) | **983 B** (48.0%) | 65 B | 1065 B free |
| `INT36` | 990 B (48.3%) | **1121 B** (54.7%) | 65 B | 927 B free |

---

## Building & Simulating

Run from `examples/01_microwire/`:

```sh
# Build hex image (default CLK_MODE=EXT12; also supports EXT60 and INT36)
make hex
make hex CLK_MODE=EXT60
make hex CLK_MODE=INT36

# Run pin-level end-to-end simulation for a single mode
make sim CLK_MODE=EXT12

# Run full simulation matrix (EXT12, EXT60, INT36 @ oscerr 1.0 / 0.90 / 1.10)
make sim-all

# Clean build artifacts
make clean
```

The Verilog testbench [`sim/tb_microwire.v`](sim/tb_microwire.v) performs:
1. Host Link SPI programming of `0x4000..` into Code Memory 0 and resetting into Core 0 active / Core 1 halted (`0x02`).
2. Standard USB Low-Speed enumeration (`GET_DESCRIPTOR` Device 8B & 18B, `SET_ADDRESS(5)`, Configuration 9B & 18B, `SET_CONFIGURATION(1)`).
3. Little-Wire version query (`bRequest = 34` → `0x12`).
4. Single-pixel immediate write (`ws2812_write`) and 3-pixel buffered `ws2812_preload` + `ws2812_flush` on `uio[2]`, asserting exact GRB bytes and WS2812 pulse widths (`T0H`, `T1H`, `Tbit`, reset gap ≥ 50 µs).

---

## Operating on Hardware

1. Flash `build/<CLK_MODE>/microwire.hex` to Core 0 via the Host Link SPI protocol (`write 0x4000`, then `control 0x02` so Core 0 runs while Core 1 stays halted).
2. Connect USB (`uio[0]`/`uio[1]`) to the host; the device enumerates as `1781:0c9f` (Little-Wire v1.2).
3. Control LEDs using either the upstream `littleWire` C library/examples or [`host/uwire_cli.py`](host/uwire_cli.py):

```sh
# Query firmware version (should report 0x12 / v1.2)
python3 host/uwire_cli.py --version

# Set a single LED immediately (R=255, G=64, B=0 on default uio[2])
python3 host/uwire_cli.py --color 255 64 0

# Preload and flush a 3-LED strip
python3 host/uwire_cli.py --strip 255,0,0 0,255,0 0,0,255
```
