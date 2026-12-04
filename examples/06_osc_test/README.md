# 06_osc_test — Internal Ring & Relaxation Oscillator Test

Standalone single-core bring-up and characterization example for Changeling-alpha's hardened analog clock macro (`rpe_clk_analog`), testing both the **8-bit trimmed current-controlled ring oscillator** and the **~98.6 kHz relaxation oscillator**, the hardware frequency counter (`TRCNT`), hardware closed-loop auto-trim (`CKC_LOOP`), `CLKOUT`, and `DBG` over **115,200 8N1 UART**.

> [!NOTE]
> Under the default **`ARCH=alpha-lite`** build, firmware configures and locks the ring oscillator at **30.000 MHz** (`target = 2400`, starting `OSCTRIM = 96`, `CLKOUT` `/16` = `1.875 MHz`). Pass `ARCH=alpha` for the **60.000 MHz** target (`target = 4800`, `OSCTRIM = 128`, `CLKOUT` `/16` = `3.750 MHz`) described in the 60 MHz table below.

---

## What It Tests

1. **Relaxation oscillator (`clk_slow`):** Enables `CKC_RELAXEN` and measures 32 periods against the external 60 MHz clock (`RELAX=19472` -> `98.6 kHz`), while exposing `clk_slow` continuously on `DBG` (`uo_out[2]`).
2. **8-point monotonic trim sweep:** Auto-detects `ui_in[4]` (`REF_PIN` = 100 kHz reference; falls back cleanly to `clk_slow` if unconnected) and measures `TRCNT` at `OSCTRIM = {0, 32, 64, 96, 128, 160, 201, 255}`.
3. **Co-running bias check (`BOTH=`):** Measures `trim = 201` with `CKC_RELAXEN` enabled (`both_active`) so any shared-bias frequency pull is immediately visible.
4. **Hardware closed-loop 60 MHz lock (`CKC_LOOP`):** Runs hardware `CKC_LOOP` toward `4800` counts (8 periods × 10 µs × 60 MHz) and switches CPU + `CLKOUT` (`/16` on `uo_out[1]`) onto the locked internal ring oscillator.
5. **Interactive UART monitor:** Accepts `+` / `-` (1-LSB trim step), `0`–`7` (jump to sweep table point), `r` (toggle `CKC_RELAXEN` on/off on `uo_out[2]`), and `l` (re-run `CKC_LOOP`).

---

## Pinout & Wiring

| Changeling-alpha Pin | Direction | Signal | External Connection |
|---|---|---|---|
| `clk` | Input | `60.000 MHz` | Optional external reference clock (used for UART baud & `RELAX=` if connected) |
| `ui_in[2:0]`, `uo_out[0]` | In/Out | Host Link SPI | Programming Core 0 (`0x4000`) during reset |
| `ui_in[3]` | Input | `CLK_STRAP` | `0` (`EXT60` at boot; switches to internal ring in FW) |
| `ui_in[4]` | Input | `REF_PIN` | Optional 100.000 kHz reference square wave (falls back to `clk_slow` if absent) |
| `uo_out[1]` | Output | `CLKOUT` | System clock ÷ 16 (`3.750 MHz` when locked to `60.00 MHz`) |
| `uo_out[2]` | Output | `DBG` (`sel=15`) | Synchronized relaxation oscillator output (`~98.6 kHz` when `RLX=1`) |
| `uio[2]` | Input | `UART_RX` | Connect to USB-UART TX (`115200 8N1`, 3.3 V) |
| `uio[3]` | Output | `UART_TX` | Connect to USB-UART RX (`115200 8N1`, 3.3 V) |

---

## Measured Firmware Size & 3-Corner Simulation Results

`avr-gcc -mmcu=attiny40 -Os` (`0` warnings): `1150 B` Program, `2 B` RAM (`.bss`), **`1248 / 2048 B`** binary image (`624` words).

| Corner (`OSC_ERR`) | `RELAX=` (`DBG` pin `uo_out[2]`) | Sweep `T=0..255` (`C`) | `LOCK` Trim & `TRCNT` | Direct `CLKOUT` (`uo_out[1]` × 16) |
|---:|---|---|---|---:|
| `1.00` (Nominal) | `19472` (`98.550 kHz`) | `5575` .. `22867` | `T=201` (`C=4785`) | **`60.017 MHz`** |
| `0.90` (−10% slow) | `19472` (`98.554 kHz`) | `5018` .. `20582` | `T=233` (`C=4794`) | **`60.118 MHz`** |
| `1.10` (+10% fast) | `19472` (`98.617 kHz`) | `6133` .. `25154` | `T=175` (`C=4815`) | **`59.959 MHz`** |

---

## Building, Simulating & Operating

Run from `examples/06_osc_test/`:

```sh
# Build Core 0 firmware
make hex

# Run pin-level RTL simulation (or all 3 process corners)
make sim
make sim-all

# Clean build artifacts
make clean
```

On hardware (`115200 8N1`):

```sh
python3 host/osc_test_cli.py /dev/ttyUSB0 --ref-khz 100
python3 host/osc_test_cli.py /dev/ttyUSB0 --cmd "+r"
```
