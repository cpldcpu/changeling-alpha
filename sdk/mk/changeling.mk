# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Shared GNU Make fragment for standalone Changeling-alpha example projects.
# Caller sets:
#   SDK_DIR    (path to sdk/, e.g. ../../sdk)
#   ROOT_DIR   (path to repo root, e.g. ../..)
#   BUILD_DIR  (e.g. build/EXT12)
#   APP_NAME   (base output name, e.g. microwire)
#   APP_SRCS   (list of C/asm sources)
# Optional:
#   APP_CFLAGS, CORE=0|1, CRT0_FLAGS

ARCH          ?= alpha-lite
CORE          ?= 0
USE_USB_LS    ?= 0
USB_CPB       ?= 8
USB_ENABLE_EP1?= 0
USB_RET_ON_NAK ?= 0
USE_USB_FS    ?= 0
USB_FS_RET_ON_NAK ?= 0
USB_FS_EP1_OUT_PTR ?= 0
USB_FS_IN_CRC ?= 0
USE_ETH_10BASET ?= 0
ETH_BUF_SZ      ?= 592
ETH_NLP_OCR     ?= 7500
ETH_PAIR        ?= 0
ETH_CRC_UNIT    ?= 0
USE_MBX_PRINTF  ?= 0
MBX_PRINTF_FLAGS ?=
USE_INTERRUPTS  ?= 0

AVR_CC        ?= avr-gcc
AVR_OBJCOPY   ?= avr-objcopy
AVR_SIZE      ?= avr-size
IVERILOG      ?= iverilog
VVP           ?= vvp
PYTHON3       ?= python3
CHLOAD        ?= $(PYTHON3) $(SDK_DIR)/tools/chload.py
PORT          ?= /dev/ttyUSB0
BAUD          ?= 115200
SPI_DEV       ?= 0,0
SPI_HZ        ?= 1000000

ifeq ($(ARCH),alpha-lite)
ARCH_DEFS      = -DCHANGELING_ALPHA_LITE
SIM_DEFS       = -DCHANGELING_ALPHA_LITE
# Default .data/.bss at 0x0040 maps to unified SRAM 0x800..0xFFF; keep code <= 2048 B unless .data is relocated.
MAX_CODE_BYTES ?= 2048
SRAM_MOD_NAME  = RM_IHPSG13_1P_1024x32_c2_bm_bist
VARIANT_RTL    = \
	$(SRC_DIR)/rsoc8/rtl/rsingle.v \
	$(SRC_DIR)/rsoc8/rtl/rlcports_lite.v \
	$(SRC_DIR)/rsoc8/rtl/revents_lite.v \
	$(SRC_DIR)/rsoc8/rtl/rtimers_lite.v \
	$(SRC_DIR)/rsoc8/rtl/rhost_lite.v \
	$(SRC_DIR)/rsoc8/rtl/rpe_top_lite.v
else
ARCH_DEFS      = -DCHANGELING_ALPHA
SIM_DEFS       = -DCHANGELING_ALPHA
MAX_CODE_BYTES ?= 2048
SRAM_MOD_NAME  = RM_IHPSG13_1P_1024x16_c2_bm_bist RM_IHPSG13_1P_1024x32_c2_bm_bist
VARIANT_RTL    = \
	$(SRC_DIR)/rsoc8/rtl/rdual.v \
	$(SRC_DIR)/rsoc8/rtl/rlcports.v \
	$(SRC_DIR)/rsoc8/rtl/revents.v \
	$(SRC_DIR)/rsoc8/rtl/rtimers.v \
	$(SRC_DIR)/rsoc8/rtl/rhost.v \
	$(SRC_DIR)/rsoc8/rtl/rpe_top.v
endif

ifeq ($(CORE),1)
PM_OFFSET  ?= 0x4800
CORE_DEFS  += -DCORE1
CORE_LD    += -Wl,--section-start=.data=0x800440
else
PM_OFFSET  ?= 0x4000
endif

ifeq ($(USE_USB_LS),1)
DRV_SRCS   += $(SDK_DIR)/drivers/usb_ls.S
DRV_DEFS   += -DUSB_CPB=$(USB_CPB) -DUSB_ENABLE_EP1=$(USB_ENABLE_EP1) -DUSB_RET_ON_NAK=$(USB_RET_ON_NAK)
endif

ifeq ($(USE_USB_FS),1)
DRV_SRCS   += $(SDK_DIR)/drivers/usb_fs.S
DRV_DEFS   += -DUSB_RET_ON_NAK=$(USB_FS_RET_ON_NAK) -DUSB_FS_EP1_OUT_PTR=$(USB_FS_EP1_OUT_PTR) -DUSB_FS_IN_CRC=$(USB_FS_IN_CRC)
endif

