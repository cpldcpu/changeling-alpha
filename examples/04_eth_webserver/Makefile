# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 04_eth_webserver
# Dual-core 60 MHz PHY-less 10BASE-T Tiny Web Server & Hardware Control Node:
#   Core 0 -> Code Memory 0 (0x4000): 10BASE-T + NLP + ARP + ICMP + Stateless TCP:80
#   Core 1 -> Code Memory 1 (0x4800): HTTP server + I2C LM75 + PWM0..2 + GPIO

ARCH            ?= alpha-lite
ETH_NLP_OCR     ?= 7500
SIM_NLP_OCR     ?= 25

ROOT_DIR        = ../..
SDK_DIR         = $(ROOT_DIR)/sdk
BUILD_DIR       = build/ETH60
FW_DIR          = firmware
SIM_DIR         = sim

USE_ETH_10BASET = 1
APP_CFLAGS      = -Ifirmware

ifeq ($(ARCH),alpha-lite)
APP_NAME        = core0
CUSTOM_ELF_RULE = 1
ETH_BUF_SZ      = 416
APP_SRCS        =
CRT0_FLAGS      = -DCRT0_NO_DATA -DCRT_STACK_TOP=0x024F
MAX_CODE_BYTES  = 4096
APP_CFLAGS     += -ffunction-sections -fdata-sections
CORE_LD         = -T $(FW_DIR)/alpha_lite.ld -Wl,--gc-sections
else
APP_NAME        = core0
ETH_BUF_SZ      = 768
APP_SRCS        = $(FW_DIR)/main_c0.c
CRT0_FLAGS      = -DCRT0_NO_DATA -DCRT0_NO_BSS
endif

all: hex

include $(SDK_DIR)/mk/changeling.mk

CORE1_TARGET  = $(BUILD_DIR)/core1
CORE1_CFLAGS  = -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -nostdlib \
                -I$(SDK_DIR)/include -I$(SDK_DIR)/drivers -DCORE1 -DCRT0_NO_DATA \
                -DCRT_STACK_TOP=0x03FF -Ifirmware
CORE1_LDFLAGS = -Wl,--defsym=__RODATA_PM_OFFSET__=0x4800 \
                -Wl,--defsym=__DATA_REGION_LENGTH__=0x800 \
                -Wl,--section-start=.data=0x800420

ifeq ($(ARCH),alpha-lite)
LITE_OBJS   = $(BUILD_DIR)/crt0.o $(BUILD_DIR)/eth_10baset.o $(BUILD_DIR)/main_c0.o $(BUILD_DIR)/main_c1.o

$(BUILD_DIR)/crt0.o: $(CRT0) | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/eth_10baset.o: $(SDK_DIR)/drivers/eth_10baset.S $(SDK_DIR)/drivers/eth_10baset.h | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/main_c0.o: $(FW_DIR)/main_c0.c $(FW_DIR)/ipc.h $(SDK_DIR)/drivers/eth_10baset.h | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/main_c1.o: $(FW_DIR)/main_c1.c $(FW_DIR)/ipc.h | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(TARGET).elf: $(LITE_OBJS) $(FW_DIR)/alpha_lite.ld $(SDK_LIB) | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) $(LDFLAGS) -o $@ $(LITE_OBJS) $(LDLIBS)
endif

$(CORE1_TARGET).elf: $(CRT0) $(FW_DIR)/main_c1.c $(FW_DIR)/ipc.h $(SDK_LIB) | $(BUILD_DIR)
	$(AVR_CC) $(CORE1_CFLAGS) $(CORE1_LDFLAGS) -o $@ $(CRT0) $(FW_DIR)/main_c1.c $(LDLIBS)

$(CORE1_TARGET).bin: $(CORE1_TARGET).elf
	$(AVR_OBJCOPY) -O binary $< $@

$(CORE1_TARGET).hex: $(CORE1_TARGET).bin
	$(PYTHON3) -c "b=open('$<','rb').read(); b+=b'\\x00'*(len(b)%2); assert len(b)<=2048, f'Core 1 firmware {len(b)} B exceeds 2048 B code memory'; open('$@','w').write('\n'.join('%04x'%(b[i]|(b[i+1]<<8)) for i in range(0,len(b),2))+'\n')"

