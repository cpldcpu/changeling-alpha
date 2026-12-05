# Makefile
# See https://docs.cocotb.org/en/stable/quickstart.html for more info

# defaults
SIM ?= icarus
FST ?= -fst # Use more efficient FST format
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
VARIANT ?= $(shell grep -q 'rsingle.v' ../info.yaml && echo alpha-lite || echo alpha)

ifeq ($(VARIANT),alpha-lite)
PROJECT_SOURCES = tt_um_cpldcpu_changeling_alpha.v sram_bb.v rpe_clk_analog_bb.v \
	rsoc8/rtl/rcore8d.v rsoc8/rtl/rsingle.v rsoc8/rtl/rlinecells.v rsoc8/rtl/rlcports_lite.v rsoc8/rtl/revents_lite.v \
	rsoc8/rtl/rtimers_lite.v rsoc8/rtl/rclock.v rsoc8/rtl/rhost_lite.v rsoc8/rtl/rpe_top_lite.v
SRAM_MOD = RM_IHPSG13_1P_1024x32_c2_bm_bist.v
else
PROJECT_SOURCES = tt_um_cpldcpu_changeling_alpha.v sram_bb.v rpe_clk_analog_bb.v \
	rsoc8/rtl/rcore8d.v rsoc8/rtl/rdual.v rsoc8/rtl/rlinecells.v rsoc8/rtl/rlcports.v rsoc8/rtl/revents.v \
	rsoc8/rtl/rtimers.v rsoc8/rtl/rclock.v rsoc8/rtl/rhost.v rsoc8/rtl/rpe_top.v
SRAM_MOD = RM_IHPSG13_1P_1024x16_c2_bm_bist.v RM_IHPSG13_1P_1024x32_c2_bm_bist.v
endif

# Behavioural models of the IHP SRAM macro and custom analog clock macro (RTL and gate-level simulation).
# SIM also skips the blackbox declarations in src/sram_bb.v and src/rpe_clk_analog_bb.v.
SRAM_MODEL = $(addprefix $(PWD)/sram_model/,$(SRAM_MOD)) $(PWD)/sram_model/RM_IHPSG13_1P_core_behavioral_bm_bist.v
ANALOG_MODEL = $(PWD)/rpe_clk_analog_model.v
VERILOG_SOURCES += $(SRAM_MODEL) $(ANALOG_MODEL)
COMPILE_ARGS += -DFUNCTIONAL -DSIM

ifneq ($(GATES),yes)

# RTL simulation:
SIM_BUILD				= sim_build/rtl
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

else

# Gate level simulation:
SIM_BUILD				= sim_build/gl
COMPILE_ARGS    += -DGL_TEST
# Cell models for the PDK in $(PDK) (ihp-sg13cmos5l or ihp-sg13g2), e.g. sg13cmos5l_stdcell.v
PDK ?= ihp-sg13cmos5l
PDK_CELL_PREFIX = $(patsubst ihp-%,%,$(PDK))
PDK_LIBS_REF = $(PDK_ROOT)/$(PDK)/libs.ref
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_io/verilog/$(PDK_CELL_PREFIX)_io.v
# Newer PDK versions ship the UDP (user-defined primitive) models in a separate file
VERILOG_SOURCES += $(wildcard $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_udp.v)
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_stdcell.v

# this gets copied in by the GDS action workflow
VERILOG_SOURCES += $(PWD)/gate_level_netlist.v

endif

# Allow sharing configuration between design and testbench via `include`:
COMPILE_ARGS 		+= -I$(SRC_DIR)

# Include the testbench sources:
VERILOG_SOURCES += $(PWD)/tb.v
TOPLEVEL = tb

# List test modules to run, separated by commas and without the .py suffix:
COCOTB_TEST_MODULES = test

# include cocotb's make rules to take care of the simulator setup
include $(shell cocotb-config --makefiles)/Makefile.sim
