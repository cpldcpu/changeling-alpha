# SPDX-FileCopyrightText: © 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Pin-level cocotb tests for Changeling-alpha-lite (60 MHz system clock, CLKCDIV=1 reset -> 30 MHz core).

import os
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

CLK_PS = 16666          # 60 MHz (must be divisible by 2 for cocotb Clock)
SPI_HALF = 6            # half period of the host link clock in clock cycles
CPB = 60                # UART: clock cycles per bit (1 Mbit/s at 60 MHz)


def bit(sig, n):
    """Bit n of a pin vector; other bits may be undefined (gate level before init)."""
    return 1 if str(sig.value)[-1 - n] == "1" else 0


class Host:
    """Host link: clock ui_in[0], chip select ui_in[1] (low active), data in ui_in[2], data out uo_out[0]."""

    def __init__(self, dut):
        self.dut = dut
        self.ui = 0b00000010

    def _set(self, bit_idx, v):
        self.ui = (self.ui & ~(1 << bit_idx)) | (v << bit_idx)
        self.dut.ui_in.value = self.ui

    async def start(self):
        self._set(1, 0)
        await ClockCycles(self.dut.clk, SPI_HALF)

    async def stop(self):
        await ClockCycles(self.dut.clk, SPI_HALF)
        self._set(1, 1)
        await ClockCycles(self.dut.clk, 4 * SPI_HALF)

    async def byte(self, v):
        r = 0
        for k in range(7, -1, -1):
            self._set(2, (v >> k) & 1)
            await ClockCycles(self.dut.clk, SPI_HALF)
            r = (r << 1) | bit(self.dut.uo_out, 0)
            self._set(0, 1)
            await ClockCycles(self.dut.clk, SPI_HALF)
            self._set(0, 0)
        return r

    async def chip_id(self):
        await self.start(); await self.byte(0x9F)
        await self.byte(0)
        c0 = await self.byte(0); c1 = await self.byte(0)
        await self.stop()
        return (c0, c1)

    async def control(self, v):
        await self.start(); await self.byte(0x04); await self.byte(v); await self.stop()

    async def inject(self, word):
        await self.start(); await self.byte(0x06); await self.byte(word >> 8); await self.byte(word & 255); await self.stop()

    async def write(self, addr, data):
        await self.start(); await self.byte(0x02); await self.byte(addr >> 8); await self.byte(addr & 255)
        for b in data:
            await self.byte(b)
        await self.stop()

    async def read(self, addr, n):
        await self.start(); await self.byte(0x03); await self.byte(addr >> 8); await self.byte(addr & 255)
        await self.byte(0)
        out = [await self.byte(0) for _ in range(n)]
        await self.stop()
        return out


def load_hex(name):
    path = os.path.join(os.path.dirname(__file__), "fw", name)
    out = []
    for line in open(path):
        w = int(line, 16)
        out += [w & 255, w >> 8]
    return out


async def uart_send(dut, state, rx_pin, ch):
    for b in [0] + [(ch >> i) & 1 for i in range(8)] + [1]:
        state["uio"] = (state["uio"] & ~(1 << rx_pin)) | (b << rx_pin)
        dut.uio_in.value = state["uio"]
        await ClockCycles(dut.clk, CPB)


