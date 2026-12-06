# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
# Timing constraints of Changeling-alpha for the Tiny Tapeout flow (PNR_SDC_FILE and SIGNOFF_SDC_FILE).
#
# 1. The constraints of the flow (clock on clk with CLOCK_PERIOD, input and output delays, loads).
source $::env(SCRIPTS_DIR)/base.sdc

# Custom analog oscillator clocks (rpe_clk_analog):
# - clk_osc (~60 MHz across trim 0..255) is asynchronous to external clk and muxed glitch-free in rclk_src.
# - clk_slow (~100 kHz, 84..116 kHz over the corners) clocks the low-frequency timer (rclk_lf) and crosses into the system clock
#   domain through a 3-FF synchronizer in rclk_ctl and a toggle synchronizer in rclk_src (stop mode). Its register inputs
#   (compare value, prescaler) are written only while the timer is off; the reset of its counters is the run bit.
create_clock -name clk_osc -period $::env(CLOCK_PERIOD) [get_pins chip.u.osc.u_analog/clk]
set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) [get_clocks clk_osc]
set_clock_transition $::env(CLOCK_TRANSITION_CONSTRAINT) [get_clocks clk_osc]
create_clock -name clk_slow -period 11900 [get_pins chip.u.osc.u_analog/clk_slow]
set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) [get_clocks clk_slow]
set_clock_transition $::env(CLOCK_TRANSITION_CONSTRAINT) [get_clocks clk_slow]
set_clock_groups -asynchronous -group [get_clocks clk] -group [get_clocks clk_osc] -group [get_clocks clk_slow]
set_false_path -through [get_pins {chip.u.osc.u_analog/en_ring chip.u.osc.u_analog/en_relax chip.u.osc.u_analog/trim0 chip.u.osc.u_analog/trim1 chip.u.osc.u_analog/trim2 chip.u.osc.u_analog/trim3 chip.u.osc.u_analog/trim4 chip.u.osc.u_analog/trim5 chip.u.osc.u_analog/trim6 chip.u.osc.u_analog/trim7}]

# 2. Optional two-cycle exception when running above 40 MHz (60 MHz stretch goal with CLKCDIV >= 1).
# At 30 MHz (CLOCK_PERIOD >= 25 ns) full single-cycle timing is verified.
if { $::env(CLOCK_PERIOD) < 25.0 } {
    proc ca_flops {pattern {skip ""}} {
        set nets {}
        foreach n [get_nets $pattern] {
            if { $skip eq "" || [string first $skip [get_full_name $n]] < 0 } { lappend nets $n }
        }
        set result {}
        foreach c [get_cells -of_objects [get_pins -of_objects $nets -filter "direction == output"]] {
            set cur $c
            for {set hop 0} {$hop < 4} {incr hop} {
                if { [llength [get_pins -quiet -of_objects $cur -filter "name == CLK"]] > 0 } { break }
                set in_pins [get_pins -quiet -of_objects $cur -filter "direction == input"]
                if { [llength $in_pins] != 1 } { break }
                set drv_pins [get_pins -quiet -of_objects [get_nets -of_objects $in_pins] -filter "direction == output"]
                if { [llength $drv_pins] != 1 } { break }
                set cur [get_cells -of_objects $drv_pins]
            }
            lappend result $cur
        }
        return [lsort -unique $result]
    }
    set ca_mems [get_cells {chip.u.m_mem.u_mem}]
    set ca_one  [concat [ca_flops chip.u.host.tx_next*] [ca_flops chip.u.host.tx_hold*] \
                        [ca_flops chip.u.cores.core0.dq* dq_v]]
    puts "\[INFO] Changeling-alpha-lite: [llength $ca_mems] memory with two-cycle exception, [llength $ca_one] single-cycle flip-flops excluded"
    if { [llength $ca_mems] != 1 || [llength $ca_one] != 24 } {
        error "Changeling-alpha-lite: expected 1 SRAM macro and 24 single-cycle flip-flops, found [llength $ca_mems] and [llength $ca_one]"
    }
    set ca_core [concat [ca_flops chip.u.cores.core0.state*] \
                        [ca_flops chip.u.cores.core0.ir* irq] \
                        [ca_flops chip.u.cores.jst*] [ca_flops chip.u.cores.jmode*] \
                        [ca_flops chip.u.cores.jword*] [ca_flops chip.u.cores.pm_half*]]
    puts "\[INFO] Changeling-alpha-lite: [llength $ca_core] core and injection flip-flops with two-cycle exception"
    if { [llength $ca_core] != 42 } {
        error "Changeling-alpha-lite: expected 42 core and injection flip-flops, found [llength $ca_core]"
    }
    set_multicycle_path 2 -setup -from $ca_mems
    set_multicycle_path 1 -hold  -from $ca_mems
    set_multicycle_path 1 -setup -from $ca_mems -to $ca_one
    set_multicycle_path 0 -hold  -from $ca_mems -to $ca_one
    set_multicycle_path 2 -setup -from $ca_core
    set_multicycle_path 1 -hold  -from $ca_core
} else {
    puts "\[INFO] Changeling-alpha-lite: single-cycle timing verification at CLOCK_PERIOD=$::env(CLOCK_PERIOD) ns"
}
