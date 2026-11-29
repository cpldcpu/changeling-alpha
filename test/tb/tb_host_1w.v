// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Pin-level testbench for the Changeling-alpha 1-wire auto-baud UART host link (uio[7])
// alongside the 4-pin SPI host link (ui_in[2:0], uo_out[0]), plus 0x9F ID, 0x0C exchange,
// and uo_out[0] GPIO reclamation when CS_N == 1.

`default_nettype none
`timescale 1ns/1ps

module tb_host_1w;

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

    // 60.000 MHz external clock
    initial begin
        clk = 1'b0;
        forever #8.333 clk = ~clk;
    end

    real ow_bit_ns = 1000.0; // 1,000,000 bps initially

    task ow_break(input real dur_ns);
        begin
            host_ow_oe  = 1'b1;
            host_ow_out = 1'b0;
            #(dur_ns);
            host_ow_oe  = 1'b0;
            host_ow_out = 1'b1;
            #(2.0 * ow_bit_ns);
        end
    endtask

    task ow_send(input [7:0] b);
        integer i;
        begin
            host_ow_oe  = 1'b1;
            host_ow_out = 1'b0; // START
            #(ow_bit_ns);
            for (i = 0; i < 8; i = i + 1) begin
                host_ow_out = b[i];
                #(ow_bit_ns);
            end
            host_ow_out = 1'b1; // STOP
            #(ow_bit_ns);
            host_ow_oe  = 1'b0;
            #(ow_bit_ns * 0.25);
        end
    endtask

    task ow_recv(output [7:0] b);
        integer i, tmo;
        begin
            tmo = 0;
            while (ow_bus !== 1'b0 && tmo < 2000) begin
                #(ow_bit_ns * 0.05);
                tmo = tmo + 1;
            end
            if (ow_bus !== 1'b0) begin
                $display("FAIL: 1-wire RX timeout at %0t (ow_st=%0d ow_bit=%0d ow_slot=%0d cmd=%02x ow_sh=%02x)",
                         $time, user_project.chip.u.host.ow_st, user_project.chip.u.host.ow_bit,
                         user_project.chip.u.host.ow_slot, user_project.chip.u.host.cmd,
                         user_project.chip.u.host.ow_sh);
                $fatal(1);
            end
            #(ow_bit_ns * 0.5);
            if (ow_bus !== 1'b0) begin
                $display("FAIL: 1-wire RX false start bit at %0t", $time);
                $fatal(1);
            end
            b = 8'h00;
            for (i = 0; i < 8; i = i + 1) begin
                #(ow_bit_ns);
                b[i] = ow_bus;
            end
            #(ow_bit_ns);
            if (ow_bus !== 1'b1) begin
                $display("FAIL: 1-wire RX missing stop bit at %0t", $time);
                $fatal(1);
            end
            #(ow_bit_ns * 0.25);
        end
    endtask

    task ow_sync(input real bit_ns, input real brk_ns);
        begin
            ow_bit_ns = bit_ns;
            ow_break(brk_ns);
            ow_send(8'h55);
            #(2.0 * ow_bit_ns);
        end
    endtask

    // SPI helpers for coexistence test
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

    reg [7:0] prog [0:23];
    reg [7:0] prog2 [0:23];
    reg [7:0] rbuf [0:23];
    reg [7:0] b0, b1, b2, b3, pc_hi0, pc_lo0;
    integer k;

    initial begin
        // Tiny Core 0 test program (12 words = 24 bytes):
        //   0: ldi  r16, 0x01   (E001)  -> 01 E0
        //   1: out  PORTC, r16  (B904)  -> 04 B9
        //   2: in   r16, MBSTAT (B10C)  -> 0C B1
        //   3: sbrs r16, 7      (FF07)  -> 07 FF   (wait RXF)
        //   4: rjmp 2           (CFFD)  -> FD CF
        //   5: in   r17, MBDATA (B11D)  -> 1D B1
        //   6: subi r17, 0xFF   (5F1F)  -> 1F 5F   (r17 += 1)
        //   7: in   r16, MBSTAT (B10C)  -> 0C B1
        //   8: sbrs r16, 6      (FF06)  -> 06 FF   (wait TXE)
        //   9: rjmp 7           (CFFD)  -> FD CF
        //  10: out  MBDATA, r17 (B91D)  -> 1D B9
        //  11: rjmp 2           (CFF6)  -> F6 CF
        prog[0]  = 8'h01; prog[1]  = 8'hE0;
        prog[2]  = 8'h04; prog[3]  = 8'hB9;
        prog[4]  = 8'h0C; prog[5]  = 8'hB1;
        prog[6]  = 8'h07; prog[7]  = 8'hFF;
        prog[8]  = 8'hFD; prog[9]  = 8'hCF;
        prog[10] = 8'h1D; prog[11] = 8'hB1;
        prog[12] = 8'h1F; prog[13] = 8'h5F;
        prog[14] = 8'h0C; prog[15] = 8'hB1;
        prog[16] = 8'h06; prog[17] = 8'hFF;
        prog[18] = 8'hFD; prog[19] = 8'hCF;
        prog[20] = 8'h1D; prog[21] = 8'hB9;
        prog[22] = 8'hF6; prog[23] = 8'hCF;

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010; // CS_N=1, CLK_STRAP=0
        host_ow_oe = 1'b0; host_ow_out = 1'b1;
        #200; rst_n = 1'b1; #500;

        // 1. 1-Wire Auto-Baud @ 1,000,000 bps -> 0x9F ID & 0x05 Status
        ow_sync(1000.0, 12000.0);
        ow_send(8'h9F); ow_recv(b0); ow_recv(b1);
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: 1W ID expected CA 01, got %02x %02x", b0, b1); $fatal(1);
        end
        ow_send(8'h05); ow_recv(b0); ow_recv(b1); ow_recv(b2); ow_recv(b3);
        if (b0[7] !== 1'b1 || b1[6] !== 1'b1) begin
            $display("FAIL: 1W initial status bad %02x %02x", b0, b1); $fatal(1);
        end
        $display("[1W] 1. 1Mbps auto-baud + 0x9F ID (CA 01) + 0x05 Status OK");

        // 2. 1-Wire burst write 24 bytes to Core 0 code memory (0x4000) and readback verify
        ow_send(8'h02); ow_send(8'h40); ow_send(8'h00); ow_send(8'd23);
        for (k = 0; k < 24; k = k + 1) ow_send(prog[k]);
        #(2.0 * ow_bit_ns);
        ow_send(8'h03); ow_send(8'h40); ow_send(8'h00); ow_send(8'd23);
        for (k = 0; k < 24; k = k + 1) begin
            ow_recv(rbuf[k]);
            if (rbuf[k] !== prog[k]) begin
                $display("FAIL: 1W verify idx %0d expected %02x got %02x", k, prog[k], rbuf[k]);
                $fatal(1);
            end
        end
        $display("[1W] 2. 1-wire 24B Code0 write & readback OK");

        // 3. 1-Wire halt, inject, single-step, start Core 0, verify uo_out[0] freed & mailbox works
        ow_send(8'h04); ow_send(8'h01); // c_rst=0, halt core 0
        #1000;
        ow_send(8'h06); ow_send(8'hE5); ow_send(8'h0A); // inject ldi r16, 0x5A
        #1000;
        ow_send(8'h05); ow_recv(b0); ow_recv(b1); ow_recv(pc_hi0); ow_recv(pc_lo0);
        ow_send(8'h0A); // single-step PC += 1
        #1000;
        ow_send(8'h05); ow_recv(b0); ow_recv(b1); ow_recv(b2); ow_recv(b3);
        if ({b2[2:0], b3} !== ({pc_hi0[2:0], pc_lo0} + 11'd1)) begin
            $display("FAIL: 1W step expected PC=%04x+1, got %02x%02x (st=%02x %02x)",
                     {pc_hi0[2:0], pc_lo0}, b2, b3, b0, b1);
            $fatal(1);
        end
        ow_send(8'h04); ow_send(8'h80); #500; // reset PC back to 0 cleanly
        ow_send(8'h04); ow_send(8'h00); #5000; // run Core 0
        if (uo_out[0] !== 1'b1) begin
            $display("FAIL: uo_out[0] not freed for PORTC[0] when CS_N=1 (uo_out=%b)", uo_out);
            $fatal(1);
        end

        // Mailbox 0x07 write + 0x08 read
        ow_send(8'h07); ow_send(8'h41); #5000;
        ow_send(8'h08); ow_recv(b0); ow_recv(b1);
        if (b0[6] !== 1'b0 || b1 !== 8'h42) begin
            $display("FAIL: 1W mailbox 0x07/0x08 expected TXE=0 data=42, got %02x %02x", b0, b1);
            $fatal(1);
        end

        // Full-duplex 0x0C exchange
        ow_send(8'h0C); ow_send(8'h50); ow_recv(b0); ow_recv(b1);
        #5000;
        ow_send(8'h0C); ow_send(8'h60); ow_recv(b0); ow_recv(b1);
        if (b0[6] !== 1'b0 || b1 !== 8'h51) begin
            $display("FAIL: 1W mailbox 0x0C expected TXE=0 data=51, got %02x %02x", b0, b1);
            $fatal(1);
        end
        #5000;
        $display("[1W] 3. Halt/Inject/Step, uo_out[0] GPIO reclaim, and Mailbox 0x07/0x08/0x0C OK");

        // 4. Mid-command BREAK abort + re-sync at 115,200 bps
        ow_send(8'h02); ow_send(8'h00); // aborted partial write
        ow_sync(8680.556, 120000.0);    // 115,200 bps sync after 120 us BREAK
        ow_send(8'h9F); ow_recv(b0); ow_recv(b1);
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: 115.2k re-sync ID mismatch %02x %02x", b0, b1); $fatal(1);
        end
        ow_send(8'h08); ow_recv(b0); ow_recv(b1);
        if (b0[6] !== 1'b0 || b1 !== 8'h61) begin
            $display("FAIL: expected buffered 0x61 after BREAK, got %02x %02x", b0, b1); $fatal(1);
        end
        $display("[1W] 4. Mid-command BREAK abort + 115.2k re-sync OK");

        // 5. Untrimmed internal ring oscillator boot (CLK_STRAP=1, ~44.5 MHz) @ 230,400 bps
        rst_n = 1'b0; ui_in[3] = 1'b1;
        #200; rst_n = 1'b1; #100000; // wait for internal ring OSCRUN + presence
        ow_sync(4340.278, 50000.0);  // 230,400 bps
        ow_send(8'h9F); ow_recv(b0); ow_recv(b1);
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: untrimmed INT ring ID mismatch %02x %02x", b0, b1); $fatal(1);
        end
        ow_send(8'h02); ow_send(8'h00); ow_send(8'h40); ow_send(8'd3);
        ow_send(8'hDE); ow_send(8'hAD); ow_send(8'hBE); ow_send(8'hEF);
        #(2.0 * ow_bit_ns);
        ow_send(8'h03); ow_send(8'h00); ow_send(8'h40); ow_send(8'd3);
        ow_recv(rbuf[0]); ow_recv(rbuf[1]); ow_recv(rbuf[2]); ow_recv(rbuf[3]);
        if (rbuf[0] !== 8'hDE || rbuf[1] !== 8'hAD || rbuf[2] !== 8'hBE || rbuf[3] !== 8'hEF) begin
            $display("FAIL: INT ring SRAM mismatch %02x %02x %02x %02x", rbuf[0], rbuf[1], rbuf[2], rbuf[3]);
            $fatal(1);
        end
        $display("[1W] 5. Untrimmed internal ring osc (CLK_STRAP=1) @ 230.4k OK");

        // 6. SPI coexistence: drop CS_N and run 0x9F xx -> CA 01 ID over SPI
        ui_in[3] = 1'b0; rst_n = 1'b0; #200; rst_n = 1'b1; #200;
        spi_start;
        spi_byte(8'h9F, b0);
        spi_byte(8'h00, b0); // dummy turnaround byte (matches 0x05/0x08 SPI convention)
        spi_byte(8'h00, b0);
        spi_byte(8'h00, b1);
        spi_stop;
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: SPI 0x9F ID expected CA 01, got %02x %02x", b0, b1); $fatal(1);
        end
        $display("[1W] 6. SPI coexistence + 0x9F ID OK");

        // 7. HOSTCTL (0x3F5A) CCP-protected OWDIS & SPIDIS lockout + reset recovery
        // Tiny Core 0 test program (12 words = 24 bytes):
        //   0: ldi  r30, 0x5A (E5EA) -> EA E5   (Z = 0x3F5A = REG_HOSTCTL)
        //   1: ldi  r31, 0x3F (E3FF) -> FF E3
        //   2: ldi  r16, 0x01 (E001) -> 01 E0   (HOSTCTL_OWDIS)
        //   3: ldi  r17, 0xD8 (ED18) -> 18 ED   (CCP_SIGNATURE)
        //   4: st   Z, r16    (8300) -> 00 83   (unprotected write -> ignored)
        //   5: ld   r18, Z    (8120) -> 20 81   (read HOSTCTL -> 0x00)
        //   6: out  MBDATA,r18(B92D) -> 2D B9   (publish readback in MBDATA)
        //   7: out  CCP, r17  (BF1C) -> 1C BF   (unlock CCP)
        //   8: st   Z, r16    (8300) -> 00 83   (protected write -> OWDIS=1)
        //   9: ld   r19, Z    (8130) -> 30 81   (read HOSTCTL -> 0x01)
        //  10: out  PORTC,r19 (B934) -> 34 B9   (drive uo_out[0] = 1)
        //  11: rjmp -1        (CFFF) -> FF CF
        prog2[0]  = 8'hEA; prog2[1]  = 8'hE5;
        prog2[2]  = 8'hFF; prog2[3]  = 8'hE3;
        prog2[4]  = 8'h01; prog2[5]  = 8'hE0;
        prog2[6]  = 8'h18; prog2[7]  = 8'hED;
        prog2[8]  = 8'h00; prog2[9]  = 8'h83;
        prog2[10] = 8'h20; prog2[11] = 8'h81;
        prog2[12] = 8'h2D; prog2[13] = 8'hB9;
        prog2[14] = 8'h1C; prog2[15] = 8'hBF;
        prog2[16] = 8'h00; prog2[17] = 8'h83;
        prog2[18] = 8'h30; prog2[19] = 8'h81;
        prog2[20] = 8'h34; prog2[21] = 8'hB9;
        prog2[22] = 8'hFF; prog2[23] = 8'hCF;

        ui_in = 8'b00000010; rst_n = 1'b0; #200; rst_n = 1'b1; #500;
        ow_sync(1000.0, 12000.0);
        ow_send(8'h02); ow_send(8'h40); ow_send(8'h00); ow_send(8'd23);
        for (k = 0; k < 24; k = k + 1) ow_send(prog2[k]);
        #(2.0 * ow_bit_ns);
        ow_send(8'h04); ow_send(8'h00); // release Core 0
        #5000;

        if (uo_out[0] !== 1'b1 || user_project.chip.u.host.ow_dis !== 1'b1) begin
            $display("FAIL: OWDIS firmware set failed (uo_out[0]=%b ow_dis=%b)",
                     uo_out[0], user_project.chip.u.host.ow_dis);
            $fatal(1);
        end
        // Verify 1-wire ignores BREAK + 0x55 + 0x9F while OWDIS=1
        ow_sync(1000.0, 12000.0);
        ow_send(8'h9F);
        #5000;
        if (user_project.chip.u.host.ow_st !== 3'd0 || user_project.chip.u.host.ow_oe !== 1'b0 || ow_bus !== 1'b1) begin
            $display("FAIL: 1-wire reacted while OWDIS=1 (ow_st=%0d ow_oe=%b ow_bus=%b)",
                     user_project.chip.u.host.ow_st, user_project.chip.u.host.ow_oe, ow_bus);
            $fatal(1);
        end
        // Verify over SPI: unprotected write returned 0x00 via mailbox, and SPI 0x9F still works
        spi_start;
        spi_byte(8'h08, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1);
        spi_stop;
        if (b0[6] !== 1'b0 || b1 !== 8'h00) begin
            $display("FAIL: expected unprotected HOSTCTL readback=0x00, got st=%02x data=%02x", b0, b1);
            $fatal(1);
        end
        spi_start;
        spi_byte(8'h9F, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1);
        spi_stop;
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: SPI 0x9F failed while OWDIS=1 (%02x %02x)", b0, b1); $fatal(1);
        end

        // Disable SPI (SPIDIS=1, OWDIS=0) via SPI host write
        spi_start; spi_byte(8'h04, b0); spi_byte(8'h80, b0); spi_stop;
        spi_start; spi_byte(8'h02, b0); spi_byte(8'h3F, b0); spi_byte(8'h5A, b0); spi_byte(8'h02, b0); spi_stop;
        if (user_project.chip.u.host.spi_dis !== 1'b1 || user_project.chip.u.host.ow_dis !== 1'b0) begin
            $display("FAIL: SPIDIS write failed (spi_dis=%b ow_dis=%b)",
                     user_project.chip.u.host.spi_dis, user_project.chip.u.host.ow_dis);
            $fatal(1);
        end
        // Pull CS_N=0: miso_oe must stay 0, SPI must not answer, yet 1-wire MUST work even with CS_N=0
        ui_in[1] = 1'b0;
        #200;
        if (user_project.chip.u.miso_oe !== 1'b0) begin
            $display("FAIL: miso_oe remained active while SPIDIS=1"); $fatal(1);
        end
        spi_byte(8'h9F, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1);
        if (b0 === 8'hCA && b1 === 8'h01) begin
            $display("FAIL: SPI responded while SPIDIS=1"); $fatal(1);
        end
        ow_sync(1000.0, 12000.0);
        ow_send(8'h9F); ow_recv(b0); ow_recv(b1);
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: 1-wire failed while SPIDIS=1 & CS_N=0 (%02x %02x)", b0, b1); $fatal(1);
        end

        // Reset restores both OWDIS=0 and SPIDIS=0
        ui_in[1] = 1'b1; rst_n = 1'b0; #200; rst_n = 1'b1; #500;
        if (user_project.chip.u.host.ow_dis !== 1'b0 || user_project.chip.u.host.spi_dis !== 1'b0) begin
            $display("FAIL: reset did not clear HOSTCTL (%b %b)",
                     user_project.chip.u.host.ow_dis, user_project.chip.u.host.spi_dis);
            $fatal(1);
        end
        ow_sync(1000.0, 12000.0);
        ow_send(8'h9F); ow_recv(b0); ow_recv(b1);
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: post-reset 1W 0x9F failed (%02x %02x)", b0, b1); $fatal(1);
        end
        spi_start; spi_byte(8'h9F, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b0); spi_byte(8'h00, b1); spi_stop;
        if (b0 !== 8'hCA || b1 !== 8'h01) begin
            $display("FAIL: post-reset SPI 0x9F failed (%02x %02x)", b0, b1); $fatal(1);
        end
        $display("[1W] 7. HOSTCTL (0x3F5A) OWDIS/SPIDIS lockout & reset recovery OK");

        $display("HOST_1W PASS");
        $finish(0);
    end

endmodule
