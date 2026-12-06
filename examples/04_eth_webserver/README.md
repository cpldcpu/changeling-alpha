# 04_eth_webserver — PHY-less 10BASE-T HTTP/1.0 Web Server & Control Node

> [!NOTE]
> Builds for both **`ARCH=alpha-lite`** (default: single-core `60 MHz` peripherals / `CLKCDIV=1` `30 MHz` core in unified 4 KB SRAM) and **`ARCH=alpha`** (dual-core `8×4`, `60 MHz` peripherals / `CLKCDIV=1` `30 MHz` core).

PHY-less **10BASE-T Ethernet tiny web server & hardware control node** running on Changeling-alpha at **60.000 MHz peripherals / 30.000 MHz core** (`clk_use_ext(1, 0)`). Serving both an **HTML5 control dashboard (`/`)** and a **JSON telemetry/control API (`/api`)** over stateless single-segment TCP port `80`, it lets a browser, `curl`, or [`host/web_cli.py`](host/web_cli.py) monitor a live **LM75 I2C temperature sensor** and three digital inputs while adjusting three hardware **PWM channels** and two digital outputs.

---

## Architecture Overview

### Data-Plane / Control-Plane Dual-Core Partitioning

| Core | Code Memory | Role | Peripherals Owned |
|---|---|---|---|
| **Core 0** (`0x4000`) | 10BASE-T MAC & Network Stack | Runs [`sdk/drivers/eth_10baset.{h,S}`](../../sdk/drivers/eth_10baset.h): 60 MHz Manchester RX (`UNIT=1`), TX + `TP_IDL`, hardware CRC-32 FCS, periodic 16 ms Normal Link Pulses (NLP). Handles ARP, ICMP Echo Ping, and zero-buffer stateless single-segment TCP port `80` (`SYN -> SYN\|ACK`, `PSH\|ACK -> FIN\|PSH\|ACK`, `FIN\|ACK -> ACK`), handing HTTP payloads to Core 1 in shared SRAM. | Line Cell Pair 0 (`LC_R0`, `LC_T0`), CRC-32, Timer 0 (`EV_OCA` NLP), `ARB_CORE0` |
| **Core 1** (`0x4800`) | HTTP Server & Hardware I/O | Parses HTTP routes (`/` vs `/api`) and URL query parameters (`?p0=..&p1=..&p2=..&g=..`), drives hardware `PWM0..2` (`uo_out[5:7]`) and `uio[3:2]` GPIO outputs, polls the LM75 sensor over open-drain I2C via [`sdk/drivers/i2c_master.h`](../../sdk/drivers/i2c_master.h), reads `ui_in[7:5]`, and formats the HTML/JSON HTTP/1.0 response in `ETH_BUF + 54`. | Hardware `PWM0..2` (`PWMC_PS(4)`, `PWMTOP=255`, ~14.65 kHz), `DDR`/`PORT` (`uio[5:2]`), `PINB[7:5]` (`ui_in[7:5]`) |

### Single-Core `alpha-lite` Unified 4 KB SRAM Map (`firmware/alpha_lite.ld`)

On `ARCH=alpha-lite`, `crt0`, `eth_10baset.S` (`CLKCDIV=1` 30 MHz core / 60 MHz peripherals, fixed IEEE 802.3 CRC-32), `main_c0.c`, and `main_c1.c` (with a compact open-drain LM75 I2C helper) link into one image packed around the fast `0x0040..0x024F` RAM window (`rsingle.v` physical `0x800..0xA0F`):

| Range | Physical SRAM | Region | Purpose |
|---|---|---|---|
| `0x0000..0x07FF` | `0x000..0x7FF` | `text0` (`2048 B`) | `crt0` + `eth_10baset` + `main_c0` + `poll_i2c`/`i2c_q`/`i2c_wr` (`2022 B`) |
| `0x0040..0x024F` | `0x800..0xA0F` | `data` (`528 B`) | `eth_frm[428]` (`ETH_BUF_SZ=416`) at `0x0040` + `13 B` `.bss` + `86 B` stack (`CRT_STACK_TOP=0x024F`) |
| `0x0A10..0x0FFF` | `0xA10..0xFFF` | `text1` (`1520 B`) | HTTP/HTML/JSON formatting, query parser, remaining I2C/PWM helpers (`1468 B`) |

