// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level dual-core testbench for examples/18_dual_sync (ARCH=alpha).

`default_nettype none
`timescale 1ns/1ps

module tb_dual_sync;

    localparam real CLK_HALF_NS = 8.333333; // 60.000 MHz

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;
    wire [7:0] uio_in = 8'h00;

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
        forever #(CLK_HALF_NS) clk = ~clk;
    end

    localparam integer SPI_HALF = 4;

    task host_start;
        begin
            ui_in[1] = 1'b0;
            repeat (SPI_HALF) @(posedge clk);
        end
    endtask

    task host_stop;
        begin
            repeat (SPI_HALF) @(posedge clk);
            ui_in[1] = 1'b1;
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
                ui_in[0] = 1'b1;
                repeat (SPI_HALF) @(posedge clk);
                ui_in[0] = 1'b0;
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

    task load_hex_at(input [15:0] base_addr, input [8*256-1:0] path, input integer core_id);
        integer fd, nwords, idx;
        reg [15:0] mem [0:1023];
        reg [15:0] w;
        reg [7:0] dummy;
        begin
            for (idx = 0; idx < 1024; idx = idx + 1) mem[idx] = 16'hFFFF;
            fd = $fopen(path, "r");
            if (fd == 0) begin
                $display("FAIL: cannot open %0s", path);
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
            host_byte(base_addr[15:8], dummy);
            host_byte(base_addr[7:0], dummy);
            for (idx = 0; idx < 1024; idx = idx + 1) begin
                host_byte(mem[idx][7:0], dummy);
                host_byte(mem[idx][15:8], dummy);
            end
            host_stop;
            $display("[SIM] Loaded Core %0d: %0d words (%0d bytes)", core_id, nwords, nwords * 2);
        end
    endtask

    task mbx_read_line(output [8*64-1:0] out_buf, output integer out_len);
        integer tmo;
        reg [7:0] b0, b1;
        reg done;
        begin
            out_buf = {64{8'h00}};
            out_len = 0;
            done = 1'b0;
            tmo = 0;
            while (!done && tmo < 40000) begin
                host_start;
                host_byte(8'h08, b0);
                host_byte(8'h00, b0);
                host_byte(8'h00, b0);
                host_byte(8'h00, b1);
                host_stop;
                if (b0[6] == 1'b0) begin
                    if (out_len < 64) begin
                        out_buf = {out_buf[8*63-1:0], b1};
                        out_len = out_len + 1;
                    end
                    if (b1 == 8'h0A) done = 1'b1;
                end else begin
                    #200;
                    tmo = tmo + 1;
                end
            end
            if (!done) begin
                $display("FAIL: mailbox timeout (len=%0d buf=%0s)", out_len, out_buf);
                $fatal(1);
            end
        end
    endtask

    reg [8*256-1:0] fw0_path, fw1_path;
    reg [8*64-1:0] line_buf;
    integer line_len;
    integer id_v, boot_v, cnt_v, l1_v, l128_v, wt_v, w1_v, wrtt_v;
    integer icnt_v, i1_v, irtt_v, bg_v, sum_v, xor_v, ring_v;
    integer n;

    initial begin
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/sim/core0.hex";
        if (!$value$plusargs("fw1=%s", fw1_path)) fw1_path = "build/sim/core1.hex";

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b0000_0010;
        repeat (40) @(posedge clk);
        rst_n = 1'b1;
        repeat (40) @(posedge clk);

        host_control(8'h01); // reset_core=1
        load_hex_at(16'h4000, fw0_path, 0);
        load_hex_at(16'h4800, fw1_path, 1);
        host_control(8'h00); // release Core 0

        mbx_read_line(line_buf, line_len);
        $display("[SIM] MBDATA: %0s", line_buf);
        n = $sscanf(line_buf, "BOOT OK id=%d cyc=%d", id_v, boot_v);
        if (n != 2 || id_v != 1 || boot_v <= 0) begin
            $display("FAIL: bad BOOT line"); $fatal(1);
        end

        mbx_read_line(line_buf, line_len);
        $display("[SIM] MBDATA: %0s", line_buf);
        n = $sscanf(line_buf, "LOCK OK cnt=%d 1x=%d 128x=%d", cnt_v, l1_v, l128_v);
        if (n != 3 || cnt_v != 128 || l1_v <= 0 || l128_v <= l1_v) begin
            $display("FAIL: bad LOCK line"); $fatal(1);
        end

        mbx_read_line(line_buf, line_len);
        $display("[SIM] MBDATA: %0s", line_buf);
        n = $sscanf(line_buf, "WAIT OK wt=%d 1w=%d rtt=%d", wt_v, w1_v, wrtt_v);
        if (n != 3 || wt_v != 1 || w1_v <= 0 || wrtt_v <= w1_v) begin
            $display("FAIL: bad WAIT line"); $fatal(1);
        end

        mbx_read_line(line_buf, line_len);
        $display("[SIM] MBDATA: %0s", line_buf);
        n = $sscanf(line_buf, "IRQ OK cnt=%d 1w=%d rtt=%d bg=%d", icnt_v, i1_v, irtt_v, bg_v);
        if (n != 4 || icnt_v != 8 || i1_v <= 0 || irtt_v <= i1_v || bg_v <= 0) begin
            $display("FAIL: bad IRQ line"); $fatal(1);
        end

        mbx_read_line(line_buf, line_len);
        $display("[SIM] MBDATA: %0s", line_buf);
        n = $sscanf(line_buf, "RING OK sum=%x xor=%x cyc=%d", sum_v, xor_v, ring_v);
        if (n != 3 || sum_v != 16'h03F0 || xor_v != 0 || ring_v <= 0) begin
            $display("FAIL: bad RING line"); $fatal(1);
        end

        mbx_read_line(line_buf, line_len);
        $display("[SIM] MBDATA: %0s", line_buf);
        if (line_len !== 5 || line_buf[8*5-1:0] !== "DONE\n") begin
            $display("FAIL: expected DONE"); $fatal(1);
        end

        $display("DUAL_SYNC SIM PASS (boot=%0d lock1=%0d lock128=%0d wait=%0d/%0d irq=%0d/%0d ring=%0d ticks @ 60MHz)",
                 boot_v, l1_v, l128_v, w1_v, wrtt_v, i1_v, irtt_v, ring_v);
        $finish(0);
    end

    initial begin
        #50000000;
        $display("FAIL: simulation timeout");
        $fatal(1);
    end

endmodule
