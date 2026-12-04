# 05_usb_fs_bulk — USB 2.0 Full-Speed Enumeration & 64-Byte Bulk Loopback

Minimal **USB 2.0 Full-Speed (12.000 Mbit/s)** example built on Core 0 and Changeling-alpha's hardware Line Cell Pair 0 + hardware CRC5/CRC16 at **60.000 MHz** peripheral clock (`cpb = 5`, `CDIV = 1` = 30.000 MHz core clock by default, optional `CDIV = 0` = 60.000 MHz core). Runs identically on both **`ARCH=alpha-lite`** (default) and `ARCH=alpha`.

Supports both **external 60 MHz (`EXT60`)** and **crystal-less SOF-trimmed internal ring oscillator (`INT60`)**, using [`clk_trim_usb_fs_sof()`](../../sdk/include/changeling_clk.h) to jump-trim onto 1.000 ms USB `SOF` EOPs within ~3–5 ms before handing off to tight hardware window tracking.

Demonstrates realistic OS USB 2.0 enumeration (`VID 1209:C005`, `bMaxPacketSize0 = 64`, partial `8 B` Device & `9 B` Config probes, `SET_ADDRESS`, `DEVICE_QUALIFIER` `STALL`, UTF-16LE String descriptors, `GET_STATUS`, `SET_CONFIGURATION`, `GET_CONFIGURATION`, Vendor `GET_INFO`) followed by `64 B` / short / ZLP `EP1` Bulk `OUT -> IN` loopbacks.

---

## Pinout & Wiring

| Changeling-alpha Pin | Direction | Signal | External Hardware Connection |
|---|---|---|---|
| `clk` | Input | `60.000 MHz` | External clock oscillator (`±0.25%`) for `EXT60`; unused in `INT60` |
| `ui_in[2:0]`, `uo_out[0]` | In/Out | Host Link SPI | Programming Core 0 (`0x4000`) during reset |
| `ui_in[3]` | Input | `CLK_STRAP` | `0` for `EXT60`, `1` (or switched by FW) for `INT60` |
| `uio[0]` | Bidir | USB `D+` | Series 22–47 Ω resistor to USB `D+`, **1.5 kΩ pull-up to 3.3 V** (Full-Speed!) |
| `uio[1]` | Bidir | USB `D-` | Series 22–47 Ω resistor to USB `D-` |

> **Full-Speed vs Low-Speed wiring:** Unlike Low-Speed examples (`01_microwire`, `02_usb_uart`), Full-Speed places the **1.5 kΩ pull-up resistor on `D+` (`uio[0]`)**, and [`LC_USB_FS_RX`](../../sdk/include/changeling_lc.h) / [`LC_USB_FS_TX`](../../sdk/include/changeling_lc.h) swap the `D+/D-` pin selection internally so NRZI decoding and `BLEN` bus-turnaround idle match Full-Speed (`J`: `D+=1`, `D-=0`).

---

## Source Layout & Resource Usage

```text
examples/05_usb_fs_bulk/
├── Makefile                   Single-core SDK build (USE_USB_FS=1, CLK_MODE=EXT60|INT60)
├── firmware/
│   └── main.c                 USB 2.0 FS descriptors, EP0 enumeration (+ STALL), EP1 Bulk loopback
├── sim/
│   └── tb_usb_fs_bulk.v       Pin-level 12.000 Mbps host BFM + optional 1 ms SOF trim + 12-stage test
└── host/
    └── usb_fs_bulk_cli.py     PyUSB CLI (--info, --echo, --bench) for VID 1209:C005
```

Measured memory footprint (`avr-gcc -mmcu=attiny40 -Os`, zero warnings) and 7-corner RTL simulation results:

| Mode / Corner | `.text + .data` | Binary Image | `.bss` | SOF Lock Result (`6` frames) | `t_ans` (`ans_min..ans_max`) |
|---|---:|---:|---:|---|---|
| `EXT60`, `CORE_CDIV=1` (`0%` skew) | 1344 B | **1486 / 2048 B** | 216 B | — | `4.75..8.13` bits |
| `EXT60`, `CORE_CDIV=1` (`+0.25%` skew) | 1344 B | **1486 / 2048 B** | 216 B | — | `4.64..8.15` bits |
| `EXT60`, `CORE_CDIV=1` (`-0.25%` skew) | 1344 B | **1486 / 2048 B** | 216 B | — | `4.86..7.86` bits |
| `EXT60`, `CORE_CDIV=0` (`0%` skew) | 1346 B | **1488 / 2048 B** | 216 B | — | `1.75..3.38` bits |
| `INT60`, `CORE_CDIV=1` (`OSC_ERR=1.00`) | 1588 B | **1730 / 2048 B** | 216 B | `trim=201`, `trcnt=60017` (`+0.03%`) | `4.63..8.13` bits |
| `INT60`, `CORE_CDIV=1` (`OSC_ERR=0.90`) | 1588 B | **1730 / 2048 B** | 216 B | `trim=232`, `trcnt=59930` (`-0.12%`) | `5.00..7.75` bits |
| `INT60`, `CORE_CDIV=1` (`OSC_ERR=1.10`) | 1588 B | **1730 / 2048 B** | 216 B | `trim=176`, `trcnt=59959` (`-0.07%`) | `4.63..7.75` bits |

---

## Building, Simulating & Operating

Run from `examples/05_usb_fs_bulk/`:

```sh
# Build external-clock (EXT60) or crystal-less SOF-locked (INT60) Core 0 image
make hex
make hex CLK_MODE=INT60

# Run single pin-level simulation or all 7 corners (4 EXT60 + 3 INT60)
make sim
make sim CLK_MODE=INT60 OSC_ERR=0.90
make sim-all

# Clean build artifacts
make clean
```

On hardware (`1209:c005`):

```sh
python3 host/usb_fs_bulk_cli.py --info
python3 host/usb_fs_bulk_cli.py --echo "Hello Changeling Full-Speed!"
python3 host/usb_fs_bulk_cli.py --bench 200
```
