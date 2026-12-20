// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for examples/21_dmx512_fixture. Works on both ARCH=alpha-lite and ARCH=alpha.
// Tests:
//   1. Short 45 us low glitch pulse is ignored (not a DMX512 Break).
//   2. Non-zero Start Code (0xCC) frame is ignored.
//   3. Short 24-slot frame with DIP=0 (base=1): slots 1..3 = [180, 90, 45].
//   4. Full 512-slot frame with DIP=3 (base=25): slots 25..27 = [255, 128, 32].

`default_nettype none
`timescale 1ns/1ps

module tb_dmx512_fixture;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg dmx_tx = 1'b1;
    wire [7:0] uio_in = {7'b0000000, dmx_tx};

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

    // ---- DMX512 250 kbaud 8N2 transmitter
    localparam integer DMX_BIT = 4000; // 4.0 us/bit

    task dmx_byte(input [7:0] b);
        integer k;
        begin
            dmx_tx = 1'b0; #(DMX_BIT);          // start bit
            for (k = 0; k < 8; k = k + 1) begin
                dmx_tx = b[k];
                #(DMX_BIT);
            end
            dmx_tx = 1'b1; #(2 * DMX_BIT);      // 2 stop bits
        end
    endtask

    task dmx_break_mab(input integer break_ns, input integer mab_ns);
        begin
            dmx_tx = 1'b0; #(break_ns);
            dmx_tx = 1'b1; #(mab_ns);
        end
    endtask

    task check_pwm(input integer exp0, input integer exp1, input integer exp2, input integer tol);
        integer h0, h1, h2, tot;
        integer d0, d1, d2;
        begin
            #90000;
            h0 = 0; h1 = 0; h2 = 0; tot = 0;
            repeat (16320) begin // 4 full PWM periods @ 60 MHz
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
    reg [7:0] d;
    reg led_prev;
    integer s;

    initial begin
        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010; dmx_tx = 1'b1;
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite/app.hex";
        #200; rst_n = 1'b1; #200;
        load_hex(fw_path);
        spi_start; spi_byte(8'h04, d); spi_byte(8'h00, d); spi_stop;
        #20000;

        // ---- 1. Short 45 us low glitch pulse ignored
        led_prev = uo_out[3];
        dmx_break_mab(45000, 12000);
        dmx_byte(8'h00);
        dmx_byte(8'd255);
        dmx_byte(8'd255);
        dmx_byte(8'd255);
        #20000;
        if (uo_out[3] !== led_prev) begin
            $display("FAIL: 45 us glitch pulse triggered frame");
            $fatal(1);
        end
        check_pwm(0, 0, 0, 1);
        $display("[SIM] 1. 45 us glitch pulse ignored OK");

        // ---- 2. Non-zero Start Code (0xCC) ignored
        dmx_break_mab(100000, 12000);
        dmx_byte(8'hCC);
        dmx_byte(8'd255);
        dmx_byte(8'd255);
        dmx_byte(8'd255);
        #20000;
        if (uo_out[3] !== led_prev) begin
            $display("FAIL: non-zero start code 0xCC triggered frame");
            $fatal(1);
        end
        check_pwm(0, 0, 0, 1);
        $display("[SIM] 2. Non-zero Start Code (0xCC) ignored OK");

        // ---- 3. Short 24-slot frame, DIP=0 (base=1): [180, 90, 45]
        ui_in[7:5] = 3'b000;
        led_prev = uo_out[3];
        dmx_break_mab(100000, 12000);
        dmx_byte(8'h00);
        dmx_byte(8'd180);
        dmx_byte(8'd90);
        dmx_byte(8'd45);
        for (s = 4; s <= 24; s = s + 1) begin
            dmx_byte(s[7:0]);
        end
        #20000;
        if (uo_out[3] === led_prev) begin
            $display("FAIL: ACT_LED did not toggle on 24-slot frame");
            $fatal(1);
        end
        check_pwm(180, 90, 45, 2);
        $display("[SIM] 3. Short 24-slot frame (base=1) OK");

        // ---- 4. Full 512-slot frame, DIP=3 (base=25): slots 25..27 = [255, 128, 32]
        ui_in[7:5] = 3'b011;
        led_prev = uo_out[3];
        dmx_break_mab(100000, 12000);
        dmx_byte(8'h00);
        for (s = 1; s <= 512; s = s + 1) begin
            if (s == 25)      dmx_byte(8'd255);
            else if (s == 26) dmx_byte(8'd128);
            else if (s == 27) dmx_byte(8'd32);
            else              dmx_byte(8'h55);
        end
        #20000;
        if (uo_out[3] === led_prev) begin
            $display("FAIL: ACT_LED did not toggle on 512-slot frame");
            $fatal(1);
        end
        check_pwm(255, 128, 32, 2);
        $display("[SIM] 4. Full 512-slot frame (base=25) OK");

        $display("DMX512_FIXTURE SIM PASS (glitch reject, non-zero SC reject, 24-slot + 512-slot frames)");
        $finish;
    end

endmodule
