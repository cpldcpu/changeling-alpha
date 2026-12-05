# 14_i2c_master — I2C Master (Controller) with a Line Cell

An **I2C master** at `100 kHz` that lets a **line cell shift the bytes**. The same firmware API runs on both variants; the driver [`sdk/drivers/i2c_cell.h`](../../sdk/drivers/i2c_cell.h) picks the cell:

| Variant | Cell | Notes |
| --- | --- | --- |
| **Changeling-alpha-lite** | The simple merged cell `rlc_lite` of pair 1 (`LC_LITE`), SPI master mode | `LL_SPI` with `CLKSEL` = `SCL` pin, `LL_LEN` = 8 or 1 bit |
| **Changeling-alpha** | Full cells `LC_T1` and `LC_R1` of pair 1 (transmit cell with `SCL` on its second output, receive cell sampling in the middle of each transmitted bit) | The driver takes pair 1 for the calling core (`I2C_CORE`, default 0) |

Pair 0 stays free (USB, 10BASE-T, an I2C slave).

## Pinout

| Pin | Function | Configuration |
| --- | --- | --- |
| `uio[4]` | `SDA` | Open drain (`REG_ODE[4]`) |
| `uio[5]` | `SCL` | Open drain (`REG_ODE[5]`) |

External pull-up resistors (`4.7 kOhm`) on both lines.

## How It Works

The I2C bit format is SPI mode 0: the clock idles low, data changes while it is low and is sampled on the rising edge, most significant bit first. A cell in SPI master mode with both pins in open-drain mode (`ODE`) is an I2C byte engine:

- **Byte:** `i2c_shift(byte, 8)`. The cell generates eight clocks on `SCL` and shifts the byte out on `SDA`; the receive side collects what is on `SDA`, so the same call reads a byte when the master sends `0xFF`.
- **Acknowledge:** `i2c_shift(x, 1)` is a one-bit transfer. The master sends a `1` (released) and reads the acknowledge of the device, or sends `0` as the acknowledge of a read byte.
- **START, repeated START and STOP** are not part of SPI. The firmware takes the pins from the cell (`TXEN` off) and moves them with the port register and `i2c_q()` delays (`I2C_Q` = quarter of a bit time).
- **Clock rate:** half period `I2C_B` cell ticks of `2^I2C_PRE` cycles; the defaults (`75`, `2`) give `300` cycles = `100 kHz` at `60 MHz`.

The core only starts a byte and waits for the cell to finish it.

```c
i2c_init();
i2c_start();
if (!i2c_write(addr << 1) && !i2c_write(reg)) { ... }
i2c_start();                       // repeated START
i2c_write((addr << 1) | 1);
b = i2c_read(1);                   // 1 = no acknowledge after the last byte
i2c_stop();
```

`i2c_write_regs()` and `i2c_read_regs()` wrap the usual register access. [`sdk/drivers/i2c_master.h`](../../sdk/drivers/i2c_master.h) is the all-firmware master of the SDK. It does clock stretching, arbitration and bus recovery, but needs the core for every bit.

## What the Example Does

Report lines go to the host-link mailbox:

1. `I2C MASTER`
2. `SCAN 1C 50`: every address `0x08..0x77` is addressed with a write; a device that acknowledges is listed.
3. `EE WRITE OK`: an 8-byte page write to a `24C02`-type EEPROM at `0x50`, then **acknowledge polling** until the internal write cycle (`tWR`) is over.
4. `EE READ OK`: the page read back with a repeated START and a sequential read.
5. `EE RANDOM OK`: a random read of one byte.
6. `NACK OK`: a write to an address without a device is not acknowledged.
7. `DONE`

## Limitations

- **No clock stretching.** The cell drives `SCL` on its own. A slave that holds `SCL` low is not supported; use [`i2c_master.h`](../../sdk/drivers/i2c_master.h).
- **Single master.** There is no arbitration.
- `100 kHz` is the tested rate. A higher rate needs a smaller `I2C_B` and `I2C_Q`.

## Build & Simulation

```bash
make -C examples/14_i2c_master clean sim ARCH=alpha-lite
make -C examples/14_i2c_master clean sim ARCH=alpha
make -C examples/14_i2c_master sim-all
```

[`sim/tb_i2c_master.v`](sim/tb_i2c_master.v) has an EEPROM model (`256` bytes, `8`-byte pages, `120 us` write cycle without acknowledge) and a register device at `0x1C`. It checks the six messages, the data in the EEPROM (and that the page did not wrap into the neighbours), that the acknowledge polling met the write cycle, the `SCL` period (`10.00 us`) and that `SDA` never changes while `SCL` is high inside a byte. The scan takes most of the simulation time (about two minutes).

| Image | Size |
| --- | --- |
| `alpha-lite` | `1342` bytes |
| `alpha` | `1432` bytes |
