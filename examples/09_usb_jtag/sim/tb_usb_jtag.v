// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level USB Full-Speed (12 Mbps) + IEEE 1149.1 JTAG TAP testbench for 09_usb_jtag.
// Verified on both ARCH=alpha-lite (single core) and ARCH=alpha (Core 0 USB + Core 1 LC JTAG).

`default_nettype none
`timescale 1ns/1ps

module tb_usb_jtag;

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

    // uio[0]=D+, uio[1]=D-, uio[2]=TCK, uio[3]=TDI, uio[4]=TDO, uio[5]=TMS, uio[6]=nTRST
    reg tgt_tdo;

    wire dp_bus    = host_usb_oe ? host_dp : (uio_oe[0] ? uio_out[0] : 1'b1);
    wire dm_bus    = host_usb_oe ? host_dm : (uio_oe[1] ? uio_out[1] : 1'b0);
    wire tck_bus   = uio_oe[2] ? uio_out[2] : 1'b0;
    wire tdi_bus   = uio_oe[3] ? uio_out[3] : 1'b0;
    wire tms_bus   = uio_oe[5] ? uio_out[5] : 1'b1;
    wire ntrst_bus = uio_oe[6] ? uio_out[6] : 1'b1;

    wire [7:0] uio_in = {1'b0, ntrst_bus, tms_bus, tgt_tdo, tdi_bus, tck_bus, dm_bus, dp_bus};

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

    // 60.000 MHz clock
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

    // ------------------------------------------------------------------ IEEE 1149.1 JTAG TAP Target BFM
    localparam [3:0] TLR=0, RTI=1, SDS=2, CDR=3, SDR=4, E1D=5, PDR=6, E2D=7, UDR=8,
                     SIR=9, CIR=10, SIR_SH=11, E1I=12, PIR=13, E2I=14, UIR=15;

    reg [3:0]  tap_st = TLR;
    reg [3:0]  ir     = 4'h1;
    reg [3:0]  ir_sr  = 4'h5;
    reg [31:0] dr_sr  = 32'h0;
    reg [31:0] user_reg = 32'h00000000;
    reg        bypass_sr = 1'b0;
    integer    trst_seen = 0;

    always @(posedge tck_bus or negedge ntrst_bus or negedge rst_n) begin
        if (!rst_n || !ntrst_bus) begin
            tap_st    <= TLR;
            ir        <= 4'h1; // IDCODE on reset
            ir_sr     <= 4'h5;
            bypass_sr <= 1'b0;
            if (rst_n && !ntrst_bus)
                trst_seen <= trst_seen + 1;
        end else begin
            case (tap_st)
                TLR:    begin tap_st <= tms_bus ? TLR : RTI; ir <= 4'h1; end
                RTI:    tap_st <= tms_bus ? SDS : RTI;
                SDS:    tap_st <= tms_bus ? SIR : CDR;
                CDR:    begin
                    if (ir == 4'h1)      dr_sr <= 32'h149511C3;
                    else if (ir == 4'h5) dr_sr <= user_reg;
                    else                 bypass_sr <= 1'b0;
                    tap_st <= tms_bus ? E1D : SDR;
                end
                SDR:    begin
                    if (ir == 4'h1 || ir == 4'h5)
                        dr_sr <= {tdi_bus, dr_sr[31:1]};
                    else
                        bypass_sr <= tdi_bus;
                    tap_st <= tms_bus ? E1D : SDR;
                end
                E1D:    tap_st <= tms_bus ? UDR : PDR;
                PDR:    tap_st <= tms_bus ? E2D : PDR;
                E2D:    tap_st <= tms_bus ? UDR : SDR;
                UDR:    begin
                    if (ir == 4'h5)
                        user_reg <= dr_sr;
                    tap_st <= tms_bus ? SDS : RTI;
                end
                SIR:    tap_st <= tms_bus ? TLR : CIR;
                CIR:    begin
                    ir_sr  <= 4'b0101;
                    tap_st <= tms_bus ? E1I : SIR_SH;
                end
                SIR_SH: begin
                    ir_sr  <= {tdi_bus, ir_sr[3:1]};
                    tap_st <= tms_bus ? E1I : SIR_SH;
                end
                E1I:    tap_st <= tms_bus ? UIR : PIR;
                PIR:    tap_st <= tms_bus ? E2I : PIR;
                E2I:    tap_st <= tms_bus ? UIR : SIR_SH;
                UIR:    begin
                    ir     <= ir_sr;
                    tap_st <= tms_bus ? SDS : RTI;
                end
            endcase
        end
    end

    always @(negedge tck_bus or negedge rst_n) begin
        if (!rst_n) begin
            tgt_tdo <= 1'b0;
        end else begin
            if (tap_st == SIR_SH)
                tgt_tdo <= ir_sr[0];
            else if (tap_st == SDR)
                tgt_tdo <= (ir == 4'h1 || ir == 4'h5) ? dr_sr[0] : bypass_sr;
            else
                tgt_tdo <= 1'b0;
        end
    end

    function [7:0] rev8(input [7:0] b);
        integer i;
        begin
            for (i = 0; i < 8; i = i + 1)
                rev8[7 - i] = b[i];
        end
    endfunction

    // ------------------------------------------------------------------ Full-Speed USB Host BFM (12 Mbps)
    real devbit = 83.333;
    real ubit   = 83.333;

    reg [7:0] htx [0:79];
    reg [7:0] hrx [0:79];
    reg [7:0] jtx [0:63];
    reg [7:0] out_tog = 8'hC3;
    reg [7:0] in_tog  = 8'hC3;
    integer hrn, hones, usb_err = 0;
    reg hl;

    task ufail(input [8*80-1:0] msg);
        begin
            usb_err = usb_err + 1;
            $display("USB FAIL at %0t: %0s (hrn=%0d rx=%02x %02x %02x %02x pc=%04x oe=%b out=%b tap=%0d ir=%0x)",
                     $time, msg, hrn, hrx[0], hrx[1], hrx[2], hrx[3],
                     user_project.chip.u.cores.core0.pc, uio_oe, uio_out, tap_st, ir);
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

    // EP1 OUT retrying if NAK/timeout while Core 0 or Core 1 finishes a command
    task send_ep1_out(input integer req_len);
        integer i, tries;
        reg [15:0] c16;
        reg acked;
        begin
            acked = 1'b0;
            tries = 0;
            while (!acked && tries < 400) begin
                send_tok(8'hE1, 7'd5, 4'd1);
                #(3.0 * ubit);
                htx[0] = out_tog;
                for (i = 0; i < req_len; i = i + 1) htx[1 + i] = jtx[i];
                c16 = calc_crc16_htx(1, req_len);
                htx[1 + req_len] = c16[7:0];
                htx[2 + req_len] = c16[15:8];
                h_send(req_len + 3);
                h_recv(16);
                if (hrn === 1 && hrx[0] === 8'hD2) begin
                    out_tog = out_tog ^ 8'h88;
                    acked = 1'b1;
                end else if ((hrn === 1 && hrx[0] === 8'h5A) || hrn === -1) begin
                    tries = tries + 1;
                    #10000;
                end else begin
                    ufail("unexpected handshake on EP1 Bulk OUT");
                end
            end
            if (!acked) ufail("timed out sending EP1 Bulk OUT");
        end
    endtask

    task do_jtag_cmd(input integer req_len, input integer exp_resp_len);
        integer tries;
        reg [15:0] c16;
        reg done;
        begin
            send_ep1_out(req_len);
            if (exp_resp_len == 0) begin
                #200000;
            end else begin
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
                            ufail("bad EP1 DirtyJTAG IN CRC-16");
                        send_ack;
                        in_tog = in_tog ^ 8'h88;
                        done = 1'b1;
                    end else begin
                        ufail("unexpected EP1 DirtyJTAG IN response");
                    end
                end
                if (!done) ufail("timed out polling EP1 DirtyJTAG IN");
            end
        end
    endtask

    reg [8*256-1:0] fw0_path;
`ifndef CHANGELING_ALPHA_LITE
    reg [8*256-1:0] fw1_path;
`endif
    integer k, sof_lock;
    real t_sof;
    reg [31:0] idcode_got, user_got;

    initial begin
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/EXT60_CDIV1/core0.hex";
`ifndef CHANGELING_ALPHA_LITE
        if (!$value$plusargs("fw1=%s", fw1_path)) fw1_path = "build/EXT60_CDIV1/core1.hex";
`endif
        if (!$value$plusargs("ubit=%f", ubit)) ubit = 83.333;
        if (!$value$plusargs("sof_lock=%d", sof_lock)) sof_lock = 0;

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

        // 1. USB Enumeration -> VID:PID 1209:C009
        do_setup(7'd0, 8'h80, 8'h06, 8'h00, 8'h01, 8'h00, 8'h00, 8'd64, 8'h00);
        do_in(7'd0, 4'd0, 8'h4B, 18);
        if (hrx[9] !== 8'h09 || hrx[10] !== 8'h12 || hrx[11] !== 8'h09 || hrx[12] !== 8'hC0)
            ufail("bad VID:PID (expected 1209:C009)");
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
        if (hrx[1] !== "J" || hrx[2] !== "T" || hrx[3] !== 8'd1) ufail("bad vendor GET_INFO");
        do_out_zlp(7'd5);
        $display("[SIM] 1. USB enumeration (VID:PID=1209:C009) OK");

        // 2. CMD_INFO -> "DJTAG2\n"
        jtx[0] = 8'h00;
        do_jtag_cmd(1, 10);
        if (hrx[1] !== "D" || hrx[2] !== "J" || hrx[3] !== "T" || hrx[4] !== "A" ||
            hrx[5] !== "G" || hrx[6] !== "2")
            ufail("bad DirtyJTAG CMD_INFO");
        $display("[SIM] 2. DirtyJTAG CMD_INFO (DJTAG2) OK");

        // 3. CMD_FREQ (0x01) + CMD_SETSIG (0x02) -> 0-byte replies must re-arm EP1 OUT cleanly
        jtx[0] = 8'h01; jtx[1] = 8'h17; jtx[2] = 8'h70; // 6000 kHz
        jtx[3] = 8'h02; jtx[4] = 8'h20; jtx[5] = 8'h20; // nTRST = 1
        do_jtag_cmd(6, 0);
        $display("[SIM] 3. DirtyJTAG CMD_FREQ + CMD_SETSIG (0-byte rearm) OK");

        // 4. TAP Reset -> RTI -> Shift-DR -> read 32-bit IDCODE (0x149511C3)
        // Batch: CLK(TMS=1 x6) + CLK(TMS=0 x1 -> RTI) + CLK(TMS=1 x1 -> SDS) + CLK(TMS=0 x2 -> CDR,SDR)
        // + CMD_XFER(32 bits, 00 00 00 00) + CLK(TMS=1 x2 -> E1D/UDR) + CLK(TMS=0 x1 -> RTI)
        jtx[0]  = 8'h04; jtx[1]  = 8'h10; jtx[2]  = 8'd6;
        jtx[3]  = 8'h04; jtx[4]  = 8'h00; jtx[5]  = 8'd1;
        jtx[6]  = 8'h04; jtx[7]  = 8'h10; jtx[8]  = 8'd1;
        jtx[9]  = 8'h04; jtx[10] = 8'h00; jtx[11] = 8'd2;
        jtx[12] = 8'h03; jtx[13] = 8'd32; jtx[14] = 8'h00; jtx[15] = 8'h00; jtx[16] = 8'h00; jtx[17] = 8'h00;
        jtx[18] = 8'h04; jtx[19] = 8'h10; jtx[20] = 8'd2;
        jtx[21] = 8'h04; jtx[22] = 8'h00; jtx[23] = 8'd1;
        do_jtag_cmd(24, 4);
        idcode_got = {rev8(hrx[4]), rev8(hrx[3]), rev8(hrx[2]), rev8(hrx[1])};
        if (idcode_got !== 32'h149511C3) begin
            $display("Expected IDCODE=0x149511C3, got=0x%08x", idcode_got);
            ufail("JTAG IDCODE mismatch");
        end
        $display("[SIM] 4. JTAG TAP Reset + Read IDCODE (0x149511C3) OK");

        // 5. Partial 4-bit Shift-IR = USERDATA (4'h5): capture IR==4'h5, shift IR=4'h5 (MSB-first 0xA0 for 4 bits -> 1010 = rev(0101))
        // Note: on the 4th bit we enter E1I on TMS=1? Clean DirtyJTAG sequence: shift 3 bits via XFER(3), 4th bit via CLK(TMS=1,TDI=0) -> wait bit3 of 0101 is 0!
        jtx[0]  = 8'h04; jtx[1]  = 8'h10; jtx[2]  = 8'd2; // RTI -> SDS -> SIR
        jtx[3]  = 8'h04; jtx[4]  = 8'h00; jtx[5]  = 8'd2; // CIR -> SIR_SH
        jtx[6]  = 8'h03; jtx[7]  = 8'd3;  jtx[8]  = 8'hA0; // 3 bits LSB-first (1,0,1) -> MSB-first 1010_0000
        jtx[9]  = 8'h04; jtx[10] = 8'h10; jtx[11] = 8'd1; // 4th IR bit (TDI=0) with TMS=1 -> E1I
        jtx[12] = 8'h04; jtx[13] = 8'h10; jtx[14] = 8'd1; // UIR
        jtx[15] = 8'h04; jtx[16] = 8'h00; jtx[17] = 8'd1; // RTI
        do_jtag_cmd(18, 1);
        if (ir !== 4'h5) ufail("failed to update IR to 4'h5 (USERDATA)");
        $display("[SIM] 5. Partial Shift-IR = 0x5 (USERDATA) OK (cap=%02x)", rev8(hrx[1]));

        // 6. Write USERDATA = 0xA55A1234 using CMD_XFER | NO_READ (0x83, 31 bits) + last bit (MSB=1) on TMS=1 -> E1D
        // Enter SDR: RTI -> SDS -> CDR -> SDR; shift 31 bits, then TDI=1 & TMS=1 -> E1D -> UDR -> RTI
        jtx[0]  = 8'h04; jtx[1]  = 8'h10; jtx[2]  = 8'd1;
        jtx[3]  = 8'h04; jtx[4]  = 8'h00; jtx[5]  = 8'd2;
        jtx[6]  = 8'h83; jtx[7]  = 8'd31;
        jtx[8]  = rev8(8'h34); jtx[9] = rev8(8'h12); jtx[10] = rev8(8'h5A); jtx[11] = rev8(8'hA5);
        jtx[12] = 8'h04; jtx[13] = 8'h14; jtx[14] = 8'd1; // 32nd bit (bit31=1, TDI=1) with TMS=1 -> E1D
        jtx[15] = 8'h04; jtx[16] = 8'h10; jtx[17] = 8'd1; // UDR
        jtx[18] = 8'h04; jtx[19] = 8'h00; jtx[20] = 8'd1; // RTI
        do_jtag_cmd(21, 0);
        if (user_reg !== 32'hA55A1234) ufail("USERDATA register write mismatch");

        // Read back USERDATA with CMD_XFER (0x03)
        jtx[0]  = 8'h04; jtx[1]  = 8'h10; jtx[2]  = 8'd1;
        jtx[3]  = 8'h04; jtx[4]  = 8'h00; jtx[5]  = 8'd2;
        jtx[6]  = 8'h03; jtx[7]  = 8'd32; jtx[8] = 8'h00; jtx[9] = 8'h00; jtx[10] = 8'h00; jtx[11] = 8'h00;
        jtx[12] = 8'h04; jtx[13] = 8'h10; jtx[14] = 8'd2;
        jtx[15] = 8'h04; jtx[16] = 8'h00; jtx[17] = 8'd1;
        do_jtag_cmd(18, 4);
        user_got = {rev8(hrx[4]), rev8(hrx[3]), rev8(hrx[2]), rev8(hrx[1])};
        if (user_got !== 32'hA55A1234) ufail("USERDATA readback mismatch");
        $display("[SIM] 6. CMD_XFER|NO_READ write 0xA55A1234 + CMD_XFER readback OK");

        // 7. BYPASS + CMD_CLK | READOUT (0x84) + nTRST pulse
        jtx[0] = 8'h04; jtx[1] = 8'h10; jtx[2] = 8'd2; // SIR
        jtx[3] = 8'h04; jtx[4] = 8'h00; jtx[5] = 8'd2; // SIR_SH
        jtx[6] = 8'h83; jtx[7] = 8'd3;  jtx[8] = 8'hE0; // 3 bits of 4'hF
        jtx[9] = 8'h04; jtx[10]= 8'h14; jtx[11]= 8'd1; // 4th bit (TDI=1) + TMS=1 -> E1I
        jtx[12]= 8'h04; jtx[13]= 8'h10; jtx[14]= 8'd1; // UIR
        jtx[15]= 8'h04; jtx[16]= 8'h00; jtx[17]= 8'd1; // RTI
        jtx[18]= 8'h04; jtx[19]= 8'h10; jtx[20]= 8'd1; // SDS
        jtx[21]= 8'h04; jtx[22]= 8'h00; jtx[23]= 8'd2; // SDR (bypass=0)
        jtx[24]= 8'h84; jtx[25]= 8'h04; jtx[26]= 8'd2; // shift TDI=1 twice with READOUT -> TDO=1!
        do_jtag_cmd(27, 1);
        if (hrx[1] !== 8'h01) ufail("BYPASS CMD_CLK|READOUT expected TDO=1");

        // Assert & release nTRST
        jtx[0] = 8'h02; jtx[1] = 8'h20; jtx[2] = 8'h00;
        jtx[3] = 8'h02; jtx[4] = 8'h20; jtx[5] = 8'h20;
        do_jtag_cmd(6, 0);
        if (trst_seen == 0 || ir !== 4'h1) ufail("nTRST did not reset TAP to IDCODE");
        $display("[SIM] 7. BYPASS CMD_CLK|READOUT + nTRST reset OK");

        $display("USB_JTAG SIM PASS");
        $finish(0);
    end

endmodule
