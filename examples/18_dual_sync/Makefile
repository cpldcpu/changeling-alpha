# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 18_dual_sync (ARCH=alpha only)
# Dual-core synchronization primitives & Timer 0 latency measurement:
#   Core 0 -> Code Memory 0 (0x4000): CORECTL, LOCK, SW0..SW3, WAIT, ring producer, mbx_printf
#   Core 1 -> Code Memory 1 (0x4800): LOCK, WAIT, ISR(VEC_SW2), ring consumer

ARCH            ?= alpha

ifneq ($(ARCH),alpha)
$(error 18_dual_sync requires ARCH=alpha (two cores))
endif

ROOT_DIR        = ../..
SDK_DIR         = $(ROOT_DIR)/sdk
BUILD_DIR       = build/$(ARCH)
FW_DIR          = firmware
SIM_DIR         = sim

APP_NAME         = core0
USE_MBX_PRINTF   = 1
MBX_PRINTF_FLAGS = -DMBX_PRINTF_MINIMAL=1 -DMBX_PRINTF_HEX=1
APP_SRCS         = $(FW_DIR)/main_c0.c
CRT0_FLAGS       = -DCRT0_NO_DATA -DCRT0_NO_BSS -DCRT_STACK_TOP=0x02FF
APP_CFLAGS       = -Ifirmware -mabsdata -ffunction-sections -fdata-sections -Wl,--gc-sections

all: hex

include $(SDK_DIR)/mk/changeling.mk

CORE1_TARGET  = $(BUILD_DIR)/core1
CORE1_CFLAGS  = -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -nostdlib \
                -I$(SDK_DIR)/include $(ARCH_DEFS) -DCORE1 -DCRT0_VECTORS \
                -DCRT0_NO_DATA -DCRT0_NO_BSS -DCRT_STACK_TOP=0x03FF -Ifirmware -mabsdata
CORE1_LDFLAGS = -Wl,--defsym=__RODATA_PM_OFFSET__=0x4800 \
                -Wl,--defsym=__DATA_REGION_LENGTH__=0x1000 \
                -Wl,--section-start=.data=0x800300

$(CORE1_TARGET).elf: $(CRT0) $(FW_DIR)/main_c1.c $(FW_DIR)/ipc.h | $(BUILD_DIR)
	$(AVR_CC) $(CORE1_CFLAGS) $(CORE1_LDFLAGS) -o $@ $(CRT0) $(FW_DIR)/main_c1.c

$(CORE1_TARGET).bin: $(CORE1_TARGET).elf
	$(AVR_OBJCOPY) -O binary $< $@

$(CORE1_TARGET).hex: $(CORE1_TARGET).bin
	$(PYTHON3) -c "b=open('$<','rb').read(); b+=b'\\x00'*(len(b)%2); assert len(b)<=2048, f'Core 1 firmware {len(b)} B exceeds 2048 B code memory'; open('$@','w').write('\n'.join('%04x'%(b[i]|(b[i+1]<<8)) for i in range(0,len(b),2))+'\n')"

.PHONY: hex sizes sim

hex: $(TARGET).hex $(CORE1_TARGET).hex sizes

sizes: $(TARGET).elf $(TARGET).bin $(CORE1_TARGET).elf $(CORE1_TARGET).bin
	@echo "=== Core 0 ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(TARGET).elf 2>/dev/null || $(AVR_SIZE) $(TARGET).elf
	@echo "Core 0 binary: $$(wc -c < $(TARGET).bin) / 2048 bytes"
	@echo "=== Core 1 ==="
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(CORE1_TARGET).elf 2>/dev/null || $(AVR_SIZE) $(CORE1_TARGET).elf
	@echo "Core 1 binary: $$(wc -c < $(CORE1_TARGET).bin) / 2048 bytes"

SIM_BUILD = build/sim
SIM_BIN   = $(SIM_BUILD)/tb_dual_sync.vvp

$(SIM_BIN): $(SIM_DIR)/tb_dual_sync.v $(RTL_SRCS)
	mkdir -p $(SIM_BUILD)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_dual_sync.v

sim: $(SIM_BIN)
	$(MAKE) BUILD_DIR=$(SIM_BUILD) $(SIM_BUILD)/core0.hex $(SIM_BUILD)/core1.hex
	$(VVP) $(SIM_BIN) +fw0=$(SIM_BUILD)/core0.hex +fw1=$(SIM_BUILD)/core1.hex
