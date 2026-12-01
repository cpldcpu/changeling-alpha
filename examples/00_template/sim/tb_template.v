// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level dual-mode testbench (+mode=spi or +mode=1w) for examples/00_template.

`default_nettype none
`timescale 1ns/1ps

module tb_template;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg host_ow_oe, host_ow_out;
    wire ow_bus = ((host_ow_oe && !host_ow_out) || (uio_oe[7] && !uio_out[7])) ? 1'b0 : 1'b1;
    wire [7:0] uio_in = {ow_bus, 7'b0000000};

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

    reg [15:0] fw0_mem [0:1023];
    reg [8*256-1:0] fw_path;
    reg [8*16-1:0] mode_str;
    reg use_1w;
    integer idx, nwords, off, chunk, j;
    reg [7:0] b0, b1, exp_b;
    reg [8*32-1:0] line_buf;
    integer line_len;

    task mbx_read_line(output [8*32-1:0] out_buf, output integer out_len);
        integer tmo;
        reg done;
        begin
            out_buf = {32{8'h00}};
            out_len = 0;
            done = 1'b0;
            tmo = 0;
            while (!done && tmo < 1000) begin
                if (use_1w) begin
                    ow_send(8'h08); ow_recv(b0); ow_recv(b1);
                end else begin
                    spi_start; spi_byte(8'h08, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1); spi_stop;
                end
                if (b0[6] == 1'b0) begin
                    if (out_len < 32) begin
                        out_buf = {out_buf[8*31-1:0], b1};
                        out_len = out_len + 1;
                    end
                    if (b1 == 8'h0A) done = 1'b1;
                end else begin
                    #500;
                    tmo = tmo + 1;
                end
            end
            if (!done) begin
                $display("FAIL: mbx_read_line timeout (len=%0d buf=%0s)", out_len, out_buf);
                $fatal(1);
            end
        end
    endtask

    initial begin
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/app.hex";
        if (!$value$plusargs("mode=%s", mode_str)) mode_str = "spi";
        use_1w = (mode_str == "1w");

        for (idx = 0; idx < 1024; idx = idx + 1) fw0_mem[idx] = 16'hxxxx;
        $readmemh(fw_path, fw0_mem);
        nwords = 0;
        while (nwords < 1024 && fw0_mem[nwords] !== 16'hxxxx) nwords = nwords + 1;

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010; // CS_N=1, CLK_STRAP=0
        host_ow_oe = 1'b0; host_ow_out = 1'b1;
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

        // Load Core 0 firmware in chunks <= 256 bytes and readback-verify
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
        #5000;

        if (uo_out[0] !== 1'b1 || uo_out[3] !== 1'b0 || uio_oe[0] !== 1'b1 || uio_out[0] !== 1'b0) begin
            $display("FAIL: initial GPIO unexpected (uo_out=%b uio_oe=%b uio_out=%b)", uo_out, uio_oe, uio_out);
            $fatal(1);
        end

        // 1. Read startup mbx_printf banner
        mbx_read_line(line_buf, line_len);
        if (line_len !== 14 || line_buf !== "Changeling OK\n") begin
            $display("FAIL: banner expected 'Changeling OK\\n' (len=14), got len=%0d '%0s'", line_len, line_buf);
            $fatal(1);
        end

        // 2. Send 0x41 ('A') via 0x07 and read formatted line + verify GPIO toggled
        if (use_1w) begin
            ow_send(8'h07); ow_send(8'h41);
        end else begin
            spi_start; spi_byte(8'h07, b0); spi_byte(8'h41, b0); spi_stop;
        end
        mbx_read_line(line_buf, line_len);
        if (line_len !== 16 || line_buf !== "#1 rx=0x41 (65)\n" || uo_out[3] !== 1'b1 || uio_out[0] !== 1'b1) begin
            $display("FAIL: line 2 expected '#1 rx=0x41 (65)\\n', got len=%0d '%0s' (uo3=%b uio0=%b)",
                     line_len, line_buf, uo_out[3], uio_out[0]);
            $fatal(1);
        end

        // 3. Send 0xFE (-2) via full-duplex 0x0C exchange and verify signed %d formatting + GPIO toggle back
        if (use_1w) begin
            ow_send(8'h0C); ow_send(8'hFE); ow_recv(b0); ow_recv(b1);
        end else begin
            spi_start; spi_byte(8'h0C, b0); spi_byte(8'hFE, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1); spi_stop;
        end
        mbx_read_line(line_buf, line_len);
        if (line_len !== 16 || line_buf !== "#2 rx=0xFE (-2)\n" || uo_out[3] !== 1'b0 || uio_out[0] !== 1'b0) begin
            $display("FAIL: line 3 expected '#2 rx=0xFE (-2)\\n', got len=%0d '%0s' (uo3=%b uio0=%b)",
                     line_len, line_buf, uo_out[3], uio_out[0]);
            $fatal(1);
        end

        $display("TEMPLATE SIM PASS (mode=%0s, fw_words=%0d)", use_1w ? "1w" : "spi", nwords);
        $finish(0);
    end

endmodule