### Shared 2 KiB SRAM Memory Map (`ARCH=alpha`, `0x0040..0x083F`)

Core 0 compiles with zero `.data` and zero `.bss` so `eth_frm` is pinned at `0x0040` (`ETH_BUF = 0x0048`). Scalar IPC registers sit at `0x0400` in [`firmware/ipc.h`](firmware/ipc.h):

| Address Range | Region | Purpose |
|---|---|---|
| `0x0040..0x034B` | `eth_frm[780]` (`.noinit` on Core 0) | 8 B preamble/SFD + 768 B Ethernet body + 4 B FCS (shared RX/TX packet buffer) |
| `0x034C..0x03FF` | Core 1 stack | Grows down from `0x03FF` (`-DCRT_STACK_TOP=0x03FF`, 180 B headroom) |
| `0x0400..0x041F` | Shared IPC scalars (`20 B` used) | `IPC_C1_READY`, `IPC_REQ_READY`, `IPC_REQ_OFF`, `IPC_REQ_LEN`, `IPC_RESP_LEN`, `IPC_HTTP_REQS`, `IPC_PWM0..2`, `IPC_GPIO_OUT`, `IPC_I2C_OK`, `IPC_I2C_RAW`, `IPC_T_IDLE` |
| `0x0420..0x043F` | Core 1 `.bss` (`3 B` used) | `-Wl,--section-start=.data=0x800420` (`wp` response cursor + `i2c_err`) |
| `0x0440..0x083F` | Core 0 stack | Grows down from `0x083F` (1024 B headroom) |

---

## Pinout & Hardware Wiring

| Changeling-alpha Pin | Direction | Signal | External Hardware Connection |
|---|---|---|---|
| `ui_in[2:0]`, `uo_out[0]` | In/Out | Host Link SPI | Programming Core 0 (`0x4000`) & Core 1 (`0x4800`) during reset |
| `uio[0]` | Output | `ETH_TD+` | Single-ended 10BASE-T TX (`TD+`) via series resistor (`22–33 Ω`) & 1:1 pulse transformer |
| `uio[1]` | Input | `ETH_RD+` | 10BASE-T RX transformer secondary (biased to mid-rail / comparator threshold with `100 Ω` termination) |
| `uio[3:2]` | Output | `GPIO_OUT[1:0]` | Two digital outputs (`g=0..3` query parameter / `"gpio"` in JSON) |
| `uio[4]` | Open-Drain | `I2C_SDA` | I2C SDA to LM75 temperature sensor (`0x48`), requires external pull-up (e.g. `4.7 kΩ`) |
| `uio[5]` | Open-Drain | `I2C_SCL` | I2C SCL to LM75 temperature sensor (`0x48`), requires external pull-up (e.g. `4.7 kΩ`) |
| `uo_out[5:7]` | Output | `PWM0..PWM2` | Three 8-bit hardware PWM outputs (`~14.65 kHz` at 60 MHz, startup duties `64`, `128`, `192`) |
| `ui_in[7:5]` | Input | `DIN[2:0]` | Three digital inputs (`PINB[7:5]`, reported in HTML `In: <n>` and JSON `"in": <n>`) |

> [!NOTE]
> - **Clocking:** Requires a **60.000 MHz** external clock with `clk_use_ext(1, 0)` (**60.000 MHz** peripherals, **30.000 MHz** core via `CLKCDIV=1`) for exact 6-cycle 10BASE-T bit timing (`100 ns/bit`).
> - **Normal Link Pulses (NLP):** Production builds set `ETH_NLP_OCR=7500` (`7500 × 128 = 960,000` cycles = **16.000 ms** at 60 MHz).
> - **Default Network Identity & Sensor Address:** MAC `02:C0:FF:EE:00:04`, IPv4 `192.168.4.2`, TCP port `80`, 7-bit LM75 I2C address `0x48` (overrideable via `-DETH_MAC*`, `-DETH_IP*`, `-DHTTP_PORT=...`, `-DLM75_ADDR=...`).

---

## Source Layout & Resource Usage

