# 11_can_bus — Basic CAN 2.0A Bus Node (250 kbit/s)

A compact, single-core **CAN 2.0A** node operating at `250 kbit/s` (requires an external CAN transceiver on `CAN_TX`/`CAN_RX`), using Line Cell Pair 0 + hardware CRC-15 identically on both **Changeling-alpha-lite** and **Changeling-alpha**.

## Pinout

| Pin | Function | Configuration |
| --- | --- | --- |
| `uio[0]` | `CAN_TX` | Open-drain (`REG_ODE[0]=1`, recessive=`1`) |
| `uio[1]` | `CAN_RX` | Bus sense input (`LCP_INSEL(1) \| LCP_FILT_3`) |

## Hardware Offload

- **Timing (`60 MHz` periph, `LCC_PRE(1)`):** `30 MHz` cell clock -> `B = 120` (`4.000 µs/bit`), sample point `A = 90` (`75%`), `LCT_EDGE_BOTH` edge resynchronization on `LC_R0`.
- **ISO 11898 Bit Stuffing & Framing:** Hardware 5-bit stuffing/destuffing (`LCR_LIM(5) | LCR_RMODE`) with `LCS_STUFF` fault reporting, multi-bit TX field streaming via double-buffered `LCH_LEN`, and glitch-free unstuffed `CRC_DEL`/`ACK`/`EOF` via double-buffered `LCX_NOSTUFF`.
- **Hardware ACK Monitor & CRC-15:** TX sample-point monitor (`LCP_MSEL | LCP_MON` at `LCA = 30`) latches dominant `ACK_SLOT` into `LT0STAT.LCS_ARB`; polynomial `0x4599` (`CRCLEN = 14`, MSB-first) is fed directly by `CRC_SRC_R0`/`CRC_SRC_T0` skipping stuffed bits (`1198 B` image).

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
