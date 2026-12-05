# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 12_usb_eth_bridge
# Dual-core 60 MHz USB 2.0 Full-Speed (CDC-ECM) to PHY-less 10BASE-T bridge (alpha only: 2 cores, 4 KB,
# 2 CRC units):
#   Core 0 -> Code Memory 0 (0x4000): USB CDC-ECM device (Pair 0, CRC unit 0)
#   Core 1 -> Code Memory 1 (0x4800): 10BASE-T MAC + NLP (Pair 1, CRC unit 1, Timer 0)

ARCH            ?= alpha
ETH_NLP_OCR     ?= 7500
SIM_NLP_OCR     ?= 25

ifneq ($(ARCH),alpha)
$(error 12_usb_eth_bridge needs ARCH=alpha (two cores, 4 KB data memory, two CRC units))
endif

ROOT_DIR        = ../..
SDK_DIR         = $(ROOT_DIR)/sdk
BUILD_DIR       = build/ETH60
FW_DIR          = firmware
SIM_DIR         = sim

APP_NAME           = core0
USE_USB_FS         = 1
USB_FS_RET_ON_NAK  = 1
USB_FS_EP1_OUT_PTR = 1
USB_FS_IN_CRC      = 1
APP_SRCS           = $(FW_DIR)/main_c0.c
CRT0_FLAGS         = -DCRT0_NO_DATA -DCRT_STACK_TOP=0x01FF
APP_CFLAGS         = -Ifirmware -mabsdata

all: hex

include $(SDK_DIR)/mk/changeling.mk

CORE1_TARGET  = $(BUILD_DIR)/core1
CORE1_CFLAGS  = -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -nostdlib \
                -I$(SDK_DIR)/include -I$(SDK_DIR)/drivers $(ARCH_DEFS) -DCORE1 -DCRT0_NO_DATA -DCRT0_NO_BSS \
                -DCRT_STACK_TOP=0x02FF -DETH_PAIR=1 -DETH_CRC_UNIT=1 -DETH_TX_PIN=2 -DETH_RX_PIN=3 \
                -DETH_BUF_SZ=0 -DETH_NLP_OCR=$(ETH_NLP_OCR) -DETH_RX_ABORT_SW=0 -Ifirmware
CORE1_LDFLAGS = -Wl,--defsym=__RODATA_PM_OFFSET__=0x4800 \
                -Wl,--defsym=__DATA_REGION_LENGTH__=0x1000 \
                -Wl,--section-start=.data=0x800300
CORE1_SRCS    = $(CRT0) $(SDK_DIR)/drivers/eth_10baset.S $(FW_DIR)/main_c1.c

$(CORE1_TARGET).elf: $(CORE1_SRCS) $(FW_DIR)/ipc.h $(SDK_DIR)/drivers/eth_10baset.h $(SDK_LIB) | $(BUILD_DIR)
	$(AVR_CC) $(CORE1_CFLAGS) $(CORE1_LDFLAGS) -o $@ $(CORE1_SRCS) $(LDLIBS)

$(CORE1_TARGET).bin: $(CORE1_TARGET).elf
	$(AVR_OBJCOPY) -O binary $< $@

$(CORE1_TARGET).hex: $(CORE1_TARGET).bin
	$(PYTHON3) -c "b=open('$<','rb').read(); b+=b'\\x00'*(len(b)%2); assert len(b)<=2048, f'Core 1 firmware {len(b)} B exceeds 2048 B code memory'; open('$@','w').write('\n'.join('%04x'%(b[i]|(b[i+1]<<8)) for i in range(0,len(b),2))+'\n')"

.PHONY: hex sizes sim check_layout

# Core 0's .bss must end below the IPC block (0x00B0, LDS/STS range for -mabsdata), Core 1's .noinit
# below TXB (0x03C0).
check_layout: $(TARGET).elf $(CORE1_TARGET).elf
	@e0=$$(avr-nm $(TARGET).elf | awk '$$3=="__bss_end"{print $$1}'); \
	 e1=$$(avr-nm $(CORE1_TARGET).elf | awk '$$3=="__noinit_end"||$$3=="_end"{print $$1}' | sort | tail -1); \
	 test $$((0x$$e0 & 0xFFFF)) -le $$((0x00B0)) || { echo "FAIL: Core 0 .bss ends at $$e0 (> 0x00B0)"; exit 1; }; \
	 test $$((0x$$e1 & 0xFFFF)) -le $$((0x03C0)) || { echo "FAIL: Core 1 data ends at $$e1 (> 0x03C0)"; exit 1; }; \
	 echo "Layout: Core 0 .bss end 0x$$(printf %04x $$((0x$$e0 & 0xFFFF))) (< 0x00B0), Core 1 data end 0x$$(printf %04x $$((0x$$e1 & 0xFFFF)))"

hex: $(TARGET).hex $(CORE1_TARGET).hex check_layout sizes

sizes: $(TARGET).elf $(TARGET).bin $(CORE1_TARGET).elf $(CORE1_TARGET).bin
	@echo "=== Core 0 (USB CDC-ECM) ==="
	@$(AVR_SIZE) $(TARGET).elf
	@echo "Core 0 binary: $$(wc -c < $(TARGET).bin) / 2048 bytes"
	@echo "=== Core 1 (10BASE-T, ETH_NLP_OCR=$(ETH_NLP_OCR)) ==="
	@$(AVR_SIZE) $(CORE1_TARGET).elf
	@echo "Core 1 binary: $$(wc -c < $(CORE1_TARGET).bin) / 2048 bytes"

SIM_BUILD = build/sim
SIM_BIN   = $(SIM_BUILD)/tb_usb_eth_bridge.vvp

$(SIM_BIN): $(SIM_DIR)/tb_usb_eth_bridge.v $(RTL_SRCS)
	mkdir -p $(SIM_BUILD)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_usb_eth_bridge.v

sim: $(SIM_BIN)
	$(MAKE) BUILD_DIR=$(SIM_BUILD) ETH_NLP_OCR=$(SIM_NLP_OCR) $(SIM_BUILD)/core0.hex $(SIM_BUILD)/core1.hex
	$(VVP) $(SIM_BIN) +fw0=$(SIM_BUILD)/core0.hex +fw1=$(SIM_BUILD)/core1.hex
