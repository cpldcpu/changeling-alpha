# Changeling-alpha SDK (`sdk/`)

Standardized freestanding hardware headers, startup code, and GNU Make build fragment shared across Changeling-alpha applications and firmware. Defaults to `ARCH=alpha-lite` (single core, unified 4 KB SRAM, `rlc_lite`, CRC-16 + fixed IEEE 802.3 CRC-32) on the `alpha-lite` branch, and also supports dual-core `ARCH=alpha`.

## Layout

| Path | Purpose |
|---|---|
| [include/changeling_regs.h](include/changeling_regs.h) | Single authoritative numeric register map (`0x00..0x3F`, `0x3F00+`), `LC_LITE` (`0x3F60`), `CRC_RESIDUAL_ETH`, memory layout, events, LUTs, and bitfields (both C and `.S` safe) |
| [include/changeling.h](include/changeling.h) | Umbrella header: MMIO accessors, CCP-safe `prot_write()`, timer/delay/CRC/lock helpers; includes `changeling_lc.h`, `changeling_clk.h`, `changeling_dual.h` |
| [include/changeling_lc.h](include/changeling_lc.h) | `lc_setup()`, `lc_lite_uart_setup()`, `lc_lite_ws2812_setup()`, `lc_set_owner()`, and presets `LC_USB_RX`, `LC_USB_TX`, `LC_USB_FS_RX`, `LC_USB_FS_TX`, `LC_WS2812_TX`, `LC_UART_TX`, `LC_UART_RX`, `LC_ETH_RX`, `LC_ETH_TX` |
| [include/changeling_clk.h](include/changeling_clk.h) | Protected clock/divider helpers (`clk_use_ext`, `clk_use_int_ring`, `clk_trim_usb_keepalive`, `clk_trim_usb_fs_sof`) |
| [include/changeling_dual.h](include/changeling_dual.h) | Dual-core startup (`core_start_all()`), identity, halt, arbitration, PM protection, and software events |
| [include/changeling_mbx.h](include/changeling_mbx.h), [drivers/mbx_printf.c](drivers/mbx_printf.c) | Host mailbox inline I/O (`mbx_putc`, `mbx_puts`, `mbx_getc`) and opt-in `USE_MBX_PRINTF=1` formatted `mbx_printf` (`%%`, `%c`, `%s`, `%u`, `%d`/`%i`, `%x`/`%X`) |
| [crt/crt0.S](crt/crt0.S) | Freestanding `avrtiny` (`attiny40`) startup with 4-state safe `ldi r17, 0`, Core 0/1 stack & `.data` offset selection (`-DCRT_STACK_TOP`), optional `-DCRT0_VECTORS` 16-entry IRQ table, `-DCRT0_NO_DATA`/`-DCRT0_NO_BSS` |
| [drivers/usb_ls.h](drivers/usb_ls.h), [drivers/usb_ls.S](drivers/usb_ls.S) | Shared USB Low-Speed device engine parameterized by `USB_CPB`, `USB_ENABLE_EP1`, and `USB_RET_ON_NAK` |
| [drivers/usb_fs.h](drivers/usb_fs.h), [drivers/usb_fs.S](drivers/usb_fs.S) | Shared 60 MHz USB Full-Speed (12 Mbit/s) device engine supporting EP0 Control (64 B + `STALL`) and EP1 Bulk IN/OUT (64 B) + HW CRC5/CRC16 |
| [drivers/eth_10baset.h](drivers/eth_10baset.h), [drivers/eth_10baset.S](drivers/eth_10baset.S) | Shared 60 MHz PHY-less 10BASE-T Ethernet driver (Pair 0 RX/TX, hardware CRC-32, periodic 16 ms NLP link pulses) parameterized by `ETH_BUF_SZ` and `ETH_NLP_OCR` |
| [drivers/i2c_master.h](drivers/i2c_master.h) | Open-drain firmware I2C master with clock stretching timeout, multi-master arbitration, and 9-clock bus recovery |
| [mk/changeling.mk](mk/changeling.mk) | Reusable Makefile rules for `ARCH=alpha-lite\|alpha`, `.elf`/`.bin`/`.hex` (`MAX_CODE_BYTES=2048` default so code at `0x000..0x7FF` stays disjoint from default `.data`/stack at `0x0040..0x083F` in unified 4 KB SRAM), `USE_USB_LS` / `USE_USB_FS` / `USE_ETH_10BASET` / `USE_MBX_PRINTF` / `USE_INTERRUPTS`, `flash-1w` / `flash-spi` / `console-1w` / `console-spi`, `avr-size`, and RTL sources |
| [tools/chload.py](tools/chload.py), [tools/README.md](tools/README.md) | Host loader & live `mbx_printf` console CLI supporting both 1-wire auto-baud UART (`uio[7]`) and 4-pin SPI (`ui_in[2:0]`, `uo_out[0]`), plus `HOSTCTL` lockout |

## Safety by Design

- **C + Assembly single source of truth:** `#include <changeling.h>` works cleanly in `.S` files without duplicating register offsets.
- **Compile-time CCP guard:** Protected registers (`CLKCTL`, `CLKCDIV`, `LCOWN`, `ARB`, `PMCR`, `PMLIM`, `HOSTCTL`) are written only through `prot_write(...)` or typed SDK helpers (`clk_set_div`, `lc_set_owner`, etc.), preventing silent runtime drops from missing `CCP = 0xD8`.
- **Backwards compatibility:** [`src/rsoc8/fw/rpe.h`](../src/rsoc8/fw/rpe.h) delegates to `sdk/include/changeling.h` with `CHANGELING_LEGACY_PROT_LVALUES`, keeping the internal regression suite intact.
