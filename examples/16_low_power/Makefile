# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 16_low_power
# Stop mode: the system clock is gated off between wakes by the low-frequency timer or a button.

ARCH          ?= alpha-lite
SIM_FAST      ?= 0

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
BUILD_DIR      = build/$(ARCH)
FW_DIR         = firmware
SIM_DIR        = sim

APP_NAME       = app
APP_SRCS       = $(FW_DIR)/main.c
CRT0_FLAGS     = -DCRT0_NO_DATA
ifeq ($(SIM_FAST),1)
APP_CFLAGS     = -DSIM_FAST
BUILD_DIR      = build/$(ARCH)-sim
else
APP_CFLAGS     =
endif

all: hex

include $(SDK_DIR)/mk/changeling.mk

SIM_BIN = build/$(ARCH)-sim/tb_low_power.vvp

.PHONY: sim sim-all

$(SIM_BIN): $(SIM_DIR)/tb_low_power.v $(RTL_SRCS)
	mkdir -p $(dir $@)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_low_power.v

# The simulation uses a wake period of 5 periods of the relaxation oscillator (50.7 us) instead of 1 s.
sim: $(SIM_BIN)
	$(MAKE) hex SIM_FAST=1 ARCH=$(ARCH)
	$(VVP) $(SIM_BIN) +fw=build/$(ARCH)-sim/app.hex

sim-all:
	$(MAKE) clean sim ARCH=alpha-lite
	$(MAKE) clean sim ARCH=alpha