async def uart_receive(dut, tx_pin, timeout_bits=50):
    def tx():
        return bit(dut.uio_out, tx_pin)
    for _ in range(timeout_bits * CPB):
        await RisingEdge(dut.clk)
        if tx() == 0:
            break
    else:
        return None
    await ClockCycles(dut.clk, CPB // 2)
    assert tx() == 0, f"pin {tx_pin}: start bit too short"
    v = 0
    for i in range(8):
        await ClockCycles(dut.clk, CPB)
        v |= tx() << i
    await ClockCycles(dut.clk, CPB)
    assert tx() == 1, f"pin {tx_pin}: stop bit missing"
    return v


async def init_and_load(dut, cdiv=None):
    cocotb.start_soon(Clock(dut.clk, CLK_PS, unit="ps").start())
    host = Host(dut)
    state = {"uio": 0xFF}

    dut.ena.value = 1
    dut.ui_in.value = host.ui
    dut.uio_in.value = state["uio"]
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 20)

    cid = await host.chip_id()
    assert cid == (0xCA, 0x02), f"Unexpected chip ID {cid}"

    image = load_hex("uart_echo_lite.hex")
    await host.write(0x4000, image)

    await host.start()
    st = [await host.byte(b) for b in (0x05, 0, 0, 0)]
    await host.stop()
    assert st[2] & 0x80, f"status {st[2]:#04x}: access not allowed in core reset"
    back = await host.read(0x4000, len(image))
    assert back == image, "code memory differs from the image"

    # Also verify data-space read/write in the unified 4 KB SRAM (0x0100..0x0103)
    await host.write(0x0100, [0x5A, 0xA5, 0x3C, 0xC3])
    dback = await host.read(0x0100, 4)
    assert dback == [0x5A, 0xA5, 0x3C, 0xC3], f"data RAM mismatch: {dback}"
    await host.read(0x4000, 2)

    await host.control(0x01)                     # release core reset while halted
    await ClockCycles(dut.clk, 10)
    for k in range(16):
        await host.inject(0xE50A | (k << 4))
    if cdiv is not None:
        await host.write(0x3F22, [cdiv])         # CLKCDIV
    await host.control(0x80)
    await host.control(0x00)
    if cdiv is not None:
        # Re-apply CLKCDIV after core reset release
        await host.control(0x01)
        await host.write(0x3F22, [cdiv])
        await host.control(0x00)
    await ClockCycles(dut.clk, 4000)
    return host, state


@cocotb.test()
async def test_load_and_uart_echo(dut):
    """Test unified 4 KB SRAM boot at 60 MHz (CLKCDIV=1 reset) + UART echo on Pair 0 and Pair 1."""
    _, state = await init_and_load(dut)
    assert bit(dut.uio_oe, 5) == 1, "Pair 0 TX (pin 5) not driven"
    assert bit(dut.uio_oe, 3) == 1, "Pair 1 rlc_lite TX (pin 3) not driven"

    for ch in (0x55, 0xA3, 0x00, 0xFF):
        rx0 = cocotb.start_soon(uart_receive(dut, 5))
        await uart_send(dut, state, 4, ch)
        got0 = await rx0
        assert got0 == ch, f"Pair 0 echo mismatch: sent {ch:#04x}, got {got0}"

        rx1 = cocotb.start_soon(uart_receive(dut, 3))
        await uart_send(dut, state, 2, ch)
        got1 = await rx1
        assert got1 == ch, f"Pair 1 rlc_lite echo mismatch: sent {ch:#04x}, got {got1}"

    dut._log.info("Pair 0 (full) and Pair 1 (rlc_lite) simultaneous UART echo passed")


@cocotb.test()
async def test_unified_sram_cdiv2(dut):
    """Verify CLKCDIV=2 (divider 3 -> 20 MHz core at 60 MHz sysclk) on unified 4 KB SRAM."""
    _, state = await init_and_load(dut, cdiv=2)
    assert bit(dut.uio_oe, 5) == 1, "Pair 0 TX not driven with CLKCDIV=2"
    assert bit(dut.uio_oe, 3) == 1, "Pair 1 TX not driven with CLKCDIV=2"

    for ch in (0x5A, 0xC3):
        rx0 = cocotb.start_soon(uart_receive(dut, 5))
        await uart_send(dut, state, 4, ch)
        assert await rx0 == ch
        rx1 = cocotb.start_soon(uart_receive(dut, 3))
        await uart_send(dut, state, 2, ch)
        assert await rx1 == ch