```text
examples/04_eth_webserver/
├── Makefile                 Builds single-core ARCH=alpha-lite (default) or dual-core ARCH=alpha
├── firmware/
│   ├── alpha_lite.ld        Split-code unified 4 KB linker script (text0 / data / text1)
│   ├── ipc.h                Shared SRAM map (`ETH_BUF=0x0048`, scalar IPC at `0x0400`) + net defaults
│   ├── main_c0.c            10BASE-T MAC, ARP, ICMP Echo, stateless single-segment TCP:80
│   └── main_c1.c            HTTP/1.0 HTML/JSON server, query parser, LM75 I2C, PWM0..2, GPIO
├── sim/
│   └── tb_eth_webserver.v   Pin-level 60 MHz testbench (10BASE-T + open-drain LM75 + PWM monitor)
└── host/
    └── web_cli.py           Pure-stdlib HTTP JSON CLI (`status`, `set`, `watch`)
```

Measured production memory footprint (`avr-gcc -mmcu=attiny40 -Os`, `ETH_NLP_OCR=7500`):

- **`ARCH=alpha-lite` (single core, unified 4 KB SRAM):** `.text0 + .rodata0` = `2022 / 2048 B`, `.text1 + .rodata1` = `1468 / 1520 B`, `.noinit + .bss` = `441 B` (`_end = 0x01F9`, `86 B` stack headroom below `0x024F`), combined image **`4044 / 4096 B`**.
- **`ARCH=alpha` (dual core):**

| Image | Program (`avr-size` / `.bin`) | `.data` | `.bss` | `.noinit` | Code Limit |
|---|---:|---:|---:|---:|---:|
| **Core 0** (`main_c0.c` + `eth_10baset.S`) | 1810 B / **1893 B** | 0 B | 0 B | 780 B | 2048 B |
| **Core 1** (`main_c1.c`) | 1678 B / **1966 B** | 0 B | 3 B | 0 B | 2048 B |

---

## Building & Running

### Build Firmware

```sh
# Single-core alpha-lite (default -> build/ETH60/core0.hex at 0x4000)
make -C examples/04_eth_webserver clean hex

# Dual-core alpha (build/ETH60/core0.hex + core1.hex)
make -C examples/04_eth_webserver clean hex ARCH=alpha
```

### Run Pin-Level RTL Simulation

```sh
make -C examples/04_eth_webserver sim
```

Builds a simulation-tuned image (`ETH_NLP_OCR=25` for 53.3 µs NLP intervals) and runs `tb_eth_webserver.v` (verified `ETH_WEBSERVER SIM PASS` on both `alpha-lite` and `alpha` with `CLKCDIV=1` 30 MHz core / 60 MHz peripherals), verifying:
1. Periodic ~100 ns 10BASE-T Normal Link Pulses (`uio[0]`).
2. Broadcast ARP request & 60 B ARP reply (`02:C0:FF:EE:00:04` / `192.168.4.2`).
3. ICMP Echo Ping request & reply checksums.
4. TCP three-way handshake (`SYN` → `SYN|ACK`) and `GET /` returning the HTML5 dashboard (`24.5 C`, `In: 5`).
5. Control request `GET /?p0=200&p1=50&p2=10&g=3` with a 32-byte TCP header (12 B options), measuring `uio[3:2] == 2'b11` and hardware PWM duty cycles on `uo_out[5:7]`.
6. Updated LM75 temperature (`31.0 C`) and `ui_in[7:5] = 3'b011` (`3`) reflected in `GET /api` JSON (`ETH_WEBSERVER SIM PASS`).

### Controlling Over HTTP / Python CLI

Assign your host Ethernet adapter `192.168.4.1/24` and open `http://192.168.4.2/` in a browser, use `curl`, or run [`host/web_cli.py`](host/web_cli.py) (Python 3 stdlib only):

```sh
# Query JSON telemetry via curl
curl http://192.168.4.2/api

# Or use the bundled CLI
python3 examples/04_eth_webserver/host/web_cli.py status
python3 examples/04_eth_webserver/host/web_cli.py set --p0 200 --p1 50 --p2 10 --gpio 3
python3 examples/04_eth_webserver/host/web_cli.py watch --interval 1.0
```
