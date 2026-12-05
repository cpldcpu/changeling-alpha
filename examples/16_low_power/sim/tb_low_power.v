// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for examples/16_low_power (stop mode). Works on both ARCH=alpha-lite and ARCH=alpha.
// Firmware built with SIM_FAST: wake every 5 periods of the relaxation oscillator (about 50.7 us).
// Checks: the system clock really stops between the wakes (edges of the gated clock inside the chip against the clock input),
// the timer period, the clock that is running during a wake, wake by the button (latency), no wake by a pin outside PCMSK,
// restart of the clock by a host link access while stopped, and that the stop continues after it.

`default_nettype none
`timescale 1ns/1ps

module tb_low_power;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;
    reg btn = 1'b0, other = 1'b0;
    wire [7:0] uio_in = {6'b000000, other, btn};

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

    // ---- clock monitors: input clock against the gated system clock inside the chip
    wire sys_clk = user_project.chip.u.clk;
    integer n_ext = 0, n_sys = 0;
    always @(posedge clk) n_ext = n_ext + 1;
    always @(posedge sys_clk) n_sys = n_sys + 1;

    // gaps of the system clock longer than 5 us
    integer n_gap = 0;
    real t_sys = 0.0, gap_min = 1e12, gap_max = 0.0, last_gap = 0.0, t_gap_end = 0.0;
    always @(posedge sys_clk) begin
        if (t_sys > 0.0 && $realtime - t_sys > 5000.0) begin
            n_gap = n_gap + 1; last_gap = $realtime - t_sys; t_gap_end = $realtime;
            if (last_gap < gap_min) gap_min = last_gap;
            if (last_gap > gap_max) gap_max = last_gap;
        end
        t_sys = $realtime;
    end

    // wake pulses (uo_out[3]) and awake pin (uo_out[4])
    integer n_pulse = 0;
    real t_pulse [0:255];
    real t_awake_rise = 0.0;
    always @(posedge uo_out[3]) begin t_pulse[n_pulse & 255] = $realtime; n_pulse = n_pulse + 1; end
    always @(posedge uo_out[4]) t_awake_rise = $realtime;

    // ---- Host Link SPI loader & mailbox reader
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

    task mbx_expect(input [8*48-1:0] exp_line, input integer exp_len);
        reg [8*48-1:0] buf_line;
        integer len, tmo;
        reg [7:0] b0, b1;
        reg done;
        begin
            buf_line = {48{8'h00}};
            len = 0; tmo = 0; done = 1'b0;
            while (!done && tmo < 3000) begin
                spi_start; spi_byte(8'h08, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1); spi_stop;
                if (b0[6] == 1'b0) begin
                    if (len < 48) begin
                        buf_line = {buf_line[8*47-1:0], b1};
                        len = len + 1;
                    end
                    if (b1 == 8'h0A) done = 1'b1;
                end else begin
                    #2000;
                    tmo = tmo + 1;
                end
            end
            if (!done || len !== exp_len || buf_line !== exp_line) begin
                $display("FAIL: expected len=%0d '%0s', got len=%0d '%0s'", exp_len, exp_line, len, buf_line);
                $fatal(1);
            end
            $display("[SIM] MBDATA OK: %0s", buf_line);
        end
    endtask

    function [7:0] hexch(input [3:0] v); hexch = (v < 10) ? (8'h30 + v) : (8'h41 + v - 10); endfunction
    task fail(input [8*64-1:0] msg); begin $display("FAIL: %0s", msg); $fatal(1); end endtask

    reg [1023:0] fw_path;
    reg [7:0] d;
    reg [8*48-1:0] expect_line;
    integer i, n0_sys, n0_ext, n0_pulse, n0_gap, win_sys, win_ext, win_pulse;
    real t0, t_btn, lat, per_min, per_max, p;
    initial begin
        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite-sim/app.hex";
        #200; rst_n = 1'b1; #200;
        load_hex(fw_path);
        spi_start; spi_byte(8'h04, d); spi_byte(8'h00, d); spi_stop;
        mbx_expect("LOW POWER READY\n", 16);

        // ---- 1. steady state: 20 wakes of the timer
        wait (n_pulse >= 3);
        n0_sys = n_sys; n0_ext = n_ext; n0_pulse = n_pulse; n0_gap = n_gap; t0 = $realtime; gap_min = 1e12; gap_max = 0.0;
        wait (n_pulse >= n0_pulse + 20);
        win_sys = n_sys - n0_sys; win_ext = n_ext - n0_ext; win_pulse = n_pulse - n0_pulse;
        per_min = 1e12; per_max = 0.0;
        for (i = n0_pulse; i < n0_pulse + 19; i = i + 1) begin
            p = t_pulse[(i + 1) & 255] - t_pulse[i & 255];
            if (p < per_min) per_min = p;
            if (p > per_max) per_max = p;
        end
        if (per_min < 50000.0 || per_max > 51500.0) begin
            $display("period of the wake pulses %0.1f..%0.1f ns, expected 50.7 us", per_min, per_max); fail("timer period");
        end
        if (n_gap - n0_gap < 19) fail("the system clock does not stop between the wakes");
        if (gap_min < 45000.0 || gap_max > 52000.0) begin
            $display("gaps of the system clock %0.1f..%0.1f ns", gap_min, gap_max); fail("length of the stops");
        end
        $display("[SIM] 1. timer wake every %0.2f us; system clock stopped %0.1f..%0.1f us in each; %0d clock cycles awake per wake (%0.2f %% of the input clock in this fast test)",
                 (per_min + per_max) / 2000.0, gap_min / 1000.0, gap_max / 1000.0, win_sys / win_pulse, 100.0 * win_sys / win_ext);
        if (win_sys / win_pulse > 150) fail("too many clock cycles per wake");

        // ---- 2. a pin outside PCMSK does not wake the chip
        wait (n_pulse >= n0_pulse + 22);
        #8000;                                  // in the middle of a stop
        n0_sys = n_sys; other = 1'b1; #20000; other = 1'b0; #5000;
        if (n_sys != n0_sys || uo_out[4] !== 1'b0) fail("pin outside PCMSK wakes the chip");
        $display("[SIM] 2. pin outside PCMSK: no wake");

        // ---- 3. button: wake by pin change, reported through the mailbox
        wait (n_pulse >= n0_pulse + 24);
        #9000;
        t_btn = $realtime; n0_pulse = n_pulse; btn = 1'b1;
        wait (uo_out[4] === 1'b1);
        lat = $realtime - t_btn;
        if (lat > 2000.0) begin $display("latency %0.1f ns", lat); fail("wake latency of the button"); end
        expect_line = {"BTN 01 TMR ", hexch(n0_pulse[7:4]), hexch(n0_pulse[3:0]), 8'h0A};
        mbx_expect(expect_line, 14);
        btn = 1'b0;
        $display("[SIM] 3. button: awake %0.1f ns after the pin change (the pin synchroniser alone takes 2 clock cycles), reported over the mailbox", lat);
        wait (n_pulse >= n0_pulse + 2);         // the release does not count, the timer goes on

        // ---- 4. host link access while stopped: the clock runs for the access, then stops again
        #9000;
        n0_sys = n_sys; n0_gap = n_gap;
        spi_start; spi_byte(8'h08, d); spi_byte(8'h00, d); spi_byte(8'h00, d); spi_byte(8'h00, d); spi_stop;
        if (n_sys - n0_sys < 100) fail("the host link access did not run the clock");
        n0_gap = n_gap; wait (n_gap >= n0_gap + 2);
        $display("[SIM] 4. host link access while stopped: %0d clock cycles during the access, stops again afterwards", n_sys - n0_sys);

        $display("LOW_POWER SIM PASS (wake every %0.2f us, ~%0d clock cycles awake per wake, button latency %0.0f ns)",
                 (per_min + per_max) / 2000.0, win_sys / win_pulse, lat);
        $finish;
    end

    initial begin
        #20000000;
        $display("FAIL: timeout");
        $fatal(1);
    end

endmodule
