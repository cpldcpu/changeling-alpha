// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for examples/13_i2c_slave. Works on both ARCH=alpha-lite and ARCH=alpha.
// The testbench is an I2C master (written from the I2C definition, UM10204) at 100 and 400 kHz on uio[4] SDA / uio[5] SCL.

`default_nettype none
`timescale 1ns/1ps

module tb_i2c_slave;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg m_sda_low = 1'b0, m_scl_low = 1'b0;
    reg [3:0] inputs = 4'b0000;
    wire dut_sda_low = uio_oe[4] & ~uio_out[4];
    wire sda = ~(m_sda_low | dut_sda_low);
    wire scl = ~m_scl_low;
    wire [7:0] uio_in = {2'b00, scl, sda, inputs};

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

    // ---- I2C master model. Q = quarter of the bit period in ns (SCL: 2Q low, 2Q high).
    real Q = 2500.0;                    // 100 kHz
    integer errors = 0;
    task i2c_start;      begin m_sda_low = 1'b1; #(2*Q); m_scl_low = 1'b1; #(Q); end endtask
    task i2c_restart;    begin m_sda_low = 1'b0; #(Q); m_scl_low = 1'b0; #(2*Q); m_sda_low = 1'b1; #(2*Q); m_scl_low = 1'b1; #(Q); end endtask
    task i2c_stop;       begin m_sda_low = 1'b1; #(Q); m_scl_low = 1'b0; #(2*Q); m_sda_low = 1'b0; #(4*Q); end endtask
    task i2c_bit(input b, output r);
        begin
            m_sda_low = ~b; #(Q);
            m_scl_low = 1'b0; #(2*Q);
            r = sda;
            m_scl_low = 1'b1; #(Q);
        end
    endtask
    task i2c_wr(input [7:0] b, output ack);
        integer k; reg r;
        begin
            for (k = 7; k >= 0; k = k - 1) i2c_bit(b[k], r);
            i2c_bit(1'b1, r);
            ack = ~r;
        end
    endtask
    task i2c_rd(input nack, output [7:0] b);
        integer k; reg r;
        begin
            b = 8'h00;
            for (k = 7; k >= 0; k = k - 1) begin i2c_bit(1'b1, r); b = {b[6:0], r}; end
            i2c_bit(nack, r);
        end
    endtask

    // write the pointer and n data bytes (data in wbuf), or read n bytes from a pointer (result in rbuf)
    reg [7:0] wbuf [0:7];
    reg [7:0] rbuf [0:7];
    task xwrite(input [6:0] a, input [7:0] ptr, input integer n, output ack);
        integer k; reg a2;
        begin
            i2c_start; i2c_wr({a, 1'b0}, ack);
            if (ack) begin
                i2c_wr(ptr, a2);
                for (k = 0; k < n; k = k + 1) i2c_wr(wbuf[k], a2);
            end
            i2c_stop;
        end
    endtask
    task xread(input [6:0] a, input [7:0] ptr, input integer n, output ack);
        integer k; reg a2;
        begin
            i2c_start; i2c_wr({a, 1'b0}, ack);
            if (ack) begin
                i2c_wr(ptr, a2);
                i2c_restart; i2c_wr({a, 1'b1}, a2);
                for (k = 0; k < n; k = k + 1) i2c_rd(k == n - 1, rbuf[k]);
            end
            i2c_stop;
        end
    endtask
    task expect_reg(input [7:0] ptr, input [7:0] v, input [8*32-1:0] what);
        reg ack;
        begin
            xread(7'h2A, ptr, 1, ack);
            if (!ack || rbuf[0] !== v) begin errors = errors + 1; $display("FAIL: %0s: ack %b read %02x expected %02x", what, ack, rbuf[0], v); end
        end
    endtask

    // duty of an output over four PWM periods (256 counts of 16 clock cycles each)
    task pwm_duty(input integer pin, output real d);
        integer k, hi;
        begin
            hi = 0;
            for (k = 0; k < 16384; k = k + 1) begin @(posedge clk); if (uo_out[pin]) hi = hi + 1; end
            d = hi / 16384.0;
        end
    endtask

    reg [1023:0] fw_path;
    reg ack;
    reg [7:0] cnt0;
    real d0, d1, d2;
    integer k;
    initial begin
        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite/app.hex";
        #200; rst_n = 1'b1; #200;
        load_hex(fw_path);
        spi_start; spi_byte(8'h04, k[7:0]); spi_byte(8'h00, k[7:0]); spi_stop;
        #20000;

        // ---- 1. standard mode, 100 kHz
        expect_reg(8'h00, 8'hC5, "ID register");
        $display("[SIM] 1. ID register 0xC5 read with repeated START (100 kHz)");

        // ---- 2. write the PWM registers in one burst, read them back
        wbuf[0] = 8'h40; wbuf[1] = 8'h80; wbuf[2] = 8'hC0;
        xwrite(7'h2A, 8'h01, 3, ack); if (!ack) begin errors = errors + 1; $display("FAIL: write not acknowledged"); end
        xread(7'h2A, 8'h01, 3, ack);
        if (rbuf[0] !== 8'h40 || rbuf[1] !== 8'h80 || rbuf[2] !== 8'hC0) begin errors = errors + 1; $display("FAIL: burst read %02x %02x %02x", rbuf[0], rbuf[1], rbuf[2]); end
        pwm_duty(5, d0); pwm_duty(6, d1); pwm_duty(7, d2);
        if (d0 < 0.24 || d0 > 0.26 || d1 < 0.49 || d1 > 0.51 || d2 < 0.74 || d2 > 0.76) begin
            errors = errors + 1; $display("FAIL: PWM duty %0.3f %0.3f %0.3f, expected 0.25 0.50 0.75", d0, d1, d2);
        end
        $display("[SIM] 2. burst write of three PWM registers, read back; duty %0.3f %0.3f %0.3f", d0, d1, d2);

        // ---- 3. output register, inputs, read only registers
        wbuf[0] = 8'h03; xwrite(7'h2A, 8'h04, 1, ack);
        #2000; if (uo_out[3] !== 1'b1 || uo_out[4] !== 1'b1) begin errors = errors + 1; $display("FAIL: OUT register, uo_out %b", uo_out); end
        wbuf[0] = 8'h01; xwrite(7'h2A, 8'h04, 1, ack);
        #2000; if (uo_out[3] !== 1'b1 || uo_out[4] !== 1'b0) begin errors = errors + 1; $display("FAIL: OUT register bit 1, uo_out %b", uo_out); end
        inputs = 4'b1010; #1000; expect_reg(8'h05, 8'h0A, "INPUTS register"); inputs = 4'b0101; #1000; expect_reg(8'h05, 8'h05, "INPUTS register");
        wbuf[0] = 8'h55; xwrite(7'h2A, 8'h00, 1, ack); expect_reg(8'h00, 8'hC5, "ID is read only");
        wbuf[0] = 8'h77; xwrite(7'h2A, 8'h07, 1, ack); expect_reg(8'h07, 8'h77, "SCRATCH register");
        $display("[SIM] 3. OUT, INPUTS, SCRATCH; the ID register is read only");

        // ---- 4. transaction counter, wrap of the pointer in a burst read
        xread(7'h2A, 8'h06, 4, ack);
        cnt0 = rbuf[0];
        if (rbuf[1] !== 8'h77 || rbuf[2] !== 8'hC5 || rbuf[3] !== 8'h40) begin errors = errors + 1; $display("FAIL: burst read over the end of the registers %02x %02x %02x %02x", rbuf[0], rbuf[1], rbuf[2], rbuf[3]); end
        xread(7'h2A, 8'h06, 1, ack);
        if (rbuf[0] !== cnt0 + 8'd1) begin errors = errors + 1; $display("FAIL: COUNT %02x then %02x", cnt0, rbuf[0]); end
        $display("[SIM] 4. burst read wraps from register 7 to 0; COUNT %02x -> %02x", cnt0, rbuf[0]);

        // ---- 5. another address gets no acknowledge and the bus stays free
        xwrite(7'h2B, 8'h01, 1, ack); if (ack) begin errors = errors + 1; $display("FAIL: acknowledge for another address"); end
        xread(7'h29, 8'h01, 1, ack);  if (ack) begin errors = errors + 1; $display("FAIL: acknowledge for another address (read)"); end
        expect_reg(8'h01, 8'h40, "register after the foreign address");
        if (sda !== 1'b1 || scl !== 1'b1) begin errors = errors + 1; $display("FAIL: bus not free"); end
        $display("[SIM] 5. another address: no acknowledge, no disturbance");

        // ---- 6. fast mode, 400 kHz
        Q = 625.0;
        expect_reg(8'h00, 8'hC5, "ID register 400 kHz");
        wbuf[0] = 8'h11; wbuf[1] = 8'h22; wbuf[2] = 8'h33;
        xwrite(7'h2A, 8'h01, 3, ack); if (!ack) begin errors = errors + 1; $display("FAIL: 400 kHz write not acknowledged"); end
        xread(7'h2A, 8'h01, 3, ack);
        if (rbuf[0] !== 8'h11 || rbuf[1] !== 8'h22 || rbuf[2] !== 8'h33) begin errors = errors + 1; $display("FAIL: 400 kHz burst read %02x %02x %02x", rbuf[0], rbuf[1], rbuf[2]); end
        xread(7'h2A, 8'h00, 8, ack);
        if (rbuf[0] !== 8'hC5 || rbuf[1] !== 8'h11 || rbuf[7] !== 8'h77) begin errors = errors + 1; $display("FAIL: 400 kHz read of all registers"); end
        $display("[SIM] 6. fast mode 400 kHz: write, burst read, read of all eight registers");

        if (errors == 0) $display("I2C_SLAVE SIM PASS");
        else begin $display("I2C_SLAVE SIM FAIL (%0d errors)", errors); $fatal(1); end
        $finish;
    end

    initial begin
        #40000000;
        $display("FAIL: timeout");
        $fatal(1);
    end

endmodule