ifeq ($(USE_ETH_10BASET),1)
DRV_SRCS   += $(SDK_DIR)/drivers/eth_10baset.S
DRV_DEFS   += -DETH_BUF_SZ=$(ETH_BUF_SZ) -DETH_NLP_OCR=$(ETH_NLP_OCR) -DETH_PAIR=$(ETH_PAIR) -DETH_CRC_UNIT=$(ETH_CRC_UNIT)
endif

ifeq ($(USE_MBX_PRINTF),1)
DRV_SRCS   += $(SDK_DIR)/drivers/mbx_printf.c
DRV_DEFS   += $(MBX_PRINTF_FLAGS)
endif

ifeq ($(USE_INTERRUPTS),1)
DRV_DEFS   += -DCRT0_VECTORS
endif

TARGET  = $(BUILD_DIR)/$(APP_NAME)
CRT0    = $(SDK_DIR)/crt/crt0.S
ALL_SRCS= $(CRT0) $(DRV_SRCS) $(APP_SRCS)

CFLAGS  = -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -nostdlib \
          -I$(SDK_DIR)/include -I$(SDK_DIR)/drivers $(ARCH_DEFS) $(CORE_DEFS) $(CRT0_FLAGS) $(DRV_DEFS) $(APP_CFLAGS)
LDFLAGS = -Wl,--defsym=__RODATA_PM_OFFSET__=$(PM_OFFSET) \
          -Wl,--defsym=__DATA_REGION_LENGTH__=0x800 $(CORE_LD)

SRC_DIR  = $(ROOT_DIR)/src
TEST_DIR = $(ROOT_DIR)/test

RTL_SRCS = \
	$(SRC_DIR)/tt_um_cpldcpu_changeling_alpha.v \
	$(SRC_DIR)/sram_bb.v \
	$(SRC_DIR)/rpe_clk_analog_bb.v \
	$(SRC_DIR)/rsoc8/rtl/rcore8d.v \
	$(SRC_DIR)/rsoc8/rtl/rlinecells.v \
	$(SRC_DIR)/rsoc8/rtl/rclock.v \
	$(VARIANT_RTL) \
	$(foreach m,$(SRAM_MOD_NAME),$(TEST_DIR)/sram_model/$(m).v) \
	$(TEST_DIR)/sram_model/RM_IHPSG13_1P_core_behavioral_bm_bist.v \
	$(TEST_DIR)/rpe_clk_analog_model.v

$(BUILD_DIR):
	mkdir -p $@

# Small C library of the SDK (memcpy, memset, ... in place of avr-libc), one object per function.
SDK_LIB  = $(BUILD_DIR)/libchangeling.a
LDLIBS   = -L$(BUILD_DIR) -lchangeling -lgcc
$(SDK_LIB): $(wildcard $(SDK_DIR)/lib/*.c) $(SDK_DIR)/include/changeling_string.h | $(BUILD_DIR)
	AVR_CC=$(AVR_CC) sh $(SDK_DIR)/lib/build.sh $(BUILD_DIR)

ifneq ($(CUSTOM_ELF_RULE),1)
$(TARGET).elf: $(ALL_SRCS) $(SDK_LIB) | $(BUILD_DIR)
	$(AVR_CC) $(CFLAGS) $(LDFLAGS) -o $@ $(ALL_SRCS) $(LDLIBS)
endif

$(TARGET).bin: $(TARGET).elf
	$(AVR_OBJCOPY) -O binary $< $@

$(TARGET).hex: $(TARGET).bin
	$(PYTHON3) -c "b=open('$<','rb').read(); b+=b'\\x00'*(len(b)%2); assert len(b)<=$(MAX_CODE_BYTES), f'Firmware {len(b)} B exceeds $(MAX_CODE_BYTES) B code memory'; open('$@','w').write('\n'.join('%04x'%(b[i]|(b[i+1]<<8)) for i in range(0,len(b),2))+'\n')"

.PHONY: hex size clean flash-1w flash-spi console-1w console-spi
hex: $(TARGET).hex size

size: $(TARGET).elf $(TARGET).bin
	@$(AVR_SIZE) --format=avr --mcu=attiny40 $< 2>/dev/null || $(AVR_SIZE) $<
	@echo "Binary image: $$(wc -c < $(TARGET).bin) / $(MAX_CODE_BYTES) bytes"

flash-1w: $(TARGET).hex
	$(CHLOAD) --mode 1w --port $(PORT) --baud $(BAUD) load $<

flash-spi: $(TARGET).hex
	$(CHLOAD) --mode spi --spi-dev $(SPI_DEV) --spi-hz $(SPI_HZ) load $<

console-1w:
	$(CHLOAD) --mode 1w --port $(PORT) --baud $(BAUD) console

console-spi:
	$(CHLOAD) --mode spi --spi-dev $(SPI_DEV) --spi-hz $(SPI_HZ) console

clean:
	rm -rf build
