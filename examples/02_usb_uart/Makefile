# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 02_usb_uart (Dual-core USB-to-UART bridge)
#
# Builds two independent AVR images from the shared SDK:
#   build/$(CLK_MODE)/core0.hex -> Code Memory 0 (0x4000): USB Low-Speed EP0 + EP1
#   build/$(CLK_MODE)/core1.hex -> Code Memory 1 (0x4800): Full-duplex UART + CRC16 RX framing
#
# Clock modes (all yield 12.000 MHz core and peripheral clock):
#   CLK_MODE=EXT12 (default) : 12 MHz external clock (CLKCDIV=0, CLKPDIV=0)
#   CLK_MODE=EXT60           : 60 MHz external clock (CLKCDIV=4, CLKPDIV=4)
#   CLK_MODE=INT36           : 36 MHz internal ring osc trimmed by USB Keep-Alive (CLKCDIV=2, CLKPDIV=2)

ARCH     ?= alpha-lite
CLK_MODE ?= EXT12
OSC_ERR  ?= 1.0
KA       ?= 22

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
BUILD_DIR      = build/$(CLK_MODE)
FW_DIR         = firmware
SIM_DIR        = sim

# Use core0 config as primary changeling.mk include, and reuse its RTL/tool variables for core1
APP_NAME       = core0
USE_USB_LS     = 1
USB_CPB        = 8
USB_ENABLE_EP1 = 1
CRT0_FLAGS     = -DCRT0_NO_DATA
APP_CFLAGS     = -DCLK_$(CLK_MODE) -Ifirmware

ifeq ($(ARCH),alpha-lite)
APP_SRCS       = $(FW_DIR)/uart_isr.S $(FW_DIR)/main_c0.c
USE_INTERRUPTS = 1
USB_RET_ON_NAK = 1
APP_CFLAGS    += -DUSB_MASK_IERH=0x08
else
APP_SRCS       = $(FW_DIR)/main_c0.c
endif

all: hex

include $(SDK_DIR)/mk/changeling.mk

CORE1_TARGET = $(BUILD_DIR)/core1
CORE1_CFLAGS = -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -nostdlib \
               -I$(SDK_DIR)/include -DCORE1 -DCRT0_NO_DATA -DCLK_$(CLK_MODE) -Ifirmware
CORE1_LDFLAGS = -Wl,--defsym=__RODATA_PM_OFFSET__=0x4800 \
                -Wl,--defsym=__DATA_REGION_LENGTH__=0x800 \
                -Wl,--section-start=.data=0x800440

$(FW_DIR)/uart_desc.h: $(FW_DIR)/gen_desc.py
	$(PYTHON3) $< $@

$(FW_DIR)/main_c0.c: $(FW_DIR)/uart_desc.h

$(CORE1_TARGET).elf: $(CRT0) $(FW_DIR)/main_c1.c $(FW_DIR)/ipc.h | $(BUILD_DIR)
	$(AVR_CC) $(CORE1_CFLAGS) $(CORE1_LDFLAGS) -o $@ $(CRT0) $(FW_DIR)/main_c1.c

$(CORE1_TARGET).bin: $(CORE1_TARGET).elf
	$(AVR_OBJCOPY) -O binary $< $@

$(CORE1_TARGET).hex: $(CORE1_TARGET).bin
	$(PYTHON3) -c "b=open('$<','rb').read(); b+=b'\\x00'*(len(b)%2); assert len(b)<=2048, f'Core 1 firmware {len(b)} B exceeds 2048 B code memory'; open('$@','w').write('\n'.join('%04x'%(b[i]|(b[i+1]<<8)) for i in range(0,len(b),2))+'\n')"

.PHONY: desc sim sim-all sizes

desc: $(FW_DIR)/uart_desc.h

ifeq ($(ARCH),alpha-lite)
hex: $(TARGET).hex sizes

sizes: $(TARGET).elf $(TARGET).bin
	@echo "=== Single-core $(ARCH) ($(CLK_MODE)) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(TARGET).elf 2>/dev/null || $(AVR_SIZE) $(TARGET).elf
	@echo "Binary image: $$(wc -c < $(TARGET).bin) / $(MAX_CODE_BYTES) bytes"
else
hex: $(TARGET).hex $(CORE1_TARGET).hex sizes

sizes: $(TARGET).elf $(TARGET).bin $(CORE1_TARGET).elf $(CORE1_TARGET).bin
	@echo "=== Core 0 ($(CLK_MODE)) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(TARGET).elf 2>/dev/null || $(AVR_SIZE) $(TARGET).elf
	@echo "Core 0 binary: $$(wc -c < $(TARGET).bin) / 2048 bytes"
	@echo "=== Core 1 ($(CLK_MODE)) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(CORE1_TARGET).elf 2>/dev/null || $(AVR_SIZE) $(CORE1_TARGET).elf
	@echo "Core 1 binary: $$(wc -c < $(CORE1_TARGET).bin) / 2048 bytes"
endif

SIM_BIN = $(BUILD_DIR)/tb_usb_uart.vvp

$(SIM_BIN): $(SIM_DIR)/tb_usb_uart.v $(RTL_SRCS) | $(BUILD_DIR)
	$(IVERILOG) -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_usb_uart.v

ifeq ($(ARCH),alpha-lite)
sim: $(TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw0=$(TARGET).hex +clk_mode=$(CLK_MODE) +oscerr=$(OSC_ERR) +ka=$(KA)
else
sim: $(TARGET).hex $(CORE1_TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw0=$(TARGET).hex +fw1=$(CORE1_TARGET).hex +clk_mode=$(CLK_MODE) +oscerr=$(OSC_ERR) +ka=$(KA)
endif

sim-all:
	$(MAKE) sim CLK_MODE=EXT12 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=EXT60 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT36 OSC_ERR=1.0 KA=4 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT36 OSC_ERR=0.90 KA=22 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT36 OSC_ERR=1.10 KA=22 ARCH=$(ARCH)
