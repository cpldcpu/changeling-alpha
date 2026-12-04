# 11_can_bus — Basic CAN 2.0A Bus Node (250 kbit/s)

A compact, single-core **CAN 2.0A** node operating at `250 kbit/s` (requires an external CAN transceiver on `CAN_TX`/`CAN_RX`), using Line Cell Pair 0 + hardware CRC-15 identically on both **Changeling-alpha-lite** and **Changeling-alpha**.

## Pinout

| Pin | Function | Configuration |
| --- | --- | --- |
| `uio[0]` | `CAN_TX` | Open-drain (`REG_ODE[0]=1`, recessive=`1`) |
| `uio[1]` | `CAN_RX` | Bus sense input (`LCP_INSEL(1) \| LCP_FILT_3`) |

## Hardware Offload

- **Timing (`60 MHz` periph, `LCC_PRE(1)`):** `30 MHz` cell clock -> `B = 120` (`4.000 µs/bit`), sample point `A = 90` (`75%`), `LCT_EDGE_BOTH` edge resynchronization on `LC_R0`.
- **ISO 11898 Bit Stuffing:** Hardware 5-bit stuffing/destuffing (`LCR_LIM(5) | LCR_RMODE`) on both `LC_T0` and `LC_R0`, with `LCS_STUFF` fault reporting.
- **Hardware CRC-15:** Polynomial `0x4599` (`CRCLEN = 14`, MSB-first) fed directly by `CRC_SRC_R0` on RX and `CRC_SRC_T0` on TX while skipping stuffed bits automatically.

## Behavior

1. Prints `CAN READY` over the host-link mailbox (`MBDATA`).
2. Listens for standard 11-bit ID frames, validates `LCS_STUFF == 0` and CRC-15 == `0`, drives the dominant `ACK` slot on valid frames, logs `RX <ID> <DLC> <BYTES>`, and replies with `ID + 1` and bitwise-inverted payload bytes (`TX <ID> ACK`).
3. Rejects frames with CRC or stuffing errors without driving `ACK` (`RX ERR`).

## Build & Simulation

```bash
make -C examples/11_can_bus clean sim ARCH=alpha-lite
make -C examples/11_can_bus clean sim ARCH=alpha
# Or both together:
make -C examples/11_can_bus sim-all
```
