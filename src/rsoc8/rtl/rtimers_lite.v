// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
// rtimers - 16-bit timer (OCRA + ICR), unbuffered 3-ch 8-bit PWM, 2-bit/step CRC-16 + fixed Ethernet CRC-32 unit (alpha-lite).
//
// Registers:  fast tier  0x26 TCNTL  0x27 TCNTH  0x28 ICRL  0x29 ICRH  0x2A CRCIN (write)
//             page       0x130 TCR  0x131 TCAP  0x132/133 OCRA
//                        0x138 PWMC  0x139 PWMTOP  0x13A-13C PWM0..2
//                        0x140 CRCCTL  0x141 CRCLEN  0x142-143 CRCPOLY  0x146-149 CRCVAL  0x14A-14B CRCREF

module rtimers (
    input            clk,
    input            rst_n,
    input            ptick,          // peripheral clock enable

    input      [8:0] io_addr,
    input            io_re,
    input            io_we,
    input      [7:0] io_wdata,
    output reg [7:0] io_rdata,

    input      [7:0] pins_sync,      // synchronised bidirectional pins (capture)
    input            acc_evt,        // accepted edge of receive cell 0
    input            ref_evt,        // reference event of receive cell 0
    input            rx_strobe, rx_bit, tx_strobe, tx_bit,   // bits of Pair 0 for the CRC unit
    input            rx_frame,       // frame complete of receive cell 0

    output           capt_evt, oca_evt, ocb_evt, ovf_evt,    // pulses to the event flags
    output     [2:0] pwm_en,
    output     [2:0] pwm_out
);
    wire a_tcntl = (io_addr == 9'h026), a_tcnth = (io_addr == 9'h027);
    wire a_icrl  = (io_addr == 9'h028), a_icrh  = (io_addr == 9'h029);
    wire a_crcin = (io_addr == 9'h02A);
    wire pg3 = (io_addr[8:4] == 5'h13), pg4 = (io_addr[8:4] == 5'h14);
    wire [3:0] lo = io_addr[3:0];
    wire [7:0] tcr, tcap, ocral, ocrah, pwmc, pwmtop, pwm0, pwm1, pwm2;
    wire [7:0] crcctl, crclen, poly0, poly1, ref0, ref1;

    rlc_reg #(8'hC7) u_tcr   (clk, rst_n, io_we & pg3 & (lo == 4'h0), io_wdata, tcr);
    rlc_reg #(8'hE7) u_tcap  (clk, rst_n, io_we & pg3 & (lo == 4'h1), io_wdata, tcap);
    rlc_reg          u_ocral (clk, rst_n, io_we & pg3 & (lo == 4'h2), io_wdata, ocral);
    rlc_reg          u_ocrah (clk, rst_n, io_we & pg3 & (lo == 4'h3), io_wdata, ocrah);
    rlc_reg #(8'h77) u_pwmc  (clk, rst_n, io_we & pg3 & (lo == 4'h8), io_wdata, pwmc);
    rlc_reg          u_ptop  (clk, rst_n, io_we & pg3 & (lo == 4'h9), io_wdata, pwmtop);
    rlc_reg          u_pwm0  (clk, rst_n, io_we & pg3 & (lo == 4'hA), io_wdata, pwm0);
    rlc_reg          u_pwm1  (clk, rst_n, io_we & pg3 & (lo == 4'hB), io_wdata, pwm1);
    rlc_reg          u_pwm2  (clk, rst_n, io_we & pg3 & (lo == 4'hC), io_wdata, pwm2);

    // ---------------------------------------------------------------- 16-bit timer (OCRA + ICR)
    wire        run = tcr[7], ctc = tcr[6];
    wire [15:0] ocra = {ocrah, ocral};
    reg  [15:0] tcnt, icr;
    reg  [6:0]  psc;
    reg  [7:0]  wtmp, rtmp;
    reg         cprev;

    wire [6:0]  psm   = (7'd1 << tcr[2:0]) - 7'd1;
    wire        t_wr  = io_we & a_tcntl;
    wire        tstep = ptick & run & ((psc & psm) == psm) & ~t_wr;
    wire        clr   = ctc & (tcnt == ocra);
    wire [15:0] tn    = clr ? 16'd0 : tcnt + 16'd1;
    assign ovf_evt = tstep & (tcnt == 16'hFFFF) & ~clr;
    assign oca_evt = tstep & (tn == ocra);
    assign ocb_evt = 1'b0;

    wire cpin  = pins_sync[tcap[2:0]];
    wire cedge = tcap[7] ? (cprev & ~cpin) : (~cprev & cpin);
    wire cev   = (tcap[6:5] == 2'd0) ? cedge :
                 (tcap[6:5] == 2'd1) ? acc_evt :
                 (tcap[6:5] == 2'd2) ? ref_evt : 1'b0;
    assign capt_evt = cev & run;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tcnt <= 0; icr <= 0; psc <= 0; cprev <= 0; wtmp <= 0; rtmp <= 0;
        end else begin
            cprev <= cpin;
            if (!run)       psc <= 7'd0;
            else if (ptick) psc <= psc + 7'd1;
            if (t_wr)       tcnt <= {wtmp, io_wdata};
            else if (tstep) tcnt <= tn;
            if (capt_evt)   icr <= tcnt;
            if (io_we & a_tcnth) wtmp <= io_wdata;
            if (io_re & a_tcntl) rtmp <= tcnt[15:8];
            if (io_re & a_icrl)  rtmp <= icr[15:8];
        end
    end

    // ---------------------------------------------------------------- unbuffered 3x 8-bit PWM
    wire [2:0] pen   = pwmc[2:0];
    wire       pany  = |pen;
    reg  [6:0] ppsc;
    reg  [7:0] pcnt;
    wire [6:0] ppm   = (7'd1 << pwmc[6:4]) - 7'd1;
    wire       pstep = ptick & pany & ((ppsc & ppm) == ppm);
    wire       pwrap = (pcnt >= pwmtop);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin ppsc <= 0; pcnt <= 0; end
        else begin
            if (!pany)      ppsc <= 7'd0;
            else if (ptick) ppsc <= ppsc + 7'd1;
            if (!pany)      pcnt <= 8'd0;
            else if (pstep) pcnt <= pwrap ? 8'd0 : pcnt + 8'd1;
        end
    end
    assign pwm_en  = pen;
    assign pwm_out = {pen[2] & (pcnt < pwm2), pen[1] & (pcnt < pwm1), pen[0] & (pcnt < pwm0)};

    // ---------------------------------------------------------------- 2-bit/step CRC-16 + fixed Ethernet CRC-32 unit
    wire        c_en  = crcctl[7], right = crcctl[6];
    wire [2:0]  csrc  = crcctl[5:3];
    rlc_reg #(8'hF8) u_cctl (clk, rst_n, io_we & pg4 & (lo == 4'h0), io_wdata, crcctl);
    rlc_reg #(8'h1F) u_clen (clk, rst_n, io_we & pg4 & (lo == 4'h1), io_wdata, crclen);
    rlc_reg          u_pl0  (clk, rst_n, io_we & pg4 & (lo == 4'h2), io_wdata, poly0);
    rlc_reg          u_pl1  (clk, rst_n, io_we & pg4 & (lo == 4'h3), io_wdata, poly1);
    rlc_reg          u_rf0  (clk, rst_n, io_we & pg4 & (lo == 4'hA), io_wdata, ref0);
    rlc_reg          u_rf1  (clk, rst_n, io_we & pg4 & (lo == 4'hB), io_wdata, ref1);
    wire [15:0] poly = {poly1, poly0};
    wire [15:0] cref = {ref1, ref0};
    wire        eth32     = crclen[4];
    wire        right_eff = right | eth32;
    reg  [31:0] val;
    reg  [7:0]  sbuf;
    reg  [2:0]  scnt;
    wire        busy = (scnt != 3'd0);

    function [15:0] cstep(input [15:0] v, input b, input r, input [3:0] len, input [15:0] p);
        reg fb;
        begin
            fb    = (r ? v[0] : v[len]) ^ b;
            cstep = (r ? {1'b0, v[15:1]} : {v[14:0], 1'b0}) ^ (p & {16{fb}});
        end
    endfunction

    reg lstb, lbit;
    always @* begin
        case (csrc)
            3'd1:    begin lstb = rx_strobe; lbit = rx_bit; end
            3'd2:    begin lstb = tx_strobe; lbit = tx_bit; end
            default: begin lstb = 1'b0;      lbit = 1'b0;   end
        endcase
    end
    wire        sw    = (csrc == 3'd0);
    wire        e1    = c_en & (sw ? busy : lstb);
    wire        e2    = c_en & sw & busy;
    wire        b1    = sw ? (right_eff ? sbuf[0] : sbuf[7]) : lbit;
    wire        b2    = right_eff ? sbuf[1] : sbuf[6];
    wire        fb32_1 = val[0] ^ b1;
    wire [31:0] v1_32 = {1'b0, val[31:1]} ^ (fb32_1 ? 32'hEDB88320 : 32'd0);
    wire [31:0] v1_16 = {val[31:16], cstep(val[15:0], b1, right, crclen[3:0], poly)};
    wire [31:0] v1    = e1 ? (eth32 ? v1_32 : v1_16) : val;
    wire        fb32_2 = v1[0] ^ b2;
    wire [31:0] v2_32 = {1'b0, v1[31:1]} ^ (fb32_2 ? 32'hEDB88320 : 32'd0);
    wire [31:0] v2_16 = {v1[31:16], cstep(v1[15:0], b2, right, crclen[3:0], poly)};
    wire [31:0] v2    = e2 ? (eth32 ? v2_32 : v2_16) : v1;
    wire        in_wr = io_we & a_crcin & c_en & sw;
    wire [15:0] cmask = right ? 16'hFFFF : ~(16'hFFFE << crclen[3:0]);
    wire        eq    = eth32 ? (val == 32'hDEBB20E3) : (((val[15:0] ^ cref) & cmask) == 16'd0);
    wire        fbnd  = c_en & (sw ? (scnt == 3'd1) : (csrc == 3'd1) ? rx_frame : 1'b0);
    reg         fbnd_q, eqf;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin val <= 0; sbuf <= 0; scnt <= 0; fbnd_q <= 0; eqf <= 0; end
        else begin
            fbnd_q <= fbnd;
            if (fbnd_q) eqf <= eq;
            val <= v2;
            if (io_we & pg4) case (lo)
                4'h6: val[7:0]   <= io_wdata;
                4'h7: val[15:8]  <= io_wdata;
                4'h8: val[23:16] <= io_wdata;
                4'h9: val[31:24] <= io_wdata;
                default: ;
            endcase
            if (in_wr)     begin sbuf <= io_wdata; scnt <= 3'd4; end
            else if (busy) begin sbuf <= right_eff ? {2'b00, sbuf[7:2]} : {sbuf[5:0], 2'b00}; scnt <= scnt - 3'd1; end
        end
    end

    always @* begin
        io_rdata = 8'h00;
        if (a_tcntl) io_rdata = tcnt[7:0];
        if (a_icrl)  io_rdata = icr[7:0];
        if (a_tcnth | a_icrh) io_rdata = rtmp;
        if (a_crcin) io_rdata = {fbnd_q ? eq : eqf, eq, busy, 5'd0};
        if (pg3) case (lo)
            4'h0: io_rdata = tcr;    4'h1: io_rdata = tcap;
            4'h2: io_rdata = ocral;  4'h3: io_rdata = ocrah;
            4'h8: io_rdata = pwmc;   4'h9: io_rdata = pwmtop;
            4'hA: io_rdata = pwm0;   4'hB: io_rdata = pwm1;   4'hC: io_rdata = pwm2;
            default: ;
        endcase
        if (pg4) case (lo)
            4'h0: io_rdata = crcctl | {6'd0, busy, 1'b0};
            4'h1: io_rdata = crclen;
            4'h2: io_rdata = poly0;      4'h3: io_rdata = poly1;
            4'h6: io_rdata = val[7:0];   4'h7: io_rdata = val[15:8];
            4'h8: io_rdata = val[23:16]; 4'h9: io_rdata = val[31:24];
            4'hA: io_rdata = ref0;       4'hB: io_rdata = ref1;
            default: ;
        endcase
    end
endmodule
