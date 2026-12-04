# 03_eth_ws2812 — Dual-Core 10BASE-T Art-Net to WS2812 Pixel Controller

> [!NOTE]
> **Targets `ARCH=alpha` (dual-core `8×4` build, e.g. `make ARCH=alpha clean hex` / `make ARCH=alpha sim`).** Although `alpha-lite` includes the fixed IEEE 802.3 Ethernet CRC-32 unit, this application requires two cores (`rdual.v`) to run 10BASE-T MAC + Art-Net parsing concurrently with WS2812 streaming.

PHY-less **10BASE-T Ethernet Art-Net (`OpDmx` + `OpPoll`) to WS2812** LED controller running on Changeling-alpha at **60.000 MHz**, supporting up to a **full 170-LED (510-channel) DMX512 universe** per chip with zero bit-banging and zero frame tearing.

Out of the box it speaks standard **Art-Net 4** on UDP port `6454` (tested with broadcast & unicast `ArtPoll` discovery and `ArtDmx` framing), making it compatible with xLights, WLED, QLC+, TouchDesigner, and [`host/artnet_cli.py`](host/artnet_cli.py).

---

## Architecture Overview

### Data-Plane / Control-Plane Dual-Core Partitioning

| Core | Code Memory | Role | Peripherals Owned |
|---|---|---|---|
| **Core 0** (`0x4000`) | Data Plane & 10BASE-T MAC | Runs [`sdk/drivers/eth_10baset.{h,S}`](../../sdk/drivers/eth_10baset.h): 60 MHz Manchester RX (`UNIT=1`), TX + `TP_IDL`, hardware CRC-32 FCS, periodic 16 ms Normal Link Pulses (NLP). Fast-paths `ArtDmx` directly into the inactive WS2812 SRAM pixel bank (converting DMX `RGB` → wire `GRB` in 14 cycles/pixel) and delegates control frames to Core 1. | Line Cell Pair 0 (`LC_R0`, `LC_T0`), CRC-32, Timer 0 (`EV_OCA` NLP), `uio[3]` ACT LED, `ARB_CORE0` |
| **Core 1** (`0x4800`) | Control Plane & WS2812 TX | Streams the active 800 kHz WS2812 bank via hardware compare-mode `LC_T1`, holds hardware spinlock `LOCK[0]` around bank ownership transitions so Core 0 never tears an active frame, and cooperatively processes `ARP`, `ICMP Echo`, and `ArtPoll`/`ArtPollReply` replies placed in `ETH_BUF` while `LT1` shifts bytes. | Line Cell `LC_T1` (`uio[2]`), hardware `LOCK[0]` |

### Shared 2 KiB SRAM Memory Map (`0x0040..0x083F`)

Core 0 compiles with zero `.data` and zero `.bss` so `eth_frm` is pinned at `0x0040` (`ETH_BUF = 0x0048`), shared directly with Core 1:

| Address Range | Region | Purpose |
|---|---|---|
| `0x0040..0x029B` | `eth_frm[604]` (`.noinit`) | 8 B preamble/SFD + 592 B Ethernet body + 4 B FCS (handles full 512-ch `ArtDmx` = 576 B) |
| `0x0340..0x03BF` | Core 1 stack | Grows down from `0x03BF` (`-DCRT_STACK_TOP=0x03BF`; zero `.data`/`.bss`) |
| `0x03C0..0x03CF` | `struct ws_ipc` header (16 B) | `c1_ready`, `frame_seq`, `latest_bank`, `busy_bank`, `write_bank`, `rx_ready`, `len[2]`, `rx_len`, `tx_len` |
| `0x03D0..0x07CB` | `IPC->bank[2][510]` (1020 B) | Double-buffered GRB pixel banks (up to 170 LEDs each) |
| `0x07CC..0x083F` | Core 0 stack | Grows down from `0x083F` (116 B headroom) |

---

## Pinout & Hardware Wiring

| Changeling-alpha Pin | Direction | Signal | External Hardware Connection |
|---|---|---|---|
| `ui_in[2:0]`, `uo_out[0]` | In/Out | Host Link SPI | Programming Core 0 (`0x4000`) & Core 1 (`0x4800`) during reset |
| `uio[0]` | Output | `ETH_TD+` | Single-ended 10BASE-T TX pair (`TD+`) via series resistor (e.g. `22–33 Ω`) & 1:1 pulse transformer |
| `uio[1]` | Input | `ETH_RD+` | 10BASE-T RX transformer secondary (biased to mid-rail / comparator threshold with `100 Ω` termination) |
| `uio[2]` | Output | `WS2812_DATA` | 800 kHz NRZ LED data line (use 3.3 V → 5 V level shifter for long 5 V LED strips) |
| `uio[3]` | Output | `ACT_LED` | Activity LED (toggles on each accepted `ArtDmx` frame for universe `ARTNET_UNIVERSE`) |

