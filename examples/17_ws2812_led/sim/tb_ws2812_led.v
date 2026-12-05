// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for examples/17_ws2812_led. Works on both ARCH=alpha-lite and ARCH=alpha.
// The testbench is a WS2812 controller on uio[0] (T0H 0.4 us, T1H 0.8 us, period 1.25 us) and decodes the signal that the chip
// forwards on uio[1] from the pulse widths. The colour of the chip is checked at its PWM outputs uo_out[5:7].

`default_nettype none
`timescale 1ns/1ps

module tb_ws2812_led;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg din = 1'b0;
    wire dout = uio_oe[1] ? uio_out[1] : 1'b0;
    wire [7:0] uio_in = {6'b000000, dout, din};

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
        forever #8.333 clk = ~clk;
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

    // ---- WS2812 controller
    task ws_bit(input b);
        begin
            din = 1'b1; if (b) #800; else #400;
            din = 1'b0; if (b) #450; else #850;
        end
    endtask
    task ws_byte(input [7:0] v);
        integer k;
        begin for (k = 7; k >= 0; k = k - 1) ws_bit(v[k]); end
    endtask

    // ---- decoder of the forwarded signal
    reg        fbits [0:4095];
    integer    nb = 0, errors = 0;
    real       t_r = 0.0, t_prev_r = 0.0, w, hi0_min = 1e9, hi0_max = 0.0, hi1_min = 1e9, hi1_max = 0.0, per_min = 1e9;
    always @(posedge dout) begin
        if (t_prev_r > 0.0 && $realtime - t_prev_r < 5000.0 && $realtime - t_prev_r < per_min) per_min = $realtime - t_prev_r;
        t_prev_r = $realtime; t_r = $realtime;
    end
    always @(negedge dout) begin
        w = $realtime - t_r;
        if (w < 100.0) begin end     // zero-width event of the testbench when output enable and value change in different delta cycles
        else begin
        if (nb < 4096) fbits[nb] = (w > 600.0);
        nb = nb + 1;
        if (w > 600.0) begin if (w < hi1_min) hi1_min = w; if (w > hi1_max) hi1_max = w; end
        else           begin if (w < hi0_min) hi0_min = w; if (w > hi0_max) hi0_max = w; end
        end
    end
    function [7:0] fbyte(input integer i);
        integer k;
        begin fbyte = 8'h00; for (k = 0; k < 8; k = k + 1) fbyte = {fbyte[6:0], fbits[8 * i + k]}; end
    endfunction

    // duty of an output over four PWM periods (256 counts of 16 clock cycles each)
    task pwm_duty(input integer pin, output real d);
        integer k, hi;
        begin
            hi = 0;
            for (k = 0; k < 16384; k = k + 1) begin @(posedge clk); if (uo_out[pin]) hi = hi + 1; end
            d = hi / 16384.0;
        end
    endtask
    task expect_color(input [7:0] r, input [7:0] g, input [7:0] bl, input [8*32-1:0] what);
        real dr, dg, db;
        begin
            #80000;                  // the PWM takes a new value at the end of its period (68 us)
            pwm_duty(5, dr); pwm_duty(6, dg); pwm_duty(7, db);
            if (dr < r / 256.0 - 0.01 || dr > r / 256.0 + 0.01 || dg < g / 256.0 - 0.01 || dg > g / 256.0 + 0.01 || db < bl / 256.0 - 0.01 || db > bl / 256.0 + 0.01) begin
                errors = errors + 1; $display("FAIL: %0s: duty R %0.3f G %0.3f B %0.3f, expected %0.3f %0.3f %0.3f", what, dr, dg, db, r / 256.0, g / 256.0, bl / 256.0);
            end
        end
    endtask
    task expect_forward(input integer first, input integer nbytes, input [7:0] base, input [7:0] step, input [8*32-1:0] what);
        integer i;
        begin
            if (nb != 8 * nbytes) begin errors = errors + 1; $display("FAIL: %0s: %0d forwarded bits, expected %0d", what, nb, 8 * nbytes); end
            else for (i = 0; i < nbytes; i = i + 1)
                if (fbyte(i) !== (base + step * i) % 256) begin errors = errors + 1; $display("FAIL: %0s: forwarded byte %0d is %02x, expected %02x", what, i, fbyte(i), (base + step * i) % 256); end
        end
    endtask

    reg [1023:0] fw_path;
    reg [7:0] d;
    integer k;
    initial begin
        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite/app.hex";
        #200; rst_n = 1'b1; #200;
        load_hex(fw_path);
        spi_start; spi_byte(8'h04, d); spi_byte(8'h00, d); spi_stop;
        #20000;

        // ---- 1. one pixel: nothing is forwarded, the colour appears after the reset time (G 0x40, R 0x80, B 0xC0)
        nb = 0;
        ws_byte(8'h40); ws_byte(8'h80); ws_byte(8'hC0);
        #60000;
        if (nb != 0) begin errors = errors + 1; $display("FAIL: %0d bits forwarded for a single pixel", nb); end
        expect_color(8'h80, 8'h40, 8'hC0, "single pixel");
        $display("[SIM] 1. single pixel G40 R80 BC0: latched after the reset gap, nothing forwarded");

        // ---- 2. three pixels: the first is ours, two are forwarded with new pulse widths
        nb = 0;
        ws_byte(8'h10); ws_byte(8'h20); ws_byte(8'h30);
        ws_byte(8'h11); ws_byte(8'h22); ws_byte(8'h33); ws_byte(8'h44); ws_byte(8'h55); ws_byte(8'h66);
        #80000;
        if (nb != 48) begin errors = errors + 1; $display("FAIL: %0d bits forwarded, expected 48", nb); end
        else begin
            if (fbyte(0) !== 8'h11 || fbyte(1) !== 8'h22 || fbyte(2) !== 8'h33 || fbyte(3) !== 8'h44 || fbyte(4) !== 8'h55 || fbyte(5) !== 8'h66) begin
                errors = errors + 1; $display("FAIL: forwarded %02x %02x %02x %02x %02x %02x", fbyte(0), fbyte(1), fbyte(2), fbyte(3), fbyte(4), fbyte(5));
            end
        end
        if (hi0_min < 380.0 || hi0_max > 430.0 || hi1_min < 780.0 || hi1_max > 830.0) begin
            errors = errors + 1; $display("FAIL: pulse widths T0H %0.1f..%0.1f ns, T1H %0.1f..%0.1f ns", hi0_min, hi0_max, hi1_min, hi1_max);
        end
        expect_color(8'h20, 8'h10, 8'h30, "three pixels");
        $display("[SIM] 2. three pixels: 6 bytes forwarded; T0H %0.0f..%0.0f ns, T1H %0.0f..%0.0f ns (input 400/800 ns); colour latched", hi0_min, hi0_max, hi1_min, hi1_max);

        // ---- 3. a pause shorter than the reset time does not end the frame
        nb = 0;
        ws_byte(8'hAA); ws_byte(8'hBB); ws_byte(8'hCC);
        #20000;
        ws_byte(8'h01); ws_byte(8'h02); ws_byte(8'h03);
        #80000;
        expect_forward(0, 3, 8'h01, 8'h01, "pause of 20 us");
        expect_color(8'hBB, 8'hAA, 8'hCC, "colour after a pause");
        $display("[SIM] 3. pause of 20 us inside the frame: second pixel forwarded, colour of the first latched at the end");

        // ---- 4. a long chain: 20 pixels
        nb = 0;
        for (k = 0; k < 60; k = k + 1) ws_byte(8'h80 + k[7:0]);
        #80000;
        expect_forward(0, 57, 8'h83, 8'h01, "20 pixels");
        expect_color(8'h81, 8'h80, 8'h82, "colour of the first of 20 pixels");
        $display("[SIM] 4. chain of 20 pixels: 57 bytes forwarded in order, shortest period of a forwarded bit %0.1f ns", per_min);
        if (per_min < 1150.0) begin errors = errors + 1; $display("FAIL: period of forwarded bits %0.1f ns", per_min); end

        if (errors == 0) $display("WS2812_LED SIM PASS");
        else begin $display("WS2812_LED SIM FAIL (%0d errors)", errors); $fatal(1); end
        $finish;
    end

    initial begin
        #40000000;
        $display("FAIL: timeout");
        $fatal(1);
    end

endmodule
