# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 03_eth_ws2812
# Dual-core 60 MHz PHY-less 10BASE-T Art-Net to WS2812 Pixel Controller:
#   Core 0 -> Code Memory 0 (0x4000): 10BASE-T + NLP + ARP + ICMP + Art-Net RX
#   Core 1 -> Code Memory 1 (0x4800): Hardware WS2812 800 kHz TX via LC_T1

ARCH            ?= alpha
ETH_NLP_OCR ?= 7500
SIM_NLP_OCR ?= 25

ROOT_DIR        = ../..
SDK_DIR         = $(ROOT_DIR)/sdk
BUILD_DIR       = build/ETH60
FW_DIR          = firmware
SIM_DIR         = sim

APP_NAME        = core0
USE_ETH_10BASET = 1
ETH_BUF_SZ      = 0
APP_SRCS        = $(FW_DIR)/main_c0.c
CRT0_FLAGS      = -DCRT0_NO_DATA -DCRT0_NO_BSS -DCRT_STACK_TOP=0x01FF
APP_CFLAGS      = -Ifirmware -mabsdata

all: hex

include $(SDK_DIR)/mk/changeling.mk

CORE1_TARGET  = $(BUILD_DIR)/core1
CORE1_CFLAGS  = -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -nostdlib \
                -I$(SDK_DIR)/include -DCORE1 -DCRT0_NO_DATA -DCRT0_NO_BSS \
                -DCRT_STACK_TOP=0x03BF -Ifirmware -mabsdata
CORE1_LDFLAGS = -Wl,--defsym=__RODATA_PM_OFFSET__=0x4800 \
                -Wl,--defsym=__DATA_REGION_LENGTH__=0x1000 \
                -Wl,--section-start=.data=0x800340

$(CORE1_TARGET).elf: $(CRT0) $(FW_DIR)/main_c1.c $(FW_DIR)/ipc.h | $(BUILD_DIR)
	$(AVR_CC) $(CORE1_CFLAGS) $(CORE1_LDFLAGS) -o $@ $(CRT0) $(FW_DIR)/main_c1.c

$(CORE1_TARGET).bin: $(CORE1_TARGET).elf
	$(AVR_OBJCOPY) -O binary $< $@

$(CORE1_TARGET).hex: $(CORE1_TARGET).bin
	$(PYTHON3) -c "b=open('$<','rb').read(); b+=b'\\x00'*(len(b)%2); assert len(b)<=2048, f'Core 1 firmware {len(b)} B exceeds 2048 B code memory'; open('$@','w').write('\n'.join('%04x'%(b[i]|(b[i+1]<<8)) for i in range(0,len(b),2))+'\n')"

.PHONY: hex sizes sim check_eth_frm

check_eth_frm: $(TARGET).elf
	@avr-nm $(TARGET).elf | grep -qE '00800040[[:space:]]+[Bb][[:space:]]+eth_frm$$' || { echo "FAIL: eth_frm not linked at 0x00800040"; avr-nm $(TARGET).elf | grep eth_frm; exit 1; }

hex: check_eth_frm $(TARGET).hex $(CORE1_TARGET).hex sizes

sizes: $(TARGET).elf $(TARGET).bin $(CORE1_TARGET).elf $(CORE1_TARGET).bin
	@echo "=== Core 0 (ETH_NLP_OCR=$(ETH_NLP_OCR)) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(TARGET).elf 2>/dev/null || $(AVR_SIZE) $(TARGET).elf
	@echo "Core 0 binary: $$(wc -c < $(TARGET).bin) / 2048 bytes"
	@echo "=== Core 1 (WS2812 TX) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(CORE1_TARGET).elf 2>/dev/null || $(AVR_SIZE) $(CORE1_TARGET).elf
	@echo "Core 1 binary: $$(wc -c < $(CORE1_TARGET).bin) / 2048 bytes"

SIM_BUILD = build/sim
SIM_BIN   = $(SIM_BUILD)/tb_eth_ws2812.vvp

$(SIM_BIN): $(SIM_DIR)/tb_eth_ws2812.v $(RTL_SRCS)
	mkdir -p $(SIM_BUILD)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_eth_ws2812.v

sim: $(SIM_BIN)
	$(MAKE) BUILD_DIR=$(SIM_BUILD) ETH_NLP_OCR=$(SIM_NLP_OCR) $(SIM_BUILD)/core0.hex $(SIM_BUILD)/core1.hex
	$(VVP) $(SIM_BIN) +fw0=$(SIM_BUILD)/core0.hex +fw1=$(SIM_BUILD)/core1.hex
