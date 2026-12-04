# Example 07: Interrupt-Driven RGB PWM with `sleep()` (`07_rgb_pwm/`)

Basic peripheral demonstration driving a **3-channel hardware PWM RGB LED** updated by a **16-bit Timer 0 Compare A interrupt (`VEC_OCA`)** and paused/resumed by a **pin-change interrupt (`VEC_PC`)**, while the core sleeps (`sleep()`) between interrupts.

## How It Works

1. **Hardware PWM (`uo_out[5:7]`):** `PWMTOP = 254` (8-bit resolution, `0..255`), `PWMC` prescaler `÷8` under default `ARCH=alpha-lite` (30 MHz) or `÷16` under `ARCH=alpha` (60 MHz), driving three PWM channels (`PWM0` Red, `PWM1` Green, `PWM2` Blue — unbuffered on `alpha-lite`, double-buffered on `alpha`) at `14.7 kHz` with a constant-brightness (`R + G + B = 255`) rainbow fade.
2. **Timer Interrupt (`ISR(VEC_OCA)`):** Timer 0 runs in CTC mode (`OCR = 9374` with `÷32` on `alpha-lite` or `÷64` on `alpha` -> `100 Hz` / `10 ms` tick), advancing the color state and toggling `uo_out[4]` as a heartbeat indicator.
3. **Button Interrupt (`ISR(VEC_PC)`):** Rising edges on `uio[0]` (`PCMSK = 0x01`) toggle pause/resume, reflected on `uo_out[3]`.
4. **Sleep Between Interrupts:** `main()` executes `for (;;) sleep();` (`core_wait[0] = 1`, `rsingle.idle = 1` on `alpha-lite` / `rdual.idle = 1` on `alpha`), waking only for the brief `ISR(VEC_OCA)` / `ISR(VEC_PC)` service routines (>99% idle on hardware, >=75% idle even at accelerated 1024-clock `SIM_FAST` simulation timing).
5. **Reclaimed Output:** `uo_out[0]` (`PORTC[0]`) is driven high whenever SPI `CS_N = 1`.

## Pinout

| Pin | Function | External Hardware |
|---|---|---|
| `uo_out[5]` | `PWM0` (Red) | Series resistor (220–470 Ω) -> Red LED |
| `uo_out[6]` | `PWM1` (Green) | Series resistor (220–470 Ω) -> Green LED |
| `uo_out[7]` | `PWM2` (Blue) | Series resistor (220–470 Ω) -> Blue LED |
| `uio[0]` | Pause/resume button (`EV_PC`) | Pushbutton to VCC with pull-down |
| `uo_out[4]` | Timer tick heartbeat (50 Hz square wave) | Optional status LED |
| `uo_out[3]` | Paused indicator (high = paused) | Optional status LED |
| `uo_out[0]` | High while running (freed when `CS_N=1`) | Shared with SPI MISO |

## Build & Simulate

```sh
# Build hardware image (14.7 kHz PWM, 100 Hz interrupt -> build/hw/rgb_pwm.hex)
make -C examples/07_rgb_pwm

# Build accelerated SIM_FAST image & simulate BOTH SPI and 1-wire loading
make -C examples/07_rgb_pwm sim
```

## Flash on Hardware

```sh
# 1-wire auto-baud UART on uio[7] (keep ui_in[1] HIGH)
make -C examples/07_rgb_pwm flash-1w PORT=/dev/ttyUSB0 BAUD=115200

# 4-pin SPI on ui_in[2:0] + uo_out[0]
make -C examples/07_rgb_pwm flash-spi SPI_DEV=0,0 SPI_HZ=1000000
```
