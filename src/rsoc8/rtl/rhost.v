// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
// rhost - host link: SPI slave, loader, debug access, mailbox, core reset.  rprot - program protection.
//
// Follows the rules L1-L10 of the architecture specification. The three SPI pins are sampled with the
// system clock; there is no logic on the host clock. The host clock must not be faster than one
// eighth of the system clock.
//
// Commands (SPI and 1-wire UART on uio[7]):
//   0x02 write    AH AL [LEN] data...    SPI: address increments; 1W: LEN = count - 1 (1..256 B)
//   0x03 read     AH AL [LEN/xx] -> data...  SPI: bursts until CS_N=1; 1W: LEN = count - 1 (1..256 B)
//   0x04 control  byte: bit 7 core reset, bit 4 selected core, bits 1:0 halt requests
//   0x05 status   -> S0 S1 PCH PCL
//   0x06 inject   IH IL                  instruction for the selected core, which then returns to its position
//   0x07 mailbox write  byte
//   0x08 mailbox read   -> status, byte
//   0x09 execute  IH IL                  like inject, without the return (jumps)
//   0x0A step                            the selected core executes one instruction
//   0x0C mailbox xchg   byte -> status, byte
//   0x9F chip id        -> 0xCA 0x01
//
// 1-Wire Auto-Baud framing (active while CS_N == 1):
//   BREAK (>= 256 sys clks low, or framing error) -> release high -> host sends 0x55 (8N1) to set baud -> commands
//
// Registers:  0x0C MBSTAT  RXF TXE - - - - - -   (read only)      0x0D MBDATA
//             0x15A HOSTCTL - - - - - - SPIDIS OWDIS (protected, reset 0)

