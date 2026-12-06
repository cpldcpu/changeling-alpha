# 12_usb_eth_bridge — USB Full-Speed CDC-ECM to 10BASE-T Bridge

> [!NOTE]
> **Targets `ARCH=alpha` only** (dual-core `8×4` build). It needs both cores, the 4 KB data memory and the two CRC units; `make` refuses other architectures.

A **USB 2.0 Full-Speed network adapter** with a PHY-less **10BASE-T** port. The host sees a standard **CDC-ECM** device (`1209:C012`). Linux binds `cdc_ether` to it without any extra software and gets an `usbX`/`enx…` interface with **MTU 1500**. Every Ethernet frame the host sends goes out on the twisted pair. Every frame on the wire for the host's MAC address, broadcast, or multicast (per the host's packet filter) comes back over USB.

---

## Architecture

| Core | Code Memory | Role | Resources |
|---|---|---|---|
| **Core 0** (`0x4000`) | USB device | Runs [`sdk/drivers/usb_fs`](../../sdk/drivers/usb_fs.h) with `USB_FS_EP1_OUT_PTR` and `USB_FS_IN_CRC`. EP0 enumeration as CDC-ECM, and EP1 bulk OUT/IN for frames. | Line Cell Pair 0 (`uio[0]` D+, `uio[1]` D-), CRC unit 0 |
| **Core 1** (`0x4800`) | 10BASE-T MAC | Runs [`sdk/drivers/eth_10baset`](../../sdk/drivers/eth_10baset.h) with `ETH_PAIR=1`, `ETH_CRC_UNIT=1`. Manchester RX/TX at 60 MHz, Ethernet CRC-32 (FCS) in hardware, 16 ms Normal Link Pulses, address and packet filter. | Line Cell Pair 1 (`uio[2]` TD+, `uio[3]` RD+), CRC unit 1, Timer 0 |

**USB to wire.** The driver stores each EP1 OUT packet straight into the transmit buffer `TXB`, behind the preamble:
- `ep1_out_ptr` points one byte before the next data byte. The PID lands on that byte, and the firmware puts it back after the packet.
- A short packet or ZLP ends the frame.
- Linux sends a frame whose length is a multiple of 64 with one extra pad byte. That byte goes out on the wire, where it does no harm.

Core 0 then NAKs EP1 OUT until core 1 has padded the frame to 60 bytes, appended the FCS and sent it.

**Wire to USB.** Core 1 receives into `RXB` and checks the FCS in hardware. It drops frames the host did not ask for, then hands the frame over without its FCS. Core 0 sends `RXB` in place, in packets of 64 bytes, ending with a short packet or a ZLP. With `USB_FS_IN_CRC` the driver sends the PID, streams the data through CRC unit 0 and appends the CRC16 itself. EP0 also answers straight from the descriptors in flash. Nothing is copied between a token and the answer, so the device answers back-to-back tokens in time.

**Hand-over.** The flags `tx_ready` and `rx_ready` in [`firmware/ipc.h`](firmware/ipc.h) pass each buffer between the cores. Core 0 sets software event SW0 when `TXB` holds a frame and when `RXB` becomes free. The event ends core 1's receive loop while the line is idle (`ETH_RX_ABORT_SW=0`), so core 1 never waits for traffic before it can send or receive again. While `RXB` is still being read by the host, core 1 keeps sending link pulses but discards frames from the wire, and counts them in `rx_lost`.

### Data Memory (4 KB, `0x0040..0x103F`)

| Address Range | Region | Purpose |
|---|---|---|
| `0x0040..0x00AF` | Core 0 `.bss` (`102 B`) | USB driver state, EP0 and bridge state |
| `0x00B0..0x00BF` | `struct bridge_ipc` | Flags, lengths, frame counters |
| `0x00C0..0x01FF` | Core 0 stack | `CRT_STACK_TOP=0x01FF` |
| `0x0200..0x02FF` | Core 1 stack | `CRT_STACK_TOP=0x02FF` (no `.data`/`.bss`) |
| `0x0300..0x030B` | Core 1 `eth_frm` | Driver's own buffer, unused (`ETH_BUF_SZ=0`) |
| `0x03C0..0x09DF` | `TXB` (`1568 B`) | Preamble/SFD, frame up to 1514 B, FCS, room for the last USB packet's overrun |
| `0x09E0..0x0FDF` | `RXB` (`1536 B`) | Frame up to 1514 B + FCS |

Core 0's variables and the IPC block sit in `0x0040..0x00BF`, which the reduced AVR core reaches with one-word `LDS`/`STS`. Core 0 is built with `-mabsdata`, which saves about 500 bytes of code. `make hex` checks the layout.

---

## Pinout & Wiring

| Changeling-alpha Pin | Direction | Signal | External Hardware Connection |
|---|---|---|---|
| `clk` | Input | `60.000 MHz` | External oscillator (`±0.25%` for USB, `±0.01%` is plenty for 10BASE-T) |
| `ui_in[2:0]`, `uo_out[0]` | In/Out | Host Link SPI | Programming Core 0 (`0x4000`) and Core 1 (`0x4800`) during reset |
| `uio[0]` | Bidir | USB `D+` | Series 22–47 Ω, **1.5 kΩ pull-up to 3.3 V** (Full-Speed) |
| `uio[1]` | Bidir | USB `D-` | Series 22–47 Ω |
| `uio[2]` | Output | `ETH_TD+` | Single-ended 10BASE-T TX via series resistor (`22–33 Ω`) and 1:1 pulse transformer |
| `uio[3]` | Input | `ETH_RD+` | 10BASE-T RX transformer secondary (biased to the input threshold, `100 Ω` termination) |