> [!NOTE]
> - **Clocking:** Requires a **60.000 MHz** external clock (`clk_use_ext(0, 0)`) for exact 6-cycle 10BASE-T bit timing (`100 ns/bit`) and 75-cycle WS2812 timing (`1250 ns/bit`, `T0H = 400 ns`, `T1H = 800 ns`).
> - **Normal Link Pulses (NLP):** Production builds set `ETH_NLP_OCR=7500` (`7500 × 128 = 960,000` cycles = **16.000 ms** at 60 MHz) so standard Ethernet switches bring the 10BASE-T link up without auto-negotiation.
> - **Default Network Identity:** MAC `02:C0:FF:EE:00:03`, IPv4 `192.168.4.2`, UDP port `6454`, Art-Net Universe `0` (overrideable at compile time via `-DETH_IP*`, `-DETH_MAC*`, `-DARTNET_UNIVERSE=...` in `APP_CFLAGS` / `CORE1_CFLAGS`).

---

## Source Layout & Resource Usage

```text
examples/03_eth_ws2812/
├── Makefile                 Dual-core SDK build (USE_ETH_10BASET=1, ETH_BUF_SZ=592, ETH_NLP_OCR=7500)
├── firmware/
│   ├── ipc.h                Shared SRAM layout (`0x03C0`) + fixed `ETH_BUF` (`0x0048`) + net defaults
│   ├── main_c0.c            Core 0: 10BASE-T MAC, fast-path ArtDmx RGB->GRB, control-plane handoff
│   └── main_c1.c            Core 1: hardware WS2812 TX (`LC_T1`), ARP/ICMP/ArtPollReply control plane
├── sim/
│   └── tb_eth_ws2812.v      Dual-core pin-level 60 MHz testbench (IEEE 802.3 10BASE-T + WS2812 monitors)
└── host/
    └── artnet_cli.py        Pure-stdlib Art-Net controller (`discover`, `solid`, `pixels`, `rainbow`, `clear`)
```

Measured production memory footprint (`avr-gcc -mmcu=attiny40 -Os`, `ETH_NLP_OCR=7500`):

| Image | Program (`.text` + `.rodata` / `.bin`) | `.data` | `.bss` | `.noinit` | Code Limit |
|---|---:|---:|---:|---:|---:|
| **Core 0** (`main_c0.c` + `eth_10baset.S`) | 1516 B / **1603 B** | 0 B | 0 B | 604 B | 2048 B |
| **Core 1** (`main_c1.c`) | 1638 B / **1793 B** | 0 B | 0 B | 0 B | 2048 B |

---

## Building & Running

### Build Firmware

```sh
make -C examples/03_eth_ws2812 clean hex
```

Produces `build/ETH60/core0.hex` (for `0x4000`) and `build/ETH60/core1.hex` (for `0x4800`), verifying `eth_frm` links at `0x00800040` and both binaries fit under 2048 bytes.

### Run Pin-Level RTL Simulation

```sh
make -C examples/03_eth_ws2812 sim
```

Builds a simulation-tuned firmware image (`ETH_NLP_OCR=25` for 53.3 µs NLP intervals) and runs `tb_eth_ws2812.v`, verifying:
1. Periodic ~100 ns 10BASE-T Normal Link Pulses (`uio[0]`).
2. Broadcast ARP request & 60 B ARP reply (`02:C0:FF:EE:00:03` / `192.168.4.2`).
3. ICMP Echo Ping request & reply checksums.
4. `ArtPoll` → 239-byte `ArtPollReply` discovery (`"Changeling-WS2812"`).
5. Rejection of corrupted-FCS and wrong-universe `ArtDmx` frames.
6. `ArtDmx` RGB→GRB output (`uio[2]`) and `uio[3]` activity LED toggle.
7. Concurrent double-buffer zero-tearing update (`ArtDmx` #3 arriving mid-frame #2) alongside a mid-stream ICMP Ping reply.
8. Full DMX universe frame (512 DMX channels → **170 RGB pixels / 510 wire bytes**, 576 B Ethernet frame) with zero WS2812 timing errors (`ETH_WS2812 SIM PASS`).

### Controlling Over Ethernet

Assign your host Ethernet adapter `192.168.4.1/24` and run (Python 3 stdlib only):

```sh
# Discover the node via ArtPoll
python3 examples/03_eth_ws2812/host/artnet_cli.py --target 192.168.4.255 discover

# Light 30 LEDs warm amber, send individual pixels, or stream a rainbow
python3 examples/03_eth_ws2812/host/artnet_cli.py solid '#FF8010' --count 30
python3 examples/03_eth_ws2812/host/artnet_cli.py pixels '#FF0000' '#00FF00' '#0000FF' '#FFFFFF'
python3 examples/03_eth_ws2812/host/artnet_cli.py rainbow --count 170 --fps 30
```