@cocotb.test()
async def test_rlc_lite_ws2812(dut):
    """Test merged rlc_lite in CMP=1 WS2812 mode with two back-to-back bytes (exact pulse widths)."""
    cocotb.start_soon(Clock(dut.clk, CLK_PS, unit="ps").start())
    host = Host(dut)
    dut.ena.value = 1
    dut.ui_in.value = host.ui
    dut.uio_in.value = 0xFF
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 20)

    await host.control(0x01)                     # release core reset while core remains halted
    await ClockCycles(dut.clk, 10)

    # Configure rlc_lite (0x3F60..0x3F65) for WS2812 on pin 3: Tbit=38, T1H=24, T0H=11, PRE=0, MSB-first, IDLE=0
    await host.write(0x3F61, [0x60])             # LLPIN: OUTSEL=3
    await host.write(0x3F62, [38, 24, 11, 0x80]) # LLB=38, LLA=24, LLC=11, LLEVM=TXE
    await host.write(0x3F60, [0xA0])             # LLCTRL: TXEN=1, CMP=1, LSBF=0, IDLE=0, PRE=0
    await ClockCycles(dut.clk, 4)
    assert bit(dut.uio_oe, 3) == 1 and bit(dut.uio_out, 3) == 0

    async def check_ws2812_waveform():
        # Wait for first rising edge on uio_out[3]
        for _ in range(500):
            await RisingEdge(dut.clk)
            if bit(dut.uio_out, 3) == 1:
                break
        else:
            assert False, "WS2812 waveform did not start on pin 3"

        expected_bits = [(0xA5 >> (7 - i)) & 1 for i in range(8)] + [(0x3C >> (7 - i)) & 1 for i in range(8)]
        for idx, b in enumerate(expected_bits):
            hi_want = 24 if b else 11
            lo_want = 38 - hi_want
            hi_got = 0
            while bit(dut.uio_out, 3) == 1 and hi_got < 45:
                hi_got += 1
                await RisingEdge(dut.clk)
            assert hi_got == hi_want, f"bit {idx} ({b}): high cycles {hi_got} != {hi_want}"

            if idx < 15:
                lo_got = 0
                while bit(dut.uio_out, 3) == 0 and lo_got < 45:
                    lo_got += 1
                    await RisingEdge(dut.clk)
                assert lo_got == lo_want, f"bit {idx} ({b}): low cycles {lo_got} != {lo_want}"
            else:
                for _ in range(lo_want + 10):
                    await RisingEdge(dut.clk)
                    assert bit(dut.uio_out, 3) == 0, "line did not remain idle low after last bit"

    mon = cocotb.start_soon(check_ws2812_waveform())
    # Transmit 0xA5 (1010_0101) and 0x3C (0011_1100) back-to-back into LT1DATA (0x0013)
    # Use SPI_HALF=4 (8 sysclk/SPI bit) so the 2nd write lands inside the 304-cycle window of byte 1.
    global SPI_HALF
    orig_half = SPI_HALF
    SPI_HALF = 4
    await host.write(0x0013, [0xA5])
    await host.write(0x0013, [0x3C])
    SPI_HALF = orig_half
    await mon

    dut._log.info("rlc_lite WS2812 back-to-back waveform verified (exact 24/11/38 timing)")


@cocotb.test()
async def test_internal_osc_and_relax(dut):
    """Exercise rpe_clk_analog ring (clk) and relax (clk_slow) through the Tiny Tapeout pins."""
    cocotb.start_soon(Clock(dut.clk, CLK_PS, unit="ps").start())
    host = Host(dut)

    dut.ena.value = 1
    dut.ui_in.value = host.ui
    dut.uio_in.value = 0xFF
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 20)

    await host.write(0x3F20, [0x80])
    await host.write(0x3F52, [0x8F])
    seen = set()
    for _ in range(800):
        await ClockCycles(dut.clk, 2)
        seen.add(bit(dut.uo_out, 2))
        if seen == {0, 1}:
            break
    assert seen == {0, 1}, f"clk_slow did not toggle on dbg pin uo_out[2]: seen={seen}"

    await host.write(0x3F21, [155])
    await host.write(0x3F20, [0x82])
    await ClockCycles(dut.clk, 2500)
    st = (await host.read(0x000F, 1))[0]
    assert st & 0x02, f"CLKSTAT={st:#04x}: ring oscillator presence not detected"

    await host.write(0x3F20, [0x83])
    await ClockCycles(dut.clk, 200)
    st = (await host.read(0x000F, 1))[0]
    assert (st & 0x03) == 0x03, f"CLKSTAT={st:#04x}: failed to switch to internal ring oscillator"

    await host.write(0x3F20, [0x00])
    await host.write(0x3F52, [0x00])
    await ClockCycles(dut.clk, 2500)
    st = (await host.read(0x000F, 1))[0]
    assert (st & 0x01) == 0, f"CLKSTAT={st:#04x}: failed to return to external clock"


