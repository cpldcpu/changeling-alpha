// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for examples/15_i2c_temp_alert. Works on both ARCH=alpha-lite and ARCH=alpha.
// Bus: uio[4] SDA, uio[5] SCL (open drain, pull-ups), uio[6] ALERT (open drain, pull-up, driven by the sensor).
// The sensor model follows the TMP102 data sheet: pointer register, TEMP (12 bit, 1/16 C, left justified), CONFIG (TM bit 9,
// POL bit 10), T_LOW, T_HIGH. Interrupt mode: ALERT is asserted when the temperature reaches T_HIGH, then when it falls below
// T_LOW, and is released by a read of any register. The testbench changes the temperature and checks what the chip reports,
// and that the system clock of the chip is stopped while nothing happens.

`default_nettype none
`timescale 1ns/1ps

module i2c_tmp102 #(parameter [6:0] ADDR = 7'h48) (
    input  wire        scl,
    input  wire        sda,
    input  wire [11:0] temp,          // temperature in 1/16 C, two's complement
    output reg         sda_low,
    output wire        alert_low
);
    reg [15:0] r_cfg, r_tlow, r_thigh;
    reg [1:0]  ptr;
    reg [7:0]  sh, out;
    integer    st, cnt, nbyte;        // st: 0 idle, 1 address, 2 write, 3 read, 4 after NACK
    reg        rw, alert, armed_hi, armed_lo, got_read;
    integer    n_alert, n_read_clear;
    initial begin
        r_cfg = 16'h60A0; r_tlow = 16'h4B00; r_thigh = 16'h5000; ptr = 0; st = 0; cnt = 0; sda_low = 0;
        alert = 0; armed_hi = 1; armed_lo = 0; n_alert = 0; n_read_clear = 0; got_read = 0;
    end
    wire tm  = r_cfg[9];
    wire pol = r_cfg[10];
    wire signed [15:0] t16 = {temp, 4'b0000};
    // thresholds
    wire signed [15:0] thi = r_thigh, tlo = r_tlow;
    always @(temp or r_thigh or r_tlow or r_cfg) begin
        if (!tm) begin                                         // comparator mode
            if (t16 >= thi) alert = 1; else if (t16 < tlo) alert = 0;
        end else begin                                         // interrupt mode
            if (armed_hi && t16 >= thi) begin alert = 1; armed_hi = 0; armed_lo = 1; n_alert = n_alert + 1; end
            else if (armed_lo && t16 < tlo) begin alert = 1; armed_lo = 0; armed_hi = 1; n_alert = n_alert + 1; end
        end
    end
    assign alert_low = alert ^ pol;
    function [15:0] regval(input [1:0] p);
        case (p) 2'd0: regval = {temp, 4'b0}; 2'd1: regval = r_cfg; 2'd2: regval = r_tlow; default: regval = r_thigh; endcase
    endfunction
    always @(negedge sda) if (scl) begin st = 1; cnt = 0; nbyte = 0; end
    always @(posedge sda) if (scl) begin
        if (got_read && tm && alert) begin alert = 0; n_read_clear = n_read_clear + 1; end   // a read releases ALERT in interrupt mode
        got_read = 0; st = 0; sda_low = 0;
    end
    always @(posedge scl) if (st != 0) begin
        if (cnt < 8) begin sh = {sh[6:0], sda}; cnt = cnt + 1; end
        else begin cnt = 9; if (st == 3 && sda) st = 4; end
    end
    always @(negedge scl) if (st != 0) begin
        if (cnt == 8) begin
            sda_low = 0;
            if (st == 1) begin rw = sh[0]; if (sh[7:1] == ADDR) sda_low = 1; else st = 0; end
            else if (st == 2) begin
                sda_low = 1;
                if (nbyte == 0) ptr = sh[1:0];
                else if (nbyte == 1) begin case (ptr) 2'd1: r_cfg[15:8] = sh; 2'd2: r_tlow[15:8] = sh; 2'd3: r_thigh[15:8] = sh; default: ; endcase end
                else if (nbyte == 2) begin case (ptr) 2'd1: r_cfg[7:0] = sh; 2'd2: r_tlow[7:0] = sh; 2'd3: r_thigh[7:0] = sh; default: ; endcase end
                nbyte = nbyte + 1;
            end
        end else if (cnt == 9) begin
            cnt = 0;
            if (st == 1) st = rw ? 3 : 2;
            if (st == 3) begin out = nbyte[0] ? regval(ptr) : regval(ptr) >> 8; if (!nbyte[0]) out = regval(ptr) >> 8; else out = regval(ptr); nbyte = nbyte + 1; got_read = 1; sda_low = ~out[7]; end
            else sda_low = 0;
        end else sda_low = (st == 3) ? ~out[7 - cnt] : 1'b0;
    end
