# 16_low_power — Stop Mode with the Low-Frequency Timer

A node that **sleeps with the system clock gated off** and wakes up on a **low-frequency timer** or a **button**. On **Changeling-alpha-lite** and **Changeling-alpha** (the RTL is shared).

## What the Hardware Does

The system clock normally runs even when the core waits (`SLEEP`, `wait_for()`). In **stop mode** the clock gate behind the source switch (`rclk_src`) closes while all cores wait. Everything that can end the stop runs on the source clock **in front of the gate**:

| Wake source | How |
| --- | --- |
| **Low-frequency timer** | A counter on the ~`98.6 kHz` **relaxation oscillator** (`LPCTL.LFRUN`). After `LFCMP+1` ticks, prescaled by `2^LFPS`, it sets `LPSTAT.LF` and the event flag `EV_TRIM`. At `LFPS = 7` the longest period is `85 s`. |
| **Pin change** | Any change on a pin of `PCMSK` (`EV_PC`). Latency about `150 ns`. |
| **Host link** | `CS_N` low (`LPCTL.WKHOST`, set after reset) and, if `WKOW` is set, `uio[7]` low for the one-wire link. The clock runs while the access lasts and stops again after it. |

`LPCTL.STOP` starts the stop and **clears itself** at a timer or pin wake. Writing it while a wake is pending does not stop the clock, so no wake is lost. The firmware must name the events it waits for (`wait_for(EV_TRIM | EV_PC)`): an event that comes from the stopped part of the chip (the main timer, a line cell) cannot end a stop.

The registers (`0x3F2B..0x3F2E`) and the clock block are described in the datasheet, section *Stop mode*. [`sdk/include/changeling_clk.h`](../../sdk/include/changeling_clk.h) has `lp_timer()`, `lp_init()`, `lp_clear()` and `lp_stop()`.

> **What it saves.** The clock tree, the flip-flops of the cores and the SRAM macro do not toggle in the stop; the always-on part is about `30` flip-flops on the source clock (pin synchroniser, host link CS, wake flag) and about `30` on the oscillator clock (the timer), plus the relaxation oscillator (`4.2 uA` typical) while the timer runs. Leakage is not reduced. The numbers in silicon are not measured yet.
>
> The relaxation oscillator is still not a source of the system clock; it clocks the wake-up timer only.

## Pinout

| Pin | Function |
| --- | --- |
| `uio[0]` | Button (to the supply, pull-down), `PCMSK` |
| `uo_out[3]` | Pulse at each timer wake (stands for a measurement or a radio packet) |
| `uo_out[4]` | High while the core runs |

## Firmware

```c
lp_timer(WAKE_PERIODS, WAKE_PS);            // 49300 ticks of 2 periods = 1.0 s
for (;;) {
    lp_clear();                             // timer flag
    IFRL = EV_TRIM | EV_PC;
    PORTC &= ~LED_AWAKE;
    lp_stop(EV_TRIM | EV_PC);               // the clock is off here
    PORTC |= LED_AWAKE;
    if (IFRL & EV_TRIM) { ... }             // timer: do the work
    if (IFRL & EV_PC)   { ... }             // button: report over the mailbox
}
```

A button press prints `BTN 01 TMR 1B` (presses and timer wakes so far). The image is `310` bytes. `SIM_FAST=1` replaces the 1 s period by 5 periods of the oscillator (`50.7 us`).

## Build & Simulation

```bash
make -C examples/16_low_power clean sim ARCH=alpha-lite
make -C examples/16_low_power clean sim ARCH=alpha
make -C examples/16_low_power sim-all
```

[`sim/tb_low_power.v`](sim/tb_low_power.v) watches the gated clock inside the chip next to the clock input:

1. **Timer wake every `50.71 us`** (`5 x 10.14 us`), `20` wakes. The system clock is stopped for `49.7 us` of each; the core runs **`60` clock cycles** per wake.
2. A pin outside `PCMSK` does not wake the chip.
3. The button wakes the chip `150 ns` after the pin change; the firmware reports `BTN 01 TMR 1B`, the count matching the pulses on `uo_out[3]`.
4. A host-link read while stopped runs the clock for the access (`329` cycles) and the chip stops again.

At the real wake period of `1 s` the `60` cycles are `1 us` in `1 s`.

## Limits

- The clock of the chip must be present (the source clock keeps the always-on logic running). Stopping the external clock is not supported.
- The relaxation oscillator has `84..116 kHz` over the corners (`83.6..115.4 kHz`, data sheet). The timer is a coarse timer, not a real-time clock. Calibrate it against the external clock with the trim counter (`REFSEL = 3`) if the wake period matters.
- `LFCMP` and `LFPS` must not change while `LFRUN` is set.
