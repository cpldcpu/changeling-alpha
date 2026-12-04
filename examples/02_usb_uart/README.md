# 02_usb_uart — Full-Duplex USB-to-UART Bridge

Full-duplex **USB Low-Speed to UART (8N1)** adapter built on Changeling-alpha and hardware Line Cells at **12.000 MHz**, supporting dynamic baud rate switching from **9,600 to 1,000,000 bps** over standard USB CDC `SET_LINE_CODING` / `GET_LINE_CODING` requests.

> [!NOTE]
> - **`ARCH=alpha-lite` (default):** Compiles a **single-core** image (`firmware/uart_isr.S` + `firmware/main_c0.c`, loaded at `0x4000`) using **`rlc_lite` (`LC_LITE`)** and interrupt-driven UART RX/TX ISRs (`-DCRT0_VECTORS`).
> - **`ARCH=alpha` (`make ARCH=alpha ...`):** Compiles the **dual-core** build (`main_c0.c` at `0x4000`, `main_c1.c` at `0x4800`) using shared-SRAM IPC (`0x0300`) and full Line Cell Pair 1 (`LC_R1`/`LC_T1`).

---

## Architecture Overview

### Why Dual Core Is Ideal Here

At 12.000 MHz, a single core handling USB `T_ANS = 33`-cycle packet turnarounds cannot spend time framing USB CRC-16 packets on UART RX or risk stalling high-speed UART TX while handling multi-byte USB transfers. Splitting the work across both cores gives **zero-drop full-duplex concurrency**:

1. **Core 0 (`Code Memory 0`, `0x4000`) — USB Protocol & Flow Control:**
   - Owns Line Cell Pair 0 (`LC_R0`/`LC_T0` on `uio[0]=D+`, `uio[1]=D-`) and sets `arb_set(ARB_CORE0)` so USB turnaround loops never suffer shared-bus stalls from Core 1.
   - Enables Core 1 (`core_start_all()`) after initializing the IPC structure and assigning Pair 1 ownership (`lc_set_owner(LCOWN_PAIR(1, 1))`).
   - Runs the shared dual-endpoint USB Low-Speed driver ([`sdk/drivers/usb_ls.S`](../../sdk/drivers/usb_ls.S), `USB_ENABLE_EP1=1`): Control `EP0` (enumeration + CDC `SET_LINE_CODING` / `GET_LINE_CODING` / `SET_CONTROL_LINE_STATE` + vendor `0x24` shortcut), Interrupt `EP1 IN (0x81)` (`8 B`), and Interrupt `EP1 OUT (0x01)` (`8 B`, automatic USB `NAK` back-pressure when `< 8 B` free in `tx_buf`).
2. **Core 1 (`Code Memory 1`, `0x4800`) — Full-Duplex UART & RX CRC-16 Packetizer:**
   - Owns Line Cell Pair 1 (`LC_R1` on `uio[2]`, `LC_T1` on `uio[3]`), running `LC_UART_RX` and `LC_UART_TX` presets from [`sdk/include/changeling_lc.h`](../../sdk/include/changeling_lc.h).
   - Continuously drains `LR1DATA` into a private 64-byte RX ring buffer, feeds `LT1DATA` from the shared TX ring buffer, computes USB CRC-16 for ready 1–8 byte IN packets in shared SRAM so Core 0 forwards them directly on `EP1 IN`, and switches UART prescalers cleanly between idle TX frames on `baud_seq` updates.

### Shared-SRAM IPC Layout (`0x0300`)

Located in shared 2 KiB SRAM (`0x0040..0x083F`) well between Core 0 globals (`0x0040..`), Core 1 stack (`0x043F` downwards), and Core 1 globals (`0x0440..`):

| Offset | Field | Writer → Reader | Purpose |
|---:|---|---|---|
| `+0` | `c1_ready` | Core 1 → Core 0 | Set to `0xA5` once Pair 1 UART is initialized |
| `+1..+3` | `baud_id`, `baud_seq`, `baud_ack` | Handshake | Dynamic baud rate (`0..7`) update request/ack |
| `+4..+5` | `tx_head`, `tx_tail` | SPSC indices | Lock-free 64 B USB→UART ring buffer indices |
| `+6` | `rx_ready` | Core 1 ↔ Core 0 | Non-zero = wire length (`4..11`) ready in `rx_pkt[]` |
| `+7` | `rx_ovr` | Core 1 → Core 0 | Sticky UART RX overrun counter |
| `+8..+18` | `rx_pkt[11]` | Core 1 → Core 0 | Pre-framed USB packet `[PID, 1..8 B, crc16_lo, crc16_hi]` |
| `+19..+82` | `tx_buf[64]` | Core 0 → Core 1 | 64-byte USB `EP1 OUT` → UART TX FIFO |

---

## Supported Baud Rates & Clock Modes

At `12.000 MHz` peripheral clock (`ptick`), all 8 supported 8N1 rates fit in 8-bit `LCA`/`LCB` timers with `<= 0.16%` error:

