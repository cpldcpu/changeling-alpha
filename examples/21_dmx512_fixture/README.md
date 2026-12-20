# 21_dmx512_fixture

Single-core **DMX512-A RGB dimmer fixture** (250 kbaud, 8N2) using Line Cell `LC_R0` (`LCH_SS` + `LCS_FERR` framing-error Break detection) and 3-channel hardware PWM. Uses a zero-buffer streaming state machine that handles full 512-slot frames in O(1) RAM. Runs identically on both `ARCH=alpha-lite` and `ARCH=alpha` at **60.000 MHz** peripheral clock / **30.000 MHz** core clock (`CLKCDIV=1`).

## Pinout

| Pin | Function |
| --- | --- |
| `uio[0]` | `DMX_RX` (`LC_R0`, 250 kbaud 8N2) |
| `ui_in[7:5]` | DIP switch address selector (`base = 1 + 8 × DIP`, slots `1..57`) |
| `uo_out[3]` | `ACT_LED` (toggles whenever `base..base+2` are latched) |
| `uo_out[5:7]` | `PWM0..2` RGB output (14.71 kHz, exact 0..255 duty) |

## Break Detection

`LC_R0` runs at 30 MHz (`PRE=1`), `B=120` (4.0 µs/bit), `A=60` (`B/2` for `LCH_SS`). A DMX512 Break produces a `0x00` byte with `LCS_FERR` set at ~38 µs; firmware clears `LCS_FERR | LCS_OVR` and verifies `uio[0]` stays low for an additional 40 µs via `time_now()` (total Break ≥ 78 µs), then waits for the Mark After Break (MAB) high level and accepts only null Start Code `0x00`.

## Build and Simulate

```sh
make -C examples/21_dmx512_fixture sim-all          # run both alpha-lite and alpha
make -C examples/21_dmx512_fixture ARCH=alpha hex   # build only alpha
```

## Binary Size

- `alpha-lite`: 403 / 2,048 bytes (0 B data)
- `alpha`: 403 / 2,048 bytes (0 B data)
