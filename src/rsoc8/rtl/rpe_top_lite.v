// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
// rpe_top - top level of the protocol emulator (alpha-lite: single core, unified 4 KB SRAM,
//           1 full line-cell pair + 1 merged rlc_lite cell).
//
//   rpe_chip            chip level with 8 inputs, 8 outputs and 8 bidirectional pins
//   rpe_core            all blocks, the single 1024x32 SRAM macro and the oscillator
//   rpe_mem32           one SRAM macro RM_IHPSG13_1P_1024x32_c2_bm_bist with byte-lane write

`default_nettype none

module rpe_mem32 (
    input  wire        clk,
    input  wire [9:0]  addr,
    input  wire        re,
    input  wire        we,
    input  wire [1:0]  lane,          // byte lane 0..3
    input  wire [7:0]  wdata,
    output wire [31:0] rdata
);
    wire [31:0] bm = (lane == 2'd0) ? 32'h000000FF
                   : (lane == 2'd1) ? 32'h0000FF00
                   : (lane == 2'd2) ? 32'h00FF0000
                   :                  32'hFF000000;
    RM_IHPSG13_1P_1024x32_c2_bm_bist u_mem (
        .A_CLK(clk), .A_MEN(re | we), .A_WEN(we), .A_REN(re), .A_ADDR(addr),
        .A_DIN({4{wdata}}), .A_DLY(1'b1), .A_DOUT(rdata),
        .A_BM(bm),
        .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0), .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0),
        .A_BIST_ADDR(10'd0), .A_BIST_DIN(32'd0), .A_BIST_BM(32'd0)
    );
endmodule

module rpe_core (
    input  wire       clk_ext,
    input  wire       rst_n,
    input  wire [7:0] in_pins,
    output wire [7:0] out_pins,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe
);
    // ---------------------------------------------------------------- clock, reset
    wire clk, rst_sys_n, rst_c, cke, ptick, clk_osc, clk_slow, osc_en, relax_en;
    wire [7:0] osc_trim;

    // ---------------------------------------------------------------- register bus
    wire [8:0] io_addr;
    wire       io_host, io_re, io_we, io_unlock;
    wire [7:0] io_wdata, io_wmask;
    wire [7:0] rd_ports, rd_evt, rd_tim, rd_clk, rd_host, rd_prot;
    wire       prot_ck, prot_pm, prot_host;

    // ---------------------------------------------------------------- unified 4 KB SRAM
    wire [9:0]  mem_addr;
    wire        mem_re, mem_we;
    wire [1:0]  mem_lane;
    wire [7:0]  mem_wdata;
    wire [31:0] mem_rdata;
    wire [10:0] pm_addr;
    wire        pm_we, pm_host, pm_we_ok;

    rpe_mem32 m_mem (.clk(clk), .addr(mem_addr), .re(mem_re), .we(mem_we),
                     .lane(mem_lane), .wdata(mem_wdata), .rdata(mem_rdata));

    // ---------------------------------------------------------------- single core + unified bus
    wire [15:0] evt;
    wire [16:1] irq, ack;
    wire        halt_req, brk_clr, brk_flag, core_en, core_wait, core_cen;
    wire [1:0]  inj_cmd;
    wire        bus_hold, idle, sleep_ok, h_acc, h_we, h_quiet, inj_busy, inj_fail;
    wire [10:0] pc;
    wire [15:0] h_addr, inj_word;
    wire [7:0]  h_wdata, h_rdata;

    rsingle cores (.clk(clk), .rst_n(rst_c), .rst_sys_n(rst_sys_n), .cke(cke),
        .mem_addr(mem_addr), .mem_re(mem_re), .mem_we(mem_we), .mem_lane(mem_lane),
        .mem_wdata(mem_wdata), .mem_rdata(mem_rdata),
        .pm_addr_o(pm_addr), .pm_we_o(pm_we), .pm_host_o(pm_host), .pm_we_ok(pm_we_ok),
        .io_addr(io_addr), .io_re(io_re), .io_we(io_we), .io_wdata(io_wdata), .io_wmask(io_wmask),
        .io_rdata(rd_ports | rd_evt | rd_tim | rd_clk | rd_host | rd_prot), .io_unlock(io_unlock),
        .io_prot(prot_ck | prot_pm | prot_host),
        .evt(evt), .irq(irq), .irq_ack(ack),
        .halt_req(halt_req), .brk_clr(brk_clr), .brk_flag(brk_flag),
        .core_en(core_en), .core_wait(core_wait), .core_cen(core_cen),
        .bus_hold(bus_hold), .dbg_pc(pc), .idle(idle), .sleep_ok(sleep_ok),
        .h_acc(h_acc), .h_we(h_we), .h_addr(h_addr), .h_wdata(h_wdata),
        .h_rdata(h_rdata), .h_quiet(h_quiet), .io_host(io_host),
        .inj_cmd(inj_cmd), .inj_word(inj_word), .inj_busy(inj_busy), .inj_fail(inj_fail));

    // ---------------------------------------------------------------- host link, program protection
    wire miso, miso_oe, ow_oe, ow_active, mbx;
    rhost host (.clk(clk), .rst_n(rst_sys_n), .sck(in_pins[0]), .cs_n(in_pins[1]), .mosi(in_pins[2]),
        .miso(miso), .miso_oe(miso_oe), .ow_in(uio_in[7]), .ow_oe(ow_oe), .ow_active(ow_active),
        .h_acc(h_acc), .h_we(h_we), .h_addr(h_addr), .h_wdata(h_wdata), .h_rdata(h_rdata),
        .h_quiet(h_quiet), .inj_cmd(inj_cmd), .inj_word(inj_word), .inj_busy(inj_busy), .inj_fail(inj_fail),
        .rst_core_n(rst_c), .halt_req(halt_req), .brk_clr(brk_clr), .brk_flag(brk_flag),
        .core_en(core_en), .core_wait(core_wait), .pc(pc),
        .io_addr(io_addr), .io_host(io_host), .io_re(io_re), .io_we(io_we), .io_wdata(io_wdata),
        .io_rdata(rd_host), .io_unlock(io_unlock), .io_prot(prot_host), .mbx(mbx));

    rprot prot (.clk(clk), .rst_n(rst_c), .io_addr(io_addr), .io_host(io_host), .io_we(io_we), .io_wdata(io_wdata),
        .io_rdata(rd_prot), .io_unlock(io_unlock), .io_prot(prot_pm),
        .pm_addr(pm_addr), .pm_we(pm_we), .pm_host(pm_host), .pm_we_ok(pm_we_ok));

    // ---------------------------------------------------------------- pins and line cells
    wire [7:0] pins_sync, pc_mask, pc_prev, uio_out_p, uio_oe_p;
    wire       ref_evt, acc_evt, smp_evt, rxs, rxb, rxf, txs, txb;
    wire [3:0] lc_evt;
    wire       pc_evt, capt_evt, oca_evt, ocb_evt, ovf_evt, trim_evt, cko_en, cko, dbg_en, dbg;
    wire [2:0] pwm_en, pwm_out;

    rlcports ports (.clk(clk), .rst_n(rst_c), .rst_sys_n(rst_sys_n), .ptick(ptick),
        .io_addr(io_addr), .io_re(io_re), .io_we(io_we), .io_wdata(io_wdata),
        .io_wmask(io_wmask), .io_rdata(rd_ports),
        .uio_in(uio_in), .uio_out(uio_out_p), .uio_oe(uio_oe_p), .in_pins(in_pins), .out_pins(out_pins),
        .ovr_en({pwm_en, 2'd0, dbg_en, cko_en, miso_oe}), .ovr_val({pwm_out, 2'd0, dbg, cko, miso}),
        .lc_evt(lc_evt), .pc_evt(pc_evt), .ref_evt(ref_evt), .acc_evt(acc_evt), .smp_evt(smp_evt),
        .rx_strobe(rxs), .rx_frame(rxf), .rx_bit(rxb), .tx_strobe(txs), .tx_bit(txb), .pc_mask(pc_mask), .pc_prev(pc_prev), .pins_sync(pins_sync));
    assign uio_out = ow_oe ? {1'b0, uio_out_p[6:0]} : uio_out_p;
    assign uio_oe  = ow_oe ? {1'b1, uio_oe_p[6:0]}  : uio_oe_p;

    // ---------------------------------------------------------------- event flags, timers, CRC
    revents events (.clk(clk), .rst_n(rst_c), .ptick(ptick),
        .io_addr(io_addr), .io_re(io_re), .io_we(io_we), .io_wdata(io_wdata), .io_wmask(io_wmask),
        .io_rdata(rd_evt), .pc_evt(pc_evt), .capt_evt(capt_evt), .oca_evt(oca_evt), .ocb_evt(ocb_evt),
        .ovf_evt(ovf_evt), .trim_evt(trim_evt), .mbx(mbx), .lc_evt(lc_evt),
        .evt(evt), .irq(irq), .irq_ack(ack));

    rtimers timers (.clk(clk), .rst_n(rst_c), .ptick(ptick),
        .io_addr(io_addr), .io_re(io_re), .io_we(io_we), .io_wdata(io_wdata),
        .io_rdata(rd_tim), .pins_sync(pins_sync), .acc_evt(acc_evt), .ref_evt(ref_evt),
        .rx_strobe(rxs), .rx_frame(rxf), .rx_bit(rxb), .tx_strobe(txs), .tx_bit(txb),
        .capt_evt(capt_evt), .oca_evt(oca_evt), .ocb_evt(ocb_evt), .ovf_evt(ovf_evt),
        .pwm_en(pwm_en), .pwm_out(pwm_out));

    // ---------------------------------------------------------------- clocking, oscillator
    rpe_osc osc (.en(osc_en), .en_relax(relax_en), .trim(osc_trim), .clk(clk_osc), .clk_slow(clk_slow));
    rclock u_clock (.clk_ext(clk_ext), .clk_osc(clk_osc), .clk_slow(clk_slow), .rst_n(rst_n), .strap(in_pins[3]),
        .clk(clk), .rst_sys_n(rst_sys_n), .osc_en(osc_en), .relax_en(relax_en), .osc_trim(osc_trim),
        .io_addr(io_addr), .io_host(io_host), .io_re(io_re), .io_we(io_we), .io_wdata(io_wdata),
        .io_rdata(rd_clk), .io_unlock(io_unlock), .io_prot(prot_ck), .cke(cke), .ptick(ptick),
        .ref_host(in_pins[0]), .ref_pin(in_pins[4]), .ref_evt({1'b0, ref_evt}), .trim_evt(trim_evt),
        .smp_evt({1'b0, smp_evt}), .acc_evt({1'b0, acc_evt}), .tx_strobe({1'b0, txs}), .core_cen({1'b0, core_cen}), .bus_hold(bus_hold),
        .cko_en(cko_en), .cko(cko), .dbg_en(dbg_en), .dbg(dbg),
        .sleep_ok(sleep_ok), .pins(uio_in), .pc_prev(pc_prev), .pc_mask(pc_mask), .cs_n(in_pins[1]), .ow_active(ow_active));
endmodule

module rpe_chip (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    rpe_core u (.clk_ext(clk), .rst_n(rst_n), .in_pins(ui_in), .out_pins(uo_out),
                .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe));
    wire unused = ena;
endmodule

`default_nettype wire
