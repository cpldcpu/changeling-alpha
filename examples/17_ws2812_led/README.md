# 17_ws2812_led — WS2812 RGB LED Emulation with One Line Cell Pair

The chip behaves like a **WS2812 / WS2812B LED in a chain**: it takes its colour from the first `24` bits on `DIN`, shows it on three PWM outputs, and **forwards all further bits to `DOUT`** with new pulse widths. Put it between a WS2812 controller and the next LED, or at the end of a strip. On **Changeling-alpha-lite** and **Changeling-alpha** with the full cell pair 0 (the simple cell `rlc_lite` has no receive cell with pulse-width timing).

## Can One Line Cell Be DIN and DOUT?

One **pair**: a receive cell and a transmit cell that are linked.

| Cell | Job |
| --- | --- |
| `LC_R0` on `DIN` (`uio[0]`) | A rising edge starts a timer, the level at `A = 36` cycles (`0.6 us`) is the bit (`LCT_EDGE_RISE \| LCT_ACC_WAIT \| LCT_STOP_SAMPLE`). `B = 150` cycles without an edge sets `LCS_IDLE`. |
| `LC_T0` on `DOUT` (`uio[1]`) | `LCT_TRIG_PAIR`: **one bit is sent for each bit the receive cell takes**, with its own widths (`T1H = 48`, `T0H = 24` cycles; compare mode `LCH_CMP`). `B = 70` is the shortest period. |

The firmware enables the transmit cell after the third byte, so the first 24 bits are the chip's own and every later bit appears on `DOUT`. The data are re-timed, not just passed on: a distorted input becomes a clean output.

## Pinout

| Pin | Function |
| --- | --- |
| `uio[0]` | `DIN` |
| `uio[1]` | `DOUT` (push-pull) |
| `uo_out[5]`, `uo_out[6]`, `uo_out[7]` | `PWM0..2` = red, green, blue (8 bit, `14.6 kHz`) |

## Behavior

- Each LED takes `G, R, B` (most significant bit first). The colour is **latched at the reset**: a line that stays low for `50 us` (the firmware measures it with the time base after the idle flag). The next frame starts at the first LED again.
- A pause shorter than the reset inside a frame is part of the frame: the data goes on and is forwarded. The firmware does not latch until the reset time has passed.
- The transmit cell is switched off at the latch, so `DOUT` stays low in the reset.

The firmware is `366` bytes.

## Limits

- **The forwarding regenerates the high times, not the period.** An input that is more than about `12 %` faster than `800 kHz` gives a period below `B` and is not forwarded cleanly. The minimum period is `1.17 us`.
- Pulse widths are set for a `60 MHz` clock.
- The 24-bit order is the one of the WS2812 (G, R, B); other LEDs of the family (`SK6812` and RGBW types, `32` bits) need a longer colour field.

## Build & Simulation

```bash
make -C examples/17_ws2812_led clean sim ARCH=alpha-lite
make -C examples/17_ws2812_led clean sim ARCH=alpha
make -C examples/17_ws2812_led sim-all
```

[`sim/tb_ws2812_led.v`](sim/tb_ws2812_led.v) is a WS2812 controller (`400 / 800 ns`, `1.25 us` period) that decodes `DOUT` from the pulse widths:

1. One pixel (`G 0x40, R 0x80, B 0xC0`): latched after the reset gap, nothing forwarded.
2. Three pixels: six bytes forwarded in order; `T0H` and `T1H` of the output `400 ns` and `800 ns`; the first pixel latched.
3. A `20 us` pause between two pixels does not end the frame.
4. 20 pixels (`60` bytes): `57` bytes forwarded in order, shortest forwarded period `1.25 us`.
