// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level Verilog testbench for Changeling-alpha example 06_osc_test.
// Verifies relaxation oscillator (~98.6 kHz), 8-point monotonic ring sweep,
// hardware CKC_LOOP lock to 60.00 MHz (measured directly on CLKOUT uo_out[1]),
// and interactive '+', '-', 'r' UART commands across process corners.

`default_nettype none
`timescale 1ns/1ps

module tb_osc_test;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg uart_rx_pin;
    wire [7:0] uio_in = {5'b00000, uart_rx_pin, 2'b00};
    wire uart_tx = uio_oe[3] ? uio_out[3] : 1'b1;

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

`ifdef CHANGELING_ALPHA_LITE
    localparam real    CLK_HALF_NS    = 16.667; // 30.000 MHz
    localparam integer RELAX_MIN      = 9680;
    localparam integer RELAX_MAX      = 9790;
    localparam integer LOCK_MIN       = 2384;
    localparam integer LOCK_MAX       = 2416;
    localparam real    CLKOUT_MIN_MHZ = 29.60;
    localparam real    CLKOUT_MAX_MHZ = 30.40;
`else
    localparam real    CLK_HALF_NS    = 8.333;  // 60.000 MHz
    localparam integer RELAX_MIN      = 19400;
    localparam integer RELAX_MAX      = 19550;
    localparam integer LOCK_MIN       = 4784;
    localparam integer LOCK_MAX       = 4816;
    localparam real    CLKOUT_MIN_MHZ = 59.60;
    localparam real    CLKOUT_MAX_MHZ = 60.40;
