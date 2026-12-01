# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
#
# Makefile for Changeling-alpha example 07_rgb_pwm
# 3-channel hardware PWM RGB LED updated via Timer 0 Compare A & Pin-Change ISRs with sleep().

SIM_FAST      ?= 0

ROOT_DIR       = ../..
SDK_DIR        = $(ROOT_DIR)/sdk
FW_DIR         = firmware
SIM_DIR        = sim

ifeq ($(SIM_FAST),1)
BUILD_DIR      = build/sim
APP_CFLAGS     = -DSIM_FAST
else
BUILD_DIR      = build/hw
APP_CFLAGS     =
endif

APP_NAME       = rgb_pwm
APP_SRCS       = $(FW_DIR)/main.c
USE_INTERRUPTS = 1
CRT0_FLAGS     = -DCRT0_NO_DATA

all: hex

include $(SDK_DIR)/mk/changeling.mk

SIM_BIN = build/sim/tb_rgb_pwm.vvp

.PHONY: sim sim-spi sim-1w

$(SIM_BIN): $(SIM_DIR)/tb_rgb_pwm.v $(RTL_SRCS)
	mkdir -p $(dir $@)
	$(IVERILOG) -g2005 -DFUNCTIONAL -DSIM $(SIM_DEFS) -I$(SRC_DIR) -o $@ $(RTL_SRCS) $(SIM_DIR)/tb_rgb_pwm.v

sim: $(SIM_BIN)
	$(MAKE) hex SIM_FAST=1 ARCH=$(ARCH)
	$(VVP) $(SIM_BIN) +fw=build/sim/rgb_pwm.hex +mode=spi
	$(VVP) $(SIM_BIN) +fw=build/sim/rgb_pwm.hex +mode=1w

sim-spi: $(SIM_BIN)
	$(MAKE) hex SIM_FAST=1 ARCH=$(ARCH)
	$(VVP) $(SIM_BIN) +fw=build/sim/rgb_pwm.hex +mode=spi

sim-1w: $(SIM_BIN)
	$(MAKE) hex SIM_FAST=1 ARCH=$(ARCH)
	$(VVP) $(SIM_BIN) +fw=build/sim/rgb_pwm.hex +mode=1w