@cocotb.test()
async def test_crc16_and_pwm(dut):
    """Verify 1-bit/step CRC-16 unit (USB CRC-16 residual) and unbuffered 3-channel PWM output."""
    cocotb.start_soon(Clock(dut.clk, CLK_PS, unit="ps").start())
    host = Host(dut)
    dut.ena.value = 1
    dut.ui_in.value = host.ui
    dut.uio_in.value = 0xFF
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 20)

    await host.control(0x01)                     # release peripheral reset while core remains halted
    await ClockCycles(dut.clk, 10)

    # 1. USB CRC-16 (poly 0xA001, init 0xFFFF, right-shift, residual 0xB001)
    await host.write(0x3F40, [0xC0, 15, 0x01, 0xA0])          # CRCCTL, CRCLEN=15, CRCPOLY=0xA001
    await host.write(0x3F46, [0xFF, 0xFF])                    # CRCVAL=0xFFFF
    await host.write(0x3F4A, [0x01, 0xB0])                    # CRCREF=0xB001
    for b in (0x80, 0x06):
        await host.write(0x002A, [b])
        await ClockCycles(dut.clk, 10)
    crc = [(await host.read(0x3F46, 1))[0], (await host.read(0x3F47, 1))[0]]
    for b in (crc[0] ^ 0xFF, crc[1] ^ 0xFF):
        await host.write(0x002A, [b])
        await ClockCycles(dut.clk, 10)
    st = (await host.read(0x002A, 1))[0]
    assert (st & 0xE0) == 0xC0, f"CRCST={st:#04x}: expected EQF=1, EQ=1, BUSY=0"

    # 1b. Fixed Ethernet CRC-32 mode (CRCLEN=31, 0xEDB88320, residual 0xDEBB20E3)
    await host.write(0x3F40, [0x00, 31])                       # CRCLEN[4]=1 -> fixed IEEE 802.3 CRC-32
    await host.write(0x3F46, [0xFF, 0xFF, 0xFF, 0xFF])         # CRCVAL=0xFFFFFFFF
    await host.write(0x3F40, [0xC0])                           # CRCCTL: EN=1, RIGHT=1, SRC=SW
    for b in b"123456789":
        await host.write(0x002A, [b])
        await ClockCycles(dut.clk, 10)
    crc32 = [((await host.read(0x3F46 + i, 1))[0]) for i in range(4)]
    val32 = sum(crc32[i] << (8 * i) for i in range(4))
    assert (val32 ^ 0xFFFFFFFF) == 0xCBF43926, f"Ethernet CRC-32 mismatch: {(val32 ^ 0xFFFFFFFF):#010x}"
    for b in crc32:
        await host.write(0x002A, [b ^ 0xFF])
        await ClockCycles(dut.clk, 10)
    st32 = (await host.read(0x002A, 1))[0]
    assert (st32 & 0xE0) == 0xC0, f"Ethernet CRC-32 CRCST={st32:#04x}: expected EQF=1, EQ=1, BUSY=0"

    # 2. Unbuffered PWM channel 0 on uo_out[5]: PWMTOP=9 (period 10), PWM0=3 (30% duty)
    await host.write(0x3F39, [9, 3])                          # PWMTOP=9, PWM0=3
    await host.write(0x3F38, [0x01])                          # PWMC: PS=0, PEN0=1
    await ClockCycles(dut.clk, 12)
    samples = []
    for _ in range(20):
        await RisingEdge(dut.clk)
        samples.append(bit(dut.uo_out, 5))
    assert sum(samples) == 6, f"PWM0 high count {sum(samples)} != 6 over 20 cycles: {samples}"
    assert sum(samples[:10]) == 3 and sum(samples[10:]) == 3, f"PWM0 duty mismatch per period: {samples}"
    dut._log.info(f"CRC-16 (val={crc[1]:02x}{crc[0]:02x}) and unbuffered PWM verified")
