// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for examples/20_lin_slave. Works on both ARCH=alpha-lite and ARCH=alpha.
// Models a wired-AND LIN bus driven by a master and the DUT's LC_T0 output.
// Tests:
//   1. 19,200 bps write ID 0x10 [200, 100, 50] -> PWM0..2 duty cycles + ACT_LED toggle.
//   2. 19,200 bps read  ID 0x11 with ui_in[7:5]=3'b101 -> reply [5, 1, csum].
//   3. Bad PID parity and bad checksum frames are ignored.
//   4. 9,600 bps +8% (10,368 bps) write ID 0x10 [64, 192, 255] and read ID 0x11 with 3'b011.

`default_nettype none
`timescale 1ns/1ps

module tb_lin_slave;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg master_tx = 1'b1;
    wire slave_tx = (uio_oe[0] === 1'b1) ? uio_out[0] : 1'b1;
    wire lin_bus  = master_tx & slave_tx;
    wire [7:0] uio_in = {6'b000000, lin_bus, 1'b1};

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

    initial begin
        clk = 1'b0;
        forever #8.333 clk = ~clk; // 60 MHz
    end

    // ---- Host Link SPI loader
    localparam integer SPI_HALF = 4;
    task spi_start; begin ui_in[1] = 1'b0; repeat (SPI_HALF) @(posedge clk); end endtask
    task spi_stop;  begin repeat (SPI_HALF) @(posedge clk); ui_in[1] = 1'b1; repeat (4 * SPI_HALF) @(posedge clk); end endtask
    task spi_byte(input [7:0] tx, output [7:0] rx);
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

    reg [15:0] fw_mem [0:1023];
    task load_hex(input [8*256-1:0] path);
        integer idx, nwords;
        reg [7:0] d;
        begin
            for (idx = 0; idx < 1024; idx = idx + 1) fw_mem[idx] = 16'hxxxx;
            $readmemh(path, fw_mem);
            nwords = 0;
            while (nwords < 1024 && fw_mem[nwords] !== 16'hxxxx) nwords = nwords + 1;
            $display("[SIM] Loaded firmware: %0d words (%0d bytes)", nwords, nwords * 2);
            spi_start;
            spi_byte(8'h02, d); spi_byte(8'h40, d); spi_byte(8'h00, d);
            for (idx = 0; idx < nwords; idx = idx + 1) begin
                spi_byte(fw_mem[idx][7:0], d);
                spi_byte(fw_mem[idx][15:8], d);
            end
            spi_stop;
        end
    endtask

    // ---- LIN helpers
    function [7:0] lin_pid(input [5:0] id);
        reg p0, p1;
        begin
            p0 = id[0] ^ id[1] ^ id[2] ^ id[4];
            p1 = ~(id[1] ^ id[3] ^ id[4] ^ id[5]);
            lin_pid = {p1, p0, id};
        end
    endfunction

    function [7:0] csum_add(input [7:0] sum, input [7:0] b);
        reg [8:0] s;
        begin
            s = {1'b0, sum} + {1'b0, b};
            if (s >= 9'd256) s = s - 9'd255;
            csum_add = s[7:0];
        end
    endfunction

    task lin_tx_byte_nospace(input real bit_ns, input [7:0] b);
        integer k;
        begin
            master_tx = 1'b0; #(bit_ns);
            for (k = 0; k < 8; k = k + 1) begin
                master_tx = b[k];
                #(bit_ns);
            end
            master_tx = 1'b1; #(bit_ns);
        end
    endtask

    task lin_tx_byte(input real bit_ns, input [7:0] b);
        begin
            lin_tx_byte_nospace(bit_ns, b);
            #(bit_ns); // 1-bit inter-byte space
        end
    endtask

    task lin_break_sync(input real bit_ns, input [7:0] pid);
        begin
            master_tx = 1'b0;
            #(13.0 * bit_ns);       // 13-bit dominant break
            master_tx = 1'b1;
            #(2.0 * bit_ns);        // 2-bit break delimiter
            lin_tx_byte(bit_ns, 8'h55);
            lin_tx_byte_nospace(bit_ns, pid);
        end
    endtask

    task lin_rx_byte(input real bit_ns, output [7:0] b, output ok);
        integer k;
        realtime t_end;
        begin
            b = 8'h00;
            ok = 1'b0;
            t_end = $realtime + 12.0 * bit_ns;
            while (lin_bus !== 1'b0 && $realtime < t_end) @(posedge clk);
            if (lin_bus !== 1'b0) begin
                $display("FAIL: timeout waiting for LIN slave start bit");
                $fatal(1);
            end
            #(1.5 * bit_ns);
            for (k = 0; k < 8; k = k + 1) begin
                b[k] = lin_bus;
                #(bit_ns);
            end
            ok = (lin_bus === 1'b1);
            #(0.5 * bit_ns);
        end
    endtask

    // Measure PWM duty cycles on uo_out[5:7] over 2 full PWM periods (2 * 68 us = 136 us).
    task check_pwm(input integer exp0, input integer exp1, input integer exp2, input integer tol);
        integer h0, h1, h2, tot;
        integer d0, d1, d2;
        begin
            // Wait > 1 PWM period (68 us) so double-buffered registers latch.
            #90000;
            h0 = 0; h1 = 0; h2 = 0; tot = 0;
            repeat (16320) begin // 2 * 255 * 16 = 8160 ticks @ 60 MHz? Wait: 255*16 = 4080, 4*4080 = 16320 (4 full periods)
                @(posedge clk);
                if (uo_out[5] === 1'b1) h0 = h0 + 1;
                if (uo_out[6] === 1'b1) h1 = h1 + 1;
                if (uo_out[7] === 1'b1) h2 = h2 + 1;
                tot = tot + 1;
            end
            d0 = (h0 * 255 + tot / 2) / tot;
            d1 = (h1 * 255 + tot / 2) / tot;
            d2 = (h2 * 255 + tot / 2) / tot;
            $display("[SIM] PWM measured: [%0d, %0d, %0d] (expected [%0d, %0d, %0d])", d0, d1, d2, exp0, exp1, exp2);
            if ((d0 < exp0 - tol || d0 > exp0 + tol) ||
                (d1 < exp1 - tol || d1 > exp1 + tol) ||
                (d2 < exp2 - tol || d2 > exp2 + tol)) begin
                $display("FAIL: PWM duty mismatch");
                $fatal(1);
            end
        end
    endtask

    reg [1023:0] fw_path;
    reg [7:0] d, pid, cs, r0, r1, r2, exp_cs;
    reg ok0, ok1, ok2, led_prev;
    real b19, b10;

    initial begin
        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010; master_tx = 1'b1;
        b19 = 1e9 / 19200.0;
        b10 = 1e9 / 10368.0; // 9,600 bps +8%
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite/app.hex";
        #200; rst_n = 1'b1; #200;
        load_hex(fw_path);
        spi_start; spi_byte(8'h04, d); spi_byte(8'h00, d); spi_stop;
        #20000;

        // ---- 1. 19,200 bps write ID 0x10 [200, 100, 50]
        led_prev = uo_out[3];
        pid = lin_pid(6'h10);
        cs = csum_add(csum_add(csum_add(pid, 8'd200), 8'd100), 8'd50);
        cs = ~cs;
        lin_break_sync(b19, pid);
        lin_tx_byte(b19, 8'd200);
        lin_tx_byte(b19, 8'd100);
        lin_tx_byte(b19, 8'd50);
        lin_tx_byte(b19, cs);
        #20000;
        if (uo_out[3] === led_prev) begin
            $display("FAIL: ACT_LED did not toggle on frame 1");
            $fatal(1);
        end
        check_pwm(200, 100, 50, 2);
        $display("[SIM] 1. 19200 bps write ID 0x10 OK");

        // ---- 2. 19,200 bps read ID 0x11 with ui_in[7:5] = 3'b101
        ui_in[7:5] = 3'b101;
        led_prev = uo_out[3];
        pid = lin_pid(6'h11);
        lin_break_sync(b19, pid);
        lin_rx_byte(b19, r0, ok0);
        lin_rx_byte(b19, r1, ok1);
        lin_rx_byte(b19, r2, ok2);
        exp_cs = ~csum_add(csum_add(pid, 8'd5), 8'd1);
        $display("[SIM] 2. 19200 bps read reply: [%0d, %0d, 0x%02h] (ok=%b%b%b, exp_cs=0x%02h)",
                 r0, r1, r2, ok0, ok1, ok2, exp_cs);
        if (!ok0 || !ok1 || !ok2 || r0 !== 8'd5 || r1 !== 8'd1 || r2 !== exp_cs) begin
            $display("FAIL: 19200 bps read mismatch");
            $fatal(1);
        end
        if (uo_out[3] === led_prev) begin
            $display("FAIL: ACT_LED did not toggle on read frame");
            $fatal(1);
        end

        // ---- 3a. Bad PID parity ignored
        #(4.0 * b19);
        led_prev = uo_out[3];
        pid = lin_pid(6'h10) ^ 8'h80;
        cs = ~(csum_add(csum_add(csum_add(pid, 8'd10), 8'd20), 8'd30));
        lin_break_sync(b19, pid);
        lin_tx_byte(b19, 8'd10);
        lin_tx_byte(b19, 8'd20);
        lin_tx_byte(b19, 8'd30);
        lin_tx_byte(b19, cs);
        #20000;
        if (uo_out[3] !== led_prev) begin
            $display("FAIL: bad PID frame was not ignored");
            $fatal(1);
        end

        // ---- 3b. Bad checksum ignored
        #(4.0 * b19);
        pid = lin_pid(6'h10);
        cs = (~(csum_add(csum_add(csum_add(pid, 8'd10), 8'd20), 8'd30))) ^ 8'h01;
        lin_break_sync(b19, pid);
        lin_tx_byte(b19, 8'd10);
        lin_tx_byte(b19, 8'd20);
        lin_tx_byte(b19, 8'd30);
        lin_tx_byte(b19, cs);
        #20000;
        if (uo_out[3] !== led_prev) begin
            $display("FAIL: bad checksum frame was not ignored");
            $fatal(1);
        end
        check_pwm(200, 100, 50, 2);
        $display("[SIM] 3. Bad PID parity and bad checksum ignored OK");

        // ---- 4a. 9,600 bps +8% (10,368 bps) write ID 0x10 [64, 192, 255]
        #(4.0 * b10);
        led_prev = uo_out[3];
        pid = lin_pid(6'h10);
        cs = ~(csum_add(csum_add(csum_add(pid, 8'd64), 8'd192), 8'd255));
        lin_break_sync(b10, pid);
        lin_tx_byte(b10, 8'd64);
        lin_tx_byte(b10, 8'd192);
        lin_tx_byte(b10, 8'd255);
        lin_tx_byte(b10, cs);
        #20000;
        if (uo_out[3] === led_prev) begin
            $display("FAIL: ACT_LED did not toggle on 10368 bps write");
            $fatal(1);
        end
        check_pwm(64, 192, 255, 2);

        // ---- 4b. 9,600 bps +8% read ID 0x11 with ui_in[7:5] = 3'b011
        ui_in[7:5] = 3'b011;
        pid = lin_pid(6'h11);
        lin_break_sync(b10, pid);
        lin_rx_byte(b10, r0, ok0);
        lin_rx_byte(b10, r1, ok1);
        lin_rx_byte(b10, r2, ok2);
        exp_cs = ~csum_add(csum_add(pid, 8'd3), 8'd2);
        $display("[SIM] 4. 10368 bps read reply: [%0d, %0d, 0x%02h] (ok=%b%b%b, exp_cs=0x%02h)",
                 r0, r1, r2, ok0, ok1, ok2, exp_cs);
        if (!ok0 || !ok1 || !ok2 || r0 !== 8'd3 || r1 !== 8'd2 || r2 !== exp_cs) begin
            $display("FAIL: 10368 bps read mismatch");
            $fatal(1);
        end

        $display("LIN_SLAVE SIM PASS (19200bps + 10368bps auto-baud, PWM, HDX reply, PID/csum reject)");
        $finish;
    end

endmodule
