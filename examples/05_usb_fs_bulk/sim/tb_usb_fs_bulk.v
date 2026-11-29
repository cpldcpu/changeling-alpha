// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level USB Full-Speed (12.000 Mbit/s) testbench for Changeling-alpha example 05_usb_fs_bulk.
// Simulates 60.000 MHz external clock with realistic OS enumeration + 64-byte Bulk loopbacks.

`default_nettype none
`timescale 1ns/1ps

module tb_usb_fs_bulk;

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

    // Full-Speed bus pull-up on D+ (uio[0]=1), pull-down on D- (uio[1]=0)
    wire dp_bus = host_usb_oe ? host_dp : (uio_oe[0] ? uio_out[0] : 1'b1);
    wire dm_bus = host_usb_oe ? host_dm : (uio_oe[1] ? uio_out[1] : 1'b0);
    wire [7:0] uio_in = {6'b000000, dm_bus, dp_bus};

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

    // Host Link SPI loader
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
        reg [7:0] dummy;
        begin host_start; host_byte(8'h04, dummy); host_byte(val, dummy); host_stop; end
    endtask
    task host_inject(input [15:0] word);
        reg [7:0] dummy;
        begin host_start; host_byte(8'h06, dummy); host_byte(word[15:8], dummy); host_byte(word[7:0], dummy); host_stop; end
    endtask

    reg [15:0] fw0_mem [0:1023];
    task load_hex0(input [8*256-1:0] path);
        integer idx, nwords;
        reg [7:0] dummy;
        begin
            for (idx = 0; idx < 1024; idx = idx + 1) fw0_mem[idx] = 16'hxxxx;
            $readmemh(path, fw0_mem);
            nwords = 0;
            while (nwords < 1024 && fw0_mem[nwords] !== 16'hxxxx) nwords = nwords + 1;
            $display("[SIM] Loaded Core 0: %0d words (%0d bytes)", nwords, nwords * 2);
            host_start;
            host_byte(8'h02, dummy);
            host_byte(8'h40, dummy);
            host_byte(8'h00, dummy);
            for (idx = 0; idx < nwords; idx = idx + 1) begin
                host_byte(fw0_mem[idx][7:0], dummy);
                host_byte(fw0_mem[idx][15:8], dummy);
            end
            host_stop;
        end
    endtask

    // ------------------------------------------------------------------ Full-Speed USB Host BFM (12 Mbps)
    real devbit = 83.333;
    real ubit   = 83.333;

    reg [7:0] htx [0:79];
    reg [7:0] hrx [0:79];
    reg [7:0] pattern_buf [0:63];
    integer hrn, hones, usb_err = 0;
    real t_eop = 0, ans = 0, ans_min = 999.0, ans_max = 0.0;
    reg hl;

    task ufail(input [8*80-1:0] msg);
        begin
            usb_err = usb_err + 1;
            $display("USB FAIL at %0t: %0s (hrn=%0d rx=%02x %02x %02x %02x pc=%04x oe=%b out=%b)",
                     $time, msg, hrn, hrx[0], hrx[1], hrx[2], hrx[3],
                     user_project.chip.u.cores.core0.pc, uio_oe[1:0], uio_out[1:0]);
            $fatal(1);
        end
    endtask

    task h_bit(input b);
        begin
            if (!b) begin hl = ~hl; hones = 0; end
            else hones = hones + 1;
            // Full-Speed: J is D+=1,D-=0 (hl=1 at idle); K is D+=0,D-=1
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
            for (k = 0; k < 8; k = k + 1) h_bit(k == 7);   // SYNC 0x80
            for (i = 0; i < n; i = i + 1)
                for (k = 0; k < 8; k = k + 1)
                    h_bit(htx[i][k]);
            host_dp = 1'b0; host_dm = 1'b0; #(2.0 * ubit); // 2-bit SE0
            t_eop = $realtime;
            host_dp = 1'b1; host_dm = 1'b0; #(1.0 * ubit); // 1-bit active J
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
                ans = ($realtime - t_eop) / devbit;
                if (ans < ans_min) ans_min = ans;
                if (ans > ans_max) ans_max = ans;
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
                #(4.0 * ubit);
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

    task do_bulk_out(input [6:0] addr, input [7:0] pid, input integer len);
        integer i;
        reg [15:0] c16;
        begin
            send_tok(8'hE1, addr, 4'd1);
            #(3.0 * ubit);
            htx[0] = pid;
            for (i = 0; i < len; i = i + 1) htx[1 + i] = pattern_buf[i];
            c16 = calc_crc16_htx(1, len);
            htx[1 + len] = c16[7:0];
            htx[2 + len] = c16[15:8];
            h_send(len + 3);
            h_recv(16);
            if (hrn !== 1 || hrx[0] !== 8'hD2) ufail("expected ACK on EP1 Bulk OUT");
        end
    endtask

    reg [8*256-1:0] fw0_path;
    integer k, sof_lock;
    real t_sof;

    initial begin
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/EXT60_CDIV1/core0.hex";
        if (!$value$plusargs("ubit=%f", ubit)) ubit = 83.333;
        if (!$value$plusargs("sof_lock=%d", sof_lock)) sof_lock = 0;

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        host_usb_oe = 1'b0; host_dp = 1'b1; host_dm = 1'b0;
        #200; rst_n = 1'b1; #200;

        load_hex0(fw0_path);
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
            $display("[SIM] 0. INT60 SOF lock (%0d frames): trim=%0d trcnt=%0d (err=%0d cyc)",
                     sof_lock,
                     user_project.chip.u.u_clock.ctl.r_trim,
                     user_project.chip.u.u_clock.ctl.trcnt,
                     $signed({1'b0, user_project.chip.u.u_clock.ctl.trcnt}) - 17'sd60000);
        end else begin
            #50000;
        end

        // 1. SOF frames must be ignored cleanly
        send_sof(11'd1);
        send_sof(11'd2);
        $display("[SIM] 1. SOF x2 ignored cleanly");

        // 2. Partial OS-style 8B probe + full 18B GET_DESCRIPTOR(Device)
        do_setup(7'd0, 8'h80, 8'h06, 8'h00, 8'h01, 8'h00, 8'h00, 8'd8, 8'h00);
        do_in(7'd0, 4'd0, 8'h4B, 8);
        if (hrx[8] !== 8'd64) ufail("bad bMaxPacketSize0 in 8B probe");
        do_out_zlp(7'd0);

        do_setup(7'd0, 8'h80, 8'h06, 8'h00, 8'h01, 8'h00, 8'h00, 8'd64, 8'h00);
        do_in(7'd0, 4'd0, 8'h4B, 18);
        if (hrx[9] !== 8'h09 || hrx[10] !== 8'h12 || hrx[11] !== 8'h05 || hrx[12] !== 8'hC0)
            ufail("bad VID:PID");
        do_out_zlp(7'd0);
        $display("[SIM] 2. GET_DESCRIPTOR(Device) 8B + 18B (VID:PID=1209:C005) OK");

        // 3. SET_ADDRESS(5)
        do_setup(7'd0, 8'h00, 8'h05, 8'd5, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00);
        do_in(7'd0, 4'd0, 8'h4B, 0);
        $display("[SIM] 3. SET_ADDRESS(5) OK");

        // 4. Unsupported DEVICE_QUALIFIER -> STALL (0x1E)
        do_setup(7'd5, 8'h80, 8'h06, 8'h00, 8'h06, 8'h00, 8'h00, 8'd10, 8'h00);
        do_in(7'd5, 4'd0, 8'h1E, -1);
        $display("[SIM] 4. GET_DESCRIPTOR(DEVICE_QUALIFIER) -> STALL OK");

        // 5. Partial 9B + full 32B GET_DESCRIPTOR(Config)
        do_setup(7'd5, 8'h80, 8'h06, 8'h00, 8'h02, 8'h00, 8'h00, 8'd9, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 9);
        if (hrx[3] !== 8'd32) ufail("bad wTotalLength in 9B config probe");
        do_out_zlp(7'd5);

        do_setup(7'd5, 8'h80, 8'h06, 8'h00, 8'h02, 8'h00, 8'h00, 8'd64, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 32);
        if (hrx[1 + 27] !== 8'h81 || hrx[1 + 28] !== 8'h02) ufail("bad Bulk IN endpoint desc");
        do_out_zlp(7'd5);
        $display("[SIM] 5. GET_DESCRIPTOR(Config) 9B + 32B Bulk EP1 OK");

        // 6. String descriptors (LangID, Manufacturer, Product, invalid index -> STALL)
        do_setup(7'd5, 8'h80, 8'h06, 8'h00, 8'h03, 8'h00, 8'h00, 8'd64, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 4);
        if (hrx[3] !== 8'h09 || hrx[4] !== 8'h04) ufail("bad LangID");
        do_out_zlp(7'd5);

        do_setup(7'd5, 8'h80, 8'h06, 8'h01, 8'h03, 8'h09, 8'h04, 8'd64, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 22);
        if (hrx[3] !== "C" || hrx[5] !== "h" || hrx[7] !== "a") ufail("bad Manufacturer string");
        do_out_zlp(7'd5);

        do_setup(7'd5, 8'h80, 8'h06, 8'h02, 8'h03, 8'h09, 8'h04, 8'd64, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 34);
        if (hrx[3] !== "F" || hrx[5] !== "S" || hrx[9] !== "B") ufail("bad Product string");
        do_out_zlp(7'd5);

        do_setup(7'd5, 8'h80, 8'h06, 8'h09, 8'h03, 8'h09, 8'h04, 8'd64, 8'h00);
        do_in(7'd5, 4'd0, 8'h1E, -1);
        $display("[SIM] 6. GET_DESCRIPTOR(String 0/1/2 + invalid STALL) OK");

        // 7. GET_STATUS, SET_CONFIGURATION(1), GET_CONFIGURATION, Vendor GET_INFO
        do_setup(7'd5, 8'h80, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'd2, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 2);
        if (hrx[1] !== 8'h00 || hrx[2] !== 8'h00) ufail("bad GET_STATUS");
        do_out_zlp(7'd5);

        do_setup(7'd5, 8'h00, 8'h09, 8'd1, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 0);

        do_setup(7'd5, 8'h80, 8'h08, 8'h00, 8'h00, 8'h00, 8'h00, 8'd1, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 1);
        if (hrx[1] !== 8'h01) ufail("bad GET_CONFIGURATION");
        do_out_zlp(7'd5);

        do_setup(7'd5, 8'hC0, 8'h01, 8'h00, 8'h00, 8'h00, 8'h00, 8'd4, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 4);
        if (hrx[1] !== "F" || hrx[2] !== "S" || hrx[3] !== 8'd1 || hrx[4] !== 8'd0)
            ufail("bad initial GET_INFO");
        do_out_zlp(7'd5);
        $display("[SIM] 7. GET_STATUS / SET_CONFIGURATION(1) / GET_CONFIGURATION / GET_INFO OK");

        // 8. EP1 Bulk IN when empty -> NAK
        do_in(7'd5, 4'd1, 8'h5A, -1);
        $display("[SIM] 8. EP1 Bulk IN empty -> NAK OK");

        // 9. 64-byte Bulk OUT -> IN loopback #1 (DATA0, 0xFFx16 bit-stuffing stress)
        for (k = 0; k < 64; k = k + 1)
            pattern_buf[k] = (k < 16) ? 8'hFF : ((k * 13 + 7) & 8'hFF);
        do_bulk_out(7'd5, 8'hC3, 64);
        #25000;
        do_in(7'd5, 4'd1, 8'hC3, 64);
        for (k = 0; k < 64; k = k + 1)
            if (hrx[1 + k] !== pattern_buf[k]) ufail("Bulk #1 payload mismatch");
        $display("[SIM] 9. EP1 64-byte Bulk OUT -> IN loopback #1 (0xFFx16) OK");

        // 10. SOF + 64-byte Bulk OUT -> IN loopback #2 (DATA1)
        send_sof(11'd3);
        for (k = 0; k < 64; k = k + 1)
            pattern_buf[k] = (k[0] ? 8'h55 : 8'hAA) ^ k[7:0];
        do_bulk_out(7'd5, 8'h4B, 64);
        #25000;
        do_in(7'd5, 4'd1, 8'h4B, 64);
        for (k = 0; k < 64; k = k + 1)
            if (hrx[1 + k] !== pattern_buf[k]) ufail("Bulk #2 payload mismatch");
        $display("[SIM] 10. SOF + EP1 64-byte Bulk OUT -> IN loopback #2 (DATA1) OK");

        // 11. Short 13-byte Bulk + 0-byte Bulk ZLP
        for (k = 0; k < 13; k = k + 1)
            pattern_buf[k] = "A" + k[7:0];
        do_bulk_out(7'd5, 8'hC3, 13);
        #15000;
        do_in(7'd5, 4'd1, 8'hC3, 13);
        for (k = 0; k < 13; k = k + 1)
            if (hrx[1 + k] !== pattern_buf[k]) ufail("Bulk short 13B mismatch");

        do_bulk_out(7'd5, 8'h4B, 0);
        #10000;
        do_in(7'd5, 4'd1, 8'h4B, 0);
        $display("[SIM] 11. Short 13B Bulk + 0B Bulk ZLP loopback OK");

        // 12. GET_INFO confirms 4 completed Bulk packets
        do_setup(7'd5, 8'hC0, 8'h01, 8'h00, 8'h00, 8'h00, 8'h00, 8'd4, 8'h00);
        do_in(7'd5, 4'd0, 8'h4B, 4);
        if (hrx[4] !== 8'd4) ufail("expected rx_pkts == 4 in GET_INFO");
        do_out_zlp(7'd5);
        $display("[SIM] 12. Vendor GET_INFO rx_pkts=4 OK");

        $display("USB_FS_BULK PASS (ubit=%.3f ns, ans_min=%.2f bit, ans_max=%.2f bit)",
                 ubit, ans_min, ans_max);
        $finish(0);
    end

endmodule
