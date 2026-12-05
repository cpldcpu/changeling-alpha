// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
// rsingle - single rcore8d core with a unified 4 KB (1024x32) single-port SRAM and host port.
//
// Byte address mapping in the 4 KB SRAM:
//   Code space (0x4000..0x4FFF): linear byte address {pm_addr[10:0], pm_wsel} -> 0x000..0xFFF.
//   Data space (0x0040..0x0FFF): {addr[11:6] + 6'h1F, addr[5:0]} -> 0x0040..0x083F maps to 0x800..0xFFF
//   (stack top SP_RESET = 0x083F -> 0xFFF), matching Core 0 linking while sharing all 4 KB.
//
// Registers:  CORECTL 0x00E   LOCK 0x005   WAITL 0x020   WAITH 0x021

module rsingle #(
    parameter NIRQ  = 16,
    parameter HAS_H = 0
) (
    input               clk,
    input               rst_n,
    input               rst_sys_n,      // reset of host access holding registers
    input               cke,            // core clock enable (core divider); 1 = every cycle

    // unified 4 KB (1024x32) single-port SRAM interface
    output [9:0]        mem_addr,       // 32-bit word address
    output              mem_re,
    output              mem_we,
    output [1:0]        mem_lane,       // byte lane within 32-bit word (for writes)
    output [7:0]        mem_wdata,
    input  [31:0]       mem_rdata,

    // program protection interface
    output [10:0]       pm_addr_o,      // 16-bit instruction word address (for PMLIM check)
    output              pm_we_o,
    output              pm_host_o,
    input               pm_we_ok,       // write enable allowed by rprot

    // register bus
    output [8:0]        io_addr,
    output              io_re,
    output              io_we,
    output [7:0]        io_wdata,
    output [7:0]        io_wmask,
    input  [7:0]        io_rdata,
    output              io_unlock,
    input               io_prot,

    input  [15:0]       evt,
    input  [NIRQ:1]     irq,
    output [NIRQ:1]     irq_ack,

    input               halt_req,
    input               brk_clr,
    output              brk_flag,
    output              core_en,
    output              core_wait,
    output              core_cen,
    output              bus_hold,       // core stalled by single-port SRAM refetch
    output [10:0]       dbg_pc,
    output              idle,
    output              sleep_ok,       // idle, and no wait is ending (event or interrupt present): the system clock may stop

    // host access (SPI / 1-wire host link)
    input               h_acc,
    input               h_we,
    input  [15:0]       h_addr,
    input  [7:0]        h_wdata,
    output [7:0]        h_rdata,
    output              h_quiet,
    output              io_host,
    input  [1:0]        inj_cmd,
    input  [15:0]       inj_word,
    output              inj_busy,
    output              inj_fail
);
    // ---------------------------------------------------------------- core signals
    wire [10:0] pa0;
    wire        pr0, pw0, ps0, pd0;
    wire [7:0]  pwd0;
    wire [11:0] da0;
    wire        dr0, dw0;
    wire [7:0]  dwd0;
    wire        rq0;
    wire [8:0]  ia0;
    wire        ir0, iw0, ul0;
    wire [7:0]  iwd0, iwm0;
    wire [NIRQ:1] ak0;
    wire        ie0, sl0, bk0, at0;
    wire        cen;

    // ---------------------------------------------------------------- core control & wait registers
    reg         en, wt, brkf;
    reg  [7:0]  mkl, mkh;
    reg  [3:0]  lk_held;

    // ---------------------------------------------------------------- SRAM tracking
    reg         valid;                  // mem_rdata holds last program read for core
    reg         was_ldf1;               // core is in S_LDF2 needing previous pm word on resume
    reg  [10:0] last_pm_addr;           // last 16-bit word address requested by pm
    (* keep *) reg pm_half;                // selects low [15:0] or high [31:16] half-word (changes only on cke = 1)
    reg  [1:0]  dm_lane;                // byte lane of last data read

    // ---------------------------------------------------------------- host address decode
    wire        h_cm  = h_acc & h_addr[14];
    wire        h_io  = h_acc & ~h_addr[14] & ((&h_addr[13:8]) | (h_addr[13:6] == 8'h00));
    wire        h_dm  = h_acc & ~h_addr[14] & ~h_io;
    wire        h_mem = h_cm | h_dm;
    wire [8:0]  h_ioa = (&h_addr[13:8]) ? {1'b1, h_addr[7:0]} : {3'b000, h_addr[5:0]};
    wire [11:0] h_baddr = h_cm ? h_addr[11:0] : {h_addr[11:6] + 6'h1F, h_addr[5:0]};

    // ---------------------------------------------------------------- injection & single step
    localparam [2:0] J_IDLE = 3'd0, J_ALIGN = 3'd1, J_X = 3'd2, J_X2 = 3'd3, J_R = 3'd4, J_R2 = 3'd5;
    // jst, jmode, jword change only in cycles with cke = 1 (kept for optional 2-cycle SDC).
    (* keep, fsm_encoding = "none" *) reg [2:0] jst;
    (* keep *) reg [1:0]  jmode;
    (* keep *) reg [15:0] jword;
    reg  [1:0]  jreq;
    wire [1:0]  jcmd = inj_cmd | jreq;
    reg         bclr;
    reg  [5:0]  jto;
    wire        jrun = ((jst == J_ALIGN) & ~at0) | (jst == J_X) | ((jst == J_X2) & ~at0) | (jst == J_R) | ((jst == J_R2) & ~at0);
    wire        jsub = at0 & (((jst == J_X) & (jmode != 2'd3)) | (jst == J_R));
    wire [15:0] jins = (jst == J_R) ? 16'hCFFE : jword;
    wire        jmask = (jst != J_IDLE) & (jmode != 2'd3);
    wire        jact  = (jst != J_IDLE);
    reg         jbusy;
    assign inj_busy = jbusy | (|jreq);
    assign inj_fail = jact & (jto == 6'd63) & cke;
    assign h_quiet  = (~en | brkf | halt_req) & ~inj_busy;

    // ---------------------------------------------------------------- execution & SRAM arbitration
    wire        base       = en & ~wt & ((~brkf & ~halt_req) | jrun) & cke & ~h_acc;
    wire        need_pm    = at0 | was_ldf1;
    wire        refetch    = base & ~valid & need_pm;
    assign      cen        = base & ~refetch;

    wire [11:0] dm_baddr   = {da0[11:6] + 6'h1F, da0[5:0]};
    wire [11:0] pm_baddr   = {pa0, ps0};
    wire        dm_use     = dr0 | dw0;
    wire        pm_use     = pr0 | pw0;
    wire        bg_refetch = cen & ~valid & ~dm_use & ~pm_use; // refill during S_LD2 (0-cycle penalty)
    wire        do_refetch = refetch | bg_refetch;

    assign pm_addr_o = h_cm ? h_addr[11:1] : pa0;
    assign pm_we_o   = (h_cm & h_we) | (cen & ~dm_use & pw0);
    assign pm_host_o = h_cm;

    wire        sram_h   = h_mem;
    wire        sram_ref = ~sram_h & do_refetch;
    wire        sram_dm  = ~sram_h & ~sram_ref & cen & dm_use;
    wire        sram_pm  = ~sram_h & ~sram_ref & ~sram_dm & cen & pm_use;

    wire [11:0] sram_baddr = sram_h   ? h_baddr
                           : sram_ref ? {last_pm_addr, 1'b0}
                           : sram_dm  ? dm_baddr
                           :            pm_baddr;
    assign mem_addr  = sram_baddr[11:2];
    assign mem_lane  = sram_baddr[1:0];
    assign mem_re    = (sram_h & ~h_we) | sram_ref | (sram_dm & dr0) | (sram_pm & pr0);
    assign mem_we    = (h_cm ? (h_we & pm_we_ok) : (sram_h & h_we))
                     | (sram_dm & dw0)
                     | (sram_pm & pm_we_ok);
    assign mem_wdata = sram_h ? h_wdata : sram_dm ? dwd0 : pwd0;

    // ---------------------------------------------------------------- register bus
    wire        c_we = cen & iw0;
    assign io_addr   = h_io ? h_ioa : ia0;
    assign io_re     = (h_io & ~h_we) | (cen & ir0);
    assign io_we     = (h_io &  h_we) | c_we;
    assign io_wdata  = h_io ? h_wdata : iwd0;
    assign io_wmask  = h_io ? 8'hFF   : iwm0;
    assign io_unlock = ul0;
    assign io_host   = h_io;

    wire a_ctl  = (io_addr == 9'h00E);
    wire a_lock = (io_addr == 9'h005);
    wire a_wl   = (io_addr == 9'h020);
    wire a_wh   = (io_addr == 9'h021);
    wire [7:0] ctl_r = {4'b0000, 1'b0, wt, 1'b0, en};
    wire [7:0] rb    = a_ctl  ? ctl_r
                     : a_lock ? {4'd0, lk_held}
                     : a_wl   ? mkl
                     : a_wh   ? mkh
                     :          io_rdata;
    wire [7:0] w_old = a_ctl ? ctl_r : a_wl ? mkl : mkh;
    wire [7:0] w_new = (w_old & ~io_wmask) | (io_wdata & io_wmask);

    wire en_new = (c_we & a_ctl) ? w_new[0] : en;
    wire start  = en_new & ~en;

    // ---------------------------------------------------------------- waiting
    wire       wl_wr = c_we & a_wl;
    wire [15:0] m_nxt = {mkh, wl_wr ? w_new : mkl};
    wire       go    = wl_wr | (cen & sl0);
    wire       hit   = (|(m_nxt & evt)) | (ie0 & (|irq));
    wire       wake  = wt & ((|({mkh, mkl} & evt)) | (ie0 & (|irq)));

    // ---------------------------------------------------------------- read data muxes
    wire [15:0] prd0 = jsub ? jins : (pm_half ? mem_rdata[31:16] : mem_rdata[15:0]);
    wire [7:0]  dm_rdata = (dm_lane == 2'd0) ? mem_rdata[7:0]
                         : (dm_lane == 2'd1) ? mem_rdata[15:8]
                         : (dm_lane == 2'd2) ? mem_rdata[23:16]
                         :                     mem_rdata[31:24];

    // host read state resets on rst_sys_n so host works while rst_n holds the core in reset
    reg        hk_io;
    reg  [1:0] h_lane;
    reg  [7:0] hio;
    assign h_rdata = hk_io ? hio
                   : (h_lane == 2'd0) ? mem_rdata[7:0]
                   : (h_lane == 2'd1) ? mem_rdata[15:8]
                   : (h_lane == 2'd2) ? mem_rdata[23:16]
                   :                    mem_rdata[31:24];
    always @(posedge clk or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            hk_io <= 1'b0; h_lane <= 2'd0; hio <= 8'h00;
        end else if (h_acc) begin
            hk_io  <= h_io;
            h_lane <= h_baddr[1:0];
            hio    <= rb;
        end
    end

    // ---------------------------------------------------------------- per-clk SRAM & injection bookkeeping
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid <= 1'b0; last_pm_addr <= 11'd0; pm_half <= 1'b0; dm_lane <= 2'd0;
            was_ldf1 <= 1'b0;
            jst <= J_IDLE; jmode <= 2'd0; jword <= 16'd0; jto <= 6'd0;
            bclr <= 1'b0; jreq <= 2'd0; jbusy <= 1'b0;
        end else begin
            if (sram_h) begin
                valid <= 1'b0;
            end else if (sram_ref) begin
                pm_half <= last_pm_addr[0];
                valid   <= 1'b1;
            end else if (sram_dm) begin
                valid <= 1'b0;
                if (dr0) dm_lane <= dm_baddr[1:0];
                if (pr0) last_pm_addr <= pa0;
            end else if (sram_pm) begin
                if (pr0) begin
                    last_pm_addr <= pa0;
                    pm_half      <= pa0[0];
                    valid        <= 1'b1;
                end else begin
                    valid <= 1'b0;
                end
            end

            if (start)    was_ldf1 <= 1'b0;
            else if (cen) was_ldf1 <= pd0 & pr0;

            bclr <= cke ? 1'b0 : (bclr | brk_clr);
            jreq <= cke ? 2'd0 : jcmd;
            if (cke) jbusy <= jact;
            if (cke) case (jst)
                J_IDLE:  if (jcmd != 2'd0 && en && !wt) begin
                             jst <= J_ALIGN; jmode <= jcmd; jword <= inj_word; jbusy <= 1'b1;
                         end
                J_ALIGN: if (at0) jst <= J_X;
                J_X:     if (cen & at0) jst <= J_X2;
                J_X2:    if (at0) jst <= (jmode == 2'd1) ? J_R : J_IDLE;
                J_R:     if (cen & at0) jst <= J_R2;
                default: if (at0) jst <= J_IDLE;
            endcase
            if (cke) jto <= (!jrun | cen) ? 6'd0 : (jto + 6'd1);
            if (inj_fail) jst <= J_IDLE;
        end
    end

    // ---------------------------------------------------------------- cke-gated core registers
    integer n;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            en <= 1'b1; wt <= 1'b0; brkf <= 1'b0;
            mkl <= 8'h00; mkh <= 8'h00; lk_held <= 4'h0;
        end else if (cke) begin
            if (wake)        wt <= 1'b0;
            if (go & ~hit)   wt <= 1'b1;
            brkf <= (brkf & ~(brk_clr | bclr)) | (cen & bk0);
            if (c_we & a_wh) mkh <= w_new;
            if (wl_wr)       mkl <= w_new;
            en <= en_new;
            if (start) wt <= 1'b0;

            if (c_we & a_lock)
                for (n = 0; n < 4; n = n + 1)
                    if (io_wmask[n]) lk_held[n] <= io_wdata[n];
        end
    end

    assign irq_ack   = ak0 & {NIRQ{cen}};
    assign brk_flag  = brkf;
    assign core_en   = en;
    assign core_wait = wt;
    assign core_cen  = cen;
    assign bus_hold  = refetch;
    assign idle      = ~(en & ~wt & ~brkf & ~halt_req);
    assign sleep_ok  = idle & ~wake;

    rcore8d #(.PC_W(11), .CODE_ID(0), .SP_W(12), .DM_AW(12), .NIRQ(NIRQ), .HAS_H(HAS_H), .SP_RESET(16'h083F)) core0 (
        .clk(clk), .rst_n(rst_n), .cen(cen), .start(start),
        .pm_addr(pa0), .pm_re(pr0), .pm_we(pw0), .pm_wsel(ps0), .pm_wdata(pwd0), .pm_dacc(pd0), .pm_rdata(prd0),
        .dm_addr(da0), .dm_re(dr0), .dm_we(dw0), .dm_wdata(dwd0), .dm_rdata(dm_rdata),
        .bus_req(rq0),
        .io_addr(ia0), .io_re(ir0), .io_we(iw0), .io_wdata(iwd0), .io_wmask(iwm0), .io_rdata(rb),
        .io_unlock(ul0), .io_prot(io_prot),
        .irq(irq & ~{NIRQ{jmask}}), .irq_ack(ak0), .irq_en(ie0), .sleep(sl0), .brk(bk0), .dbg_pc(dbg_pc), .inj(jmask), .at_start(at0)
    );
endmodule
