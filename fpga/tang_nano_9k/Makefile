# Build and load Changeling-alpha-lite for the Sipeed Tang Nano 9K.
#   make            bitstream  build/chip.fs
#   make prog       load into SRAM (volatile)       make flash   load into the board flash (persistent)
# Tools: yosys, nextpnr-himbaechel, gowin_pack, openFPGALoader  (OSS CAD Suite, e.g. PATH=$HOME/tools/oss-cad/bin:$PATH)
ROOT    := ../..
RTL     := $(ROOT)/src/rsoc8/rtl
B       := build
FREQ    ?= 27
SEED    ?= 1
DEVICE  := GW1NR-LV9QN88PC6/I5
# GW1N-9C (idcode 0x0100481b, newer boards) or GW1N-9 (idcode 0x0100581b); `openFPGALoader -b tangnano9k --detect` shows which
FAMILY  ?= GW1N-9C

RTL_FILES := rcore8d rsingle rlinecells rlcports_lite revents_lite rtimers_lite rclock rhost_lite rpe_top_lite rpe_osc_stub
SRC := $(addprefix $(B)/rtl/,$(addsuffix .v,$(RTL_FILES))) $(ROOT)/src/tt_um_cpldcpu_changeling_alpha.v sram_fpga.v tn9k_top.v

all: $(B)/chip.fs

$(B)/rtl/.done: patch_rtl.py $(wildcard $(RTL)/*.v)
	python3 patch_rtl.py $(RTL) $(B)/rtl
	touch $@

$(B)/chip.json: $(B)/rtl/.done $(SRC) sram_fpga.v tn9k_top.v
	yosys -q -l $(B)/yosys.log -p "read_verilog -sv $(SRC); hierarchy -top tn9k_top; proc; flatten; async2sync; synth_gowin -top tn9k_top -noalu -nowidelut -json $@"
	@grep -E "Number of cells|LUT4|DFF|BSRAM|RAM16|ALU" $(B)/yosys.log | tail -12 || true

$(B)/chip.pack.json: $(B)/chip.json tn9k.cst
	nextpnr-himbaechel --device $(DEVICE) --vopt family=$(FAMILY) --vopt cst=tn9k.cst \
	    --json $< --write $@ --freq $(FREQ) --timing-allow-fail --seed $(SEED) 2>&1 | tee $(B)/nextpnr.log | grep -E "Max frequency|ERROR|Warning: .*(clock|timing)|Device utilisation|LUT4|BSRAM|DFF" || true
	@test -s $@

$(B)/chip.fs: $(B)/chip.pack.json
	gowin_pack -d $(FAMILY) -o $@ $<

prog: $(B)/chip.fs
	openFPGALoader -b tangnano9k $<

flash: $(B)/chip.fs
	openFPGALoader -b tangnano9k -f $<

clean:
	rm -rf $(B)
.PHONY: all prog flash clean
