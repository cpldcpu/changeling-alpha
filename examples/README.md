# Changeling-alpha Example Projects

Standalone, pin-level application projects built on top of [`sdk/`](../sdk/README.md). Each project lives in a numbered subdirectory with firmware sources, descriptor/asset generators, a standalone Verilog testbench (`sim/`), host tools (`host/`), a minimal `Makefile`, and documentation.

Whereas `src/rsoc8/fw/examples/` contains short API snippets targeting the internal firmware regression harness, projects in `examples/` are complete applications meant to be loaded onto the chip through either the 4-pin SPI host link (`ui_in[2:0]`, `uo_out[0]`) or the 1-wire auto-baud UART host link (`uio[7]`) using [`sdk/tools/chload.py`](../sdk/tools/README.md).

## Projects

| Directory | Application | Cores | Clock | Peripherals Used |
|---|---|---|---|---|
| [00_template/](00_template/README.md) | Starter dual-mode project template (`mbx_printf`, SPI + 1-wire sim/flash, freed `uo_out[0]`, `EV_MBX`) | 1 (Core 0 starter) | 60 MHz (`EXT60`) | Mailbox (`mbx_printf`, `EV_MBX`, `MBDATA`), `PORTC` (`uo_out[0]`, `uo_out[3]`), `uio[0]`, optional `HOSTCTL` lockout |
| [01_microwire/](01_microwire/README.md) | USB Low-Speed to WS2812 bridge (`cpldcpu/u-wire` / Little-Wire v1.2 compatible) | 1 (Core 0 only) | 12 MHz (`EXT12` / `EXT60` ÷5 / crystal-less `INT36` ÷3) | Line Cell Pair 0 (USB), Line Cell `T1` (WS2812), Timer capture, CRC5/CRC16, optional internal ring oscillator trim |
| [02_usb_uart/](02_usb_uart/README.md) | Full-duplex USB Low-Speed to 8N1 UART bridge (9.6 kbps–1 Mbps dynamic CDC baud) | 2 (Core 0 USB + Core 1 UART) | 12 MHz (`EXT12` / `EXT60` ÷5 / crystal-less `INT36` ÷3) | Pair 0 (USB EP0+EP1), Pair 1 (UART RX/TX), Shared SRAM IPC, `ARB_CORE0`, Timer capture, CRC5/CRC16 |
| [03_eth_ws2812/](03_eth_ws2812/README.md) | PHY-less 10BASE-T Art-Net (`OpDmx` + `OpPoll`) to WS2812 controller (170 LED full universe) | 2 (Core 0 MAC/ArtDmx + Core 1 Control/WS2812) | 60 MHz (`EXT60`) | Pair 0 (10BASE-T RX/TX), `LC_T1` (WS2812), Hardware CRC-32, Timer 0 (`EV_OCA` 16 ms NLP), `LOCK[0]`, `ARB_CORE0` |
| [04_eth_webserver/](04_eth_webserver/README.md) | PHY-less 10BASE-T HTTP/1.0 web server & I2C/PWM/GPIO control node (`/` HTML + `/api` JSON) | 2 (Core 0 MAC/TCP + Core 1 HTTP/I2C/PWM) | 60 MHz (`EXT60`) | Pair 0 (10BASE-T RX/TX), Hardware CRC-32, Timer 0 (`EV_OCA` 16 ms NLP), `PWM0..2`, `I2C` (`uio[4:5]`), `GPIO`, `ARB_CORE0` |
| [05_usb_fs_bulk/](05_usb_fs_bulk/README.md) | USB 2.0 Full-Speed (12 Mbit/s) enumeration + 64-byte Bulk loopback (`VID 1209:C005`) | 1 (Core 0 only) | 60 MHz (`EXT60` / crystal-less `INT60` SOF-trimmed) | Pair 0 (USB FS `D+/D-` with `BLEN` + active-J rearm), Hardware CRC5/CRC16, optional SOF clock trim |
| [06_osc_test/](06_osc_test/README.md) | Internal ring & ~98.6 kHz relaxation oscillator bring-up, 8-point sweep & 60 MHz lock via UART | 1 (Core 0 only) | `EXT60` + internal `osc_ring_cc` & `osc_relax` | `rpe_clk_analog` ring/relax, `TRCNT` freq counter, `CKC_LOOP`, `CLKOUT` (`uo_out[1]`), `DBG` (`uo_out[2]`), Pair 0 UART (`uio[2:3]`) |
| [07_rgb_pwm/](07_rgb_pwm/README.md) | Interrupt-driven 3-channel RGB PWM rainbow with `sleep()` between Timer 0 & button interrupts | 1 (Core 0 only) | 60 MHz (`EXT60`) | `PWM0..2` (`uo_out[5:7]`), 16-bit Timer 0 (`VEC_OCA` ISR), pin change (`VEC_PC` on `uio[0]`), `sleep()`, `PORTC` (`uo_out[0,3,4]`) |

## Prerequisites

- **Firmware build:** `avr-gcc`, `avr-objcopy`, `avr-size` (`avrtiny` / `attiny40` freestanding target; [`sdk/crt/crt0.S`](../sdk/crt/crt0.S) replaces `avr-libc`) and `python3`.
- **RTL simulation:** `iverilog` and `vvp` (Icarus Verilog).
- **Host CLI & programming:** `python3` (`pyserial` for 1-wire UART `chload.py` and `06_osc_test`; `spidev` or `pyftdi` for SPI `chload.py`; `pyusb` for USB examples `01`/`02`; stdlib-only for Ethernet examples `03`/`04`).

## Programming Hardware

Every example using `sdk/mk/changeling.mk` provides `flash-1w` and `flash-spi` targets via [`sdk/tools/chload.py`](../sdk/tools/README.md):

```sh
# 1-wire auto-baud UART on uio[7] (keep CS_N = ui_in[1] high)
make -C 00_template flash-1w PORT=/dev/ttyUSB0 BAUD=115200

# 4-pin SPI on ui_in[2:0] + uo_out[0]
make -C 00_template flash-spi SPI_DEV=0,0 SPI_HZ=1000000
```
