# Pin-level cocotb tests of the project (test/test.py) on the FPGA variant of the RTL:
# patched RTL (build/rtl, see patch_rtl.py), block-RAM SRAM replacement and oscillator stub.
# test_internal_osc_and_relax (the only test starting with "test_i") needs the analog macro and is not run (the FPGA has no oscillator).
#   . ../../../venv/bin/activate; make -C sim       (needs `make` in this folder once for build/rtl)
SIM ?= icarus
TOPLEVEL_LANG ?= verilog
TESTDIR := $(abspath ../../../test)
B       := $(abspath ../build/rtl)
SRC     := $(abspath ../../../src)

VERILOG_SOURCES = $(abspath ../sram_fpga.v) $(abspath ../tb_check.v) \
    $(SRC)/tt_um_cpldcpu_changeling_alpha.v \
    $(addprefix $(B)/,rcore8d.v rsingle.v rlinecells.v rlcports_lite.v revents_lite.v rtimers_lite.v rclock.v rhost_lite.v rpe_top_lite.v rpe_osc_stub.v) \
    $(TESTDIR)/tb.v
COMPILE_ARGS += -DSIM -I$(SRC)
SIM_BUILD = sim_build
TOPLEVEL = tb
COCOTB_TEST_MODULES = test
export PYTHONPATH := $(TESTDIR):$(PYTHONPATH)
export COCOTB_TEST_FILTER ?= test_[^i]
include $(shell cocotb-config --makefiles)/Makefile.sim
