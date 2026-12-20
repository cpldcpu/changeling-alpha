# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 21_dmx512_fixture
# DMX512-A 250 kbaud 3-channel RGB dimmer receiver on LC_R0 and hardware PWM.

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

SIM_BIN = $(BUILD_DIR)/tb_dmx512_fixture.vvp

.PHONY: sim sim-all

$(SIM_BIN): $(SIM_DIR)/tb_dmx512_fixture.v $(RTL_SRCS)
	mkdir -p $(dir $@)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_dmx512_fixture.v

sim: $(SIM_BIN) hex
	$(VVP) $(SIM_BIN) +fw=$(BUILD_DIR)/app.hex

sim-all:
	$(MAKE) clean sim ARCH=alpha-lite
	$(MAKE) clean sim ARCH=alpha