endmodule

module tb_temp_alert;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg [11:0] temp = 12'd400;                        // 25.00 C
    wire sen_low, alert_low;
    wire dut_sda_low = uio_oe[4] & ~uio_out[4];
    wire dut_scl_low = uio_oe[5] & ~uio_out[5];
    wire sda = ~(dut_sda_low | sen_low);
    wire scl = ~dut_scl_low;
    wire [7:0] uio_in = {1'b0, ~alert_low, scl, sda, 4'b0000};

    i2c_tmp102 sensor (.scl(scl), .sda(sda), .temp(temp), .sda_low(sen_low), .alert_low(alert_low));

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

    // system clock inside the chip against the clock input: edges while the chip is idle
    wire sys_clk = user_project.chip.u.clk;
    integer n_sys = 0;
    always @(posedge sys_clk) n_sys = n_sys + 1;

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

    task idle_check(input [8*40-1:0] what);
        integer n0;
        begin
            #5000; n0 = n_sys; #300000;
            if (n_sys != n0) begin $display("FAIL: system clock runs while the chip waits (%0s): %0d edges", what, n_sys - n0); $fatal(1); end
        end
    endtask

    reg [1023:0] fw_path;
    reg [7:0] d;
    real t_alert, lat;
    initial begin
        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite/app.hex";
        #200; rst_n = 1'b1; #200;
        load_hex(fw_path);
        spi_start; spi_byte(8'h04, d); spi_byte(8'h00, d); spi_stop;

        mbx_expect("TEMP SENSOR 25.00\n", 18);
        if (sensor.r_thigh !== 16'h1E00 || sensor.r_tlow !== 16'h1C00 || sensor.r_cfg !== 16'h62A0) begin
            $display("FAIL: sensor registers %04x %04x %04x", sensor.r_thigh, sensor.r_tlow, sensor.r_cfg); $fatal(1);
        end
        $display("[SIM] 1. thresholds 28/30 C and interrupt mode programmed over I2C");
        idle_check("idle");
        $display("[SIM] 2. nothing happens: the system clock of the chip is stopped (no edges in 300 us)");

        // the temperature rises but stays below T_HIGH: no alert
        temp = 12'd460; #200000;                                  // 28.75 C
        if (uio_in[6] !== 1'b1) begin $display("FAIL: ALERT below T_HIGH"); $fatal(1); end
        idle_check("below the threshold");

        // rises above T_HIGH: ALERT low, the chip wakes, reads, reports and releases ALERT
        t_alert = $realtime; temp = 12'd504;                      // 31.50 C
        wait (uio_in[6] === 1'b0);
        mbx_expect("ALERT HIGH 31.50\n", 17);
        if (uio_in[6] !== 1'b1) begin $display("FAIL: ALERT not released by the read"); $fatal(1); end
        $display("[SIM] 3. T = 31.50 C: ALERT, reported 'ALERT HIGH 31.50', ALERT released by the read");
        idle_check("after the alert");

        // still hot: no second alert; falls below T_LOW: second alert
        temp = 12'd490; #200000;
        if (uio_in[6] !== 1'b1) begin $display("FAIL: second ALERT without a threshold crossing"); $fatal(1); end
        temp = 12'd436;                                            // 27.25 C
        mbx_expect("ALERT LOW 27.25\n", 16);
        if (uio_in[6] !== 1'b1) begin $display("FAIL: ALERT not released (low)"); $fatal(1); end
        $display("[SIM] 4. T = 27.25 C: ALERT, reported 'ALERT LOW 27.25'");
        idle_check("after the second alert");

        // negative temperature: -5.25 C stays below T_LOW, no alert; rises through T_HIGH again
        temp = 12'hFAC; #200000;                                  // -84/16 = -5.25 C
        if (uio_in[6] !== 1'b1) begin $display("FAIL: ALERT at a negative temperature"); $fatal(1); end
        temp = 12'd512;                                            // 32.00 C
        mbx_expect("ALERT HIGH 32.00\n", 17);
        $display("[SIM] 5. T = 32.00 C after -5.25 C: third alert");
        idle_check("end");

        if (sensor.n_alert != 3 || sensor.n_read_clear != 3) begin
            $display("FAIL: sensor counted %0d alerts and %0d clears", sensor.n_alert, sensor.n_read_clear); $fatal(1);
        end
        $display("TEMP_ALERT SIM PASS (3 alerts, each read once; clock stopped in between)");
        $finish;
    end

    initial begin
        #200000000;
        $display("FAIL: timeout");
        $fatal(1);
    end

endmodule
