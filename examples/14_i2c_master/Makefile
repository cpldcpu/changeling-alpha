# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 14_i2c_master
# I2C master with the bytes shifted by a line cell (rlc_lite on alpha-lite, LC_T1/LC_R1 on alpha).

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

SIM_BIN = $(BUILD_DIR)/tb_i2c_master.vvp

.PHONY: sim sim-all

$(SIM_BIN): $(SIM_DIR)/tb_i2c_master.v $(RTL_SRCS) | $(BUILD_DIR)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_i2c_master.v

sim: $(TARGET).hex $(SIM_BIN)
	$(VVP) $(SIM_BIN) +fw=$(TARGET).hex

sim-all:
	$(MAKE) clean hex sim ARCH=alpha-lite
	$(MAKE) clean hex sim ARCH=alpha
