# 15_i2c_temp_alert — I2C Temperature Sensor with Interrupt, Chip in Stop Mode

The chip is the **I2C master** of a **TMP102-compatible temperature sensor** (address `0x48`) and waits for its **ALERT** output. Between alerts the chip does nothing at all: the core waits for a pin change with the **system clock stopped** ([stop mode](../16_low_power/README.md)). When the sensor pulls ALERT low, the chip wakes, reads the temperature over I2C (which releases ALERT) and reports it. Same firmware on **Changeling-alpha-lite** and **Changeling-alpha**.

The I2C bytes are shifted by a line cell, see [14_i2c_master](../14_i2c_master/README.md) and [`sdk/drivers/i2c_cell.h`](../../sdk/drivers/i2c_cell.h).

## Pinout

| Pin | Function | Configuration |
| --- | --- | --- |
| `uio[4]` | `SDA` | Open drain, pull-up |
| `uio[5]` | `SCL` | Open drain, pull-up |
| `uio[6]` | `ALERT` | Input, pull-up, open-drain output of the sensor; in `PCMSK` (pin-change event, wakes the stopped chip) |

## Behavior

1. The firmware writes `T_LOW = 28 C`, `T_HIGH = 30 C` and `CONFIG = 0x62A0` (12 bit, one fault, active-low ALERT, **interrupt mode**) to the sensor and reads the temperature: `TEMP SENSOR 25.00`.
2. It sets `PCMSK` for `ALERT` and calls `lp_stop(EV_PC)`: if ALERT is high, the system clock stops until the pin changes.
3. In interrupt mode the sensor asserts ALERT when the temperature reaches `T_HIGH` and again when it falls below `T_LOW`. The chip wakes, reads register 0 and prints `ALERT HIGH 31.50` or `ALERT LOW 27.25` (negative temperatures print with a sign). The read releases ALERT; the rising edge wakes the chip once more, which sees the pin high and stops again.

A pin change wakes the chip in about `150 ns` (two clock cycles of the pin synchroniser, the gate and the restart of the pipeline). `STOP` clears itself at a wake, so a wait for any other event cannot hang the chip.

The host link keeps working: a mailbox read from the host (`CS_N` low) runs the clock for as long as the access lasts and the clock stops again afterwards.

## Build & Simulation

```bash
make -C examples/15_i2c_temp_alert clean sim ARCH=alpha-lite
make -C examples/15_i2c_temp_alert clean sim ARCH=alpha
make -C examples/15_i2c_temp_alert sim-all
```

[`sim/tb_temp_alert.v`](sim/tb_temp_alert.v) has a sensor model written from the TMP102 data sheet (pointer register, 12-bit `TEMP`, `CONFIG` with `TM` and `POL`, `T_LOW`, `T_HIGH`, comparator and interrupt mode) and changes the temperature. It checks:

1. The thresholds and the mode in the sensor after start, and the start message.
2. **No clock edges inside the chip in `300 us` while nothing happens** (the testbench watches the gated system clock).
3. `28.75 C`: no alert. `31.50 C`: alert, report, ALERT released by the read. A second alert is not generated without a crossing (`30.6 C`).
4. `27.25 C`: the second alert, reported as `ALERT LOW`.
5. `-5.25 C` (no alert), then `32.00 C`: the third alert.
6. The sensor counted three alerts and three releases by a read.

| Image | Size |
| --- | --- |
| `alpha-lite` | `896` bytes |
| `alpha` | `986` bytes |

## Notes

- The sensor model is **not** a model of a specific part number's timing; it follows the register behavior of the TMP102 that the firmware uses.
- With a sensor in comparator mode ALERT stays low while the temperature is above `T_HIGH`, even after a read. The firmware then reads again at every wake (the pin goes high at `T_LOW`); it does not stop in between.
