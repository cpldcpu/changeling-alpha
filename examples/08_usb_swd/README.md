# 08_usb_swd — USB 2.0 Full-Speed CMSIS-DAP v2 SWD Probe

A vendor-class USB 2.0 Full-Speed (`12 Mbit/s`) Bulk **CMSIS-DAP v2** Serial Wire Debug (SWD) probe for ARM Cortex-M and other ADIv5 targets, supporting both **Changeling-alpha-lite** and dual-core **Changeling-alpha**.

## Architecture Variants

| `ARCH` | Cores | USB-FS | SWD Engine | Memory Layout |
| --- | --- | --- | --- | --- |
| `alpha-lite` (default) | Core 0 only | `sdk/drivers/usb_fs.S` on Pair 0 (`HDX`/`CSKIP`/`EOPJ`) | Pair 1 `rlc_lite` synchronous SPI master (`LL_SPI`/`LL_LEN`/`OEM_DDR`, up to `7.5 MHz`) | Split-text (`alpha_lite.ld`, `4074 B` `EXT60`/`INT60`, `_end=0x0126`) |
| `alpha` | Core 0 + Core 1 | Core 0 (`USB_FS_RET_ON_NAK=1`, `ARB_CORE0`) | Core 1 using Line Cell Pair 1 (`LC_T1`/`LC_R1` 1–8 bit + `LCP_OEM_DDR`, up to `7.5 MHz`) | Core 0 `1728 / 2048 B` (`EXT60`) / `1986 / 2048 B` (`INT60`), Core 1 `2004 / 2048 B`, shared SRAM IPC at `0x0400..0x049F` |

> [!NOTE]
> `usb_fs.S` uses 16-bit `lds`/`sts` instructions restricted to data addresses `0x0040..0x00BF`. The split-text `alpha_lite.ld` linker script places `*usb_fs.o(.bss*)` first at `0x800040` while placing `swd_engine` in the upper code half (`0x0980..0x0FFF`).

## Pinout

| Pin | Function | Notes |
| --- | --- | --- |
| `uio[0]` | USB `D+` | 1.5 kΩ pull-up to 3.3 V |
| `uio[1]` | USB `D-` | Full-Speed `12 Mbit/s` (`Pair 0`) |
| `uio[2]` | `SWCLK` | Output (`SWD_CLK_PIN = 2`) |
| `uio[3]` | `SWDIO` | Bidirectional (`SWD_DIO_PIN = 3`, host-driven except during `ACK`/`RDATA`) |
| `uio[4]` | `nRESET` | Open-drain active-low (`SWD_RST_PIN = 4`, external pull-up) |

## USB Descriptors & Supported CMSIS-DAP v2 Commands

- **VID:PID:** `1209:C008` (`Changeling` / `Changeling CMSIS-DAP`)
- **Endpoints:** `EP0` Control + `EP1 OUT (0x01)` / `EP1 IN (0x81)` 64-byte Bulk
- **Commands:**
  - `0x00` `DAP_Info` (`0x01` Vendor, `0x02` Name, `0x04` FW `2.0`, `0xF0`/`0xFE` SWD cap, `0xFF` packet size 64)
  - `0x02` `DAP_Connect` (`SWD`), `0x03` `DAP_Disconnect`
  - `0x04` `DAP_TransferConfigure`, `0x11` `DAP_SWJ_Clock`, `0x13` `DAP_SWD_Configure`
  - `0x10` `DAP_SWJ_Pins`, `0x12` `DAP_SWJ_Sequence` (line reset & JTAG-to-SWD `0xE79E`)
  - `0x05` `DAP_Transfer` (with automatic `ACK=WAIT` retries), `0x06` `DAP_TransferBlock`

## Build & Simulation

```bash
# Default alpha-lite build + pin-level USB+SWD simulation
make -C examples/08_usb_swd clean sim ARCH=alpha-lite

# Dual-core alpha build + simulation (EXT60 & crystal-less INT60)
make -C examples/08_usb_swd clean sim ARCH=alpha CLK_MODE=EXT60
make -C examples/08_usb_swd clean sim ARCH=alpha CLK_MODE=INT60 OSC_ERR=0.95 SOFS=6
```

Both `ARCH=alpha-lite` and `ARCH=alpha` pass [`tb_usb_swd.v`](file:///home/tim/ttapeout/changeling-alpha/examples/08_usb_swd/sim/tb_usb_swd.v) (`USB_SWD SIM PASS`), testing enumeration, `DAP_Info`, JTAG-to-SWD switching (`0xE79E`), DP `IDCODE` (`0x2BA01477`), AP `CSW`/`TAR`/`DRW`, `2x ACK=WAIT` retries, 4-word `DAP_TransferBlock` burst write/readback, and `nRESET` toggling.

## Host Usage (`host/swd_cli.py`)

```bash
python3 examples/08_usb_swd/host/swd_cli.py info
python3 examples/08_usb_swd/host/swd_cli.py idcode
python3 examples/08_usb_swd/host/swd_cli.py write 0x20000000 0xCAFEBABE
python3 examples/08_usb_swd/host/swd_cli.py read  0x20000000
```