| `baud_id` | Rate (bps) | `PRE` (`2^PRE`) | `B` (`Tbit`) | `A` (`1.5 × Tbit`) | Actual Rate (bps) | Error |
|---:|---:|---:|---:|---:|---:|---:|
| `0` | 9,600 | 3 (÷8) | 156 | 234 | 9,615 | +0.16% |
| `1` | 19,200 | 2 (÷4) | 156 | 234 | 19,231 | +0.16% |
| `2` | 38,400 | 1 (÷2) | 156 | 234 | 38,462 | +0.16% |
| `3` | 57,600 | 1 (÷2) | 104 | 156 | 57,692 | +0.16% |
| `4` | **115,200** (default) | 0 (÷1) | 104 | 156 | 115,385 | +0.16% |
| `5` | 250,000 | 0 (÷1) | 48 | 72 | 250,000 | 0.00% |
| `6` | 500,000 | 0 (÷1) | 24 | 36 | 500,000 | 0.00% |
| `7` | 1,000,000 | 0 (÷1) | 12 | 18 | 1,000,000 | 0.00% |

Clock build modes (`EXT12` 12 MHz, `EXT60` 60 MHz ÷5, crystal-less `INT36` 36 MHz ÷3 locked to USB 1 ms Keep-Alive) all yield the exact `12.000 MHz` core and peripheral clock.

---

## Pinout & Wiring

| Changeling-alpha Pin | Direction | Signal | External Hardware Connection |
|---|---|---|---|
| `ui_in[2:0]`, `uo_out[0]` | In/Out | Host Link SPI | Programming Core 0 (`0x4000`) & Core 1 (`0x4800`) during reset |
| `ui_in[3]` | Input | `CLK_STRAP` | `0` for `EXT12`/`EXT60`, `1` (or switched by FW) for `INT36` |
| `uio[0]` | Bidir | USB `D+` | Series 22–47 Ω resistor to USB `D+`, optional 15 kΩ pull-down |
| `uio[1]` | Bidir | USB `D-` | Series 22–47 Ω resistor to USB `D-`, **1.5 kΩ pull-up to 3.3 V** |
| `uio[2]` | Input | `UART_RX` | Connect to target device's `TX` (3.3 V CMOS logic) |
| `uio[3]` | Output | `UART_TX` | Connect to target device's `RX` (3.3 V CMOS logic) |

---

## Source Layout & Resource Usage

```text
examples/02_usb_uart/
├── Makefile                 Builds single-core ARCH=alpha-lite (default) or dual-core ARCH=alpha
├── firmware/
│   ├── ipc.h                Shared-SRAM lock-free IPC definitions at 0x0300 (ARCH=alpha, VID 1209:C002)
│   ├── uart_isr.S           Single-core interrupt-driven UART RX/TX on LC_LITE (ARCH=alpha-lite)
│   ├── gen_desc.py          Generates pre-packetized descriptors + 8 GET_LINE_CODING replies
│   ├── uart_desc.h          Auto-generated EP0/EP1 descriptors and precomputed baud replies
│   ├── main_c0.c            Core 0 (USB EP0/EP1, plus LC_LITE single-core loop under ARCH=alpha-lite)
│   └── main_c1.c            Core 1 (ARCH=alpha only: full-duplex UART on LC_R1/LC_T1 + CRC-16)
├── sim/
│   └── tb_usb_uart.v        Pin-level testbench (USB Host BFM + UART BFM @ 115.2k/1M, single or dual core)
└── host/
    └── usb_uart_cli.py      PyUSB CLI + Linux PTY serial bridge (--baud, --send, --recv, --pty)
```

Measured memory footprint (`avr-gcc -mmcu=attiny40 -Os`):

| Image | `EXT12` (`.text` / Bin) | `EXT60` (`.text` / Bin) | `INT36` (`.text` / Bin) | `.bss` | Limit |
|---|---|---|---|---:|---:|
| **Core 0** | 1262 B / **1511 B** | 1260 B / **1509 B** | 1406 B / **1655 B** | 22 B | 2048 B |
| **Core 1** | 602 B / **648 B** | 602 B / **648 B** | 602 B / **648 B** | 66 B | 2048 B |

---

## Building, Simulating & Operating

Run from `examples/02_usb_uart/`:

```sh
# Build Core 0 and Core 1 images (default CLK_MODE=EXT12; also EXT60, INT36)
make hex
make hex CLK_MODE=EXT60
make hex CLK_MODE=INT36

# Run single simulation or full 5-corner matrix
make sim CLK_MODE=EXT12
make sim-all

# Clean build artifacts
make clean
```

On hardware (`1209:c002`):

```sh
# Read / change baud rate dynamically
python3 host/usb_uart_cli.py --get-baud
python3 host/usb_uart_cli.py --baud 1000000

# Send text & listen for 1 s, or open a Linux PTY for screen / minicom
python3 host/usb_uart_cli.py --send "AT\r\n" --recv 1.0
python3 host/usb_uart_cli.py --baud 115200 --pty
```
