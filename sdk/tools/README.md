# Changeling-alpha Host Programmer (`chload.py`)

`chload.py` loads firmware, reads/writes memory and registers, and talks to the live mailbox over either of Changeling-alpha's two hardware host links:

1. **1-wire auto-baud UART (`--mode 1w`)** on `uio[7]` — works with any USB-UART adapter (FT232, CH340, CP2102, RP2040, etc.).
2. **4-pin SPI (`--mode spi`)** on `ui_in[0]` (`SCK`), `ui_in[1]` (`CS_N`), `ui_in[2]` (`MOSI`), `uo_out[0]` (`MISO`) — via Linux `spidev` or `pyftdi` (`FT232H` / `FT2232H`).

Also includes `--mode mock` for offline dry runs and unit testing.

## Wiring

### 1-Wire Mode (`--mode 1w`)

Tie `ui_in[1]` (`CS_N`) **HIGH** (`VCC`) so SPI stays idle and `uo_out[0]` stays free for `PORTC[0]`. Wire `uio[7]` with a pull-up resistor, and isolate TX from RX with a resistor so the open-drain slave can pull the shared line low cleanly:

```text
USB-UART TX ---[ 1 kOhm ]---+---> uio[7] (open-drain 1-wire)
                            |        ^
USB-UART RX ----------------+        |
                            +---[ 4.7 kOhm ]--- 3.3V / VDD
```

If using a true open-drain driver or a bus without local RX echo, pass `--no-echo`.

Some USB-UART bridges (for example the BL702 on the Tang Nano 9K) do not drive the line for a UART break condition, so the sync fails on the first try after a reset or a baud change. Pass `--break-mode byte` to start the sync with a `0x00` byte (9 bit times low) instead; the chip only needs a low of 256 system clocks. A switch from a slow to a fast baud rate may still need a second try, because the `0x00` has to be longer than 9.5 bit times of the baud rate the chip is currently locked to.

### SPI Mode (`--mode spi`)

Connect directly at target logic voltage (mode 0, MSB first, `SCK <= f_sys / 8`, e.g. `<= 7.5 MHz` at `60 MHz` or `<= 1 MHz` on the untrimmed internal oscillator):

| Host Signal | Changeling Pin |
|---|---|
| `SCK` | `ui_in[0]` |
| `CS_N` | `ui_in[1]` |
| `MOSI` | `ui_in[2]` |
| `MISO` | `uo_out[0]` |

## CLI Examples

```sh
# Check Chip ID (0xCA 0x02 on alpha-lite, 0xCA 0x01 on alpha) and status
python3 sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 id
python3 sdk/tools/chload.py --mode spi --spi-dev 0,0 status

# Load Core 0 image (verify + release core reset to start running)
python3 sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 load examples/00_template/build/app.hex

# Load and immediately attach a live mailbox printf console
python3 sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 load examples/00_template/build/app.hex --console

# Stream mailbox output (and optionally inject input bytes via 0x0C)
python3 sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 console
python3 sdk/tools/chload.py --mode spi --spi-dev 0,0 console --send "hello"

# Load dual-core application (ARCH=alpha) and lock out 1-wire afterwards (HOSTCTL.OWDIS=1)
python3 sdk/tools/chload.py --mode spi load fw0.hex --core1 fw1.hex --lock-1w

# Single mailbox exchange (0x0C) with running firmware
python3 sdk/tools/chload.py --mode 1w --port /dev/ttyUSB0 mbx 0x41

# Read/write HOSTCTL (0x3F5A)
python3 sdk/tools/chload.py --mode spi hostctl
```

From any example using `sdk/mk/changeling.mk`:

```sh
make -C examples/00_template flash-1w PORT=/dev/ttyUSB0 BAUD=115200
make -C examples/00_template console-1w PORT=/dev/ttyUSB0
make -C examples/00_template flash-spi SPI_DEV=0,0 SPI_HZ=1000000
make -C examples/00_template console-spi SPI_DEV=0,0
```
