# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 05_usb_fs_bulk
# USB 2.0 Full-Speed (12.000 Mbit/s) Enumeration + 64-byte EP1 Bulk Loopback
#
# Clock modes:
#   CLK_MODE=EXT60 (default) : 60.000 MHz external clock
#   CLK_MODE=INT60           : Crystal-less 60 MHz internal ring osc locked to USB 1 ms SOFs

CLK_MODE      ?= EXT60
CORE_CDIV     ?= 1
UBIT          ?= 83.333
OSC_ERR       ?= 1.0
SOFS          ?= $(if $(filter INT60,$(CLK_MODE)),6,0)

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
BUILD_DIR      = build/$(CLK_MODE)_CDIV$(CORE_CDIV)
FW_DIR         = firmware
SIM_DIR        = sim

APP_NAME       = core0
USE_USB_FS     = 1
APP_SRCS       = $(FW_DIR)/main.c
CRT0_FLAGS     = -DCRT0_NO_DATA
APP_CFLAGS     = -DCORE_CDIV=$(CORE_CDIV) -DCLK_$(CLK_MODE)

all: hex

include $(SDK_DIR)/mk/changeling.mk

SIM_BIN = $(BUILD_DIR)/tb_usb_fs_bulk.vvp

.PHONY: sim sim-all

$(SIM_BIN): $(SIM_DIR)/tb_usb_fs_bulk.v $(RTL_SRCS) | $(BUILD_DIR)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_usb_fs_bulk.v

sim: $(TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw0=$(TARGET).hex +ubit=$(UBIT) +oscerr=$(OSC_ERR) +sof_lock=$(SOFS)

sim-all:
	$(MAKE) sim CLK_MODE=EXT60 CORE_CDIV=1 UBIT=83.333 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=EXT60 CORE_CDIV=1 UBIT=83.542 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=EXT60 CORE_CDIV=1 UBIT=83.125 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=EXT60 CORE_CDIV=0 UBIT=83.333 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT60 CORE_CDIV=1 OSC_ERR=1.0  SOFS=6 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT60 CORE_CDIV=1 OSC_ERR=0.90 SOFS=6 ARCH=$(ARCH)
	$(MAKE) sim CLK_MODE=INT60 CORE_CDIV=1 OSC_ERR=1.10 SOFS=6 ARCH=$(ARCH)
