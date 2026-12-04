// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level PS/2 Keyboard Host testbench for examples/10_ps2_host.
// Works on both ARCH=alpha-lite and ARCH=alpha.

`default_nettype none
`timescale 1ns/1ps

module tb_ps2_host;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg dev_clk_low  = 1'b0;
    reg dev_data_low = 1'b0;

    // Open-drain wired-AND PS/2 bus with external pull-ups on uio[0]=CLK, uio[1]=DATA
    wire ps2_clk  = ((uio_oe[0] && !uio_out[0]) || dev_clk_low)  ? 1'b0 : 1'b1;
    wire ps2_data = ((uio_oe[1] && !uio_out[1]) || dev_data_low) ? 1'b0 : 1'b1;
    wire [7:0] uio_in = {6'b000000, ps2_data, ps2_clk};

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

    // 60.000 MHz system clock
    initial begin
        clk = 1'b0;
        forever #8.333 clk = ~clk;
    end

    // ---- Host Link SPI loader & mailbox monitor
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

    task mbx_expect(input [8*32-1:0] exp_line, input integer exp_len);
        reg [8*32-1:0] buf_line;
        integer len, tmo;
        reg [7:0] b0, b1;
        reg done;
        begin
            buf_line = {32{8'h00}};
            len = 0; tmo = 0; done = 1'b0;
            while (!done && tmo < 2000) begin
                spi_start; spi_byte(8'h08, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1); spi_stop;
                if (b0[6] == 1'b0) begin
                    if (len < 32) begin
                        buf_line = {buf_line[8*31-1:0], b1};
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

    // ---- PS/2 Keyboard BFM (~15 kHz: half-period = 33 us)
    localparam integer PS2_HALF_NS = 33000;

    task ps2_dev_tx(input [7:0] b, input bad_par);
        integer i;
        reg par;
        reg [10:0] frm;
        begin
            par = (~(^b)) ^ bad_par;
            frm = {1'b1, par, b, 1'b0};
            for (i = 0; i < 11; i = i + 1) begin
                dev_data_low = ~frm[i];
                #(PS2_HALF_NS / 4);
                dev_clk_low  = 1'b1;
                #(PS2_HALF_NS);
                dev_clk_low  = 1'b0;
                #(3 * PS2_HALF_NS / 4);
            end
            dev_data_low = 1'b0;
            #(100000);
        end
    endtask

    task ps2_dev_recv_host(output [7:0] rx);
        integer i, tmo;
        reg pbit, sbit;
        begin
            // Wait for host inhibit (ps2_clk == 0) or already-entered RTS (ps2_clk == 1 & ps2_data == 0)
            tmo = 0;
            while (ps2_clk !== 1'b0 && !(ps2_clk === 1'b1 && ps2_data === 1'b0) && tmo < 5000) begin
                #1000;
                tmo = tmo + 1;
            end
            if (tmo >= 5000) begin $display("FAIL: timed out waiting for host PS/2 TX"); $fatal(1); end
            tmo = 0;
            while (ps2_clk !== 1'b1 && tmo < 1000) begin #1000; tmo = tmo + 1; end
            if (tmo >= 1000 || ps2_data !== 1'b0) begin
                $display("FAIL: PS/2 RTS without Start=0 (clk=%b data=%b)", ps2_clk, ps2_data);
                $fatal(1);
            end
            #(PS2_HALF_NS / 2);

            rx = 8'h00;
            for (i = 0; i < 8; i = i + 1) begin
                dev_clk_low = 1'b1; #(PS2_HALF_NS / 2);
                rx[i] = ps2_data;
                #(PS2_HALF_NS / 2);
                dev_clk_low = 1'b0; #(PS2_HALF_NS);
            end

            // Sample parity bit
            dev_clk_low = 1'b1; #(PS2_HALF_NS / 2);
            pbit = ps2_data;
            #(PS2_HALF_NS / 2);
            dev_clk_low = 1'b0; #(PS2_HALF_NS);
            if (pbit !== (~(^rx))) begin
                $display("FAIL: PS/2 host TX odd parity error (byte=%02x p=%b)", rx, pbit);
                $fatal(1);
            end

            // Stop bit (host releases DATA=1)
            dev_clk_low = 1'b1; #(PS2_HALF_NS / 2);
            sbit = ps2_data;
            #(PS2_HALF_NS / 2);
            dev_clk_low = 1'b0; #(PS2_HALF_NS);
            if (sbit !== 1'b1) begin
                $display("FAIL: PS/2 host TX missing stop bit");
                $fatal(1);
            end

            // Device drives ACK=0 across 11th falling clock
            dev_data_low = 1'b1;
            #(PS2_HALF_NS / 4);
            dev_clk_low = 1'b1; #(PS2_HALF_NS);
            dev_clk_low = 1'b0; #(PS2_HALF_NS / 2);
            dev_data_low = 1'b0;
            #(100000);
        end
    endtask

    reg [8*256-1:0] fw_path;
    reg [7:0] rx;
    reg [7:0] d;

    initial begin
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite/app.hex";

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        #200; rst_n = 1'b1; #200;

        load_hex(fw_path);
        spi_start; spi_byte(8'h04, d); spi_byte(8'h00, d); spi_stop;

        mbx_expect("PS2 READY\n", 10);

        // Host Echo 0xEE -> Device replies 0xEE
        ps2_dev_recv_host(rx);
        if (rx !== 8'hEE) begin $display("FAIL: expected 0xEE, got %02x", rx); $fatal(1); end
        ps2_dev_tx(8'hEE, 1'b0);
        mbx_expect("ECHO EE\n", 8);

        // Host Set LEDs 0xED 0x04 -> Device ACKs 0xFA each
        ps2_dev_recv_host(rx);
        if (rx !== 8'hED) begin $display("FAIL: expected 0xED, got %02x", rx); $fatal(1); end
        ps2_dev_tx(8'hFA, 1'b0);
        ps2_dev_recv_host(rx);
        if (rx !== 8'h04) begin $display("FAIL: expected 0x04, got %02x", rx); $fatal(1); end
        ps2_dev_tx(8'hFA, 1'b0);
        mbx_expect("LED 04 OK\n", 10);

        // Make 'H' (0x33), Break 'H' (0xF0 0x33), Extended Make UP (0xE0 0x75), Bad parity
        ps2_dev_tx(8'h33, 1'b0);
        mbx_expect("KEY H\n", 6);

        ps2_dev_tx(8'hF0, 1'b0);
        ps2_dev_tx(8'h33, 1'b0);
        mbx_expect("REL H\n", 6);

        ps2_dev_tx(8'hE0, 1'b0);
        ps2_dev_tx(8'h75, 1'b0);
        mbx_expect("KEY UP\n", 7);

        ps2_dev_tx(8'h33, 1'b1);
        mbx_expect("PAR ERR\n", 8);

        $display("PS2_HOST SIM PASS");
        $finish(0);
    end

endmodule
