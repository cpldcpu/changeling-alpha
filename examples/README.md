# Changeling-alpha Example Projects

Standalone, pin-level application projects built on top of [`sdk/`](../sdk/README.md). Each project lives in a numbered subdirectory with firmware sources, descriptor/asset generators, a standalone Verilog testbench (`sim/`), host tools (`host/`), a minimal `Makefile`, and documentation.

Select the target architecture when building (`ARCH=alpha-lite` default on the `alpha-lite` branch, where the silicon is hardened for 60 MHz with `CLKCDIV=1` = 30 MHz core and `06_osc_test`/`07_rgb_pwm` firmware defaults use 30 MHz settings; or `ARCH=alpha` for the full dual-core variant):

On `ARCH=alpha` the shared data memory is 4 KB (`0x0040`–`0x103F`). The default linker region and the stacks stay in the lower 2 KB, so all examples run unchanged; the upper 2 KB (`SRAM_HI_BASE`, `SRAM_HI_SIZE`) is free for buffers. `alpha` also has two CRC units of the `alpha-lite` type: `crc_setup()`/`CRCIN` for unit 0 and `crc1_setup()`/`CRC1IN` for unit 1, so for instance a USB and an Ethernet port can check their frames at the same time.

| Directory | Application | `alpha-lite` (`4×4`, 1 core) | `alpha` (`8×4`, 2 cores) | Peripherals Used |
|---|---|---|---|---|
| [00_template/](00_template/README.md) | Starter dual-mode project template (`mbx_printf`, SPI + 1-wire sim/flash, freed `uo_out[0]`, `EV_MBX`) | Single core (`rsingle`) | Core 0 (`rdual`) | Mailbox (`mbx_printf`, `EV_MBX`, `MBDATA`), `PORTC` (`uo_out[0]`, `uo_out[3]`), `uio[0]`, optional `HOSTCTL` |
| [01_microwire/](01_microwire/README.md) | USB Low-Speed to WS2812 bridge (`cpldcpu/u-wire` / Little-Wire v1.2 compatible) | 12 MHz (`rlc_lite` TX) | 12 MHz (`LC_T1`) | Line Cell Pair 0 (USB), Pair 1 WS2812 TX (`LC_LITE` / `LC_T1`), Timer capture, CRC5/CRC16, optional internal osc trim |
| [02_usb_uart/](02_usb_uart/README.md) | Full-duplex USB Low-Speed to 8N1 UART bridge (9.6 kbps–1 Mbps dynamic CDC baud) | 1 core + ISRs (`rlc_lite`) | 2 cores + IPC (`LC_R1`/`T1`) | Pair 0 (USB EP0+EP1), Pair 1 (`LC_LITE` / UART RX+TX), Timer capture, CRC5/CRC16 |
| [03_eth_ws2812/](03_eth_ws2812/README.md) | PHY-less 10BASE-T Art-Net (`OpDmx` + `OpPoll`) to WS2812 controller (170 LED full universe) | — *(needs 2 cores; CRC-32 is present on `alpha-lite`)* | 60 MHz (2 cores) | Pair 0 (10BASE-T RX/TX), `LC_T1` (WS2812), Hardware CRC-32, Timer 0, `LOCK[0]`, `ARB_CORE0` |
| [04_eth_webserver/](04_eth_webserver/README.md) | PHY-less 10BASE-T HTTP/1.0 web server & I2C/PWM/GPIO control node (`/` HTML + `/api` JSON) | 60 MHz (`CDIV=1`, 1 core) | 60 MHz (2 cores) | Pair 0 (10BASE-T RX/TX), Hardware CRC-32, Timer 0, `PWM0..2`, `I2C` (`uio[4:5]`), `GPIO`, (`ARB_CORE0` on `alpha`) |
| [05_usb_fs_bulk/](05_usb_fs_bulk/README.md) | USB 2.0 Full-Speed (12 Mbit/s) enumeration + 64-byte Bulk loopback (`VID 1209:C005`) | 60 MHz (`EXT60`/`INT60`, `CDIV=1`) | 60 MHz (`EXT60`/`INT60`) | Pair 0 (USB FS `D+/D-` with `BLEN` + active-J rearm), Hardware CRC5/CRC16, optional SOF clock trim |
| [06_osc_test/](06_osc_test/README.md) | Internal ring & ~98.6 kHz relaxation oscillator bring-up, 8-point sweep & closed-loop lock via UART | 30 MHz lock (`2400`) | 60 MHz lock (`4800`) | `rpe_clk_analog` ring/relax, `TRCNT` freq counter, `CKC_LOOP`, `CLKOUT` (`uo_out[1]`), `DBG` (`uo_out[2]`), Pair 0 UART |
| [07_rgb_pwm/](07_rgb_pwm/README.md) | Interrupt-driven 3-channel RGB PWM rainbow with `sleep()` between Timer 0 & button interrupts | 30 MHz (`PWMC_PS(3)`) | 60 MHz (`PWMC_PS(4)`) | `PWM0..2` (`uo_out[5:7]`), 16-bit Timer 0 (`VEC_OCA` ISR), pin change (`VEC_PC` on `uio[0]`), `sleep()`, `PORTC` |
| [08_usb_swd/](08_usb_swd/README.md) | USB 2.0 Full-Speed (12 Mbit/s) CMSIS-DAP v2 SWD probe (`VID 1209:C008`, OpenOCD / pyOCD) | 60 MHz (`CDIV=1`, 1 core, `rlc_lite` SPI 7.5 MHz) | 60 MHz (`EXT60`/`INT60`, 2 cores) | Pair 0 (USB FS `D+/D-` with `HDX`/`CSKIP`/`EOPJ`), Pair 1 `LC_LITE` (`SPI`/`OEM_DDR`) / `LC_T1`/`LC_R1` (`SWCLK`/`SWDIO` + open-drain `nRESET`), Hardware CRC5/CRC16 |
| [09_usb_jtag/](09_usb_jtag/README.md) | USB 2.0 Full-Speed (12 Mbit/s) DirtyJTAG v2 IEEE 1149.1 JTAG probe (`VID 1209:C009`) | 60 MHz (`CDIV=1`, 1 core, `rlc_lite` SPI 7.5 MHz) | 60 MHz (`EXT60`/`INT60`, 2 cores) | Pair 0 (USB FS `D+/D-` with `HDX`/`CSKIP`/`EOPJ`), Pair 1 `LC_LITE` `SPI` / `LC_T1`/`LC_R1` (`TCK`/`TDI`/`TDO`/`TMS`/`nTRST`), Hardware CRC5/CRC16 |
| [10_ps2_host/](10_ps2_host/README.md) | Basic open-drain PS/2 keyboard host (`0xEE` echo, `0xED` LEDs, Set-2 scan code decode) | 60 MHz (`CDIV=1`, 1 core) | 60 MHz (`CDIV=1`, Core 0) | `LC_R0` external clock + hardware start/parity/stop framing (`LCK_CEN`, `LCH_SS`, `LCX_PAR_ODD`), `REG_ODE` (`uio[0:1]`), `EV_DLY`, `MBDATA` |
| [11_can_bus/](11_can_bus/README.md) | Basic 250 kbit/s CAN 2.0A node (5-bit hardware bit stuffing, `LCX_NOSTUFF`, `LCP_MON` ACK + CRC-15 echo/invert) | 60 MHz (`CDIV=1`, 1 core) | 60 MHz (`CDIV=1`, Core 0) | Pair 0 `LC_R0`/`LC_T0` (`LCR_LIM(5)`, `LCR_RMODE`, multi-bit `LEN`, `LCX_NOSTUFF`, `LCP_MON`/`LCS_ARB`, edge resync), Hardware CRC-15 (`0x4599`), `REG_ODE`, `EV_DLY`, `MBDATA` |

## Prerequisites

- **Firmware build:** `avr-gcc`, `avr-objcopy`, `avr-size` (`avrtiny` / `attiny40` freestanding target; [`sdk/crt/crt0.S`](../sdk/crt/crt0.S) and the small C library in [`sdk/lib/`](../sdk/lib/) replace `avr-libc`) and `python3`.
- **RTL simulation:** `iverilog` and `vvp` (Icarus Verilog).
- **Host CLI & programming:** `python3` (`pyserial` for 1-wire UART `chload.py` and `06_osc_test`; `spidev` or `pyftdi` for SPI `chload.py`; `pyusb` for USB examples `01`/`02`/`08`/`09`; stdlib-only for Ethernet examples `03`/`04`).

## Programming Hardware

Every example using `sdk/mk/changeling.mk` provides `flash-1w` and `flash-spi` targets via [`sdk/tools/chload.py`](../sdk/tools/README.md):

```sh
# 1-wire auto-baud UART on uio[7] (keep CS_N = ui_in[1] high)
make -C 00_template flash-1w PORT=/dev/ttyUSB0 BAUD=115200

# 4-pin SPI on ui_in[2:0] + uo_out[0]
make -C 00_template flash-spi SPI_DEV=0,0 SPI_HZ=1000000
```
