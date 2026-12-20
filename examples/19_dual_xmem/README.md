# 19_dual_xmem — Cross-Core Code Memory Access & Stall Measurement

> [!NOTE]
> **Targets `ARCH=alpha` only** (dual-core `8×4` build, e.g. `make clean hex` / `make sim`). Single-core `alpha-lite` has one core and one unified SRAM.

Demonstrates shared-bus arbitration (`ARB`), cross-core code SRAM reads and writes (`0x4000..0x4FFF`), write-protection boundaries (`PMCR` / `PMLIM` / sticky `PMCR_LOCK`), and cross-core code execution (`ICALL` into Core 1's memory while Core 1 is halted) at **60.000 MHz peripherals / 30.000 MHz cores (`clk_use_ext(1, 0)`, `CLKCDIV=1`)**, measuring exact stall penalties using **Timer 0** (`TCR_PS(0)`, `1` tick = `16.67 ns` = `0.5` core cycles).

---

## Experiments & Measurements

1. **Shared Data SRAM Contention (`ARB_ALTERNATE` / `ARB_CORE0` / `ARB_CORE1`):**
   - Measures uncontended 64-load / 72-load bursts (`SRAM BASE`), then runs both cores simultaneously against the upper 2 KB shared SRAM (`0x0840` / `0x08C0`):
     - `ARB_ALTERNATE` (`0`): both cores experience arbiter hold stalls.
     - `ARB_CORE0` (`1`): Core 0 runs at exact uncontended speed (zero stalls) while Core 1 absorbs the collisions.
     - `ARB_CORE1` (`2`): Core 1 runs at exact uncontended speed (zero stalls) while Core 0 absorbs the collisions.
2. **Cross-Core Code Reads & Victim Stall Measurement:**
   - Core 0 reads Core 1's `tab1[32]` (`0x48xx`) and Core 1 reads Core 0's `tab0[32]` (`0x40xx`) to verify bidirectional integrity.
   - Measures Core 1's pure-register 256-iteration loop (`reg_loop_256()`, zero data-SRAM accesses) alone vs while Core 0 reads `32` bytes from Core 1's code SRAM. Every cross-core read steals `1` cycle plus `1` instruction refetch cycle from the victim core (**`2` core cycles = `4` ticks @ 60 MHz** per read, `128` ticks total for `32` bytes).
3. **Code Write Protection (`PMCR` / `PMLIM`) & Cross-Core Execution:**
   - Verifies writes to `0x4F80` fail when `PMCR = 0`.
   - Sets `PMLIM = 0xF0` (block boundary `0x4F80`) and `PMCR = PMCR_XWE`, verifying writes below `PMLIM` (`0x4F78`) are blocked while `subi r24, -7; ret` writes cleanly at `0x4F80..0x4F83`.
   - Sets sticky `PMCR_LOCK`, confirming writes are blocked even after trying to clear the lock bit.
   - Halts Core 1 (`core_halt_other(CORE_EN(0))`) and executes `0x4F80` directly from Core 0 via `icall` (`0x07C0`), verifying `35 + 7 == 42`.

### Firmware Footprint & Observed RTL Simulation Results

Measured with `avr-gcc -mmcu=attiny40 -Os` and `tb_dual_xmem.v` at **60.000 MHz** peripherals / **30.000 MHz** cores (`CLKCDIV=1`, `2` `TCNT` ticks per core cycle):

- **Core 0:** `1242 B` prog / **`1496 / 2048 B`** binary (`0 B` `.data`/`.bss`; `MBX_PRINTF_MINIMAL=1`)
- **Core 1:** `190 B` prog / **`222 / 1792 B`** binary (`0 B` `.data`/`.bss`; `0x4F00..0x4FFF` left free)
- **Measured `TCNT` timings (`DUAL_XMEM SIM PASS`):**
  - Shared-SRAM uncontended baseline: `c0 = 328`, `c1 = 350` ticks
  - `ARB_ALTERNATE`: `c0 = 338`, `c1 = 360` ticks (both cores stalled)
  - `ARB_CORE0`: `c0 = 328` (zero stall), `c1 = 374` ticks
  - `ARB_CORE1`: `c0 = 348`, `c1 = 350` ticks (zero stall)
  - Cross-core code read (`32` bytes of `cm1`): Core 1 register loop `1540` -> `1668` ticks = **exact `128`-tick (`64`-core-cycle) victim stall** (`2` core cycles per cross-core read)
  - Protection & cross-exec: `XPROT OK`, `XEXEC OK res=42`

---

## Source Layout & Building

```text
examples/19_dual_xmem/
├── Makefile                 Dual-core SDK build (ARCH=alpha only, USE_MBX_PRINTF=1, Core 1 <= 1792 B)
├── firmware/
│   ├── ipc.h                Shared SRAM IPC (0x0050), upper-2 KB burst buffers, scratch addresses
│   ├── main_c0.c            Core 0 tests: ARB bursts, cross-reads/stalls, PMCR/PMLIM, cross-exec
│   └── main_c1.c            Core 1 contender bursts & pure-register loop for exact stall measurement
└── sim/
    └── tb_dual_xmem.v       60 MHz pin-level testbench (pads unused code words to 0xFFFF; checks stalls)
```

```sh
make -C examples/19_dual_xmem clean hex   # build build/alpha/core0.hex & core1.hex
make -C examples/19_dual_xmem sim         # run pin-level RTL simulation (DUAL_XMEM SIM PASS)
```
