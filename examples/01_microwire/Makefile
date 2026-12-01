# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 01_microwire (USB-to-WS2812 bridge)
#
# Clock modes (all yield 12.000 MHz core and peripheral clock):
#   CLK_MODE=EXT12 (default) : 12 MHz external clock (CLKCDIV=0, CLKPDIV=0)
#   CLK_MODE=EXT60           : 60 MHz external clock (CLKCDIV=4, CLKPDIV=4)
#   CLK_MODE=INT36           : 36 MHz internal ring osc trimmed by USB Keep-Alive (CLKCDIV=2, CLKPDIV=2)

CLK_MODE   ?= EXT12
OSC_ERR    ?= 1.0
KA         ?= 22

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
BUILD_DIR      = build/$(CLK_MODE)
APP_NAME       = microwire
FW_DIR         = firmware
SIM_DIR        = sim
USE_USB_LS     = 1
USB_CPB        = 8
USB_ENABLE_EP1 = 0
APP_SRCS       = $(FW_DIR)/main.c
CRT0_FLAGS     = -DCRT0_NO_DATA
APP_CFLAGS     = -DCLK_$(CLK_MODE) -I$(FW_DIR)

all: hex

include $(SDK_DIR)/mk/changeling.mk

.PHONY: desc sim sim-all

desc: $(FW_DIR)/uwire_desc.h

$(FW_DIR)/uwire_desc.h: $(FW_DIR)/gen_desc.py
	$(PYTHON3) $< $@

$(FW_DIR)/main.c: $(FW_DIR)/uwire_desc.h

SIM_BIN = $(BUILD_DIR)/tb_microwire.vvp

$(SIM_BIN): $(SIM_DIR)/tb_microwire.v $(RTL_SRCS) | $(BUILD_DIR)
	$(IVERILOG) -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_microwire.v

sim: $(TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw=$(TARGET).hex +clk_mode=$(CLK_MODE) +oscerr=$(OSC_ERR) +ka=$(KA)

sim-all:
	$(MAKE) sim CLK_MODE=EXT12 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=EXT60 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT36 OSC_ERR=1.0 KA=4 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT36 OSC_ERR=0.90 KA=22 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT36 OSC_ERR=1.10 KA=22 ARCH=$(ARCH)
