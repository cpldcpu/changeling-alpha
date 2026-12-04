// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level CAN 2.0A (250 kbit/s) testbench for examples/11_can_bus.
// Works on both ARCH=alpha-lite and ARCH=alpha.

`default_nettype none
`timescale 1ns/1ps

module tb_can_bus;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg bfm_tx = 1'b1;

    // Wired-AND CAN bus: recessive=1, dominant=0
    wire dut_tx = uio_oe[0] ? uio_out[0] : 1'b1;
    wire can_bus = dut_tx & bfm_tx;
    wire [7:0] uio_in = {6'b000000, can_bus, 1'b0};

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

    // ---- ISO 11898 CAN 2.0A Bus BFM (250 kbit/s nominal = 4000 ns/bit)
    real can_bit_ns = 4000.0;
    reg [14:0] can_crc;
    reg        st_last;
    integer    st_cnt;

    task can_crc_step(input b);
        reg fb;
        begin
            fb = can_crc[14] ^ b;
            can_crc = {can_crc[13:0], 1'b0} ^ (fb ? 15'h4599 : 15'h0000);
        end
    endtask

    task can_send_raw_bit(input b);
        begin
            bfm_tx = b;
            #(can_bit_ns);
        end
    endtask

    task can_send_stuffed_bit(input b);
        begin
            can_send_raw_bit(b);
            if (b == st_last) begin
                st_cnt = st_cnt + 1;
            end else begin
                st_last = b;
                st_cnt  = 1;
            end
            if (st_cnt == 5) begin
                can_send_raw_bit(~b);
                st_last = ~b;
                st_cnt  = 1;
            end
        end
    endtask

    reg [7:0] tx_data [0:7];
    task can_bfm_send(input [10:0] id, input [3:0] dlc, input flip_crc, input exp_ack);
        integer i, k;
        reg ack_seen;
        begin
            can_crc = 15'h0000;
            st_last = 1'b1;
            st_cnt  = 0;

            can_crc_step(1'b0); can_send_stuffed_bit(1'b0); // SOF
            for (i = 10; i >= 0; i = i - 1) begin
                can_crc_step(id[i]); can_send_stuffed_bit(id[i]);
            end
            for (i = 0; i < 3; i = i + 1) begin
                can_crc_step(1'b0); can_send_stuffed_bit(1'b0); // RTR, IDE, r0
            end
            for (i = 3; i >= 0; i = i - 1) begin
                can_crc_step(dlc[i]); can_send_stuffed_bit(dlc[i]);
            end
            for (i = 0; i < dlc; i = i + 1)
                for (k = 7; k >= 0; k = k - 1) begin
                    can_crc_step(tx_data[i][k]); can_send_stuffed_bit(tx_data[i][k]);
                end

            if (flip_crc)
                can_crc = can_crc ^ 15'h0001;
            for (i = 14; i >= 0; i = i - 1)
                can_send_stuffed_bit(can_crc[i]);

            can_send_raw_bit(1'b1); // CRC_DEL
            bfm_tx = 1'b1;          // ACK_SLOT: release bus, sample at 75%
            #(can_bit_ns * 0.75);
            ack_seen = ~can_bus;
            #(can_bit_ns * 0.25);

            if (ack_seen !== exp_ack) begin
                $display("FAIL: CAN ID=%03x ACK mismatch (expected=%b, got=%b)", id, exp_ack, ack_seen);
                $fatal(1);
            end

            can_send_raw_bit(1'b1); // ACK_DEL
            for (i = 0; i < 10; i = i + 1)
                can_send_raw_bit(1'b1); // 7x EOF + 3x IFS
        end
    endtask

    reg [10:0] rx_id;
    reg [3:0]  rx_dlc;
    reg [7:0]  rx_data [0:7];

    task can_bfm_recv_sample(output b);
        begin
            #(can_bit_ns * 0.75);
            b = can_bus;
            #(can_bit_ns * 0.25);
        end
    endtask

    task can_bfm_recv_destuffed(output b);
        reg raw;
        begin
            if (st_cnt == 5) begin
                can_bfm_recv_sample(raw);
                if (raw === st_last) begin
                    $display("FAIL: DUT CAN stuff error at bit!");
                    $fatal(1);
                end
                st_last = raw;
                st_cnt  = 1;
            end
            can_bfm_recv_sample(b);
            if (b == st_last) st_cnt = st_cnt + 1;
            else begin st_last = b; st_cnt = 1; end
        end
    endtask

    task can_bfm_expect_reply(input [10:0] exp_id, input [3:0] exp_dlc);
        integer tmo, i, k;
        reg b, rtr, ide, r0;
        reg [14:0] rx_crc, exp_crc;
        begin
            // Wait for SOF falling edge
            tmo = 0;
            while (can_bus !== 1'b0 && tmo < 10000) begin #50; tmo = tmo + 1; end
            if (can_bus !== 1'b0) begin
                $display("FAIL: timed out waiting for DUT CAN TX SOF");
                $fatal(1);
            end

            can_crc = 15'h0000;
            st_last = 1'b1;
            st_cnt  = 0;

            can_bfm_recv_destuffed(b);
            if (b !== 1'b0) begin $display("FAIL: bad DUT SOF"); $fatal(1); end
            can_crc_step(1'b0);

            rx_id = 11'd0;
            for (i = 10; i >= 0; i = i - 1) begin
                can_bfm_recv_destuffed(b); rx_id[i] = b; can_crc_step(b);
            end
            can_bfm_recv_destuffed(rtr); can_crc_step(rtr);
            can_bfm_recv_destuffed(ide); can_crc_step(ide);
            can_bfm_recv_destuffed(r0);  can_crc_step(r0);

            rx_dlc = 4'd0;
            for (i = 3; i >= 0; i = i - 1) begin
                can_bfm_recv_destuffed(b); rx_dlc[i] = b; can_crc_step(b);
            end

            if (rx_id !== exp_id || rx_dlc !== exp_dlc || rtr !== 1'b0 || ide !== 1'b0) begin
                $display("FAIL: reply header mismatch exp=%03x/%0d got=%03x/%0d", exp_id, exp_dlc, rx_id, rx_dlc);
                $fatal(1);
            end

            for (i = 0; i < rx_dlc; i = i + 1)
                for (k = 7; k >= 0; k = k - 1) begin
                    can_bfm_recv_destuffed(b); rx_data[i][k] = b; can_crc_step(b);
                end

            exp_crc = can_crc;
            rx_crc  = 15'd0;
            for (i = 14; i >= 0; i = i - 1) begin
                can_bfm_recv_destuffed(b); rx_crc[i] = b;
            end
            if (rx_crc !== exp_crc) begin
                $display("FAIL: DUT TX CRC-15 mismatch exp=%04x got=%04x", exp_crc, rx_crc);
                $fatal(1);
            end

            can_bfm_recv_sample(b); // CRC_DEL
            if (b !== 1'b1) begin $display("FAIL: missing CRC_DEL=1"); $fatal(1); end

            // Drive dominant ACK in ACK_SLOT
            bfm_tx = 1'b0;
            #(can_bit_ns);
            bfm_tx = 1'b1;

            // Consume ACK_DEL + 7x EOF
            for (i = 0; i < 8; i = i + 1) begin
                can_bfm_recv_sample(b);
                if (b !== 1'b1) begin $display("FAIL: non-recessive ACK_DEL/EOF bit %0d", i); $fatal(1); end
            end
        end
    endtask

    reg [8*256-1:0] fw_path;
    reg [7:0] d;

    initial begin
        if (!$value$plusargs("fw=%s", fw_path)) fw_path = "build/alpha-lite/app.hex";

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        #200; rst_n = 1'b1; #200;

        load_hex(fw_path);
        spi_start; spi_byte(8'h04, d); spi_byte(8'h00, d); spi_stop;

        mbx_expect("CAN READY\n", 10);

        // 1. Standard frame ID=0x123 DLC=4 {00, FF, 55, AA} (stresses dominant+recessive bit stuffing)
        tx_data[0] = 8'h00; tx_data[1] = 8'hFF; tx_data[2] = 8'h55; tx_data[3] = 8'hAA;
        can_bfm_send(11'h123, 4'd4, 1'b0, 1'b1);
        mbx_expect("RX 123 4 00 FF 55 AA\n", 21);

        can_bfm_expect_reply(11'h124, 4'd4);
        if (rx_data[0] !== 8'hFF || rx_data[1] !== 8'h00 || rx_data[2] !== 8'hAA || rx_data[3] !== 8'h55) begin
            $display("FAIL: reply #1 payload mismatch");
            $fatal(1);
        end
        mbx_expect("TX 124 ACK\n", 11);
        $display("[SIM] 1. CAN 0x123 RX + ACK + 0x124 reply (00/FF bit-stuffing) OK");

        // 2. Deliberately corrupted CRC -> DUT must NOT ACK and must print RX ERR
        tx_data[0] = 8'hCA; tx_data[1] = 8'hFE;
        can_bfm_send(11'h321, 4'd2, 1'b1, 1'b0);
        mbx_expect("RX ERR\n", 7);
        $display("[SIM] 2. Corrupted CRC-15 rejected without ACK OK");

        // 3. +1.5% bit-time offset frame ID=0x7DF DLC=2 {02, 01} -> tests edge resync
        can_bit_ns = 4060.0;
        tx_data[0] = 8'h02; tx_data[1] = 8'h01;
        can_bfm_send(11'h7DF, 4'd2, 1'b0, 1'b1);
        can_bit_ns = 4000.0;
        mbx_expect("RX 7DF 2 02 01\n", 15);

        can_bfm_expect_reply(11'h7E0, 4'd2);
        if (rx_data[0] !== 8'hFD || rx_data[1] !== 8'hFE) begin
            $display("FAIL: reply #2 payload mismatch");
            $fatal(1);
        end
        mbx_expect("TX 7E0 ACK\n", 11);
        $display("[SIM] 3. CAN +1.5%% bit-rate offset edge resync + reply OK");

        $display("CAN_BUS SIM PASS");
        $finish(0);
    end

endmodule
