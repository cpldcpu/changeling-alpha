# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 09_usb_jtag
# USB 2.0 Full-Speed (12 Mbit/s) DirtyJTAG v2 Probe
#
#   ARCH=alpha-lite (default) : 1 core, split-text 4 KB SRAM (text0 2048 B + data + text1 1664 B)
#   ARCH=alpha                : 2 cores (Core 0 USB-FS on Pair 0, Core 1 LC_T1/LC_R1 JTAG)

ARCH          ?= alpha-lite
CLK_MODE      ?= EXT60
CORE_CDIV     ?= 1
UBIT          ?= 83.333
OSC_ERR       ?= 1.0
SOFS          ?= $(if $(filter INT60,$(CLK_MODE)),6,0)

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
BUILD_DIR      = build/$(ARCH)_$(CLK_MODE)_CDIV$(CORE_CDIV)
FW_DIR         = firmware
SIM_DIR        = sim

APP_NAME       = core0
USE_USB_FS     = 1
APP_CFLAGS     = -DCORE_CDIV=$(CORE_CDIV) -DCLK_$(CLK_MODE) -Ifirmware -ffunction-sections -fdata-sections

ifeq ($(ARCH),alpha-lite)
CUSTOM_ELF_RULE = 1
APP_SRCS        =
CRT0_FLAGS      = -DCRT0_NO_DATA -DCRT_STACK_TOP=0x01BF
MAX_CODE_BYTES  = 4096
CORE_LD         = -T $(FW_DIR)/alpha_lite.ld -Wl,--gc-sections
else
USB_FS_RET_ON_NAK = 1
CRT0_FLAGS     = -DCRT0_NO_DATA
APP_SRCS       = $(FW_DIR)/main_c0.c
APP_CFLAGS    += -Wl,--gc-sections
MAX_CODE_BYTES = 2048
CORE1_TARGET   = $(BUILD_DIR)/core1
CORE1_SRCS     = $(SDK_DIR)/crt/crt0.S $(FW_DIR)/jtag_engine.c
CORE1_CFLAGS   = -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -nostdlib \
                 -I$(SDK_DIR)/include -Ifirmware -DCHANGELING_ALPHA -DCORE1 \
                 -DCRT0_NO_DATA -DCRT_STACK_TOP=0x03FF -ffunction-sections -fdata-sections -Wl,--gc-sections \
                 -Wl,--defsym=__RODATA_PM_OFFSET__=0x4800 \
                 -Wl,--defsym=__DATA_REGION_LENGTH__=0x800 \
                 -Wl,--section-start=.data=0x8004A0
endif

ifeq ($(ARCH),alpha-lite)
all: hex check_ram_fit
else
all: hex $(CORE1_TARGET).hex
endif

include $(SDK_DIR)/mk/changeling.mk

ifeq ($(ARCH),alpha-lite)
LITE_OBJS = $(BUILD_DIR)/crt0.o $(BUILD_DIR)/usb_fs.o $(BUILD_DIR)/main_c0.o $(BUILD_DIR)/jtag_engine.o

$(BUILD_DIR)/crt0.o: $(CRT0) | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/usb_fs.o: $(SDK_DIR)/drivers/usb_fs.S $(SDK_DIR)/drivers/usb_fs.h | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/main_c0.o: $(FW_DIR)/main_c0.c $(FW_DIR)/ipc.h $(SDK_DIR)/drivers/usb_fs.h | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/jtag_engine.o: $(FW_DIR)/jtag_engine.c $(FW_DIR)/ipc.h | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) -c $< -o $@

$(TARGET).elf: $(LITE_OBJS) $(FW_DIR)/alpha_lite.ld $(SDK_LIB) | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) $(LDFLAGS) -o $@ $(LITE_OBJS) $(LDLIBS)

check_ram_fit: $(TARGET).elf
	@$(PYTHON3) -c "import subprocess, sys; lines = subprocess.check_output(['avr-nm', '$(TARGET).elf'], text=True).splitlines(); syms = {p[2]: int(p[0], 16) for p in (l.split() for l in lines) if len(p) >= 3}; end = syms.get('_end', syms.get('__bss_end', 0)) & 0xFFFF; print(f'alpha-lite .bss end: 0x{end:04X} (stack headroom: {0x01C0 - end} B)'); sys.exit(0 if end <= 0x0160 else 1)"
else
$(CORE1_TARGET).elf: $(CORE1_SRCS) $(SDK_LIB) | $(BUILD_DIR)
	$(AVR_CC) $(CORE1_CFLAGS) -o $@ $(CORE1_SRCS) $(LDLIBS)

$(CORE1_TARGET).bin: $(CORE1_TARGET).elf
	$(AVR_OBJCOPY) -O binary $< $@

$(CORE1_TARGET).hex: $(CORE1_TARGET).bin
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $(CORE1_TARGET).elf 2>/dev/null || $(AVR_SIZE) $(CORE1_TARGET).elf
	$(PYTHON3) -c "b=open('$<','rb').read(); b+=b'\\x00'*(len(b)%2); assert len(b)<=2048, f'Core 1 firmware {len(b)} B exceeds 2048 B code memory'; open('$@','w').write('\n'.join('%04x'%(b[i]|(b[i+1]<<8)) for i in range(0,len(b),2))+'\n')"
	@echo "Core 1 binary: $$(wc -c < $(CORE1_TARGET).bin) / 2048 bytes"
endif

SIM_BIN = $(BUILD_DIR)/tb_usb_jtag.vvp

.PHONY: sim sim-all check_ram_fit

$(SIM_BIN): $(SIM_DIR)/tb_usb_jtag.v $(RTL_SRCS) | $(BUILD_DIR)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_usb_jtag.v

ifeq ($(ARCH),alpha-lite)
sim: $(TARGET).hex check_ram_fit $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw0=$(TARGET).hex +ubit=$(UBIT) +oscerr=$(OSC_ERR) +sof_lock=$(SOFS)
else
sim: $(TARGET).hex $(CORE1_TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw0=$(TARGET).hex +fw1=$(CORE1_TARGET).hex +ubit=$(UBIT) +oscerr=$(OSC_ERR) +sof_lock=$(SOFS)
endif

sim-all:
	$(MAKE) sim ARCH=alpha-lite CLK_MODE=EXT60 CORE_CDIV=1
	$(MAKE) sim ARCH=alpha      CLK_MODE=EXT60 CORE_CDIV=1
	$(MAKE) sim ARCH=alpha      CLK_MODE=INT60 CORE_CDIV=1 OSC_ERR=0.95 SOFS=6
