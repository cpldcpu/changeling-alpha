// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
// revents - event flags, interrupt enable mask, time base and wake-up time (alpha-lite single-core).
//
// Registers:  0x06 IFRL  DLY TRIM MBX OVF OCB OCA CAPT PC       0x22 IERL  0x23 IERH
//             0x07 IFRH  SW3 SW2 SW1 SW0 LT1 LR1 LT0 LR0        0x24 DLYL  0x25 DLYH

module revents (
    input            clk,
    input            rst_n,
    input            ptick,

    input      [8:0] io_addr,
    input            io_re,
    input            io_we,
    input      [7:0] io_wdata,
    input      [7:0] io_wmask,
    output reg [7:0] io_rdata,

    input            pc_evt, capt_evt, oca_evt, ocb_evt, ovf_evt, trim_evt,   // pulses
    input            mbx,                // level
    input      [3:0] lc_evt,             // levels: receive 0, transmit 0, lite rx, lite tx

    output    [15:0] evt,
    output    [16:1] irq,
    input     [16:1] irq_ack
);
    reg [4:0]  lat;                      // PC, CAPT, OCA, OCB, OVF
    reg        trim;
    reg [3:0]  sw;
    reg        dly;
    reg [15:0] ier, wake, tbase;
    reg [7:0]  wtmp, rtmp;

    wire [15:0] ifr = {sw, lc_evt, dly, trim, mbx, lat};
    assign evt = ifr;
    assign irq = ifr & ier;

    wire a_ifrl = (io_addr == 9'h006), a_ifrh = (io_addr == 9'h007);
    wire a_ierl = (io_addr == 9'h022), a_ierh = (io_addr == 9'h023);
    wire a_dlyl = (io_addr == 9'h024), a_dlyh = (io_addr == 9'h025);
    always @* begin
        io_rdata = 8'h00;
        if (a_ifrl) io_rdata = ifr[7:0];
        if (a_ifrh) io_rdata = ifr[15:8];
        if (a_ierl) io_rdata = ier[7:0];
        if (a_ierh) io_rdata = ier[15:8];
        if (a_dlyl) io_rdata = tbase[7:0];
        if (a_dlyh) io_rdata = rtmp;
    end

    wire [7:0]  w1c     = io_wdata & io_wmask;
    wire [15:0] wk_n    = {wtmp, io_wdata};
    wire [15:0] wk_d    = wk_n - tbase;
    wire        wk_past = (wk_d == 16'd0) | wk_d[15] | (ptick & (wk_d == 16'd1));
    wire        wk_wr   = io_we & a_dlyl;
    wire [15:0] tb_n    = tbase + 16'd1;
    wire [4:0]  set5    = {ovf_evt, ocb_evt, oca_evt, capt_evt, pc_evt};
    wire [4:0]  ack5    = irq_ack[5:1];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lat <= 0; trim <= 0; sw <= 0; dly <= 0; ier <= 0; wake <= 0; tbase <= 0;
            wtmp <= 0; rtmp <= 0;
        end else begin
            lat  <= (lat & ~ack5 & ~((io_we & a_ifrl) ? w1c[4:0] : 5'd0)) | set5;
            trim <= (trim & ~(io_we & a_ifrl & w1c[6])) | trim_evt;
            if (io_we & a_ifrh) sw <= (sw & ~io_wmask[7:4]) | (io_wdata[7:4] & io_wmask[7:4]);
            if (io_we & a_ierl) ier[7:0]  <= (ier[7:0]  & ~io_wmask) | (io_wdata & io_wmask);
            if (io_we & a_ierh) ier[15:8] <= (ier[15:8] & ~io_wmask) | (io_wdata & io_wmask);
            if (ptick) tbase <= tb_n;
            if (ptick & (tb_n == wake)) dly <= 1'b1;
            if (io_re & a_dlyl) rtmp <= tbase[15:8];
            if (io_we & a_dlyh) wtmp <= io_wdata;
            if (wk_wr) begin wake <= wk_n; dly <= wk_past; end
        end
    end
endmodule
