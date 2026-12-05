# 09_usb_jtag — USB 2.0 Full-Speed DirtyJTAG v2 Probe

A USB 2.0 Full-Speed (`12 Mbit/s`) Bulk **DirtyJTAG v2** probe (compatible with OpenOCD `dirtyjtag` and `urjtag`), supporting both **Changeling-alpha-lite** and dual-core **Changeling-alpha**.

## Architecture Variants

| `ARCH` | Cores | USB-FS | JTAG Engine | Memory Layout |
| --- | --- | --- | --- | --- |
| `alpha-lite` (default) | Core 0 only | `sdk/drivers/usb_fs.S` on Pair 0 (`HDX`/`CSKIP`/`EOPJ`) | Pair 1 `rlc_lite` synchronous SPI master (`LL_SPI`/`LL_LEN`, 1–8 bit MSB-first up to `7.5 MHz`) | Split-text (`alpha_lite.ld`, `3086 B` `EXT60`/`INT60`, `_end=0x011F`) |
| `alpha` | Core 0 + Core 1 | Core 0 (`USB_FS_RET_ON_NAK=1`, `ARB_CORE0`) | Core 1 using Line Cell Pair 1 (`LC_T1`/`LC_R1` 1–8 bit MSB-first full-duplex + `LCP_OEM_DDR`) | Core 0 `1588 / 2048 B` (`EXT60`) / `1838 / 2048 B` (`INT60`), Core 1 `806 / 2048 B`, shared SRAM IPC at `0x0400..0x049F` |

## Pinout

| Pin | Function | Direction |
| --- | --- | --- |
| `uio[0]` | USB `D+` | Bidir (`1.5 kΩ` pull-up to `3.3 V`) |
| `uio[1]` | USB `D-` | Bidir (`Pair 0`, `12 Mbit/s`) |
| `uio[2]` | `TCK` | Output (`JTAG_TCK_PIN = 2`) |
| `uio[3]` | `TDI` | Output (`JTAG_TDI_PIN = 3`) |
| `uio[4]` | `TDO` | Input (`JTAG_TDO_PIN = 4`) |
| `uio[5]` | `TMS` | Output (`JTAG_TMS_PIN = 5`) |
| `uio[6]` | `nTRST` | Output active-low (`JTAG_TRST_PIN = 6`) |

## Supported DirtyJTAG v2 Commands

- **VID:PID:** `1209:C009` (`Changeling` / `Changeling DirtyJTAG`)
- **Commands:**
  - `0x00` `CMD_INFO` -> `"DJTAG2\n"` (10 B)
  - `0x01` `CMD_FREQ` (sets JTAG clock delay / `LC_B_REG`, 0-byte reply)
  - `0x02` `CMD_SETSIG` (direct pin control of `TCK`/`TDI`/`TMS`/`nTRST`, 0-byte reply)
  - `0x03` `CMD_XFER` (MSB-first shifts on `TDI`/`TDO` with `NO_READ` `0x80` and `EXTEND` `0x40` support)
  - `0x04` `CMD_CLK` (batches TMS/TDI clock cycles, optional `READOUT` `0x80` final TDO byte)

## Build & Simulation

```bash
# Default alpha-lite build + pin-level USB+JTAG simulation
make -C examples/09_usb_jtag clean sim ARCH=alpha-lite

# Dual-core alpha build + simulation (EXT60 & crystal-less INT60)
make -C examples/09_usb_jtag clean sim ARCH=alpha CLK_MODE=EXT60
make -C examples/09_usb_jtag clean sim ARCH=alpha CLK_MODE=INT60 OSC_ERR=0.95 SOFS=6
```

## Host Usage (`host/jtag_cli.py`)

```bash
python3 examples/09_usb_jtag/host/jtag_cli.py info
python3 examples/09_usb_jtag/host/jtag_cli.py idcode
python3 examples/09_usb_jtag/host/jtag_cli.py shift-ir 0x05
```