Both clocks come from the one 60 MHz input (`clk_use_ext(1, 0)`: 60 MHz peripherals, 30 MHz cores via `CLKCDIV=1`): 5 cycles per USB bit, 6 cycles per 10BASE-T bit.

---

## Source Layout & Resource Usage

```text
examples/12_usb_eth_bridge/
├── Makefile                 Dual-core build (alpha only), layout check, simulation
├── firmware/
│   ├── ipc.h                Memory map, buffers, IPC block, host MAC address, packet filter bits
│   ├── main_c0.c            Core 0: CDC-ECM descriptors and requests, EP1 frame hand-over
│   └── main_c1.c            Core 1: 10BASE-T receive/filter/transmit, link pulses
└── sim/
    └── tb_usb_eth_bridge.v  Pin-level testbench: USB host model + 10BASE-T link partner
```

| Image | Binary | `.bss` | Code Limit |
|---|---:|---:|---:|
| **Core 0** (`main_c0.c` + `usb_fs.S`) | 1795 B | 102 B | 2048 B |
| **Core 1** (`main_c1.c` + `eth_10baset.S` + `memcmp`/`memset`) | 901 B | 0 B (12 B `.noinit`) | 2048 B |

### USB Descriptors

- **Device:** class `0x02`, `bMaxPacketSize0 = 64`, `VID:PID = 1209:C012`, strings for the manufacturer ("Changeling") and product ("USB 10BASE-T").
- **Configuration (73 bytes, sent in two EP0 packets):**
  - Interface 0: CDC ECM (`02/06/00`), no notification endpoint, with Header, Union and Ethernet Networking functional descriptors. The Ethernet descriptor has `iMACAddress = 3` and `wMaxSegmentSize = 1514`.
  - Interface 1: CDC Data. Alternate setting 0 has no endpoints; alternate setting 1 has EP1 bulk IN `0x81` and bulk OUT `0x01`, 64 bytes each.
- **MAC string (3):** `02C0FFEE0012`. This is the host interface's MAC address; change it with `-DBRIDGE_MAC0..5`.
- **Requests handled:**
  - Standard: `GET_DESCRIPTOR`, `SET_ADDRESS`, `SET/GET_CONFIGURATION`, `SET/GET_INTERFACE` (frames flow only in alternate setting 1), `GET_STATUS`, `CLEAR_FEATURE(ENDPOINT_HALT)`.
  - Class: `SET_ETHERNET_PACKET_FILTER`.
  - Anything else gets a STALL.

Linux `cdc_ether` treats the notification endpoint as optional and keeps the link up without it. It sets the MTU from `wMaxSegmentSize` and reads the MAC address from the string.

---

## Building, Simulating & Operating

```sh
make hex          # build/ETH60/core0.hex (0x4000) and core1.hex (0x4800), 16 ms link pulses
make sim          # pin-level simulation (link pulses every 53 us)
make clean
```

The simulation checks:
1. **Link pulses:** Normal Link Pulses on TD+.
2. **Enumeration:**
   - 8- and 18-byte device descriptor reads.
   - The 73-byte configuration in two packets.
   - The MAC and language strings.
   - STALL for `DEVICE_QUALIFIER`.
   - `SET_CONFIGURATION`, `SET_INTERFACE` alternate setting 1, packet filter, `GET_INTERFACE`.
3. **USB to wire:** a 42-byte frame (padded to 60), 100 bytes, 128 bytes + ZLP, 192 bytes + Linux pad byte, 1514 bytes. Each is checked on TD+ for preamble, SFD, FCS, inter-frame gap and TP_IDL.
4. **Wire to USB:**
   - A 100-byte unicast frame and a 60-byte broadcast frame arrive.
   - A frame for another station, a frame with a bad FCS and a multicast frame are dropped.
   - After the filter change, a multicast frame arrives, then 128 bytes (+ ZLP) and 1514 bytes.
5. **Both directions at once:** a 1000-byte frame from the wire while the host sends 600 bytes.

The USB host model retries NAKs and timeouts like a host controller and fails after three errors in a row. It reports the retries it needed and the device's answer times (verified at `CLKCDIV=1` 30 MHz core / 60 MHz peripherals, with the device answering `5.13..13.25` bit times after the end of the host's SE0).

On hardware, with Linux:

```sh
ip link                                  # enx02c0ffee0012 (or usb0), driver cdc_ether
sudo ip link set enx02c0ffee0012 up
sudo ip addr add 192.168.4.1/24 dev enx02c0ffee0012
ping 192.168.4.2                         # e.g. a node like 04_eth_webserver on the wire
```

The other end of the twisted pair can be a 10BASE-T port of a switch, or another Changeling node with a crossover connection.

---

## Limitations

- **One frame buffer per direction.** Frames that arrive on the wire while the host is still reading the previous one are lost (`rx_lost`). The host's TCP/IP stack handles this like any lost frame, but throughput drops under bursts.
- **Half duplex without collision detection,** as in the other 10BASE-T examples. Use a switch port, not a hub.
- **No notification endpoint.** The host always sees the link as up. macOS and Windows may expect the notification endpoint, or NCM instead of ECM; the design targets Linux `cdc_ether`.
- **Not tested on hardware yet;** verified in RTL simulation only.
