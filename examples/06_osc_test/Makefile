# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 06_osc_test
# Internal Ring + Relaxation Oscillator Test, Trim Sweep & 60 MHz Loop Lock

OSC_ERR       ?= 1.0

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
BUILD_DIR      = build
FW_DIR         = firmware
SIM_DIR        = sim

APP_NAME       = core0
APP_SRCS       = $(FW_DIR)/main.c
CRT0_FLAGS     = -DCRT0_NO_DATA

all: hex

include $(SDK_DIR)/mk/changeling.mk

SIM_BIN = $(BUILD_DIR)/tb_osc_test.vvp

.PHONY: sim sim-all

$(SIM_BIN): $(SIM_DIR)/tb_osc_test.v $(RTL_SRCS) | $(BUILD_DIR)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_osc_test.v

sim: $(TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +oscerr=$(OSC_ERR)

sim-all:
	$(MAKE) sim OSC_ERR=1.00 ARCH=$(ARCH)
	$(MAKE) sim OSC_ERR=0.90 ARCH=$(ARCH)
	$(MAKE) sim OSC_ERR=1.10 ARCH=$(ARCH)
