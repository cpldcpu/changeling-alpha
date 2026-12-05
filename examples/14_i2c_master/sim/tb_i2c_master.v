// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for examples/14_i2c_master. Works on both ARCH=alpha-lite and ARCH=alpha.
// Bus: uio[4] SDA, uio[5] SCL, open drain with pull-ups. Devices on the bus (written from the I2C definition, UM10204):
//   - a 24C02-type EEPROM at 0x50: 256 bytes, 8-byte pages, internal write cycle of 120 us in which it does not answer
//   - a register device at 0x1C that returns its address xor 0xA5 in every register
// Checks the messages from the firmware, the data in the EEPROM, the SCL frequency (100 kHz) and the bus rules (SDA does
// not change while SCL is high except for START and STOP).

`default_nettype none
`timescale 1ns/1ps

module i2c_eeprom #(parameter [6:0] ADDR = 7'h50, parameter integer PAGE = 8, parameter integer TWR_NS = 120000) (
    input  wire scl,
    input  wire sda,
    output reg  sda_low
);
    localparam S_IDLE = 0, S_ADDR = 1, S_PTR = 2, S_WR = 3, S_RD = 4, S_RDEND = 5;
    reg [7:0] mem [0:255];
    reg [7:0] sh, ptr, out;
    integer st, cnt, i;
    reg rw;
    real busy_until;
    integer n_writes, n_nack_busy, n_starts;
    initial begin
        for (i = 0; i < 256; i = i + 1) mem[i] = 8'hFF;
        st = S_IDLE; cnt = 0; sda_low = 1'b0; busy_until = 0.0; ptr = 0; n_writes = 0; n_nack_busy = 0; n_starts = 0;
    end
    always @(negedge sda) if (scl) begin st = S_ADDR; cnt = 0; n_starts = n_starts + 1; end
    always @(posedge sda) if (scl) begin
        if (st == S_WR && n_writes > 0) busy_until = $realtime + TWR_NS;
        st = S_IDLE; sda_low = 1'b0;
    end
    always @(posedge scl) if (st != S_IDLE) begin
        if (cnt < 8) begin sh = {sh[6:0], sda}; cnt = cnt + 1; end
        else begin
            cnt = 9;
            if (st == S_RD && sda) st = S_RDEND;
        end
    end
    always @(negedge scl) if (st != S_IDLE) begin
        if (cnt == 8) begin
            sda_low = 1'b0;
            case (st)
                S_ADDR: begin
                    rw = sh[0];
                    if (sh[7:1] == ADDR) begin
                        if ($realtime < busy_until) begin n_nack_busy = n_nack_busy + 1; st = S_IDLE; end
                        else sda_low = 1'b1;
                    end else st = S_IDLE;
                end
                S_PTR: begin ptr = sh; sda_low = 1'b1; n_writes = 0; end
                S_WR: begin
                    mem[ptr] = sh; n_writes = n_writes + 1;
                    ptr = (ptr & ~(PAGE - 1)) | ((ptr + 1) & (PAGE - 1));
                    sda_low = 1'b1;
                end
                default: ;
            endcase
        end else if (cnt == 9) begin
            cnt = 0;
            if (st == S_ADDR) st = rw ? S_RD : S_PTR;
            else if (st == S_PTR) st = S_WR;
            if (st == S_RD) begin out = mem[ptr]; ptr = ptr + 1; sda_low = ~out[7]; end
            else sda_low = 1'b0;
        end else begin
            sda_low = (st == S_RD) ? ~out[7 - cnt] : 1'b0;
        end
    end
endmodule

