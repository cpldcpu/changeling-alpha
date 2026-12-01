// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// End-to-end pin-level Verilog testbench for examples/01_microwire.
// Exercises Changeling-alpha purely through Tiny Tapeout package pins:
//   - Host Link SPI (ui_in[2:0], uo_out[0]) loads firmware into Code Memory 0
//   - USB Low-Speed host BFM (uio[0]=D+, uio[1]=D-) enumerates and drives Little-Wire requests
//   - WS2812 protocol & timing analyzer monitors uio[2] for exact GRB output and bit timings

`default_nettype none
`timescale 1ns/1ps

module tb_microwire;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    // USB LS Host BFM bus drive
    reg host_usb_oe;
    reg host_dp;
    reg host_dm;

    // Shared bidirectional pins:
    //   uio[0] (D+) and uio[1] (D-) default to USB Low-Speed J idle (D+=0, D-=1) when undriven.
    //   uio[7:2] held high as pulled-up inputs when undriven.
    wire dp_bus = host_usb_oe ? host_dp : (uio_oe[0] ? uio_out[0] : 1'b0);
    wire dm_bus = host_usb_oe ? host_dm : (uio_oe[1] ? uio_out[1] : 1'b1);
    wire [7:0] uio_in = {6'b111111, dm_bus, dp_bus};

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

    // ------------------------------------------------------------------ clock & mode selection
    reg [8*32-1:0] clk_mode;
    reg [8*128-1:0] fw_path;
    real clk_half_ns;

    initial begin
        if (!$value$plusargs("clk_mode=%s", clk_mode)) clk_mode = "EXT12";
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/EXT12/microwire.hex";

        if (clk_mode == "EXT60")
            clk_half_ns = 8.333;    // 60.0 MHz -> divided by 5 to 12.0 MHz
        else
            clk_half_ns = 41.667;   // 12.0 MHz (EXT12 direct / INT36 SPI load clock)

        clk = 1'b0;
        forever #(clk_half_ns) clk = ~clk;
    end

    // ------------------------------------------------------------------ Host Link SPI loader
    localparam integer SPI_HALF = 4;

    task host_start;
        begin
            ui_in[1] = 1'b0; // CS_N low
            repeat (SPI_HALF) @(posedge clk);
        end
    endtask

    task host_stop;
        begin
            repeat (SPI_HALF) @(posedge clk);
            ui_in[1] = 1'b1; // CS_N high
            repeat (4 * SPI_HALF) @(posedge clk);
        end
    endtask

    task host_byte(input [7:0] tx, output [7:0] rx);
        integer k;
        begin
            rx = 8'h00;
            for (k = 7; k >= 0; k = k - 1) begin
                ui_in[2] = tx[k];
                repeat (SPI_HALF) @(posedge clk);
                rx = {rx[6:0], uo_out[0]};
                ui_in[0] = 1'b1; // SCK rising
                repeat (SPI_HALF) @(posedge clk);
                ui_in[0] = 1'b0; // SCK falling
            end
        end
    endtask

    task host_control(input [7:0] val);
        reg [7:0] dummy;
        begin
            host_start;
            host_byte(8'h04, dummy);
            host_byte(val, dummy);
            host_stop;
        end
    endtask

    task host_inject(input [15:0] word);
        reg [7:0] dummy;
        begin
            host_start;
            host_byte(8'h06, dummy);
            host_byte(word[15:8], dummy);
            host_byte(word[7:0], dummy);
            host_stop;
        end
    endtask

    task host_write_word(input [15:0] addr, input [15:0] word);
        reg [7:0] dummy;
        begin
            host_start;
            host_byte(8'h02, dummy);
            host_byte(addr[15:8], dummy);
            host_byte(addr[7:0], dummy);
            host_byte(word[7:0], dummy);
            host_byte(word[15:8], dummy);
            host_stop;
        end
    endtask

    task load_firmware;
        integer fd, nwords, idx;
        reg [15:0] mem [0:1023];
        reg [8*64-1:0] line;
        reg [15:0] w;
        reg [7:0] dummy;
        begin
            fd = $fopen(fw_path, "r");
            if (fd == 0) begin
                $display("FAIL: cannot open firmware %0s", fw_path);
                $fatal(1);
            end
            nwords = 0;
            while ($fscanf(fd, "%h", w) == 1) begin
                mem[nwords] = w;
                nwords = nwords + 1;
            end
            $fclose(fd);

            host_start;
            host_byte(8'h02, dummy);
            host_byte(8'h40, dummy);
            host_byte(8'h00, dummy);
            for (idx = 0; idx < nwords; idx = idx + 1) begin
                host_byte(mem[idx][7:0], dummy);
                host_byte(mem[idx][15:8], dummy);
            end
            host_stop;

            // Touch unused SRAM banks once (deterministic 2-state outputs)
`ifndef CHANGELING_ALPHA_LITE
            host_write_word(16'h4800, 16'h0000);
`endif
            host_write_word(16'h0100, 16'h0000);
            $display("[SIM] Loaded %0d code words (%0d bytes) from %0s", nwords, nwords * 2, fw_path);
        end
    endtask

    // ------------------------------------------------------------------ USB Low-Speed Host BFM
    localparam real USB_BIT_NS = 666.667; // 1.500 Mbit/s

    reg nrzi_last;
    integer stuff_cnt;

    task usb_drive_j(input integer bits);
        begin
            host_usb_oe = 1'b1;
            host_dp = 1'b0;
            host_dm = 1'b1;
            #(bits * USB_BIT_NS);
        end
    endtask

    task usb_drive_se0(input integer bits);
        begin
            host_usb_oe = 1'b1;
            host_dp = 1'b0;
            host_dm = 1'b0;
            #(bits * USB_BIT_NS);
        end
    endtask

    task usb_release_idle;
        begin
            host_usb_oe = 1'b0;
            #(4 * USB_BIT_NS);
        end
    endtask

    task usb_send_nrzi_bit(input b, input enable_stuff);
        begin
            if (!b) nrzi_last = ~nrzi_last;
            host_dp = nrzi_last;
            host_dm = ~nrzi_last;
            #(USB_BIT_NS);
            if (b && enable_stuff) begin
                stuff_cnt = stuff_cnt + 1;
                if (stuff_cnt == 6) begin
                    stuff_cnt = 0;
                    nrzi_last = ~nrzi_last;
                    host_dp = nrzi_last;
                    host_dm = ~nrzi_last;
                    #(USB_BIT_NS);
                end
            end else begin
                stuff_cnt = 0;
            end
        end
    endtask

    task usb_send_raw_byte(input [7:0] v, input enable_stuff);
        integer i;
        begin
            for (i = 0; i < 8; i = i + 1)
                usb_send_nrzi_bit(v[i], enable_stuff);
        end
    endtask

    function [4:0] calc_crc5(input [10:0] d);
        integer i;
        reg [4:0] crc;
        reg fb;
        begin
            crc = 5'h1F;
            for (i = 0; i < 11; i = i + 1) begin
                fb = d[i] ^ crc[0];
                crc = crc >> 1;
                if (fb) crc = crc ^ 5'h14;
            end
            calc_crc5 = ~crc;
        end
    endfunction

    task usb_send_token(input [7:0] pid, input [6:0] addr, input [3:0] endp);
        reg [10:0] payload;
        reg [4:0] crc5;
        begin
            payload = {endp, addr};
            crc5 = calc_crc5(payload);
            host_usb_oe = 1'b1;
            nrzi_last = 1'b0; // starting from J (D+=0)
            stuff_cnt = 0;
            usb_send_raw_byte(8'h80, 1'b0);              // SYNC
            usb_send_raw_byte(pid, 1'b1);
            usb_send_raw_byte(payload[7:0], 1'b1);
            usb_send_raw_byte({crc5, payload[10:8]}, 1'b1);
            usb_drive_se0(2);                            // EOP SE0
            usb_drive_j(1);                              // EOP J
            host_usb_oe = 1'b0;
        end
    endtask

    reg [7:0] tx_buf [0:15];
    task usb_send_data_pkt(input [7:0] pid, input integer nbytes);
        integer i, j;
        reg [15:0] crc16;
        reg fb;
        begin
            crc16 = 16'hFFFF;
            for (i = 0; i < nbytes; i = i + 1) begin
                for (j = 0; j < 8; j = j + 1) begin
                    fb = tx_buf[i][j] ^ crc16[0];
                    crc16 = crc16 >> 1;
                    if (fb) crc16 = crc16 ^ 16'hA001;
                end
            end
            crc16 = ~crc16;

            host_usb_oe = 1'b1;
            nrzi_last = 1'b0;
            stuff_cnt = 0;
            usb_send_raw_byte(8'h80, 1'b0);              // SYNC
            usb_send_raw_byte(pid, 1'b1);
            for (i = 0; i < nbytes; i = i + 1)
                usb_send_raw_byte(tx_buf[i], 1'b1);
            usb_send_raw_byte(crc16[7:0], 1'b1);
            usb_send_raw_byte(crc16[15:8], 1'b1);
            usb_drive_se0(2);
            usb_drive_j(1);
            host_usb_oe = 1'b0;
        end
    endtask

    task usb_send_ack;
        begin
            host_usb_oe = 1'b1;
            nrzi_last = 1'b0;
            stuff_cnt = 0;
            usb_send_raw_byte(8'h80, 1'b0);
            usb_send_raw_byte(8'hD2, 1'b1); // ACK
            usb_drive_se0(2);
            usb_drive_j(1);
            host_usb_oe = 1'b0;
        end
    endtask

    reg [7:0] rx_pkt [0:31];
    integer rx_len;

    task usb_recv_pkt(output integer ok);
        integer w, bit_idx, ones;
        reg prev_dp, cur_dp, dec_bit;
        reg [7:0] cur_byte;
        begin
            ok = 0;
            rx_len = 0;
            // Wait for start of SYNC (D+ rises from 0 to 1 for K) up to 20 us
            w = 0;
            while (dp_bus === 1'b0 && w < 2000) begin
                #10;
                w = w + 1;
            end
            if (dp_bus === 1'b0) begin
                ok = 0;
                disable usb_recv_pkt;
            end

            // Sample midpoint of K0 and verify SYNC = 0x80
            #(USB_BIT_NS * 0.5);
            prev_dp = 1'b0; // prior was J (D+=0)
            for (bit_idx = 0; bit_idx < 8; bit_idx = bit_idx + 1) begin
                cur_dp = dp_bus;
                cur_byte = { (cur_dp == prev_dp), cur_byte[7:1] };
                prev_dp = cur_dp;
                if (bit_idx < 7) #(USB_BIT_NS);
            end
            if (cur_byte !== 8'h80) begin
                $display("FAIL: bad device SYNC %02x at %0t", cur_byte, $time);
                ok = 0;
                disable usb_recv_pkt;
            end

            ones = 0;
            bit_idx = 0;
            #(USB_BIT_NS);
            while (!(dp_bus === 1'b0 && dm_bus === 1'b0) && rx_len < 30) begin
                cur_dp = dp_bus;
                dec_bit = (cur_dp == prev_dp);
                prev_dp = cur_dp;
                if (ones == 6) begin
                    if (dec_bit !== 1'b0) begin
                        $display("FAIL: bit-stuff violation from device");
                        ok = 0;
                        disable usb_recv_pkt;
                    end
                    ones = 0;
                end else begin
                    cur_byte = {dec_bit, cur_byte[7:1]};
                    bit_idx = bit_idx + 1;
                    if (bit_idx == 8) begin
                        rx_pkt[rx_len] = cur_byte;
                        rx_len = rx_len + 1;
                        bit_idx = 0;
                    end
                    ones = dec_bit ? (ones + 1) : 0;
                end
                #(USB_BIT_NS);
            end

            // Wait past 2-bit SE0 + 1-bit J
            #(USB_BIT_NS * 3.0);
            ok = (rx_len >= 1);
        end
    endtask

    // Execute a USB Control IN transfer and copy payload bytes into ctrl_data[0..ctrl_len-1]
    reg [7:0] ctrl_data [0:63];
    integer ctrl_len;

    task usb_ctrl_in(
        input [6:0] addr,
        input [7:0] bmReq, input [7:0] bReq,
        input [15:0] wVal, input [15:0] wIdx, input [15:0] wLen
    );
        integer ok, tries, i;
        reg [7:0] exp_pid;
        begin
            tx_buf[0] = bmReq;
            tx_buf[1] = bReq;
            tx_buf[2] = wVal[7:0];
            tx_buf[3] = wVal[15:8];
            tx_buf[4] = wIdx[7:0];
            tx_buf[5] = wIdx[15:8];
            tx_buf[6] = wLen[7:0];
            tx_buf[7] = wLen[15:8];

            usb_send_token(8'h2D, addr, 4'd0); // SETUP
            #(USB_BIT_NS * 2.0);
            usb_send_data_pkt(8'hC3, 8);      // DATA0
            usb_recv_pkt(ok);
            if (!ok || rx_pkt[0] !== 8'hD2) begin
                $display("FAIL: SETUP ACK missing (ok=%0d pid=%02x) uio_oe=%02x dp=%b dm=%b",
                         ok, rx_pkt[0], uio_oe, dp_bus, dm_bus);
                $fatal(1);
            end

            ctrl_len = 0;
            exp_pid = 8'h4B; // DATA1 first
            while (ctrl_len < wLen) begin
                tries = 0;
                ok = 0;
                while (!ok && tries < 10) begin
                    #(USB_BIT_NS * 12.0);
                    usb_send_token(8'h69, addr, 4'd0); // IN
                    usb_recv_pkt(ok);
                    if (ok && rx_pkt[0] === 8'h5A) begin // NAK
                        ok = 0;
                        tries = tries + 1;
                    end else if (!ok || rx_pkt[0] !== exp_pid) begin
                        $display("FAIL: unexpected IN PID %02x (expected %02x)", rx_pkt[0], exp_pid);
                        $fatal(1);
                    end
                end
                if (!ok) begin
                    $display("FAIL: IN timeout/NAK limit");
                    $fatal(1);
                end
                #(USB_BIT_NS * 2.0);
                usb_send_ack;
                for (i = 1; i < rx_len - 2; i = i + 1) begin
                    ctrl_data[ctrl_len] = rx_pkt[i];
                    ctrl_len = ctrl_len + 1;
                end
                exp_pid = (exp_pid == 8'h4B) ? 8'hC3 : 8'h4B;
                if ((rx_len - 3) < 8)
                    tries = 999; // short packet terminates transfer
                if (tries == 999)
                    wLen = ctrl_len; // break cleanly
            end

            // Status stage OUT (DATA1 ZLP)
            #(USB_BIT_NS * 16.0);
            usb_send_token(8'hE1, addr, 4'd0); // OUT
            #(USB_BIT_NS * 2.0);
            usb_send_data_pkt(8'h4B, 0);      // DATA1 ZLP
            usb_recv_pkt(ok);
            if (!ok || rx_pkt[0] !== 8'hD2) begin
                $display("FAIL: Status OUT ACK missing");
                $fatal(1);
            end
            #(USB_BIT_NS * 16.0);
        end
    endtask

    task usb_ctrl_out(
        input [6:0] addr,
        input [7:0] bmReq, input [7:0] bReq,
        input [15:0] wVal, input [15:0] wIdx, input [15:0] wLen
    );
        integer ok, tries;
        begin
            tx_buf[0] = bmReq;
            tx_buf[1] = bReq;
            tx_buf[2] = wVal[7:0];
            tx_buf[3] = wVal[15:8];
            tx_buf[4] = wIdx[7:0];
            tx_buf[5] = wIdx[15:8];
            tx_buf[6] = wLen[7:0];
            tx_buf[7] = wLen[15:8];

            usb_send_token(8'h2D, addr, 4'd0); // SETUP
            #(USB_BIT_NS * 2.0);
            usb_send_data_pkt(8'hC3, 8);      // DATA0
            usb_recv_pkt(ok);
            if (!ok || rx_pkt[0] !== 8'hD2) begin
                $display("FAIL: ctrl_out SETUP ACK missing");
                $fatal(1);
            end

            // Status stage IN (DATA1 ZLP)
            ok = 0;
            tries = 0;
            while (!ok && tries < 10) begin
                #(USB_BIT_NS * 16.0);
                usb_send_token(8'h69, addr, 4'd0); // IN
                usb_recv_pkt(ok);
                if (ok && rx_pkt[0] === 8'h5A) begin
                    ok = 0;
                    tries = tries + 1;
                end else if (!ok || rx_pkt[0] !== 8'h4B || rx_len !== 3) begin
                    $display("FAIL: ctrl_out Status IN bad reply (ok=%0d pid=%02x len=%0d)", ok, rx_pkt[0], rx_len);
                    $fatal(1);
                end
            end
            if (!ok) begin
                $display("FAIL: ctrl_out Status IN timeout");
                $fatal(1);
            end
            #(USB_BIT_NS * 2.0);
            usb_send_ack;
            #(USB_BIT_NS * 16.0);
        end
    endtask

    // ------------------------------------------------------------------ WS2812 Decoder & Timing Checker (uio[2])
    reg [7:0] ws_rx [0:63];
    integer ws_rx_cnt;
    integer ws_resets;
    reg ws_timing_err;

    wire ws_line = (uio_oe[2] === 1'b1) ? uio_out[2] : 1'b0;
    realtime t_rise, t_fall, t_prev_rise;
    reg [7:0] ws_shift;
    integer ws_bit;

    initial begin
        ws_rx_cnt = 0;
        ws_resets = 0;
        ws_timing_err = 1'b0;
        t_prev_rise = 0.0;
        ws_bit = 0;
    end

    always @(posedge ws_line) begin
        t_rise = $realtime;
        if (t_prev_rise > 0.0) begin
            if ((t_rise - t_prev_rise) >= 50000.0) begin
                ws_resets = ws_resets + 1;
                ws_bit = 0;
            end else if ((t_rise - t_prev_rise) < 1100.0 || (t_rise - t_prev_rise) > 1400.0) begin
                $display("FAIL: WS2812 period out of spec: %0.1f ns at %0t", t_rise - t_prev_rise, $time);
                ws_timing_err = 1'b1;
            end
        end
        t_prev_rise = t_rise;
    end

    always @(negedge ws_line) begin
        t_fall = $realtime;
        if (t_rise > 0.0) begin
            if ((t_fall - t_rise) >= 250.0 && (t_fall - t_rise) <= 550.0) begin
                ws_shift = {ws_shift[6:0], 1'b0};
            end else if ((t_fall - t_rise) >= 620.0 && (t_fall - t_rise) <= 950.0) begin
                ws_shift = {ws_shift[6:0], 1'b1};
            end else begin
                $display("FAIL: WS2812 high pulse out of spec: %0.1f ns at %0t", t_fall - t_rise, $time);
                ws_timing_err = 1'b1;
            end
            ws_bit = ws_bit + 1;
            if (ws_bit == 8) begin
                ws_rx[ws_rx_cnt] = ws_shift;
                ws_rx_cnt = ws_rx_cnt + 1;
                ws_bit = 0;
            end
        end
    end

    // ------------------------------------------------------------------ Main Test Sequence
    integer k, ka_count;
    integer vid, pid, rev;

    initial begin
        if (!$value$plusargs("ka=%d", ka_count)) ka_count = 24;
        ena = 1'b1;
        rst_n = 1'b0;
        ui_in = 8'b00000010; // CS_N = 1, strap = 0
        host_usb_oe = 1'b0;
        host_dp = 1'b0;
        host_dm = 1'b1;

        #200;
        rst_n = 1'b1;
        #200;

        load_firmware;

        // Seed AVR regs & release Core 0 while keeping Core 1 halted (bit 1 = 1)
        host_control(8'h01); // release reset while halting Core 0
        #200;
        for (k = 0; k < 16; k = k + 1)
            host_inject(16'hE50A | ((k & 15) << 4));
        host_control(8'h80); // back to reset cleanly
        #200;
        host_control(8'h02); // run Core 0, halt Core 1

        if (clk_mode == "INT36") begin
            // Allow ring oscillator startup, then issue 1.000 ms USB LS Keep-Alives
            #250000;
            $display("[SIM] Sending %0d x 1 ms USB Keep-Alives for INT36 trim lock...", ka_count);
            for (k = 0; k < ka_count; k = k + 1) begin
                usb_drive_se0(2);
                usb_release_idle;
                #(1000000.0 - 6.0 * USB_BIT_NS);
            end
        end else begin
            // Wait for crt0 + clock/line cell init
            #250000;
        end

        // 1. Standard USB Low-Speed Enumeration
        $display("[SIM] USB Enumeration: GET_DESCRIPTOR(DEVICE, 8)");
        usb_ctrl_in(7'd0, 8'h80, 8'h06, 16'h0100, 16'h0000, 16'd8);
        if (ctrl_len !== 8 || ctrl_data[0] !== 8'h12 || ctrl_data[7] !== 8'h08) begin
            $display("FAIL: bad DEVICE(8) descriptor");
            $fatal(1);
        end

        $display("[SIM] USB Enumeration: SET_ADDRESS(5)");
        usb_ctrl_out(7'd0, 8'h00, 8'h05, 16'h0005, 16'h0000, 16'd0);

        $display("[SIM] USB Enumeration: GET_DESCRIPTOR(DEVICE, 18) @ addr 5");
        usb_ctrl_in(7'd5, 8'h80, 8'h06, 16'h0100, 16'h0000, 16'd18);
        vid = ctrl_data[8] | (ctrl_data[9] << 8);
        pid = ctrl_data[10] | (ctrl_data[11] << 8);
        rev = ctrl_data[12] | (ctrl_data[13] << 8);
        if (ctrl_len !== 18 || vid !== 16'h1781 || pid !== 16'h0C9F || rev !== 16'h0012) begin
            $display("FAIL: unexpected IDs VID=%04x PID=%04x REV=%04x len=%0d", vid, pid, rev, ctrl_len);
            $fatal(1);
        end

        $display("[SIM] USB Enumeration: GET_DESCRIPTOR(CONFIG, 9 / 18)");
        usb_ctrl_in(7'd5, 8'h80, 8'h06, 16'h0200, 16'h0000, 16'd9);
        if (ctrl_len !== 9 || ctrl_data[2] !== 8'h12) begin
            $display("FAIL: bad CONFIG(9)");
            $fatal(1);
        end
        usb_ctrl_in(7'd5, 8'h80, 8'h06, 16'h0200, 16'h0000, 16'd18);
        if (ctrl_len !== 18 || ctrl_data[14] !== 8'hFF) begin
            $display("FAIL: bad CONFIG(18)");
            $fatal(1);
        end

        usb_ctrl_out(7'd5, 8'h00, 8'h09, 16'h0001, 16'h0000, 16'd0); // SET_CONFIGURATION(1)

        // 2. Little-Wire Version Request (bRequest == 34 -> 0x12)
        $display("[SIM] Little-Wire query version (bRequest=34)");
        usb_ctrl_in(7'd5, 8'hC0, 8'd34, 16'h0000, 16'h0000, 16'd1);
        if (ctrl_len !== 1 || ctrl_data[0] !== 8'h12) begin
            $display("FAIL: Little-Wire version mismatch: %02x", ctrl_data[0]);
            $fatal(1);
        end

        // 3. Little-Wire WS2812 immediate 1-pixel write (pin=0 -> uio[2], G=0x5A, R=0xA5, B=0x3C)
        $display("[SIM] Little-Wire WS2812 single pixel write (G=5A R=A5 B=3C)");
        usb_ctrl_out(7'd5, 8'h40, 8'd54, {8'h5A, 8'h30}, {8'h3C, 8'hA5}, 16'd0);
        #120000; // Wait >30 us frame + >50 us WS2812 reset latch
        if (ws_rx_cnt !== 3 || ws_rx[0] !== 8'h5A || ws_rx[1] !== 8'hA5 || ws_rx[2] !== 8'h3C) begin
            $display("FAIL: Pixel 0 mismatch: cnt=%0d bytes=%02x %02x %02x",
                     ws_rx_cnt, ws_rx[0], ws_rx[1], ws_rx[2]);
            $fatal(1);
        end

        // 4. Little-Wire WS2812 3-pixel preload + flush
        // Pixel 0: G=0x11 R=0x22 B=0x33
        // Pixel 1: G=0x80 R=0x01 B=0xFF
        // Pixel 2: G=0x00 R=0xC0 B=0x0F (preload+flush)
        $display("[SIM] Little-Wire WS2812 3-pixel preload + flush");
        usb_ctrl_out(7'd5, 8'h40, 8'd54, {8'h11, 8'h20}, {8'h33, 8'h22}, 16'd0);
        usb_ctrl_out(7'd5, 8'h40, 8'd54, {8'h80, 8'h20}, {8'hFF, 8'h01}, 16'd0);
        usb_ctrl_out(7'd5, 8'h40, 8'd54, {8'h00, 8'h30}, {8'h0F, 8'hC0}, 16'd0);
        #200000;

        if (ws_rx_cnt !== 12 ||
            ws_rx[3]  !== 8'h11 || ws_rx[4]  !== 8'h22 || ws_rx[5]  !== 8'h33 ||
            ws_rx[6]  !== 8'h80 || ws_rx[7]  !== 8'h01 || ws_rx[8]  !== 8'hFF ||
            ws_rx[9]  !== 8'h00 || ws_rx[10] !== 8'hC0 || ws_rx[11] !== 8'h0F) begin
            $display("FAIL: 3-pixel flush mismatch (cnt=%0d)", ws_rx_cnt);
            $fatal(1);
        end

        if (ws_timing_err || ws_resets < 1) begin
            $display("FAIL: WS2812 timing error (err=%0d, resets=%0d)", ws_timing_err, ws_resets);
            $fatal(1);
        end

        $display("UWIRE SIM PASS (mode=%0s, rx_bytes=%0d, resets=%0d)", clk_mode, ws_rx_cnt, ws_resets);
        $finish(0);
    end

endmodule
