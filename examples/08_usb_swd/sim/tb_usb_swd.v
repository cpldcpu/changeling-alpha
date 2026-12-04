// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level USB Full-Speed (12 Mbps) + ADIv5 SWD testbench for 08_usb_swd.
// Verified on both ARCH=alpha-lite (single core) and ARCH=alpha (Core 0 USB + Core 1 LC SWD).

`default_nettype none
`timescale 1ns/1ps

module tb_usb_swd;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg host_usb_oe;
    reg host_dp;
    reg host_dm;

    // SWD Target signals
    reg tgt_dio_oe;
    reg tgt_dio_out;

    // uio[0]=D+, uio[1]=D-, uio[2]=SWCLK, uio[3]=SWDIO, uio[4]=nRESET (open-drain pull-up)
    wire dp_bus     = host_usb_oe ? host_dp : (uio_oe[0] ? uio_out[0] : 1'b1);
    wire dm_bus     = host_usb_oe ? host_dm : (uio_oe[1] ? uio_out[1] : 1'b0);
    wire swclk_bus  = uio_oe[2] ? uio_out[2] : 1'b0;
    wire swdio_bus  = uio_oe[3] ? uio_out[3] : (tgt_dio_oe ? tgt_dio_out : 1'b1);
    wire nreset_bus = uio_oe[4] ? uio_out[4] : 1'b1;

    wire [7:0] uio_in = {3'b000, nreset_bus, swdio_bus, swclk_bus, dm_bus, dp_bus};

    tt_um_cpldcpu_changeling_alpha user_project (
        .ui_in  (ui_in),
        .uo_out (uo_out),
        .uio_in (uio_in),
        .uio_out(uio_out),
        .uio_oe (uio_oe),
        .ena    (ena),
        .clk    (clk),
        .rst_n  (rst_n)
    );

    // 60.000 MHz clock (period = 16.666 ns)
    initial begin
        clk = 1'b0;
        forever #8.333 clk = ~clk;
    end

    // ------------------------------------------------------------------ Host Link SPI loader
    localparam integer SPI_HALF = 4;
    task host_start; begin ui_in[1] = 1'b0; repeat (SPI_HALF) @(posedge clk); end endtask
    task host_stop;  begin repeat (SPI_HALF) @(posedge clk); ui_in[1] = 1'b1; repeat (4 * SPI_HALF) @(posedge clk); end endtask
    task host_byte(input [7:0] tx, output [7:0] rx);
        integer k;
        begin
            rx = 8'h00;
            for (k = 7; k >= 0; k = k - 1) begin
                ui_in[2] = tx[k];
                repeat (SPI_HALF) @(posedge clk);
                rx = {rx[6:0], uo_out[0]};
                ui_in[0] = 1'b1;
                repeat (SPI_HALF) @(posedge clk);
                ui_in[0] = 1'b0;
            end
        end
    endtask
    task host_control(input [7:0] val);
        reg [7:0] d;
        begin host_start; host_byte(8'h04, d); host_byte(val, d); host_stop; end
    endtask
    task host_inject(input [15:0] word);
        reg [7:0] d;
        begin host_start; host_byte(8'h06, d); host_byte(word[15:8], d); host_byte(word[7:0], d); host_stop; end
    endtask

    task load_hex_at(input [15:0] base_addr, input [8*256-1:0] path, input integer core_id);
        integer fd, nwords, idx;
        reg [15:0] mem [0:2047];
        reg [15:0] w;
        reg [7:0] d;
        begin
            fd = $fopen(path, "r");
            if (fd == 0) begin $display("FAIL: cannot open %0s", path); $fatal(1); end
            nwords = 0;
            while ($fscanf(fd, "%h", w) == 1) begin mem[nwords] = w; nwords = nwords + 1; end
            $fclose(fd);
            host_start;
            host_byte(8'h02, d);
            host_byte(base_addr[15:8], d);
            host_byte(base_addr[7:0], d);
            for (idx = 0; idx < nwords; idx = idx + 1) begin
                host_byte(mem[idx][7:0], d);
                host_byte(mem[idx][15:8], d);
            end
            host_stop;
            $display("[SIM] Loaded Core %0d: %0d words (%0d bytes)", core_id, nwords, nwords * 2);
        end
    endtask

    // ------------------------------------------------------------------ ADIv5 SWD Target BFM
    localparam integer ST_IDLE    = 0;
    localparam integer ST_HDR     = 1;
    localparam integer ST_TRN_IN  = 2;
    localparam integer ST_ACK     = 3;
    localparam integer ST_RDATA   = 4;
    localparam integer ST_RPAR    = 5;
    localparam integer ST_TRN_OUT = 6;
    localparam integer ST_WDATA   = 7;
    localparam integer ST_WPAR    = 8;

    integer swd_st   = ST_IDLE;
    integer swd_cnt  = 0;
    integer swd_ones = 0;
    reg [15:0] j2s_shift   = 16'h0000;
    reg        swd_active  = 1'b0;
    reg [7:0]  swd_hdr     = 8'h00;
    reg [2:0]  swd_ack     = 3'b001;
    reg [31:0] swd_rdata   = 32'h00000000;
    reg [31:0] swd_wdata   = 32'h00000000;

    // DP & AP state + 16-word target RAM
    reg [31:0] dp_ctrlstat = 32'h00000000;
    reg [31:0] dp_select   = 32'h00000000;
    reg [31:0] dp_rdbuff   = 32'h00000000;
    reg [31:0] ap_csw      = 32'h23000052;
    reg [31:0] ap_tar      = 32'h20000000;
    reg [31:0] tgt_ram [0:15];

    integer wait_inject = 0;
    integer wait_seen   = 0;
    integer xfer_ok_cnt = 0;

    function [31:0] swd_read_reg(input apndp, input [1:0] a32);
        reg [31:0] next_val;
        begin
            if (!apndp) begin
                case (a32)
                    2'd0: swd_read_reg = 32'h2BA01477; // Cortex-M SW-DP IDCODE
                    2'd1: swd_read_reg = dp_ctrlstat;
                    2'd2: swd_read_reg = dp_select;
                    2'd3: swd_read_reg = dp_rdbuff;
                endcase
            end else begin
                swd_read_reg = dp_rdbuff;
                case (a32)
                    2'd0: next_val = ap_csw;
                    2'd1: next_val = ap_tar;
                    2'd3: begin
                        next_val = tgt_ram[ap_tar[5:2]];
                        if (ap_csw[5:4] != 2'b00)
                            ap_tar = ap_tar + 32'd4;
                    end
                    default: next_val = 32'h00000000;
                endcase
                dp_rdbuff = next_val;
            end
        end
    endfunction

    task swd_write_reg(input apndp, input [1:0] a32, input [31:0] val);
        begin
            if (!apndp) begin
                case (a32)
                    2'd0: ;
                    2'd1: dp_ctrlstat = val | ((val[28] | val[30]) ? 32'hF0000000 : 32'h00000000);
                    2'd2: dp_select   = val;
                    default: ;
                endcase
            end else begin
                case (a32)
                    2'd0: ap_csw = val;
                    2'd1: ap_tar = val;
                    2'd3: begin
                        tgt_ram[ap_tar[5:2]] = val;
                        if (ap_csw[5:4] != 2'b00)
                            ap_tar = ap_tar + 32'd4;
                    end
                    default: ;
                endcase
            end
        end
    endtask

    // All protocol state transitions occur synchronously on posedge SWCLK
    reg [7:0] full_hdr;
    always @(posedge swclk_bus or negedge rst_n) begin
        if (!rst_n) begin
            swd_st     <= ST_IDLE;
            swd_cnt    <= 0;
            swd_ones   <= 0;
            j2s_shift  <= 16'h0000;
            swd_active <= 1'b0;
            swd_hdr    <= 8'h00;
            swd_ack    <= 3'b001;
            swd_rdata  <= 32'h0;
            swd_wdata  <= 32'h0;
        end else begin
            case (swd_st)
                ST_IDLE: begin
                    j2s_shift <= {swdio_bus, j2s_shift[15:1]};
                    if ({swdio_bus, j2s_shift[15:1]} == 16'hE79E)
                        swd_active <= 1'b1;
                    if (swdio_bus) begin
                        if (swd_ones < 64)
                            swd_ones <= swd_ones + 1;
                        if (swd_active && swd_ones == 0) begin
                            swd_hdr <= {swdio_bus, 7'b0};
                            swd_cnt <= 1;
                            swd_st  <= ST_HDR;
                        end
                    end else begin
                        swd_ones <= 0;
                    end
                end
                ST_HDR: begin
                    full_hdr = {swdio_bus, swd_hdr[7:1]};
                    swd_hdr <= full_hdr;
                    if (swd_cnt == 7) begin
                        if (full_hdr[0] === 1'b1 && full_hdr[6] === 1'b0 && full_hdr[7] === 1'b1 &&
                            (^full_hdr[4:1]) === full_hdr[5]) begin
                            swd_st  <= ST_TRN_IN;
                            swd_cnt <= 0;
                            if (wait_inject > 0) begin
                                wait_inject <= wait_inject - 1;
                                wait_seen   <= wait_seen + 1;
                                swd_ack     <= 3'b010; // WAIT
                            end else begin
                                swd_ack <= 3'b001; // OK
                                if (full_hdr[2])
                                    swd_rdata <= swd_read_reg(full_hdr[1], full_hdr[4:3]);
                            end
                        end else begin
                            // E.g. >=8 ones during line reset: keep idle/ones count sane
                            swd_st   <= ST_IDLE;
                            swd_ones <= (&full_hdr) ? 8 : 0;
                        end
                    end else begin
                        swd_cnt <= swd_cnt + 1;
                    end
                end
                ST_TRN_IN: begin
                    swd_st  <= ST_ACK;
                    swd_cnt <= 0;
                end
                ST_ACK: begin
                    if (swd_cnt < 2) begin
                        swd_cnt <= swd_cnt + 1;
                    end else begin
                        swd_cnt <= 0;
                        if (swd_ack == 3'b001 && swd_hdr[2]) begin
                            swd_st <= ST_RDATA;
                        end else begin
                            swd_st <= ST_TRN_OUT;
                        end
                    end
                end
                ST_RDATA: begin
                    if (swd_cnt < 31) begin
                        swd_cnt <= swd_cnt + 1;
                    end else begin
                        swd_cnt <= 0;
                        swd_st  <= ST_RPAR;
                    end
                end
                ST_RPAR: begin
                    xfer_ok_cnt <= xfer_ok_cnt + 1;
                    swd_cnt <= 0;
                    swd_st  <= ST_TRN_OUT;
                end
                ST_TRN_OUT: begin
                    if (swd_ack == 3'b001 && !swd_hdr[2]) begin
                        swd_cnt <= 0;
                        swd_st  <= ST_WDATA;
                    end else begin
                        swd_st   <= ST_IDLE;
                        swd_ones <= 0;
                    end
                end
                ST_WDATA: begin
                    swd_wdata <= {swdio_bus, swd_wdata[31:1]};
                    if (swd_cnt < 31) begin
                        swd_cnt <= swd_cnt + 1;
                    end else begin
                        swd_cnt <= 0;
                        swd_st  <= ST_WPAR;
                    end
                end
                ST_WPAR: begin
                    if (swdio_bus !== (^swd_wdata)) begin
                        $display("SWD TARGET FAIL: write parity mismatch (wdata=%08x, got=%b)",
                                 swd_wdata, swdio_bus);
                        $fatal(1);
                    end
                    swd_write_reg(swd_hdr[1], swd_hdr[4:3], swd_wdata);
                    xfer_ok_cnt <= xfer_ok_cnt + 1;
                    swd_st   <= ST_IDLE;
                    swd_ones <= 0;
                end
            endcase
        end
    end

    // Target drives SWDIO cleanly on negedge SWCLK based purely on state/counter
    always @(negedge swclk_bus or negedge rst_n) begin
        if (!rst_n) begin
            tgt_dio_oe  <= 1'b0;
            tgt_dio_out <= 1'b1;
        end else begin
            case (swd_st)
                ST_ACK: begin
                    tgt_dio_oe  <= 1'b1;
                    tgt_dio_out <= swd_ack[swd_cnt];
                end
                ST_RDATA: begin
                    tgt_dio_oe  <= 1'b1;
                    tgt_dio_out <= swd_rdata[swd_cnt];
                end
                ST_RPAR: begin
                    tgt_dio_oe  <= 1'b1;
                    tgt_dio_out <= ^swd_rdata;
                end
                default: begin
                    tgt_dio_oe  <= 1'b0;
                    tgt_dio_out <= 1'b1;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------ Full-Speed USB Host BFM (12 Mbps)
    real devbit = 83.333;
    real ubit   = 83.333;

    reg [7:0] htx [0:79];
    reg [7:0] hrx [0:79];
    reg [7:0] dap_tx [0:63];
    reg [7:0] out_tog = 8'hC3;
    reg [7:0] in_tog  = 8'hC3;
    integer hrn, hones, usb_err = 0;
    reg hl;

    task ufail(input [8*80-1:0] msg);
        begin
            usb_err = usb_err + 1;
            $display("USB FAIL at %0t: %0s (hrn=%0d rx=%02x %02x %02x %02x pc=%04x oe=%b out=%b)",
                     $time, msg, hrn, hrx[0], hrx[1], hrx[2], hrx[3],
                     user_project.chip.u.cores.core0.pc, uio_oe, uio_out);
            $fatal(1);
        end
    endtask

    task h_bit(input b);
        begin
            if (!b) begin hl = ~hl; hones = 0; end
            else hones = hones + 1;
            host_dp = hl;
            host_dm = ~hl;
            #(ubit);
            if (hones == 6) begin
                hl = ~hl;
                host_dp = hl;
                host_dm = ~hl;
                #(ubit);
                hones = 0;
            end
        end
    endtask

    task h_send(input integer n);
        integer i, k;
        begin
            host_usb_oe = 1'b1;
            hl = 1'b1;
            hones = 0;
            host_dp = 1'b1; host_dm = 1'b0;
            for (k = 0; k < 8; k = k + 1) h_bit(k == 7);
            for (i = 0; i < n; i = i + 1)
                for (k = 0; k < 8; k = k + 1)
                    h_bit(htx[i][k]);
            host_dp = 1'b0; host_dm = 1'b0; #(2.0 * ubit);
            host_dp = 1'b1; host_dm = 1'b0; #(1.0 * ubit);
            host_usb_oe = 1'b0;
        end
    endtask

    integer hph;
    reg hlastv;
    task h_next;
        reg done;
        begin
            done = 0;
            while (!done) begin
                #(devbit / 16.0);
                if (uio_in[1] !== hlastv) begin
                    hph = 0;
                    hlastv = uio_in[1];
                end else begin
                    hph = (hph + 1) % 16;
                    if (hph == 8) done = 1;
                end
            end
        end
    endtask

    task h_recv(input integer tmo_bits);
        integer t, k, nb, ones;
        reg prev, cur, b, se0;
        reg [7:0] sh;
        begin
            hrn = 0; t = 0;
            while (!(uio_in[0] === 1'b0 && uio_in[1] === 1'b1) && t < tmo_bits * 8) begin
                #(ubit / 8.0);
                t = t + 1;
            end
            if (t >= tmo_bits * 8) begin
                hrn = -1;
            end else begin
                hph = 0; hlastv = uio_in[1]; h_next;
                prev = 1'b0;
                nb = 0; ones = 0; se0 = 0; k = 0; sh = 8'h00;
                while (!se0 && nb < 72) begin
                    cur = uio_in[1];
                    if (uio_in[0] === 1'b0 && uio_in[1] === 1'b0) begin
                        se0 = 1;
                    end else begin
                        b = (cur == prev);
                        prev = cur;
                        if (ones == 6) begin
                            ones = 0;
                            if (b) ufail("device stuffed bit not 0");
                        end else begin
                            ones = b ? (ones + 1) : 0;
                            sh = {b, sh[7:1]};
                            k = k + 1;
                            if (k == 8) begin
                                k = 0;
                                if (nb == 0) begin
                                    if (sh !== 8'h80) ufail("bad device SYNC byte");
                                end else begin
                                    hrx[nb - 1] = sh;
                                end
                                nb = nb + 1;
                            end
                        end
                        h_next;
                    end
                end
                if (k != 0) ufail("device packet not byte-aligned");
                hrn = nb - 1;
                #(7.0 * ubit);
            end
        end
    endtask

    function [4:0] ucrc5(input [10:0] d);
        integer i;
        reg [4:0] v;
        reg fb;
        begin
            v = 5'h1F;
            for (i = 0; i < 11; i = i + 1) begin
                fb = v[0] ^ d[i];
                v = v >> 1;
                if (fb) v = v ^ 5'h14;
            end
            ucrc5 = ~v;
        end
    endfunction

    function [15:0] calc_crc16_hrx(input integer first, input integer n);
        integer i, k;
        reg [15:0] v;
        reg fb;
        begin
            v = 16'hFFFF;
            for (i = first; i < first + n; i = i + 1)
                for (k = 0; k < 8; k = k + 1) begin
                    fb = v[0] ^ hrx[i][k];
                    v = v >> 1;
                    if (fb) v = v ^ 16'hA001;
                end
            calc_crc16_hrx = ~v;
        end
    endfunction

    function [15:0] calc_crc16_htx(input integer first, input integer n);
        integer i, k;
        reg [15:0] v;
        reg fb;
        begin
            v = 16'hFFFF;
            for (i = first; i < first + n; i = i + 1)
                for (k = 0; k < 8; k = k + 1) begin
                    fb = v[0] ^ htx[i][k];
                    v = v >> 1;
                    if (fb) v = v ^ 16'hA001;
                end
            calc_crc16_htx = ~v;
        end
    endfunction

    task send_sof(input [10:0] frame_no);
        reg [4:0] c5;
        begin
            c5 = ucrc5(frame_no);
            htx[0] = 8'hA5;
            htx[1] = frame_no[7:0];
            htx[2] = {c5, frame_no[10:8]};
            h_send(3);
            #(2.0 * ubit);
        end
    endtask

    task send_tok(input [7:0] pid, input [6:0] addr, input [3:0] ep);
        reg [10:0] d;
        reg [4:0] c5;
        begin
            d = {ep, addr};
            c5 = ucrc5(d);
            htx[0] = pid;
            htx[1] = {ep[0], addr};
            htx[2] = {c5, ep[3:1]};
            h_send(3);
        end
    endtask

    task send_ack;
        begin
            htx[0] = 8'hD2;
            h_send(1);
            #(2.0 * ubit);
            #3000;
        end
    endtask

    task do_setup(input [6:0] addr,
                  input [7:0] b0, input [7:0] b1, input [7:0] b2, input [7:0] b3,
                  input [7:0] b4, input [7:0] b5, input [7:0] b6, input [7:0] b7);
        reg [15:0] c16;
        begin
            send_tok(8'h2D, addr, 4'd0);
            #(3.0 * ubit);
            htx[0] = 8'hC3;
            htx[1] = b0; htx[2] = b1; htx[3] = b2; htx[4] = b3;
            htx[5] = b4; htx[6] = b5; htx[7] = b6; htx[8] = b7;
            c16 = calc_crc16_htx(1, 8);
            htx[9]  = c16[7:0];
            htx[10] = c16[15:8];
            h_send(11);
            h_recv(16);
            if (hrn !== 1 || hrx[0] !== 8'hD2) ufail("expected ACK on SETUP DATA0");
            #20000;
        end
    endtask

    task do_in(input [6:0] addr, input [3:0] ep, input [7:0] exp_pid, input integer exp_len);
        reg [15:0] c16;
        begin
            send_tok(8'h69, addr, ep);
            h_recv(16);
            if (exp_len < 0) begin
                if (hrn !== 1 || hrx[0] !== exp_pid) ufail("expected NAK/STALL on IN");
                #3000;
            end else begin
                if (hrn !== exp_len + 3 || hrx[0] !== exp_pid) ufail("bad IN DATA packet/PID");
                c16 = calc_crc16_hrx(1, exp_len);
                if (hrx[1 + exp_len] !== c16[7:0] || hrx[2 + exp_len] !== c16[15:8])
                    ufail("bad IN CRC-16");
                send_ack;
            end
        end
    endtask

    task do_out_zlp(input [6:0] addr);
        begin
            send_tok(8'hE1, addr, 4'd0);
            #(3.0 * ubit);
            htx[0] = 8'h4B;
            htx[1] = 8'h00;
            htx[2] = 8'h00;
            h_send(3);
            h_recv(16);
            if (hrn !== 1 || hrx[0] !== 8'hD2) ufail("expected ACK on OUT ZLP");
            #3000;
        end
    endtask

    task do_dap_cmd(input integer req_len, input integer exp_resp_len);
        integer i, tries;
        reg [15:0] c16;
        reg done, acked;
        begin
            acked = 1'b0;
            tries = 0;
            while (!acked && tries < 200) begin
                send_tok(8'hE1, 7'd5, 4'd1);
                #(3.0 * ubit);
                htx[0] = out_tog;
                for (i = 0; i < req_len; i = i + 1) htx[1 + i] = dap_tx[i];
                c16 = calc_crc16_htx(1, req_len);
                htx[1 + req_len] = c16[7:0];
                htx[2 + req_len] = c16[15:8];
                h_send(req_len + 3);
                h_recv(16);
                if (hrn === 1 && hrx[0] === 8'hD2) begin
                    acked = 1'b1;
                    out_tog = out_tog ^ 8'h88;
                end else if ((hrn === 1 && hrx[0] === 8'h5A) || hrn === -1) begin
                    tries = tries + 1;
                    #10000;
                end else begin
                    ufail("expected ACK on EP1 DAP OUT");
                end
            end
            if (!acked) ufail("timed out sending EP1 DAP OUT");

            done = 1'b0;
            tries = 0;
            #20000;
            while (!done && tries < 600) begin
                send_tok(8'h69, 7'd5, 4'd1);
                h_recv(16);
                if ((hrn === 1 && hrx[0] === 8'h5A) || hrn === -1) begin
                    tries = tries + 1;
                    #10000;
                end else if (hrn === exp_resp_len + 3 && hrx[0] === in_tog) begin
                    c16 = calc_crc16_hrx(1, exp_resp_len);
                    if (hrx[1 + exp_resp_len] !== c16[7:0] || hrx[2 + exp_resp_len] !== c16[15:8])
                        ufail("bad EP1 DAP IN CRC-16");
                    send_ack;
                    in_tog = in_tog ^ 8'h88;
                    done = 1'b1;
                end else begin
                    ufail("unexpected EP1 DAP IN response");
                end
            end
            if (!done) ufail("timed out polling EP1 DAP IN");
        end
    endtask

    reg [8*256-1:0] fw0_path;
`ifndef CHANGELING_ALPHA_LITE
    reg [8*256-1:0] fw1_path;
`endif
    integer k, sof_lock;
    real t_sof;

    initial begin
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/EXT60_CDIV1/core0.hex";
`ifndef CHANGELING_ALPHA_LITE
        if (!$value$plusargs("fw1=%s", fw1_path)) fw1_path = "build/EXT60_CDIV1/core1.hex";
`endif
        if (!$value$plusargs("ubit=%f", ubit)) ubit = 83.333;
        if (!$value$plusargs("sof_lock=%d", sof_lock)) sof_lock = 0;

        for (k = 0; k < 16; k = k + 1) tgt_ram[k] = 32'h0;

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        host_usb_oe = 1'b0; host_dp = 1'b1; host_dm = 1'b0;
        #200; rst_n = 1'b1; #200;

        load_hex_at(16'h4000, fw0_path, 0);
`ifndef CHANGELING_ALPHA_LITE
        load_hex_at(16'h4800, fw1_path, 1);
`endif

        host_control(8'h01); #200;
        for (k = 0; k < 16; k = k + 1) host_inject(16'hE50A | ((k & 15) << 4));
        host_control(8'h80); #200;
        host_control(8'h00);

        if (sof_lock > 0) begin
            #80000;
            for (k = 0; k < sof_lock; k = k + 1) begin
                t_sof = $realtime;
                send_sof(11'd100 + k[10:0]);
                if (k + 1 < sof_lock)
                    #(1000000.0 - ($realtime - t_sof));
            end
            #20000;
            $display("[SIM] 0. INT60 SOF lock (%0d frames) OK", sof_lock);
        end else begin
            #100000;
        end

        // 1. USB Enumeration -> VID:PID 1209:C008, Addr 5, Config 1
        do_setup(7'd0, 8'h80, 8'h06, 8'h00, 8'h01, 8'h00, 8'h00, 8'd64, 8'h00);
        do_in(7'd0, 4'd0, 8'h4B, 18);
        if (hrx[9] !== 8'h09 || hrx[10] !== 8'h12 || hrx[11] !== 8'h08 || hrx[12] !== 8'hC0)
            ufail("bad VID:PID (expected 1209:C008)");
        do_out_zlp(7'd0);

        do_setup(7'd0, 8'h00, 8'h05, 8'd5, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00);
        do_in(7'd0, 4'd0, 8'h4B, 0);

        do_setup(7'd5, 8'h80, 8'h06, 8'h00, 8'h02, 8'h00, 8'h00, 8'd64, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 32);
        do_out_zlp(7'd5);

        do_setup(7'd5, 8'h00, 8'h09, 8'd1, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 0);

        do_setup(7'd5, 8'hC0, 8'h01, 8'h00, 8'h00, 8'h00, 8'h00, 8'd4, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 4);
        if (hrx[1] !== "S" || hrx[2] !== "W" || hrx[3] !== 8'd1) ufail("bad vendor GET_INFO");
        do_out_zlp(7'd5);
        $display("[SIM] 1. USB enumeration (VID:PID=1209:C008) OK");

        // 2. DAP_Info queries
        dap_tx[0] = 8'h00; dap_tx[1] = 8'h01; // Vendor
        do_dap_cmd(2, 13);
        if (hrx[1] !== 8'h00 || hrx[2] !== 8'd11 || hrx[3] !== "C" || hrx[12] !== "g")
            ufail("bad DAP_Info Vendor");

        dap_tx[0] = 8'h00; dap_tx[1] = 8'hF0; // Capabilities
        do_dap_cmd(2, 3);
        if (hrx[1] !== 8'h00 || hrx[2] !== 8'h01 || hrx[3] !== 8'h01) ufail("bad DAP_Info Caps");

        dap_tx[0] = 8'h00; dap_tx[1] = 8'hFF; // Packet Size
        do_dap_cmd(2, 4);
        if (hrx[1] !== 8'h00 || hrx[2] !== 8'h02 || hrx[3] !== 8'd64 || hrx[4] !== 8'h00)
            ufail("bad DAP_Info PktSize");
        $display("[SIM] 2. DAP_Info OK");

        // 3. Connect SWD + Configure Clock, Turnaround, Retry
        dap_tx[0] = 8'h02; dap_tx[1] = 8'h01; // DAP_Connect SWD
        do_dap_cmd(2, 2);
        if (hrx[1] !== 8'h02 || hrx[2] !== 8'h01) ufail("DAP_Connect failed");

        dap_tx[0] = 8'h11; dap_tx[1] = 8'h80; dap_tx[2] = 8'h96; dap_tx[3] = 8'h98; dap_tx[4] = 8'h00; // 10 MHz (clamped)
        do_dap_cmd(5, 2);
        if (hrx[1] !== 8'h11 || hrx[2] !== 8'h00) ufail("DAP_SWJ_Clock failed");

        dap_tx[0] = 8'h13; dap_tx[1] = 8'h00; // 1 trn, no data phase on error
        do_dap_cmd(2, 2);
        if (hrx[1] !== 8'h13 || hrx[2] !== 8'h00) ufail("DAP_SWD_Configure failed");

        dap_tx[0] = 8'h04; dap_tx[1] = 8'd2; dap_tx[2] = 8'd8; dap_tx[3] = 8'd0; dap_tx[4] = 8'd0; dap_tx[5] = 8'd0;
        do_dap_cmd(6, 2);
        if (hrx[1] !== 8'h04 || hrx[2] !== 8'h00) ufail("DAP_TransferConfigure failed");
        $display("[SIM] 3. DAP Connect + Configure OK");

        // 4. DAP_SWJ_Sequence: 56x1 line reset + 0xE79E + 56x1 line reset + 8x0 idle
        dap_tx[0] = 8'h12; dap_tx[1] = 8'd136; // 17 bytes = 136 bits
        for (k = 0; k < 7; k = k + 1) dap_tx[2 + k] = 8'hFF;
        dap_tx[9]  = 8'h9E;
        dap_tx[10] = 8'hE7;
        for (k = 0; k < 7; k = k + 1) dap_tx[11 + k] = 8'hFF;
        dap_tx[18] = 8'h00;
        do_dap_cmd(19, 2);
        if (hrx[1] !== 8'h12 || hrx[2] !== 8'h00) ufail("DAP_SWJ_Sequence failed");
        if (!swd_active) ufail("target did not observe JTAG-to-SWD switch sequence");
        $display("[SIM] 4. JTAG-to-SWD line reset + 0xE79E sequence OK");

        // 5. DAP_Transfer: Read IDCODE, Write ABORT, Write CTRL/STAT, Read CTRL/STAT
        dap_tx[0] = 8'h05; dap_tx[1] = 8'h00; dap_tx[2] = 8'd4;
        // [0] Read DP IDCODE (0x02)
        dap_tx[3] = 8'h02;
        // [1] Write DP ABORT = 0x1E (0x00)
        dap_tx[4] = 8'h00; dap_tx[5] = 8'h1E; dap_tx[6] = 8'h00; dap_tx[7] = 8'h00; dap_tx[8] = 8'h00;
        // [2] Write DP CTRL/STAT = 0x50000000 (0x04)
        dap_tx[9] = 8'h04; dap_tx[10] = 8'h00; dap_tx[11] = 8'h00; dap_tx[12] = 8'h00; dap_tx[13] = 8'h50;
        // [3] Read DP CTRL/STAT (0x06)
        dap_tx[14] = 8'h06;
        do_dap_cmd(15, 11);
        if (hrx[1] !== 8'h05 || hrx[2] !== 8'd4 || hrx[3] !== 8'h01)
            ufail("DAP_Transfer DP init ACK/count bad");
        if ({hrx[7], hrx[6], hrx[5], hrx[4]} !== 32'h2BA01477)
            ufail("bad SW-DP IDCODE");
        if ({hrx[11], hrx[10], hrx[9], hrx[8]} !== 32'hF0000000) begin
            $display("CTRL/STAT got=%08x", {hrx[11], hrx[10], hrx[9], hrx[8]});
            ufail("bad CTRL/STAT power-up ack");
        end
        $display("[SIM] 5. SWD Read IDCODE (0x2BA01477) + DP Power-Up OK");

        // 6. Write SELECT, AP CSW, AP TAR=0x20000000, AP DRW=0xCAFEBABE, Read with 2x WAIT retry
        dap_tx[0] = 8'h05; dap_tx[1] = 8'h00; dap_tx[2] = 8'd4;
        dap_tx[3] = 8'h08; dap_tx[4] = 8'h00; dap_tx[5] = 8'h00; dap_tx[6] = 8'h00; dap_tx[7] = 8'h00;
        dap_tx[8] = 8'h01; dap_tx[9] = 8'h52; dap_tx[10]= 8'h00; dap_tx[11]= 8'h00; dap_tx[12]= 8'h23;
        dap_tx[13]= 8'h05; dap_tx[14]= 8'h00; dap_tx[15]= 8'h00; dap_tx[16]= 8'h00; dap_tx[17]= 8'h20;
        dap_tx[18]= 8'h0D; dap_tx[19]= 8'hBE; dap_tx[20]= 8'hBA; dap_tx[21]= 8'hFE; dap_tx[22]= 8'hCA;
        do_dap_cmd(23, 3);
        if (hrx[1] !== 8'h05 || hrx[2] !== 8'd4 || hrx[3] !== 8'h01) ufail("AP write failed");

        wait_inject = 2;
        dap_tx[0] = 8'h05; dap_tx[1] = 8'h00; dap_tx[2] = 8'd3;
        dap_tx[3] = 8'h05; dap_tx[4] = 8'h00; dap_tx[5] = 8'h00; dap_tx[6] = 8'h00; dap_tx[7] = 8'h20; // TAR=0x20000000
        dap_tx[8] = 8'h0F; // Read AP DRW (posted)
        dap_tx[9] = 8'h0E; // Read DP RDBUFF
        do_dap_cmd(10, 11);
        if (hrx[1] !== 8'h05 || hrx[2] !== 8'd3 || hrx[3] !== 8'h01) ufail("WAIT retry transfer failed");
        if (wait_seen !== 2) ufail("expected exactly 2 WAIT retries");
        if ({hrx[11], hrx[10], hrx[9], hrx[8]} !== 32'hCAFEBABE) ufail("bad 0xCAFEBABE readback");
        $display("[SIM] 6. AP Write/Read 0xCAFEBABE + 2x ACK=WAIT Retry OK");

        // 7. DAP_TransferBlock write 4 words -> TAR reset -> TransferBlock readback
        dap_tx[0] = 8'h05; dap_tx[1] = 8'h00; dap_tx[2] = 8'd1;
        dap_tx[3] = 8'h05; dap_tx[4] = 8'h10; dap_tx[5] = 8'h00; dap_tx[6] = 8'h00; dap_tx[7] = 8'h20; // TAR=0x20000010
        do_dap_cmd(8, 3);

        dap_tx[0] = 8'h06; dap_tx[1] = 8'h00; dap_tx[2] = 8'd4; dap_tx[3] = 8'h00; dap_tx[4] = 8'h0D; // Block write AP DRW x4
        {dap_tx[8],  dap_tx[7],  dap_tx[6],  dap_tx[5]}  = 32'hDEADBEEF;
        {dap_tx[12], dap_tx[11], dap_tx[10], dap_tx[9]}  = 32'hA5A55A5A;
        {dap_tx[16], dap_tx[15], dap_tx[14], dap_tx[13]} = 32'h01020304;
        {dap_tx[20], dap_tx[19], dap_tx[18], dap_tx[17]} = 32'hFEEDFACE;
        do_dap_cmd(21, 4);
        if (hrx[1] !== 8'h06 || hrx[2] !== 8'd4 || hrx[4] !== 8'h01) ufail("TransferBlock write failed");

        dap_tx[0] = 8'h05; dap_tx[1] = 8'h00; dap_tx[2] = 8'd1;
        dap_tx[3] = 8'h05; dap_tx[4] = 8'h10; dap_tx[5] = 8'h00; dap_tx[6] = 8'h00; dap_tx[7] = 8'h20;
        do_dap_cmd(8, 3);

        dap_tx[0] = 8'h06; dap_tx[1] = 8'h00; dap_tx[2] = 8'd4; dap_tx[3] = 8'h00; dap_tx[4] = 8'h0F; // Block read AP DRW x4 (posted)
        do_dap_cmd(5, 20);
        if (hrx[1] !== 8'h06 || hrx[2] !== 8'd4 || hrx[4] !== 8'h01) ufail("TransferBlock read failed");
        // Word 0 in posted AP block read is prior RDBUFF; words 1..3 are RAM[4..6]; read RDBUFF for RAM[7]
        if ({hrx[12], hrx[11], hrx[10], hrx[9]}  !== 32'hDEADBEEF ||
            {hrx[16], hrx[15], hrx[14], hrx[13]} !== 32'hA5A55A5A ||
            {hrx[20], hrx[19], hrx[18], hrx[17]} !== 32'h01020304)
            ufail("TransferBlock readback mismatch");

        dap_tx[0] = 8'h05; dap_tx[1] = 8'h00; dap_tx[2] = 8'd1; dap_tx[3] = 8'h0E;
        do_dap_cmd(4, 7);
        if ({hrx[7], hrx[6], hrx[5], hrx[4]} !== 32'hFEEDFACE) ufail("final RDBUFF 0xFEEDFACE mismatch");
        $display("[SIM] 7. DAP_TransferBlock 4-word burst write & readback OK");

        // 8. nRESET open-drain assert & release + DAP_Disconnect
        dap_tx[0] = 8'h10; dap_tx[1] = 8'h00; dap_tx[2] = 8'h80; dap_tx[3] = 8'h00; dap_tx[4] = 8'h00;
        do_dap_cmd(5, 2);
        if (hrx[1] !== 8'h10 || (hrx[2] & 8'h80) !== 8'h00) ufail("nRESET low failed");

        dap_tx[0] = 8'h10; dap_tx[1] = 8'h80; dap_tx[2] = 8'h80; dap_tx[3] = 8'h00; dap_tx[4] = 8'h00;
        do_dap_cmd(5, 2);
        if (hrx[1] !== 8'h10 || (hrx[2] & 8'h80) !== 8'h80) ufail("nRESET high failed");

        dap_tx[0] = 8'h03;
        do_dap_cmd(1, 2);
        if (hrx[1] !== 8'h03 || hrx[2] !== 8'h00) ufail("DAP_Disconnect failed");
        $display("[SIM] 8. nRESET toggle & Disconnect OK (xfer_ok_cnt=%0d)", xfer_ok_cnt);

        $display("USB_SWD SIM PASS");
        $finish(0);
    end

endmodule
