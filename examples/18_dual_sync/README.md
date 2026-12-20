# 18_dual_sync — Dual-Core Synchronization & Latency Measurement

> [!NOTE]
> **Targets `ARCH=alpha` only** (dual-core `8×4` build, e.g. `make clean hex` / `make sim`). Single-core `alpha-lite` does not implement `rdual`, `LOCK`, or `SW0..SW3` inter-core signaling.

Demonstrates every inter-core synchronization primitive in `Changeling-alpha` (`rdual.v` + `revents.v`) running at **60.000 MHz peripherals / 30.000 MHz cores (`clk_use_ext(1, 0)`, `CLKCDIV=1`)**, using the shared free-running **Timer 0** (`TCR_PS(0)`, `16.67 ns` / `1` sysclk tick = `0.5` core cycles) to report cycle-exact latencies over the host-link mailbox (`mbx_printf`).

---

## Synchronization Features Exercised

| Mechanism | Register / Signal | What is Verified & Timed |
|---|---|---|
| **Core lifecycle & identity** | `CORECTL` (`0x0E`), `core_start_all()`, `core_id()` | Core 0 reads `core_id() == 0`, starts Timer 0, enables Core 1 (`core_id() == 1`), and measures Core 1 boot latency (`BOOT OK`). |
| **Atomic hardware locks** | `LOCK[0..3]` (`0x05`), `lock_try()`, `lock_take()`, `lock_release()` | Verifies asymmetric per-core visibility (`LOCK[7:4]` other vs `LOCK[3:0]` mine), mutual exclusion on `LOCK[1]`, uncontended lock/unlock time, and 64+64=128 contended shared-counter increments on `LOCK[0]` (`LOCK OK`). |
| **Software events + `WAIT`** | `SW0`/`SW1` (`IFRH[7:4]`, `sbi`/`cbi`), `wait_for()`, `CORECTL[5:4]` | Core 0 confirms Core 1 enters `WAIT` (`CORECTL & 0x20`), then measures one-way wake latency and full round-trip time across 16 `SW0`/`SW1` ping-pongs (`WAIT OK`). |
| **Inter-core software IRQ** | `ISR(VEC_SW2)`, `IERH[IFRH_SW2]`, `SW3` | Core 1 increments a background counter with interrupts enabled while Core 0 fires 8 `SW2` interrupts, measuring ISR entry latency and full round-trip (`IRQ OK`). |
| **Lock-free SRAM ring** | Shared 4 KB SRAM (`struct sync_ipc` @ `0x0050`) | Single-producer / single-consumer 16-byte ring transfers 32 bytes (`0x10..0x2F`) with `SW0`/`SW1` notification (`sum = 0x3F0`, `xor = 0`), then Core 0 halts Core 1 (`RING OK`, `DONE`). |

### Firmware Footprint & Observed RTL Simulation Results

Measured with `avr-gcc -mmcu=attiny40 -Os` and `tb_dual_sync.v` at **60.000 MHz** peripherals / **30.000 MHz** cores (`CLKCDIV=1`, `2` `TCNT` ticks per core cycle):

- **Core 0:** `1422 B` prog / **`1675 / 2048 B`** binary (`0 B` `.data`/`.bss`; `MBX_PRINTF_MINIMAL=1`, `MBX_PRINTF_HEX=1`)
- **Core 1:** `344 B` prog / **`344 / 2048 B`** binary (`0 B` `.data`/`.bss`)
- **Measured `TCNT` latencies (`DUAL_SYNC SIM PASS`):**
  - Core 1 boot (`core_start_all()` -> entry): `42` ticks (`21` core cycles)
  - `LOCK[0]` uncontended lock + unlock (`1x`): `38` ticks (`19` core cycles); `64 + 64 = 128` contended updates: `5166` ticks
  - `WAIT` (`SW0` -> `SW1`): `36` ticks one-way wake, `82` ticks round-trip (`CORECTL & 0x20 == 1` confirmed)
  - Inter-core `ISR(VEC_SW2)` -> `SW3`: `46` ticks one-way ISR entry, `82` ticks round-trip (`bg_work = 512` concurrent increments)
  - Lock-free 16-byte SPSC ring (`32` bytes): `1438` ticks (`sum = 0x3F0`, `xor = 0`)

---

## Source Layout & Building

```text
examples/18_dual_sync/
├── Makefile                 Dual-core SDK build (ARCH=alpha only, USE_MBX_PRINTF=1, -DCRT0_VECTORS on Core 1)
├── firmware/
│   ├── ipc.h                Shared SRAM layout (0x0050) + atomic SW bit helpers (sw_set / sw_clr / sw_put)
│   ├── main_c0.c            Core 0 orchestrator, tests, Timer 0 latency reporting
│   └── main_c1.c            Core 1 responder, LOCK/WAIT/ISR(VEC_SW2)/ring consumer
└── sim/
    └── tb_dual_sync.v       60 MHz pin-level testbench reading MBDATA over Host Link SPI
```

```sh
make -C examples/18_dual_sync clean hex   # build build/alpha/core0.hex & core1.hex
make -C examples/18_dual_sync sim         # run pin-level RTL simulation (DUAL_SYNC SIM PASS)
```
