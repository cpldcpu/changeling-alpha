# Example 00: Starter Template Project (`00_template/`)

Minimal starting template for a Changeling-alpha firmware application with **`mbx_printf`** host logging, pin-level simulation, and hardware programming in **both 1-wire UART (`uio[7]`) and 4-pin SPI (`ui_in[2:0]`, `uo_out[0]`) modes**.

## What It Demonstrates

1. Formatted host console output over the hardware mailbox (`USE_MBX_PRINTF = 1` -> `mbx_printf(...)`, `mbx_getc()`).
2. Reclaiming `uo_out[0]` (`PORTC[0]`) whenever `CS_N = 1` (or `HOSTCTL.SPIDIS = 1`) alongside `uo_out[3]` and `uio[0]`.
3. Optional host-link interface lockout via CCP-protected `prot_write(REG_HOSTCTL, HOSTCTL_OWDIS)`.
4. End-to-end Verilog verification (`sim/tb_template.v`) and real-hardware loading/console via [`sdk/tools/chload.py`](../../sdk/tools/README.md).

## Start a New Project

```sh
cp -r examples/00_template examples/08_my_app
cd examples/08_my_app
```

## Build & Simulate

```sh
# Build firmware (build/app.elf, build/app.bin, build/app.hex)
make

# Simulate loading, GPIO, and mbx_printf in BOTH SPI and 1-wire modes
make sim
```

## Flash & Live Mailbox Console on Real Hardware

```sh
# Load via 1-wire auto-baud UART on uio[7] (keep CS_N = ui_in[1] HIGH) and attach console
python3 ../../sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 load build/app.hex --console

# Or load and open console in separate steps:
make flash-1w PORT=/dev/ttyUSB0 BAUD=115200
make console-1w PORT=/dev/ttyUSB0

# Send bytes to firmware mbx_getc() while streaming mbx_printf() output:
python3 ../../sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 console --send "A" --until $'\n'

# Same workflow over 4-pin SPI on ui_in[2:0] + uo_out[0]:
make flash-spi SPI_DEV=0,0 SPI_HZ=1000000
make console-spi SPI_DEV=0,0
```

Expected console output:

```text
Changeling OK
#1 rx=0x41 (65)
```

Builds for `ARCH=alpha-lite` by default (single core, unified 4 KB SRAM); pass `ARCH=alpha` for dual-core `rdual` (where you can add a `CORE=1` target using `sdk/mk/changeling.mk`, as in [`examples/02_usb_uart/`](../02_usb_uart/README.md)) or attach Line Cell peripherals via `sdk/include/changeling_lc.h`.
