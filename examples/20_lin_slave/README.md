# 20_lin_slave

Single-core **LIN 2.x auto-baud slave node** using Line Cell Pair 0 (`LC_R0` + `LC_T0` with `LCC_HDX` half-duplex echo blanking), Timer 0 input capture (`TCAP`), and 3-channel hardware PWM. Runs identically on both `ARCH=alpha-lite` and `ARCH=alpha` at **60.000 MHz** peripheral clock / **30.000 MHz** core clock (`CLKCDIV=1`).

## Pinout

| Pin | Function |
| --- | --- |
| `uio[0]` | `LIN_TX` (`LC_T0`, idle high) |
| `uio[1]` | `LIN_RX` (`LC_R0` with `LCC_HDX` + Timer 0 `TCAP`) |
| `uo_out[3]` | `ACT_LED` (toggles on each valid frame) |
| `uo_out[5:7]` | `PWM0..2` RGB output (14.71 kHz, exact 0..255 duty) |
| `ui_in[7:5]` | Digital inputs returned in ID `0x11` byte 0 (`bits [2:0]`) |

## Frames (LIN 2.x enhanced checksum)

| ID | PID | Direction | Payload |
| --- | --- | --- | --- |
| `0x10` | `0x50` | Master → Slave | `[R, G, B]` (3 bytes + checksum) — updates `PWM0..2` |
| `0x11` | `0x11` | Slave → Master | `[PINB[7:5], frame_cnt]` (2 bytes + checksum) |

Auto-baud measures the dominant Break (`>= 12` bit times) and the 5 falling edges of Sync `0x55` (`dt8` = 8 bit times, ±12.5% edge tolerance) on Timer 0 at 3.750 MHz (`TCR_PS(4)`), then selects the Line Cell prescaler (`PRE=4..6`) and bit period `B <= 240` (`A = B/2` for `LCH_SS`).

## Build and Simulate

```sh
make -C examples/20_lin_slave sim-all          # run both alpha-lite and alpha
make -C examples/20_lin_slave ARCH=alpha hex   # build only alpha
```

## Binary Size

- `alpha-lite`: 1,712 / 2,048 bytes (3 B data)
- `alpha`: 1,712 / 2,048 bytes (3 B data)