module rhost (
    input            clk,
    input            rst_n,          // system reset
    input            sck, cs_n, mosi,
    output           miso,
    output           miso_oe,        // high while SPI CS_N is active (frees uo_out[0] otherwise)
    input            ow_in,          // 1-wire host link input (uio_in[7])
    output reg       ow_oe,          // 1-wire open-drain pull-down enable on uio[7]
    output           ow_active,      // 1-wire PHY or multi-byte command active (keeps Stop-mode clock running)

    // host access port of rdual
    output reg       h_acc,
    output reg       h_we,
    output           h_core,
    output reg [15:0] h_addr,
    output reg [7:0] h_wdata,
    input      [7:0] h_rdata,
    input            h_quiet,
    output reg [1:0] inj_cmd,
    output           inj_core,
    output reg [15:0] inj_word,
    input            inj_busy,
    input            inj_fail,       // the core could not advance; the injection was ended

    output reg       rst_core_n,     // reset of the cores and the peripherals
    output     [1:0] halt_req,
    output reg [1:0] brk_clr,
    input      [1:0] brk_flag, core_en, core_wait,
    input     [10:0] pc0,
    input      [9:0] pc1,

    // register bus (mailbox & HOSTCTL)
    input      [8:0] io_addr,
    input            io_host,
    input            io_re,
    input            io_we,
    input      [7:0] io_wdata,
    output reg [7:0] io_rdata,
    input            io_unlock,
    output           io_prot,
    output           mbx             // the mailbox holds a byte from the host
);
    // ---------------------------------------------------------------- pin sampling & enable state
    reg [2:0] s_ck, s_cs, s_ow;
    reg [1:0] s_di;
    reg       sel_d, ow_dis, spi_dis;
    wire sel  = ~s_cs[1] & ~spi_dis;
    wire rise = sel & s_ck[1] & ~s_ck[2];
    wire fall = sel & ~s_ck[1] & s_ck[2];
    wire ow_v    = s_ow[1];
    wire ow_fall = ~s_ow[1] & s_ow[2];
    wire ow_rise = s_ow[1] & ~s_ow[2];
    assign miso_oe = sel;

    // ---------------------------------------------------------------- shift registers & 1-wire PHY
    localparam [2:0] OW_IDLE = 3'd0, OW_BRK_WAIT = 3'd1, OW_SYNC_W = 3'd2, OW_SYNC = 3'd3,
                     OW_SYNC_STP = 3'd4, OW_RX_IDLE = 3'd5, OW_RX_BITS = 3'd6, OW_TX = 3'd7;
    reg [7:0] rx, tx;
    (* keep *) reg [7:0] tx_next;    // see tx_hold
    (* fsm_encoding = "none" *) reg [2:0] slot;
    reg [2:0] bitn, ow_st;
    reg [3:0] cmd;
    reg [7:0] ow_sh, ow_rem;         // ow_rem = bytes remaining after the current one (0..255)
    reg [14:0] ow_cnt;
    reg [11:0] ow_bit;               // stored as bit_clocks - 1 (>= 15)
    reg [3:0]  ow_sub;
    reg        ow_turn, ow_tx_more, ow_rx_stb, ow_rx_brk, ow_tx_req, ow_tx_start;
    wire [7:0] rxn = {rx[6:0], s_di[1]};
    wire byte_done = rise & (bitn == 3'd7);
    wire ow_z      = (ow_cnt == 15'd0);
    wire [14:0] ow_dec     = ow_cnt - 15'd1;
    wire [11:0] ow_meas    = ~ow_cnt[14:3];
    wire        ow_meas_ok = |ow_meas[11:4] | (&ow_meas[3:0]); // >= 15 (bit_clocks >= 16)
    wire ow_more   = (ow_rem != 8'd0);
    wire rx_v      = sel ? byte_done : ow_rx_stb;
    wire [7:0] rxb = sel ? rxn : ow_sh;
    wire [3:0] rxb_cmd = (rxb[7:4] == 4'h0 && rxb[3:0] >= 4'h2 && rxb[3:0] <= 4'hC && rxb[3:0] != 4'hB)
                         ? rxb[3:0] : (rxb == 8'h9F) ? 4'hF : 4'h0;
    wire [7:0] ow_rem_dec = ow_rem - 8'd1;
    wire       step_ev    = rx_v | (ow_tx_req & ~sel & ~ow_dis);
    assign miso = tx[7];

    // ---------------------------------------------------------------- control and status
    reg       c_rst, c_core, err, rd_pend, rd_ref, mb_rxf, mb_txe, take, take_n;
    reg [1:0] c_halt;
    reg [7:0] mb_rx, mb_tx;
    assign ow_active = ~sel & ~ow_dis & (
        (ow_st != OW_IDLE && ow_st != OW_RX_IDLE) ||
        ow_rx_stb || ow_tx_start || (slot != 3'd0) || rd_pend
    );
    assign halt_req = c_halt;
    assign h_core   = c_core;
    assign inj_core = c_core;
    assign mbx      = mb_rxf;
    wire       acc_ok  = c_rst | h_quiet;
    wire       is_reg  = ~h_addr[14] & ((&h_addr[13:8]) | (h_addr[13:6] == 8'h00));
    wire [1:0] halted  = c_halt | brk_flag;
    wire       core_ok = halted[c_core] & core_en[c_core] & ~core_wait[c_core] & ~c_rst & ~inj_busy;
    wire [7:0] st0 = {acc_ok, inj_busy, brk_flag, 2'b00, halted};
    wire [7:0] st1 = {err, c_rst, core_wait, 1'b0, c_core, core_en};
    wire [10:0] pcs = c_core ? {1'b0, pc1} : pc0;
    wire [15:0] h_addr_inc = h_addr + 16'd1;
    wire [2:0]  done_slot  = sel ? 3'd7 : 3'd0;
    wire a_st = (io_addr == 9'h00C), a_da = (io_addr == 9'h00D), a_hc = (io_addr == 9'h15A);
    assign io_prot = a_hc;

    always @* begin
        io_rdata = 8'h00;
        if (a_st) io_rdata = {mb_rxf, mb_txe, 6'd0};
        if (a_da) io_rdata = mb_rx;
        if (a_hc) io_rdata = {6'd0, spi_dis, ow_dis};
    end

    // ---------------------------------------------------------------- Block A: 1-wire auto-baud UART PHY
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_ow <= 3'b111; ow_oe <= 1'b0; ow_st <= OW_IDLE; ow_cnt <= 15'd256; ow_bit <= 12'd0;
            ow_sub <= 4'd0; ow_sh <= 8'd0; ow_turn <= 1'b0; ow_tx_more <= 1'b0;
            ow_rx_stb <= 1'b0; ow_rx_brk <= 1'b0; ow_tx_req <= 1'b0;
        end else begin
            s_ow <= {s_ow[1:0], ow_in};
            ow_rx_stb <= 1'b0; ow_rx_brk <= 1'b0; ow_tx_req <= 1'b0;
            if (sel || ow_dis) begin
                ow_st <= OW_IDLE; ow_oe <= 1'b0; ow_cnt <= 15'd256;
                ow_turn <= 1'b0; ow_tx_more <= 1'b0;
            end else case (ow_st)
                OW_IDLE: begin
                    ow_oe <= 1'b0;
                    if (ow_v) ow_cnt <= 15'd256;
                    else if (ow_z) ow_st <= OW_BRK_WAIT;
                    else ow_cnt <= ow_dec;
                end
                OW_BRK_WAIT: begin
                    ow_oe <= 1'b0;
                    if (ow_rise) ow_st <= OW_SYNC_W;
                end
                OW_SYNC_W: begin
                    ow_oe <= 1'b0; ow_cnt <= 15'h7FFF; ow_sub <= 4'd0;
                    if (ow_fall) ow_st <= OW_SYNC;
                end
                OW_SYNC: begin
                    if (ow_fall) begin
                        if (ow_sub == 4'd3) begin
                            if (ow_meas_ok) begin
                                ow_bit <= ow_meas;
                                ow_cnt <= {2'd0, ow_meas, 1'b1}; // 2*B - 1 stop-bit timeout
                                ow_st  <= OW_SYNC_STP;
                            end else begin
                                ow_cnt <= 15'd256; ow_st <= OW_IDLE;
                            end
                        end else begin
                            ow_cnt <= ow_dec; ow_sub <= ow_sub + 4'd1;
                        end
                    end else if (ow_z) begin
                        ow_cnt <= 15'd256; ow_st <= OW_IDLE;
                    end else begin
                        ow_cnt <= ow_dec;
                    end
                end
                OW_SYNC_STP: begin
                    if (ow_rise) begin ow_st <= OW_RX_IDLE; ow_rx_brk <= 1'b1; end
                    else if (ow_z) begin ow_cnt <= 15'd256; ow_st <= OW_IDLE; end
                    else ow_cnt <= ow_dec;
                end
                OW_RX_IDLE: begin
                    ow_oe <= 1'b0;
                    if (ow_tx_start) begin
                        ow_st <= OW_TX; ow_turn <= 1'b1; ow_cnt <= {3'd0, ow_bit};
                    end else if (ow_fall) begin
                        ow_st <= OW_RX_BITS; ow_sub <= 4'd0; ow_cnt <= {4'd0, ow_bit[11:1]};
                    end
                end
                OW_RX_BITS: begin
                    if (!ow_z) ow_cnt <= ow_dec;
                    else begin
                        ow_cnt <= {3'd0, ow_bit};
                        if (ow_sub == 4'd0) begin
                            if (ow_v) ow_st <= OW_RX_IDLE; else ow_sub <= 4'd1;
                        end else if (ow_sub <= 4'd8) begin
                            ow_sh <= {ow_v, ow_sh[7:1]}; ow_sub <= ow_sub + 4'd1;
                        end else if (~ow_v) begin
                            ow_st <= OW_BRK_WAIT; ow_rx_brk <= 1'b1;
                        end else begin
                            ow_st <= OW_RX_IDLE; ow_rx_stb <= 1'b1;
                        end
                    end
                end
                OW_TX: begin
                    if (!ow_z) ow_cnt <= ow_dec;
                    else if (ow_turn) begin
                        ow_turn <= 1'b0; ow_sh <= tx_next; ow_oe <= 1'b1; ow_sub <= 4'd0; ow_cnt <= {3'd0, ow_bit};
                    end else if (ow_sub < 4'd8) begin
                        ow_oe <= ~ow_sh[0]; ow_sh <= {1'b1, ow_sh[7:1]}; ow_sub <= ow_sub + 4'd1; ow_cnt <= {3'd0, ow_bit};
                    end else if (ow_sub == 4'd8) begin
                        ow_oe <= 1'b0; ow_sub <= 4'd9; ow_tx_more <= ow_more;
                        if (ow_more) ow_tx_req <= 1'b1;
                        ow_cnt <= ow_more ? {3'd0, ow_bit} : {4'd0, ow_bit[11:1]};
                    end else if (ow_tx_more) begin
                        ow_sh <= tx_next; ow_oe <= 1'b1; ow_sub <= 4'd0; ow_cnt <= {3'd0, ow_bit};
                    end else begin
                        ow_oe <= 1'b0; ow_st <= OW_RX_IDLE;
                    end
                end
            endcase
        end
    end

    // ---------------------------------------------------------------- Block B: SPI + unified command engine + mailbox
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_ck <= 3'd0; s_cs <= 3'b111; s_di <= 2'd0; sel_d <= 1'b0;
            ow_dis <= 1'b0; spi_dis <= 1'b0;
            rx <= 8'd0; tx <= 8'd0; tx_next <= 8'd0; bitn <= 3'd0; slot <= 3'd0;
            cmd <= 4'd0; ow_rem <= 8'd0; ow_tx_start <= 1'b0;
            c_rst <= 1'b1; c_core <= 1'b0; c_halt <= 2'b00; err <= 1'b0; rd_pend <= 1'b0; rd_ref <= 1'b0;
            mb_rxf <= 1'b0; mb_txe <= 1'b1; take <= 1'b0; take_n <= 1'b0; mb_rx <= 8'd0; mb_tx <= 8'd0;
            h_acc <= 1'b0; h_we <= 1'b0; h_addr <= 16'd0; h_wdata <= 8'd0; inj_cmd <= 2'd0; inj_word <= 16'd0;
            rst_core_n <= 1'b0; brk_clr <= 2'b00;
        end else begin
            s_ck <= {s_ck[1:0], sck}; s_cs <= {s_cs[1:0], cs_n}; s_di <= {s_di[0], mosi};
            sel_d <= sel; rst_core_n <= ~c_rst; ow_tx_start <= 1'b0;
            h_acc <= 1'b0; inj_cmd <= 2'd0; brk_clr <= 2'b00; rd_ref <= 1'b0;
            if (inj_fail) err <= 1'b1;
            rd_pend <= h_acc & ~h_we;

            // ---- mailbox, firmware side & HOSTCTL
            if (io_re & a_da & ~io_host) mb_rxf <= 1'b0;
            if (io_we & a_da & ~io_host) begin mb_tx <= io_wdata; mb_txe <= 1'b0; end
            if (io_we & a_hc & (io_unlock | io_host)) begin ow_dis <= io_wdata[0]; spi_dis <= io_wdata[1]; end

            // ---- SPI shift
            if (!sel) begin
                bitn <= 3'd0; tx <= 8'd0; take <= 1'b0;
                if (sel_d || ow_rx_brk || ow_dis) begin slot <= 3'd0; tx_next <= 8'd0; take_n <= 1'b0; end
            end else begin
                if (fall) tx <= (bitn == 3'd0) ? tx_next : {tx[6:0], 1'b0};
                if (rise) begin
                    rx <= rxn; bitn <= bitn + 3'd1;
                    if (take) begin mb_txe <= 1'b1; take <= 1'b0; end
                end
            end

            // ---- unified command engine & 1-wire TX advance
            if (step_ev) begin
                tx_next <= 8'd0;
                if (ow_tx_req) ow_rem <= ow_rem_dec;
                if (rx_v && slot == 3'd0) begin
                    cmd <= rxb_cmd;
                    if (rxb_cmd == 4'hA) begin
                        if (core_ok) inj_cmd <= 2'd3; else err <= 1'b1;
                        slot <= done_slot;
                    end else if (!sel && (rxb_cmd == 4'h5 || rxb_cmd == 4'h8 || rxb_cmd == 4'hF)) begin
                        ow_tx_start <= 1'b1; slot <= 3'd2;
                        case (rxb_cmd)
                            4'h5: begin tx_next <= st0; ow_rem <= 8'd3; end
                            4'h8: begin tx_next <= {mb_rxf, mb_txe, 6'd0}; take_n <= ~mb_txe; ow_rem <= 8'd1; end
                            4'hF: begin tx_next <= 8'hCA; ow_rem <= 8'd1; end
                            default: ;
                        endcase
                    end else if (!sel && rxb_cmd == 4'h0) begin
                        slot <= 3'd0;
                    end else begin
                        slot <= 3'd1;
                    end
                end else case (cmd)
                    4'h2: begin
                        if (slot == 3'd1) begin h_addr[15:8] <= rxb; slot <= 3'd2; end
                        else if (slot == 3'd2) begin h_addr[7:0] <= rxb; slot <= sel ? 3'd4 : 3'd3; end
                        else if (slot == 3'd3) begin ow_rem <= rxb; slot <= 3'd4; end
                        else begin
                            if (slot == 3'd5) h_addr <= h_addr_inc;
                            if (acc_ok) begin h_acc <= 1'b1; h_we <= 1'b1; h_wdata <= rxb; end else err <= 1'b1;
                            if (!sel && !ow_more) slot <= 3'd0;
                            else begin
                                if (!sel) ow_rem <= ow_rem_dec;
                                slot <= 3'd5;
                            end
                        end
                    end
                    4'h3: begin
                        if (slot == 3'd1) begin h_addr[15:8] <= rxb; slot <= 3'd2; end
                        else if (slot == 3'd2) begin h_addr[7:0] <= rxb; slot <= 3'd3; end
                        else if (slot == 3'd3) begin
                            if (!sel) begin ow_rem <= rxb; ow_tx_start <= 1'b1; end
                            if (acc_ok) begin h_acc <= 1'b1; h_we <= 1'b0; end else begin err <= 1'b1; rd_ref <= 1'b1; end
                            slot <= (sel || rxb != 8'd0) ? 3'd5 : 3'd0;
                        end else begin
                            if (!is_reg) begin
                                h_addr <= h_addr_inc;
                                if (acc_ok) begin h_acc <= 1'b1; h_we <= 1'b0; end else begin err <= 1'b1; rd_ref <= 1'b1; end
                            end else tx_next <= tx_hold;
                            slot <= (sel || ow_rem != 8'd1) ? 3'd5 : 3'd0;
                        end
                    end
                    4'h4: if (slot == 3'd1) begin
                        c_rst <= rxb[7]; c_core <= rxb[4]; c_halt <= rxb[1:0];
                        brk_clr <= c_halt & ~rxb[1:0]; slot <= done_slot;
                    end
                    4'h5: case (slot)
                        3'd1: begin tx_next <= st0; slot <= 3'd2; end
                        3'd2: begin tx_next <= st1; err <= 1'b0; slot <= 3'd3; end
                        3'd3: begin tx_next <= {5'd0, pcs[10:8]}; slot <= 3'd4; end
                        3'd4: begin tx_next <= pcs[7:0]; slot <= done_slot; end
                        default: ;
                    endcase
                    4'h6, 4'h9: begin
                        if (slot == 3'd1) begin inj_word[15:8] <= rxb; slot <= 3'd2; end
                        else if (slot == 3'd2) begin
                            inj_word[7:0] <= rxb; slot <= done_slot;
                            if (core_ok) inj_cmd <= (cmd == 4'h6) ? 2'd1 : 2'd2; else err <= 1'b1;
                        end
                    end
                    4'h7: if (slot == 3'd1) begin
                        if (!mb_rxf) begin mb_rx <= rxb; mb_rxf <= 1'b1; end else err <= 1'b1;
                        slot <= done_slot;
                    end
                    4'h8, 4'hC: begin
                        if (slot == 3'd1) begin
                            if (cmd == 4'hC) begin
                                if (!mb_rxf) begin mb_rx <= rxb; mb_rxf <= 1'b1; end else err <= 1'b1;
                                if (!sel) begin ow_rem <= 8'd1; ow_tx_start <= 1'b1; end
                            end
                            tx_next <= {mb_rxf, mb_txe, 6'd0}; take_n <= ~mb_txe; slot <= 3'd2;
                        end else if (slot == 3'd2) begin
                            tx_next <= mb_tx;
                            if (sel) take <= take_n; else if (take_n) mb_txe <= 1'b1;
                            slot <= done_slot;
                        end
                    end
                    4'hF: case (slot)
                        3'd1: begin tx_next <= 8'hCA; slot <= 3'd2; end
                        3'd2: begin tx_next <= 8'h01; slot <= done_slot; end
                        default: ;
                    endcase
                    default: ;
                endcase
            end

            // Single-cycle SRAM read result to tx_next sits last so rd_pend -> h_rdata -> tx_next is a 1-mux path.
            if (rd_pend) tx_next <= h_rdata;
        end
    end
    // tx_hold and tx_next take the data of a host read one clock cycle after the access. The keep attributes
    // preserve their names: the timing constraints exclude them from the two-cycle exception of the code memories.
    (* keep *) reg [7:0] tx_hold;    // last register value, repeated in a read command on the register bus
    always @(posedge clk or negedge rst_n)
        if (!rst_n) tx_hold <= 8'd0; else if (rd_ref) tx_hold <= 8'd0; else if (rd_pend) tx_hold <= h_rdata;      // a refused read leaves zero to repeat
endmodule

// ------------------------------------------------------------------ program protection (rule M4)
// Registers: 0x158 PMCR  LOCK - - - - - XWE PWE   0x159 PMLIM   (both protected)
module rprot (
    input            clk,
    input            rst_n,
    input      [8:0] io_addr,
    input            io_host,
    input            io_we,
    input      [7:0] io_wdata,
    output reg [7:0] io_rdata,
    input            io_unlock,
    output           io_prot,
    input      [9:0] cm0_addr, cm1_addr,
    input            cm0_we, cm1_we, cm0_wother, cm1_wother, cm_host,
    output           cm0_we_ok, cm1_we_ok        // write enables to the macros
);
    reg       lock, xwe, pwe;
    reg [7:0] lim;
    wire a_c = (io_addr == 9'h158), a_l = (io_addr == 9'h159);
    assign io_prot = a_c | a_l;
    wire ok = io_unlock | io_host;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin lock <= 1'b0; xwe <= 1'b0; pwe <= 1'b0; lim <= 8'd0; end
        else begin
            if (io_we & a_c & ok) begin lock <= lock | io_wdata[7]; xwe <= io_wdata[1]; pwe <= io_wdata[0]; end
            if (io_we & a_l & ok) lim <= io_wdata;
        end
    end
    always @* begin
        io_rdata = 8'h00;
        if (a_c) io_rdata = {lock, 5'd0, xwe, pwe};
        if (a_l) io_rdata = lim;
    end
    wire in0 = (cm0_addr[9:2] >= lim), in1 = (cm1_addr[9:2] >= lim);
    assign cm0_we_ok = cm0_we & (cm_host | (~lock & in0 & (cm0_wother ? xwe : pwe)));
    assign cm1_we_ok = cm1_we & (cm_host | (~lock & in1 & (cm1_wother ? xwe : pwe)));
endmodule
