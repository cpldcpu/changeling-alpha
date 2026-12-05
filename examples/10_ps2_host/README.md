# 10_ps2_host — Basic PS/2 Keyboard Host

A compact, single-core PS/2 keyboard host demonstrating open-drain bidirectional PS/2 signalling (`REG_ODE`) and hardware-parity PS/2 frame reception on Line Cell `LC_R0`, running identically on both **Changeling-alpha-lite** and **Changeling-alpha**.

## Pinout

| Pin | Function | Configuration |
| --- | --- | --- |
| `uio[0]` | `PS2_CLK` | Open-drain with external pull-up (`REG_ODE[0]=1`, `LCK_CSEL(0) \| LCK_CEN`) |
| `uio[1]` | `PS2_DATA` | Open-drain with external pull-up (`REG_ODE[1]=1`, `LCP_INSEL(1) \| LCP_FILT_3`) |

## Behavior

1. Configures `LC_R0` in external clock mode (`LCK_CEN`), falling-edge triggered (`LCT_EDGE_FALL | LCT_TRIG_EDGE`), 8-bit LSB-first, with hardware start/stop framing and odd-parity checking (`LCH_SS | LCX_PAR_ODD` -> `LCS_FERR`, `698 B` image).
2. Sends PS/2 host-to-device commands using `110 µs` clock inhibit (`EV_DLY`) and device-clocked bits + odd parity + ACK detection:
   - `0xEE` (Echo) -> prints `ECHO EE`
   - `0xED 0x04` (Set Caps Lock LED) -> prints `LED 04 OK`
3. Decodes incoming Set-2 scan codes (`Make`, `0xF0` `Break`, `0xE0` `Extended`) and reports parity faults (`PAR ERR`) via the host-link mailbox (`MBDATA`).

## Build & Simulation

```bash
make -C examples/10_ps2_host clean sim ARCH=alpha-lite
make -C examples/10_ps2_host clean sim ARCH=alpha
# Or both together:
make -C examples/10_ps2_host sim-all
```
