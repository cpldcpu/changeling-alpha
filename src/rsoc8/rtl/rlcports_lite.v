// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
// rlcports - pins and line cells on the register bus (alpha-lite: 1 full pair + 1 merged rlc_lite).
//
// Registers:  fast tier  0x00 PINR  0x01 DDR  0x02 PORT  0x03 PINB  0x04 PORTC
//                        0x08 LR0STAT 0x09 LR0DATA 0x0A LT0STAT 0x0B LT0DATA
//                        0x10 LR1STAT 0x11 LR1DATA 0x12 LT1STAT 0x13 LT1DATA (rlc_lite)
//             page       0x100 receive cell 0, 0x110 transmit cell 0, 0x160 rlc_lite (0..7),
//                        0x153 ODE  0x154 PCMSK

module rlcports (
    input            clk,
    input            rst_n,          // reset of the core and the peripherals
    input            rst_sys_n,      // system reset: output register works during core reset
    input            ptick,          // peripheral clock enable

    // register bus
    input      [8:0] io_addr,
    input            io_re,
    input            io_we,
    input      [7:0] io_wdata,
    input      [7:0] io_wmask,
    output reg [7:0] io_rdata,

    // pins
    input      [7:0] uio_in,
    output reg [7:0] uio_out,
    output reg [7:0] uio_oe,
    input      [7:0] in_pins,        // input-only pins
    output reg [7:0] out_pins,       // output-only pins
    input      [7:0] ovr_en,         // other blocks take over an output pin (host link, clock, debug, PWM)
    input      [7:0] ovr_val,

    // to the event flags, timer, trim counter, CRC unit and debug
    output     [3:0] lc_evt,         // event flags: receive 0, transmit 0, lite rx, lite tx
    output           pc_evt,         // pin change on a pin selected in PCMSK
    output           ref_evt,        // reference event of full receive cell 0
    output           acc_evt,        // accepted edge of full receive cell 0
    output           smp_evt,        // sample point of full receive cell 0
    output           rx_strobe,      // received bits behind match pattern of cell 0 (for CRC)
    output           rx_frame,       // frame complete of cell 0 (for CRC)
    output           rx_bit,
    output           tx_strobe,      // transmitted data bits of cell 0 (for CRC)
    output           tx_bit,
    output     [7:0] pc_mask,        // PCMSK
    output     [7:0] pc_prev,        // last stage of the pin synchroniser (the pin change event compares it with the stage before)
    output     [7:0] pins_sync       // synchronised levels of the bidirectional pins
);
    // ---------------------------------------------------------------- synchronisers (rule A1)
    reg [7:0] p1, p2, pprev;         // rising-edge samples
    reg [7:0] n1, f2, f3;            // falling-edge samples; f3 is half a period older than p2
    reg [7:0] i1, i2;                // input pins
    always @(negedge clk or negedge rst_n)
        if (!rst_n) n1 <= 8'h00; else n1 <= uio_in;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin p1 <= 0; p2 <= 0; pprev <= 0; f2 <= 0; f3 <= 0; i1 <= 0; i2 <= 0; end
        else begin p1 <= uio_in; p2 <= p1; pprev <= p2; f2 <= n1; f3 <= f2; i1 <= in_pins; i2 <= i1; end
    end
    assign pins_sync = p2;

    // ---------------------------------------------------------------- port registers
    reg [7:0] r_ddr, r_port, r_portc, r_ode, r_pcmsk;
    wire fast   = (io_addr[8:6] == 3'b000);
    wire a_pinr = (io_addr == 9'h000), a_ddr = (io_addr == 9'h001), a_port = (io_addr == 9'h002);
    wire a_pinb = (io_addr == 9'h003), a_portc = (io_addr == 9'h004);
    wire a_ode  = (io_addr == 9'h153), a_pcm = (io_addr == 9'h154);
    function [7:0] mw; input [7:0] old; mw = (old & ~io_wmask) | (io_wdata & io_wmask); endfunction
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin r_ddr <= 0; r_port <= 0; r_portc <= 0; r_ode <= 0; r_pcmsk <= 0; end
        else if (io_we) begin
            if (a_ddr)   r_ddr   <= mw(r_ddr);
            if (a_port)  r_port  <= mw(r_port);
            if (a_portc) r_portc <= mw(r_portc);
            if (a_ode)   r_ode   <= io_wdata;
            if (a_pcm)   r_pcmsk <= io_wdata;
        end
    end
    assign pc_evt = |((p2 ^ pprev) & r_pcmsk);
    assign pc_mask = r_pcmsk;
    assign pc_prev = pprev;

    // ---------------------------------------------------------------- line cells (Pair 0 full + Pair 1 lite)
    wire f_r0 = fast & (io_addr[5:1] == 5'b00100);      // 0x08..0x09
    wire f_t0 = fast & (io_addr[5:1] == 5'b00101);      // 0x0A..0x0B
    wire f_r1 = fast & (io_addr[5:1] == 5'b01000);      // 0x10..0x11
    wire f_t1 = fast & (io_addr[5:1] == 5'b01001);      // 0x12..0x13
    wire c_r0 = (io_addr[8:4] == 5'h10);                // 0x100..0x10F
    wire c_t0 = (io_addr[8:4] == 5'h11);                // 0x110..0x11F
    wire c_l1 = (io_addr[8:4] == 5'h16);                // 0x160..0x167

    wire [7:0] rstat0, tstat0, rdat0, rcfg0, tcfg0;
    wire [7:0] rstat1, tstat1, rdat1, lcfg1;
    wire       mid0, txact0, o_t0, o_n0, o_ct0, o_cn0, o_dr0, o_dd0, nbs0;
    wire [2:0] tsel0, nsel0, l1_sel, l1_clk_sel;
    wire       l1_tx, l1_claim, l1_clk, l1_clk_claim, l1_ddr;
    wire [7:0] w_stat = io_wdata & io_wmask;

    rlc_rx r0 (.clk(clk), .rst_n(rst_n), .ptick(ptick), .pins_r(p2), .pins_f(f3),
        .cfg_we(io_we & c_r0), .cfg_a(io_addr[3:0]), .cfg_wdata(io_wdata), .cfg_rdata(rcfg0),
        .stat(rstat0), .stat_we(io_we & f_r0 & ~io_addr[0]), .stat_wdata(w_stat),
        .rdata(rdat0), .data_re(io_re & f_r0 & io_addr[0]),
        .nb_mid(mid0), .nb_txact(txact0), .rx_strobe(nbs0), .crc_strobe(rx_strobe), .rx_frame(rx_frame), .rx_bit(rx_bit),
        .evt(lc_evt[0]), .ref_evt(ref_evt), .dbg_smp(smp_evt), .dbg_acc(acc_evt));

    rlc_tx t0 (.clk(clk), .rst_n(rst_n), .ptick(ptick), .pins_r(p2),
        .cfg_we(io_we & c_t0), .cfg_a(io_addr[3:0]), .cfg_wdata(io_wdata), .cfg_rdata(tcfg0),
        .stat(tstat0), .stat_we(io_we & f_t0 & ~io_addr[0]), .stat_wdata(w_stat),
        .data_we(io_we & f_t0 & io_addr[0]), .data_wdata(io_wdata),
        .nb_strobe(nbs0), .nb_bit(rx_bit), .tx_mid(mid0), .tx_act(txact0), .tx_strobe(tx_strobe), .tx_bit(tx_bit),
        .o_true(o_t0), .o_second(o_n0), .o_claim_t(o_ct0), .o_claim_n(o_cn0), .o_tsel(tsel0), .o_nsel(nsel0),
        .o_drive(o_dr0), .o_ddr(o_dd0), .evt(lc_evt[1]));

    rlc_lite l1 (.clk(clk), .rst_n(rst_n), .ptick(ptick), .pins_r(p2),
        .cfg_we(io_we & c_l1), .cfg_a(io_addr[3:0]), .cfg_wdata(io_wdata), .cfg_rdata(lcfg1),
        .rstat(rstat1), .rstat_we(io_we & f_r1 & ~io_addr[0]), .rstat_wdata(w_stat),
        .rdata(rdat1), .data_re(io_re & f_r1 & io_addr[0]),
        .tstat(tstat1), .data_we(io_we & f_t1 & io_addr[0]), .data_wdata(io_wdata),
        .o_tx(l1_tx), .o_claim(l1_claim), .o_sel(l1_sel),
        .o_clk(l1_clk), .o_clk_claim(l1_clk_claim), .o_clk_sel(l1_clk_sel), .o_ddr(l1_ddr),
        .r_evt(lc_evt[2]), .t_evt(lc_evt[3]));

    // ---------------------------------------------------------------- read multiplexer
    always @* begin
        io_rdata = 8'h00;
        if (a_pinr)               io_rdata = p2;
        if (a_ddr)                io_rdata = r_ddr;
        if (a_port)               io_rdata = r_port;
        if (a_pinb)               io_rdata = i2;
        if (a_portc)              io_rdata = r_portc;
        if (a_ode)                io_rdata = r_ode;
        if (a_pcm)                io_rdata = r_pcmsk;
        if (f_r0 & ~io_addr[0])   io_rdata = rstat0;
        if (f_r0 &  io_addr[0])   io_rdata = rdat0;
        if (f_t0 & ~io_addr[0])   io_rdata = tstat0;
        if (f_r1 & ~io_addr[0])   io_rdata = rstat1;
        if (f_r1 &  io_addr[0])   io_rdata = rdat1;
        if (f_t1 & ~io_addr[0])   io_rdata = tstat1;
        if (c_r0)                 io_rdata = rcfg0;
        if (c_t0)                 io_rdata = tcfg0;
        if (c_l1)                 io_rdata = lcfg1;
    end

    // ---------------------------------------------------------------- pin multiplexer
    // priority: transmit cell 0 true output, its second output, lite tx output, port
    reg [7:0] pv, pe;
    integer i;
    always @* begin
        for (i = 0; i < 8; i = i + 1) begin
            pv[i] = r_port[i];
            pe[i] = r_ddr[i];
            if (l1_clk_claim && l1_clk_sel == i) begin pv[i] = l1_clk; pe[i] = 1'b1; end
            if (l1_claim     && l1_sel     == i) begin pv[i] = l1_tx;  pe[i] = l1_ddr ? r_ddr[i] : 1'b1; end
            if (o_cn0    && nsel0  == i) begin pv[i] = o_n0;  pe[i] = o_dr0 | (o_dd0 & r_ddr[i]); end
            if (o_ct0    && tsel0  == i) begin pv[i] = o_t0;  pe[i] = o_dr0 | (o_dd0 & r_ddr[i]); end
            if (r_ode[i] & pv[i])        pe[i] = 1'b0;
        end
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin uio_out <= 8'h00; uio_oe <= 8'h00; end
        else begin uio_out <= pv; uio_oe <= pe; end
    end
    always @(posedge clk or negedge rst_sys_n) begin
        if (!rst_sys_n) out_pins <= 8'h00;
        else            out_pins <= (r_portc & ~ovr_en) | (ovr_val & ovr_en);
    end
endmodule