`endif

    initial begin
        clk = 1'b0;
        forever #(CLK_HALF_NS) clk = ~clk;
    end

    // 100.000 kHz reference pulse on ui_in[4] (period = 10,000 ns)
    initial begin
        ui_in[4] = 1'b0;
        forever #5000 ui_in[4] = ~ui_in[4];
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

    // 115,200 baud UART RX (B = 104 ticks @ 12.000 MHz -> 8666.667 ns/bit)
    localparam real UART_BIT_NS = 8666.667;
    reg [8*48-1:0] line_buf;
    integer line_len;
    integer relax_cnt, both_cnt, lock_t, lock_c, last_t, last_c, got_rlx;
    integer sweep_n;
    integer sweep_t [0:7];
    integer sweep_c [0:7];
    reg ready_seen;
    integer line_seq;

    function [8*48-1:0] clear_str;
        input dummy;
        begin
            clear_str = {48{8'h20}};
        end
    endfunction

    task parse_line;
        integer idx, mode, acc;
        reg [7:0] ch;
        begin
            mode = 0; acc = 0;
            if (line_len >= 5 && line_buf[39:0] == "READY") begin
                ready_seen = 1'b1;
            end else if (line_len >= 5) begin
                for (idx = line_len - 1; idx >= 0; idx = idx - 1) begin
                    ch = line_buf[idx * 8 +: 8];
                    if (ch >= "0" && ch <= "9") begin
                        acc = acc * 10 + (ch - "0");
                    end else if (ch == "=") begin
                        if (idx + 1 < line_len && line_buf[(idx + 1) * 8 +: 8] == "T") mode = 1;
                        else if (idx + 1 < line_len && line_buf[(idx + 1) * 8 +: 8] == "C") mode = 2;
                        else if (idx + 2 < line_len && line_buf[(idx + 1) * 8 +: 8] == "X" &&
                                 line_buf[(idx + 2) * 8 +: 8] == "A") mode = 3;
                        else if (idx + 1 < line_len && line_buf[(idx + 1) * 8 +: 8] == "H") mode = 4;
                        else if (idx + 2 < line_len && line_buf[(idx + 1) * 8 +: 8] == "X" &&
                                 line_buf[(idx + 2) * 8 +: 8] == "L") mode = 5;
                        else mode = 0;
                        acc = 0;
                    end else if (ch == " ") begin
                        if (mode == 1) begin last_t = acc; mode = 0; end
                        else if (mode == 2) begin last_c = acc; mode = 0; end
                    end
                end
                if (mode == 2) last_c = acc;
                else if (mode == 3) relax_cnt = acc;
                else if (mode == 4) both_cnt = acc;
                else if (mode == 5) got_rlx = acc;

                if (line_len >= 6 && line_buf[line_len * 8 - 1 -: 40] == "LOCK ") begin
                    lock_t = last_t;
                    lock_c = last_c;
                end else if (mode == 2 && sweep_n < 8 && line_len >= 4 &&
                             line_buf[line_len * 8 - 1 -: 16] == "T=") begin
                    sweep_t[sweep_n] = last_t;
                    sweep_c[sweep_n] = last_c;
                    sweep_n = sweep_n + 1;
                end
            end
            line_seq = line_seq + 1;
        end
    endtask

    initial begin : uart_rx_mon
        integer b;
        reg [7:0] rxch;
        line_buf = clear_str(1'b0);
        line_len = 0;
        line_seq = 0;
        sweep_n = 0;
        ready_seen = 1'b0;
        relax_cnt = -1; both_cnt = -1; lock_t = -1; lock_c = -1;
        last_t = -1; last_c = -1; got_rlx = -1;

        forever begin
            @(negedge uart_tx);
            #(UART_BIT_NS * 0.5);
            if (uart_tx === 1'b0) begin
                rxch = 8'h00;
                for (b = 0; b < 8; b = b + 1) begin
                    #(UART_BIT_NS);
                    rxch[b] = uart_tx;
                end
                #(UART_BIT_NS);
                if (rxch == 8'h0A) begin
                    if (line_len > 0) begin
                        $display("[UART] %0s", line_buf);
                        parse_line;
                    end
                    line_buf = clear_str(1'b0);
                    line_len = 0;
                end else if (rxch != 8'h0D && line_len < 48) begin
                    line_buf = {line_buf[8*47-1:0], rxch};
                    line_len = line_len + 1;
                end
            end
        end
    end

    task uart_send_byte(input [7:0] ch);
        integer b;
        begin
            uart_rx_pin = 1'b0; #(UART_BIT_NS);
            for (b = 0; b < 8; b = b + 1) begin
                uart_rx_pin = ch[b];
                #(UART_BIT_NS);
            end
            uart_rx_pin = 1'b1; #(UART_BIT_NS * 2.0);
        end
    endtask

    task wait_next_line;
        integer prev_seq;
        begin
            prev_seq = line_seq;
            while (line_seq == prev_seq) #1000;
        end
    endtask

    real t0, t1, clkout_mhz, relax_khz, oscerr;
    integer k;

    initial begin
        if (!$value$plusargs("oscerr=%f", oscerr)) oscerr = 1.0;

        ena = 1'b1; rst_n = 1'b0;
        ui_in[7:5] = 3'b000;
        ui_in[3]   = 1'b0;  // External 60 MHz clock at boot
        ui_in[2:0] = 3'b010;
        uart_rx_pin = 1'b1;
        #200; rst_n = 1'b1; #200;

        load_hex0("build/core0.hex");
        host_control(8'h01); #200;
        for (k = 0; k < 16; k = k + 1) host_inject(16'hE50A | ((k & 15) << 4));
        host_control(8'h80); #200;
        host_control(8'h00);

        // Wait up to 30 ms for READY
        k = 0;
        while (!ready_seen && k < 30000) begin
            #1000;
            k = k + 1;
        end
        if (!ready_seen) begin
            $display("FAIL: timeout waiting for READY");
            $fatal(1);
        end

        // 1. Check relaxation oscillator count (~98.604 kHz for 32 periods)
        if (relax_cnt < RELAX_MIN || relax_cnt > RELAX_MAX) begin
            $display("FAIL: bad RELAX=%0d (expected %0d..%0d)", relax_cnt, RELAX_MIN, RELAX_MAX);
            $fatal(1);
        end

        // 2. Check monotonic 8-point ring sweep
        if (sweep_n !== 8) begin
            $display("FAIL: expected 8 sweep points, got %0d", sweep_n);
            $fatal(1);
        end
        for (k = 1; k < 8; k = k + 1) begin
            if (sweep_c[k] <= sweep_c[k - 1]) begin
                $display("FAIL: non-monotonic sweep at idx %0d: %0d <= %0d", k, sweep_c[k], sweep_c[k - 1]);
                $fatal(1);
            end
        end

        // 3. Check BOTH= reported and hardware LOOP lock
        if (both_cnt <= 0 || lock_c < LOCK_MIN || lock_c > LOCK_MAX) begin
            $display("FAIL: bad BOTH=%0d or LOCK T=%0d C=%0d", both_cnt, lock_t, lock_c);
            $fatal(1);
        end

        // Measure actual CLKOUT (uo_out[1] = f_clk / 16) while running on internal ring
        @(posedge uo_out[1]); t0 = $realtime;
        repeat (4) @(posedge uo_out[1]); t1 = $realtime;
        clkout_mhz = (4.0 * 16.0 * 1000.0) / (t1 - t0);
        if (clkout_mhz < CLKOUT_MIN_MHZ || clkout_mhz > CLKOUT_MAX_MHZ) begin
            $display("FAIL: CLKOUT f_clk=%.3f MHz out of [%.2f, %.2f] MHz",
                     clkout_mhz, CLKOUT_MIN_MHZ, CLKOUT_MAX_MHZ);
            $fatal(1);
        end

        // 4. Interactive UART commands '+', '-', 'r'
        uart_send_byte("+");
        wait_next_line;
        if (last_t !== lock_t + 1) begin
            $display("FAIL: '+' command T=%0d (expected %0d)", last_t, lock_t + 1);
            $fatal(1);
        end

        uart_send_byte("-");
        wait_next_line;
        if (last_t !== lock_t) begin
            $display("FAIL: '-' command T=%0d (expected %0d)", last_t, lock_t);
            $fatal(1);
        end

        uart_send_byte("r");
        wait_next_line;
        if (got_rlx !== 1) begin
            $display("FAIL: 'r' command RLX=%0d (expected 1)", got_rlx);
            $fatal(1);
        end

        // Measure clk_slow directly on DBG pin uo_out[2]
        #25000;
        @(posedge uo_out[2]); t0 = $realtime;
        @(posedge uo_out[2]); t1 = $realtime;
        relax_khz = 1000000.0 / (t1 - t0);
        if (relax_khz < 97.5 || relax_khz > 99.7) begin
            $display("FAIL: DBG clk_slow=%.3f kHz out of range", relax_khz);
            $fatal(1);
        end

        $display("OSC_TEST PASS (oscerr=%.2f, relax=%.3f kHz, lock_trim=%0d, lock_C=%0d, clkout=%.3f MHz)",
                 oscerr, relax_khz, lock_t, lock_c, clkout_mhz);
        $finish(0);
    end

endmodule
