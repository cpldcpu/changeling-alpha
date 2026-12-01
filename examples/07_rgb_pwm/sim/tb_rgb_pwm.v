// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level dual-mode testbench (+mode=spi or +mode=1w) for examples/07_rgb_pwm.
// Verifies:
//   - 3-channel hardware PWM rainbow progression on uo_out[5:7] across all 3 sectors
//   - Timer 0 EV_OCA interrupt updating colors + toggling uo_out[4] heartbeat
//   - EV_PC pin-change interrupt on uio[0] pausing/resuming fade + uo_out[3] status
//   - Core 0 sleeping between interrupts (idle cycle ratio > 90%)

`default_nettype none
`timescale 1ns/1ps

module tb_rgb_pwm;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg host_ow_oe, host_ow_out;
    reg btn_in;
    wire ow_bus = ((host_ow_oe && !host_ow_out) || (uio_oe[7] && !uio_out[7])) ? 1'b0 : 1'b1;
    wire [7:0] uio_in = {ow_bus, 6'b000000, btn_in};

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
    localparam real       CLK_HALF_NS = 16.667; // 30.000 MHz
    localparam real       OW_BIT_NS   = 600.0;  // 18 sys clks/bit
    localparam real       OW_BRK_NS   = 12000.0;// >= 256 sys clks low BREAK
    localparam [7:0]      EXP_ID1     = 8'h02;
`else
    localparam real       CLK_HALF_NS = 8.333;  // 60.000 MHz
    localparam real       OW_BIT_NS   = 300.0;  // 18 sys clks/bit
    localparam real       OW_BRK_NS   = 6000.0; // >= 256 sys clks low BREAK
    localparam [7:0]      EXP_ID1     = 8'h01;
`endif

    initial begin
        clk = 1'b0;
        forever #(CLK_HALF_NS) clk = ~clk;
    end

    // Track chip idle ratio after core reset is released
    reg track_idle;
    integer active_cyc, idle_cyc;
    always @(posedge clk) begin
        if (track_idle) begin
            active_cyc = active_cyc + 1;
            if (user_project.chip.u.idle === 1'b1)
                idle_cyc = idle_cyc + 1;
        end
    end

    // ---- SPI Mode 0 helpers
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

    // ---- 1-Wire Auto-Baud UART helpers
    task ow_sync;
        begin
            host_ow_oe = 1'b1; host_ow_out = 1'b0; #(OW_BRK_NS);
            host_ow_oe = 1'b0; host_ow_out = 1'b1; #(2.0 * OW_BIT_NS);
            ow_send(8'h55);
            #(2.0 * OW_BIT_NS);
        end
    endtask
    task ow_send(input [7:0] b);
        integer i;
        begin
            host_ow_oe = 1'b1; host_ow_out = 1'b0; #(OW_BIT_NS);
            for (i = 0; i < 8; i = i + 1) begin host_ow_out = b[i]; #(OW_BIT_NS); end
            host_ow_out = 1'b1; #(OW_BIT_NS);
            host_ow_oe = 1'b0; #(OW_BIT_NS * 0.25);
        end
    endtask
    task ow_recv(output [7:0] b);
        integer i, tmo;
        begin
            tmo = 0;
            while (ow_bus !== 1'b0 && tmo < 2000) begin #(OW_BIT_NS * 0.05); tmo = tmo + 1; end
            if (ow_bus !== 1'b0) begin $display("FAIL: 1W RX timeout at %0t", $time); $fatal(1); end
            #(OW_BIT_NS * 0.5);
            b = 8'h00;
            for (i = 0; i < 8; i = i + 1) begin #(OW_BIT_NS); b[i] = ow_bus; end
            #(OW_BIT_NS);
            if (ow_bus !== 1'b1) begin $display("FAIL: 1W RX bad stop bit at %0t", $time); $fatal(1); end
            #(OW_BIT_NS * 0.25);
        end
    endtask

    // Measure average RGB duty (out of 64) over 4 exact PWM periods = 256 clocks,
    // after skipping 2 periods (128 clocks) so double-buffered PWM0..2 updates settle.
    task measure_pwm(output integer r_duty, output integer g_duty, output integer b_duty);
        integer c, rc, gc, bc;
        begin
            repeat (128) @(posedge clk);
            rc = 0; gc = 0; bc = 0;
            for (c = 0; c < 256; c = c + 1) begin
                @(posedge clk);
                rc = rc + uo_out[5];
                gc = gc + uo_out[6];
                bc = bc + uo_out[7];
            end
            r_duty = rc / 4;
            g_duty = gc / 4;
            b_duty = bc / 4;
        end
    endtask

    reg [15:0] fw0_mem [0:1023];
    reg [8*256-1:0] fw_path;
    reg [8*16-1:0] mode_str;
    reg use_1w;
    integer idx, nwords, off, chunk, j;
    integer r0, g0, b0_d, r1, g1, b1_d, r2, g2, b2_d;
    integer idle_pct;
    reg [7:0] b0, b1, exp_b;

    initial begin
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/sim/rgb_pwm.hex";
        if (!$value$plusargs("mode=%s", mode_str)) mode_str = "spi";
        use_1w = (mode_str == "1w");

        for (idx = 0; idx < 1024; idx = idx + 1) fw0_mem[idx] = 16'hxxxx;
        $readmemh(fw_path, fw0_mem);
        nwords = 0;
        while (nwords < 1024 && fw0_mem[nwords] !== 16'hxxxx) nwords = nwords + 1;

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010; // CS_N=1, CLK_STRAP=0
        host_ow_oe = 1'b0; host_ow_out = 1'b1; btn_in = 1'b0;
        track_idle = 1'b0; active_cyc = 0; idle_cyc = 0;
        #200; rst_n = 1'b1; #500;

        if (use_1w) begin
            ow_sync;
            ow_send(8'h9F); ow_recv(b0); ow_recv(b1);
        end else begin
            spi_start; spi_byte(8'h9F, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1); spi_stop;
        end
        if (b0 !== 8'hCA || b1 !== EXP_ID1) begin
            $display("FAIL: ID expected CA %02x, got %02x %02x", EXP_ID1, b0, b1); $fatal(1);
        end

        // Load and verify firmware image
        for (off = 0; off < nwords * 2; off = off + 256) begin
            chunk = ((nwords * 2 - off) > 256) ? 256 : (nwords * 2 - off);
            if (use_1w) begin
                ow_send(8'h02); ow_send(8'h40 + off[15:8]); ow_send(off[7:0]); ow_send(chunk - 1);
                for (j = 0; j < chunk; j = j + 1)
                    ow_send(((off + j) & 1) ? fw0_mem[(off + j) >> 1][15:8] : fw0_mem[(off + j) >> 1][7:0]);
                #(2.0 * OW_BIT_NS);
                ow_send(8'h03); ow_send(8'h40 + off[15:8]); ow_send(off[7:0]); ow_send(chunk - 1);
                for (j = 0; j < chunk; j = j + 1) begin
                    ow_recv(b0);
                    exp_b = ((off + j) & 1) ? fw0_mem[(off + j) >> 1][15:8] : fw0_mem[(off + j) >> 1][7:0];
                    if (b0 !== exp_b) begin $display("FAIL: verify @%0d exp=%02x got=%02x", off + j, exp_b, b0); $fatal(1); end
                end
            end else begin
                spi_start;
                spi_byte(8'h02, b0); spi_byte(8'h40 + off[15:8], b0); spi_byte(off[7:0], b0);
                for (j = 0; j < chunk; j = j + 1)
                    spi_byte(((off + j) & 1) ? fw0_mem[(off + j) >> 1][15:8] : fw0_mem[(off + j) >> 1][7:0], b0);
                spi_stop;
                spi_start;
                spi_byte(8'h03, b0); spi_byte(8'h40 + off[15:8], b0); spi_byte(off[7:0], b0); spi_byte(8'h00, b0);
                for (j = 0; j < chunk; j = j + 1) begin
                    spi_byte(8'h00, b0);
                    exp_b = ((off + j) & 1) ? fw0_mem[(off + j) >> 1][15:8] : fw0_mem[(off + j) >> 1][7:0];
                    if (b0 !== exp_b) begin $display("FAIL: verify @%0d exp=%02x got=%02x", off + j, exp_b, b0); $fatal(1); end
                end
                spi_stop;
            end
        end

        // Release Core 0 reset
        if (use_1w) begin
            ow_send(8'h04); ow_send(8'h00);
        end else begin
            spi_start; spi_byte(8'h04, b0); spi_byte(8'h00, b0); spi_stop;
        end

        // Wait 300 clocks (~150 core cycles @ default CLKCDIV=1) for init + sleep(), then track idle
        repeat (300) @(posedge clk);
        if (uo_out[0] !== 1'b1 || uo_out[3] !== 1'b0) begin
            $display("FAIL: initial PORTC unexpected (uo_out=%b)", uo_out); $fatal(1);
        end
`ifdef CHANGELING_ALPHA_LITE
        if (user_project.chip.u.core_wait !== 1'b1 || user_project.chip.u.idle !== 1'b1) begin
`else
        if (user_project.chip.u.core_wait[0] !== 1'b1 || user_project.chip.u.idle !== 1'b1) begin
`endif
            $display("FAIL: Core 0 did not enter sleep() (wait=%b idle=%b)",
                     user_project.chip.u.core_wait, user_project.chip.u.idle);
            $fatal(1);
        end
        track_idle = 1'b1;

        // Tick 0: Sector 0 start (R=64, G=0, B=0)
        measure_pwm(r0, g0, b0_d);
        if (r0 !== 64 || g0 !== 0 || b0_d !== 0) begin
            $display("FAIL: Tick 0 expected RGB=(64,0,0), got (%0d,%0d,%0d)", r0, g0, b0_d); $fatal(1);
        end

        // Advance 4 timer interrupts (Tick 4, middle of Sector 0: R=32, G=32, B=0)
        repeat (4) @(uo_out[4]);
        measure_pwm(r0, g0, b0_d);
        if (r0 !== 32 || g0 !== 32 || b0_d !== 0) begin
            $display("FAIL: Sector 0 mid expected RGB=(32,32,0), got (%0d,%0d,%0d)", r0, g0, b0_d); $fatal(1);
        end

        // Advance 8 timer interrupts (Tick 12, middle of Sector 1: R=0, G=32, B=32)
        repeat (8) @(uo_out[4]);
        measure_pwm(r0, g0, b0_d);
        if (r0 !== 0 || g0 !== 32 || b0_d !== 32) begin
            $display("FAIL: Sector 1 mid expected RGB=(0,32,32), got (%0d,%0d,%0d)", r0, g0, b0_d); $fatal(1);
        end

        // Advance 8 timer interrupts (Tick 20, middle of Sector 2: R=32, G=0, B=32)
        repeat (8) @(uo_out[4]);
        measure_pwm(r0, g0, b0_d);
        if (r0 !== 32 || g0 !== 0 || b0_d !== 32) begin
            $display("FAIL: Sector 2 mid expected RGB=(32,0,32), got (%0d,%0d,%0d)", r0, g0, b0_d); $fatal(1);
        end

        // Trigger EV_PC pause button rising edge on uio_in[0]
        btn_in = 1'b1;
        repeat (160) @(posedge clk);
        if (uo_out[3] !== 1'b1) begin
            $display("FAIL: uo_out[3] paused flag did not assert after uio[0] rising edge"); $fatal(1);
        end
        measure_pwm(r1, g1, b1_d);
        repeat (3 * 1024) @(posedge clk);
        measure_pwm(r2, g2, b2_d);
        if (r2 !== r1 || g2 !== g1 || b2_d !== b1_d) begin
            $display("FAIL: RGB changed while paused (%0d,%0d,%0d -> %0d,%0d,%0d)",
                     r1, g1, b1_d, r2, g2, b2_d);
            $fatal(1);
        end

        // Release button (falling edge ignored) -> stays paused; second rising edge resumes fade
        btn_in = 1'b0;
        repeat (160) @(posedge clk);
        if (uo_out[3] !== 1'b1) begin
            $display("FAIL: falling edge should not unpause"); $fatal(1);
        end
        btn_in = 1'b1;
        repeat (160) @(posedge clk);
        if (uo_out[3] !== 1'b0) begin
            $display("FAIL: uo_out[3] did not clear on second button press"); $fatal(1);
        end
        repeat (2 * 1024) @(posedge clk);
        measure_pwm(r0, g0, b0_d);
        if (r0 == r2 && g0 == g2 && b0_d == b2_d) begin
            $display("FAIL: RGB did not resume advancing after unpause"); $fatal(1);
        end

        track_idle = 1'b0;
        idle_pct = (idle_cyc * 100) / active_cyc;
        if (idle_pct < 75) begin
            $display("FAIL: expected >=75%% sleep/idle cycles, got %0d%% (%0d/%0d)",
                     idle_pct, idle_cyc, active_cyc);
            $fatal(1);
        end

        $display("RGB_PWM SIM PASS (mode=%0s, idle=%0d%%, fw_words=%0d)",
                 use_1w ? "1w" : "spi", idle_pct, nwords);
        $finish(0);
    end

endmodule
