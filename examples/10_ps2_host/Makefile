# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 10_ps2_host
# Basic PS/2 Keyboard Host using Line Cell Pair 0 (LC_R0 + odd parity) on uio[0..1].

ARCH          ?= alpha-lite

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
BUILD_DIR      = build/$(ARCH)
FW_DIR         = firmware
SIM_DIR        = sim

APP_NAME       = app
APP_SRCS       = $(FW_DIR)/main.c
CRT0_FLAGS     = -DCRT0_NO_DATA
APP_CFLAGS     =

all: hex

include $(SDK_DIR)/mk/changeling.mk

SIM_BIN = $(BUILD_DIR)/tb_ps2_host.vvp

.PHONY: sim sim-all

$(SIM_BIN): $(SIM_DIR)/tb_ps2_host.v $(RTL_SRCS) | $(BUILD_DIR)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_ps2_host.v

sim: $(TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw=$(TARGET).hex

sim-all:
	$(MAKE) clean hex sim ARCH=alpha-lite
	$(MAKE) clean hex sim ARCH=alpha
