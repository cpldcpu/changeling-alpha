# 13_i2c_slave — I2C Slave (Target) on the Line Cells

A register-mapped **I2C target** at the 7-bit address `0x2A`, identical on **Changeling-alpha-lite** and **Changeling-alpha**. It runs in standard mode (`100 kHz`) and fast mode (`400 kHz`) with the core at its reset divider, and is built from the full line cell pair 0.

## Pinout

| Pin | Function | Configuration |
| --- | --- | --- |
| `uio[4]` | `SDA` | Open drain (`REG_ODE[4]`): the cell and the port register only pull the line low |
| `uio[5]` | `SCL` | Input, clock of the receive and transmit cells |
| `uio[3:0]` | `INPUTS` | Free inputs, readable in register 5 |
| `uo_out[5]`, `uo_out[6]`, `uo_out[7]` | `PWM0..2` | 8-bit PWM (`14.6 kHz`), duty set by registers 1..3 |
| `uo_out[3]`, `uo_out[4]` | `OUT` | Bits 0 and 1 of register 4 |

External pull-up resistors (`4.7 kOhm`) on `SDA` and `SCL`.

## Registers

The first byte of a write is the register pointer. It increments after every byte and wraps at 8, so a burst read from register 7 continues with register 0.

| Reg | Name | Access | Function |
| --- | --- | --- | --- |
| 0 | `ID` | R | `0xC5` |
| 1, 2, 3 | `PWM0`, `PWM1`, `PWM2` | R/W | Duty of `uo_out[5]`, `uo_out[6]`, `uo_out[7]` |
| 4 | `OUT` | R/W | Bit 0 = `uo_out[3]`, bit 1 = `uo_out[4]` |
| 5 | `INPUTS` | R | `uio[3:0]` |
| 6 | `COUNT` | R | Number of transactions that ended with a STOP (wraps at 256) |
| 7 | `SCRATCH` | R/W | Free |

Writes to `PWM` and `OUT` take effect at the STOP.

## How the Line Cells Do the Work

- **Receive cell 0** is clocked by `SCL` (`LCK_CSEL(5) | LCK_CEN`), takes the eight bits of a byte on the rising edges (`LCT_EDGE_RISE | LCT_TRIG_EDGE`) and sets `LCS_RXF` (`EV_LR0`).
- **Transmit cell 0** shifts a byte out on the falling edges of `SCL` for a read. The firmware gives it the pin only for the data bits of a read (`LCO_OUTEN`), so the acknowledge of the master is not disturbed.
- **START and STOP** are found with the pin-change event on `SDA` (`PCMSK`): `SDA` falling with `SCL` high starts a transfer, `SDA` rising with `SCL` high ends it.
- **The acknowledge** is driven by the firmware through the direction register (`DDR |= SDA`) right after the eighth falling edge of `SCL`.
- The firmware does little between bytes: the register store happens after the receiver has been re-armed, and the next byte of a read is fetched while the master clocks the current one. This is what keeps 400 kHz inside the timing.

The cells do not stretch the clock. A master that needs more time between bytes than the firmware needs is no problem; a master that expects clock stretching is not supported.

## Build & Simulation

```bash
make -C examples/13_i2c_slave clean sim ARCH=alpha-lite
make -C examples/13_i2c_slave clean sim ARCH=alpha
make -C examples/13_i2c_slave sim-all
```

The testbench [`sim/tb_i2c_slave.v`](sim/tb_i2c_slave.v) is an I2C master written from the I2C definition. It checks:

1. The ID register, read with a repeated START.
2. A burst write of the three PWM registers and the read back; the duty at the three PWM pins (`25 %`, `50 %`, `75 %`).
3. `OUT`, `INPUTS`, `SCRATCH`; the ID register ignores writes.
4. A burst read from register 6 that wraps from 7 to 0; `COUNT` increments by one per transaction.
5. Another address (`0x2B` write, `0x29` read): no acknowledge, and the bus stays free.
6. The same at `400 kHz`: write, burst read, read of all eight registers.

The firmware is `600` bytes.

## Related

- [14_i2c_master](../14_i2c_master/README.md) is the other side: an I2C master built on line cells.
- The line-cell I2C slave is also part of the main regression against an independent master model (firmware test 18, `src/rsoc8/fw/fw18_i2cs.c`, `100` and `400 kHz`, core dividers 1 and 2).