.PHONY: hex sizes sim check_eth_frm check_ram_fit

ifeq ($(ARCH),alpha-lite)
check_eth_frm: $(TARGET).elf
	@avr-nm $(TARGET).elf | grep -qE '00800040[[:space:]]+[Bb][[:space:]]+eth_frm$$' || { echo "FAIL: eth_frm not linked at 0x00800040"; avr-nm $(TARGET).elf | grep eth_frm; exit 1; }

check_ram_fit: $(TARGET).elf
	@end_addr=$$($(PYTHON3) -c "import subprocess,re; out=subprocess.check_output(['avr-nm','$(TARGET).elf'],text=True); m=re.search(r'([0-9a-fA-F]+)\\s+.*\\b_end\\b',out); print(int(m.group(1),16)-0x800000)"); \
	test $$end_addr -le $$((0x0200)) || { echo "FAIL: _end 0x$$(printf %04x $$end_addr) leaves < 80 B stack below 0x024F"; exit 1; }

hex: check_eth_frm $(TARGET).hex check_ram_fit sizes

sizes: $(TARGET).elf $(TARGET).bin
	@echo "=== Single-core $(ARCH) (ETH_NLP_OCR=$(ETH_NLP_OCR), ETH_BUF_SZ=$(ETH_BUF_SZ)) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(TARGET).elf 2>/dev/null || $(AVR_SIZE) $(TARGET).elf
	@echo "Unified SRAM image: $$(wc -c < $(TARGET).bin) / $(MAX_CODE_BYTES) bytes"
else
check_eth_frm: $(TARGET).elf
	@avr-nm $(TARGET).elf | grep -qE '00800040[[:space:]]+[Bb][[:space:]]+eth_frm$$' || { echo "FAIL: eth_frm not linked at 0x00800040"; avr-nm $(TARGET).elf | grep eth_frm; exit 1; }

hex: check_eth_frm $(TARGET).hex $(CORE1_TARGET).hex sizes

sizes: $(TARGET).elf $(TARGET).bin $(CORE1_TARGET).elf $(CORE1_TARGET).bin
	@echo "=== Core 0 (ETH_NLP_OCR=$(ETH_NLP_OCR)) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(TARGET).elf 2>/dev/null || $(AVR_SIZE) $(TARGET).elf
	@echo "Core 0 binary: $$(wc -c < $(TARGET).bin) / 2048 bytes"
	@echo "=== Core 1 (HTTP + I2C + PWM) ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(CORE1_TARGET).elf 2>/dev/null || $(AVR_SIZE) $(CORE1_TARGET).elf
	@echo "Core 1 binary: $$(wc -c < $(CORE1_TARGET).bin) / 2048 bytes"
endif

SIM_BUILD = build/sim
SIM_BIN   = $(SIM_BUILD)/tb_eth_webserver.vvp

$(SIM_BIN): $(SIM_DIR)/tb_eth_webserver.v $(RTL_SRCS)
	mkdir -p $(SIM_BUILD)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_eth_webserver.v

ifeq ($(ARCH),alpha-lite)
sim: $(SIM_BIN)
	$(MAKE) ARCH=$(ARCH) BUILD_DIR=$(SIM_BUILD) ETH_NLP_OCR=$(SIM_NLP_OCR) $(SIM_BUILD)/core0.hex
	$(VVP) $(SIM_BIN) +fw0=$(SIM_BUILD)/core0.hex
else
sim: $(SIM_BIN)
	$(MAKE) ARCH=$(ARCH) BUILD_DIR=$(SIM_BUILD) ETH_NLP_OCR=$(SIM_NLP_OCR) $(SIM_BUILD)/core0.hex $(SIM_BUILD)/core1.hex
	$(VVP) $(SIM_BIN) +fw0=$(SIM_BUILD)/core0.hex +fw1=$(SIM_BUILD)/core1.hex
endif