module i2c_regdev #(parameter [6:0] ADDR = 7'h1C) (
    input  wire scl,
    input  wire sda,
    output reg  sda_low
);
    reg [7:0] sh, out;
    integer st, cnt;           // st: 0 idle, 1 address, 2 write data, 3 read data, 4 after NACK
    reg rw;
    initial begin st = 0; cnt = 0; sda_low = 1'b0; end
    always @(negedge sda) if (scl) begin st = 1; cnt = 0; end
    always @(posedge sda) if (scl) begin st = 0; sda_low = 1'b0; end
    always @(posedge scl) if (st != 0) begin
        if (cnt < 8) begin sh = {sh[6:0], sda}; cnt = cnt + 1; end
        else begin cnt = 9; if (st == 3 && sda) st = 4; end
    end
    always @(negedge scl) if (st != 0) begin
        if (cnt == 8) begin
            sda_low = 1'b0;
            if (st == 1) begin rw = sh[0]; if (sh[7:1] == ADDR) sda_low = 1'b1; else st = 0; end
            else if (st == 2) sda_low = 1'b1;
        end else if (cnt == 9) begin
            cnt = 0;
            if (st == 1) st = rw ? 3 : 2;
            if (st == 3) begin out = {ADDR, 1'b0} ^ 8'hA5; sda_low = ~out[7]; end else sda_low = 1'b0;
        end else sda_low = (st == 3) ? ~out[7 - cnt] : 1'b0;
    end
endmodule

module tb_i2c_master;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    wire dut_sda_low = uio_oe[4] & ~uio_out[4];
    wire dut_scl_low = uio_oe[5] & ~uio_out[5];
    wire ee_low, rg_low;
    wire sda = ~(dut_sda_low | ee_low | rg_low);
    wire scl = ~dut_scl_low;
    wire [7:0] uio_in = {2'b00, scl, sda, 4'b0000};

    i2c_eeprom #(.ADDR(7'h50)) ee (.scl(scl), .sda(sda), .sda_low(ee_low));
    i2c_regdev #(.ADDR(7'h1C)) rg (.scl(scl), .sda(sda), .sda_low(rg_low));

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

    // ---- bus monitor: SCL period inside a byte, bus rules
    real t_rise = 0.0, per_min = 1e9, per_max = 0.0;
    integer nrise = 0, bus_err = 0, byte_clk = 0;
    always @(negedge sda) if (scl) byte_clk = 0;
    always @(posedge sda) if (scl) byte_clk = 0;
    always @(posedge scl) begin
        if (byte_clk > 0 && byte_clk < 8) begin
            if ($realtime - t_rise < per_min) per_min = $realtime - t_rise;
            if ($realtime - t_rise > per_max) per_max = $realtime - t_rise;
        end
        t_rise = $realtime;
        byte_clk = (byte_clk >= 9) ? 1 : byte_clk + 1;
        nrise = nrise + 1;
    end
    // SDA may change while SCL is high only for START and STOP (when a byte is not in progress)
    reg sda_q = 1'b1;
    always @(sda) begin
        if (scl && byte_clk > 1 && byte_clk < 9 && $realtime > 1000.0) begin
            bus_err = bus_err + 1;
            $display("FAIL: SDA changes while SCL is high inside a byte (clock %0d)", byte_clk);
        end
    end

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
            while (!done && tmo < 20000) begin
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

    reg [1023:0] fw_path;
    integer k;
    initial begin
        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b0000_0010;
        if (!$value$plusargs("fw=%s", fw_path)) begin $display("FAIL: +fw=<hex> required"); $fatal(1); end
        repeat (40) @(posedge clk);
        rst_n = 1'b1;
        repeat (40) @(posedge clk);
        load_hex(fw_path);
        // release the core: control command (the same sequence as the other examples)
        spi_start; spi_byte(8'h04, k[7:0]); spi_byte(8'h00, k[7:0]); spi_stop;

        mbx_expect("I2C MASTER\n", 11);
        mbx_expect("SCAN 1C 50\n", 11);
        mbx_expect("EE WRITE OK\n", 12);
        mbx_expect("EE READ OK\n", 11);
        mbx_expect("EE RANDOM OK\n", 13);
        mbx_expect("NACK OK\n", 8);
        mbx_expect("DONE\n", 5);

        // data in the EEPROM and bus checks
        for (k = 0; k < 8; k = k + 1)
            if (ee.mem[8 + k] !== 8'hA0 + 3 * k) begin $display("FAIL: EEPROM byte %0d is %02x", k, ee.mem[8 + k]); $fatal(1); end
        if (ee.mem[7] !== 8'hFF || ee.mem[16] !== 8'hFF) begin $display("FAIL: EEPROM written outside the page"); $fatal(1); end
        if (ee.n_nack_busy == 0) begin $display("FAIL: acknowledge polling did not see the write cycle"); $fatal(1); end
        if (bus_err != 0) begin $display("FAIL: %0d bus errors", bus_err); $fatal(1); end
        if (per_min < 9500.0 || per_max > 10600.0) begin
            $display("FAIL: SCL period %0.2f..%0.2f ns, expected 10 us", per_min, per_max); $fatal(1);
        end
        $display("I2C_MASTER SIM PASS (SCL period %0.2f..%0.2f us, %0d SCL pulses, EEPROM busy answers %0d)",
                 per_min / 1000.0, per_max / 1000.0, nrise, ee.n_nack_busy);
        $finish;
    end

    initial begin
        #200000000;
        $display("FAIL: timeout");
        $fatal(1);
    end

endmodule
