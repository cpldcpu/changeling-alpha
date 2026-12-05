// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// Dual-core pin-level RTL testbench for examples/12_usb_eth_bridge (alpha):
//   - 60.000 MHz clock, core0.hex (0x4000) and core1.hex (0x4800) loaded through the host link
//   - USB Full-Speed host model on uio[0] (D+) / uio[1] (D-): CDC-ECM enumeration, bulk frames in both
//     directions, NAK and timeout retries like a host controller (at most 3 errors in a row)
//   - 10BASE-T link partner on uio[2] (TD+, decoded and FCS-checked) and uio[3] (RD+, driven)
//   Checks: link pulses, descriptors (73-byte configuration in two packets, MAC string), USB -> wire frames
//   (short frame padded to 60, short/ZLP/pad-byte endings, 1514 bytes), wire -> USB frames (address filter,
//   bad FCS, multicast filter, ZLP after 128 bytes, 1514 bytes) and both directions at the same time.

`default_nettype none
`timescale 1ns/1ps

module tb_usb_eth_bridge;

    localparam real CLK_HALF_NS = 8.333333;
    localparam real CLK_NS      = 2.0 * CLK_HALF_NS;   // 16.667 ns (60.000 MHz)
    localparam real ETH_BT_CYC  = 6.0;                 // 60 MHz / 10 Mbps = 6 cycles/bit
    localparam real ETH_BT_NS   = ETH_BT_CYC * CLK_NS; // 100.000 ns/bit

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    // USB Full-Speed: 1.5 kOhm pull-up on D+ (idle J: D+=1, D-=0)
    reg host_usb_oe;
    reg host_dp;
    reg host_dm;
    wire dp_bus = host_usb_oe ? host_dp : (uio_oe[0] ? uio_out[0] : 1'b1);
    wire dm_bus = host_usb_oe ? host_dm : (uio_oe[1] ? uio_out[1] : 1'b0);

    // 10BASE-T
    reg  em_pin;                                                    // drives uio[3] (RD+)
    wire td_pin = (uio_oe[2] === 1'b1) ? uio_out[2] : 1'b0;        // uio[2] (TD+)

    wire [7:0] uio_in = {4'b0000, em_pin, td_pin, dm_bus, dp_bus};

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

    // ------------------------------------------------------------------ Host Link SPI loader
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

    task load_hex_at(input [15:0] base_addr, input [8*256-1:0] path, input integer core_id);
        integer fd, nwords, idx;
        reg [15:0] mem [0:1023];
        reg [15:0] w;
        reg [7:0] dummy;
        begin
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
            for (idx = 0; idx < nwords; idx = idx + 1) begin
                host_byte(mem[idx][7:0], dummy);
                host_byte(mem[idx][15:8], dummy);
            end
            host_stop;
            $display("[SIM] Loaded Core %0d: %0d words (%0d bytes)", core_id, nwords, nwords * 2);
        end
    endtask

    // ------------------------------------------------------------------ USB Full-Speed host (12 Mbps)
    localparam real UBIT = 83.333;
    localparam [6:0] DEV_ADDR = 7'd7;

    reg [7:0] htx [0:79];
    reg [7:0] hrx [0:79];
    integer hrn, hones;
    integer usb_retries = 0;
    real t_eop = 0, ans = 0, ans_max = 0.0, ans_min = 99.0;
    reg hl;

    function [7:0] ram8(input [11:0] a);
        reg [31:0] w;
        begin
            w = user_project.chip.u.m_data.u_mem.i_SRAM_1P_behavioral_bm_bist.memory[a[11:2]];
            ram8 = w >> (8 * a[1:0]);
        end
    endfunction

    task dump_ipc;
        integer i;
        begin
            $write("IPC @00B0:");
            for (i = 0; i < 16; i = i + 1) $write(" %02x", ram8(12'h0B0 + i));
            $write("\nRXB @09E0:");
            for (i = 0; i < 16; i = i + 1) $write(" %02x", ram8(12'h9E0 + i));
            $write("\n");
            $display("T0: ctrl=%02x pin=%02x run=%02x tbuf_full=%b tbusy=%b tstage=%0d eopc=%0d tbuf=%02x tsr=%02x stat=%02x | R0 stat=%02x",
                user_project.chip.u.ports.t0.r_ctrl, user_project.chip.u.ports.t0.r_pin, user_project.chip.u.ports.t0.r_run,
                user_project.chip.u.ports.t0.tbuf_full, user_project.chip.u.ports.t0.tbusy, user_project.chip.u.ports.t0.tstage,
                user_project.chip.u.ports.t0.eopc, user_project.chip.u.ports.t0.tbuf, user_project.chip.u.ports.t0.tsr,
                user_project.chip.u.ports.t0.stat, user_project.chip.u.ports.r0.stat);
            $display("T0: T=%0d pcnt=%0d r_b=%0d r_tim=%02x r_cs=%02x ptick=%b tx_en=%b cs_ok=%b r_x=%02x",
                user_project.chip.u.ports.t0.T, user_project.chip.u.ports.t0.pcnt, user_project.chip.u.ports.t0.r_b,
                user_project.chip.u.ports.t0.r_tim, user_project.chip.u.ports.t0.r_cs, user_project.chip.u.ports.t0.ptick,
                user_project.chip.u.ports.t0.tx_en, user_project.chip.u.ports.t0.cs_ok, user_project.chip.u.ports.t0.r_x);
        end
    endtask

    reg [7:0] dbg_rr = 8'hxx, dbg_rf = 8'hxx;
    integer dbg_in = 0;
    always @(posedge clk) if ($test$plusargs("trace")) begin
        if (ram8(12'h0B3) !== dbg_rr || ram8(12'h0BA) !== dbg_rf) begin
            dbg_rr = ram8(12'h0B3); dbg_rf = ram8(12'h0BA);
            $display("[TRACE %0t] rx_ready=%02x rx_frames=%02x rx_len=%02x%02x pc0=%04x", $time, dbg_rr, dbg_rf,
                     ram8(12'h0B7), ram8(12'h0B6), user_project.chip.u.cores.core0.pc);
        end
    end

    task ufail(input [8*80-1:0] msg);
        begin
            dump_ipc;
            $display("FAIL at %0t: %0s (hrn=%0d rx=%02x %02x %02x pc0=%04x pc1=%04x)",
                     $time, msg, hrn, hrx[0], hrx[1], hrx[2],
                     user_project.chip.u.cores.core0.pc, user_project.chip.u.cores.core1.pc);
            $fatal(1);
        end
    endtask

    task h_bit(input b);
        begin
            if (!b) begin hl = ~hl; hones = 0; end
            else hones = hones + 1;
            host_dp = hl;
            host_dm = ~hl;
            #(UBIT);
            if (hones == 6) begin
                hl = ~hl;
                host_dp = hl;
                host_dm = ~hl;
                #(UBIT);
                hones = 0;
            end
        end
    endtask

    task h_send(input integer n);
        integer i, k;
        begin
            host_usb_oe = 1'b1;
            hl = 1'b1;
            hones = 0;
            host_dp = 1'b1; host_dm = 1'b0;
            for (k = 0; k < 8; k = k + 1) h_bit(k == 7);   // SYNC 0x80
            for (i = 0; i < n; i = i + 1)
                for (k = 0; k < 8; k = k + 1)
                    h_bit(htx[i][k]);
            host_dp = 1'b0; host_dm = 1'b0; #(2.0 * UBIT); // 2-bit SE0
            t_eop = $realtime;
            host_dp = 1'b1; host_dm = 1'b0; #(1.0 * UBIT); // 1-bit J
            host_usb_oe = 1'b0;
        end
    endtask

    integer hph;
    reg hlastv;
    task h_next;
        reg done;
        begin
            done = 0;
            while (!done) begin
                #(UBIT / 16.0);
                if (dm_bus !== hlastv) begin
                    hph = 0;
                    hlastv = dm_bus;
                end else begin
                    hph = (hph + 1) % 16;
                    if (hph == 8) done = 1;
                end
            end
        end
    endtask

    // Receive a device packet; hrn = bytes after SYNC (PID included), -1 on timeout (no K within tmo_bits).
    task h_recv(input integer tmo_bits);
        integer t, k, nb, ones;
        reg prev, cur, b, se0;
        reg [7:0] sh;
        begin
            hrn = 0; t = 0;
            while (!(dp_bus === 1'b0 && dm_bus === 1'b1) && t < tmo_bits * 8) begin
                #(UBIT / 8.0);
                t = t + 1;
            end
            if (t >= tmo_bits * 8) begin
                hrn = -1;
            end else begin
                ans = ($realtime - t_eop) / UBIT;
                if (ans > ans_max) ans_max = ans;
                if (ans < ans_min) ans_min = ans;
                hph = 0; hlastv = dm_bus; h_next;
                prev = 1'b0;
                nb = 0; ones = 0; se0 = 0; k = 0; sh = 8'h00;
                while (!se0 && nb < 72) begin
                    cur = dm_bus;
                    if (dp_bus === 1'b0 && dm_bus === 1'b0) begin
                        se0 = 1;
                    end else begin
                        b = (cur == prev);
                        prev = cur;
                        if (ones == 6) begin
                            ones = 0;
                            if (b) ufail("device stuffed bit not 0");
                        end else begin
                            ones = b ? (ones + 1) : 0;
                            sh = {b, sh[7:1]};
                            k = k + 1;
                            if (k == 8) begin
                                k = 0;
                                if (nb == 0) begin
                                    if (sh !== 8'h80) begin
                                        $display("SYNC=%02x answer=%.2f bit", sh, ans);
                                        ufail("bad device SYNC byte");
                                    end
                                end else begin
                                    hrx[nb - 1] = sh;
                                end
                                nb = nb + 1;
                            end
                        end
                        h_next;
                    end
                end
                if (k != 0) ufail("device packet not byte-aligned");
                hrn = nb - 1;
                #(4.0 * UBIT);
            end
        end
    endtask

    function [4:0] ucrc5(input [10:0] d);
        integer i;
        reg [4:0] v;
        reg fb;
        begin
            v = 5'h1F;
            for (i = 0; i < 11; i = i + 1) begin
                fb = v[0] ^ d[i];
                v = v >> 1;
                if (fb) v = v ^ 5'h14;
            end
            ucrc5 = ~v;
        end
    endfunction

    function [15:0] crc16_hrx(input integer first, input integer n);
        integer i, k;
        reg [15:0] v;
        reg fb;
        begin
            v = 16'hFFFF;
            for (i = first; i < first + n; i = i + 1)
                for (k = 0; k < 8; k = k + 1) begin
                    fb = v[0] ^ hrx[i][k];
                    v = v >> 1;
                    if (fb) v = v ^ 16'hA001;
                end
            crc16_hrx = ~v;
        end
    endfunction

    function [15:0] crc16_htx(input integer first, input integer n);
        integer i, k;
        reg [15:0] v;
        reg fb;
        begin
            v = 16'hFFFF;
            for (i = first; i < first + n; i = i + 1)
                for (k = 0; k < 8; k = k + 1) begin
                    fb = v[0] ^ htx[i][k];
                    v = v >> 1;
                    if (fb) v = v ^ 16'hA001;
                end
            crc16_htx = ~v;
        end
    endfunction

    task send_tok(input [7:0] pid, input [6:0] addr, input [3:0] ep);
        reg [10:0] d;
        begin
            d = {ep, addr};
            htx[0] = pid;
            htx[1] = {ep[0], addr};
            htx[2] = {ucrc5(d), ep[3:1]};
            h_send(3);
        end
    endtask

    task send_hs(input [7:0] pid);
        begin
            htx[0] = pid;
            h_send(1);
            #(2.0 * UBIT);
        end
    endtask

    // Host retry bookkeeping: a NAK waits, a timeout or a damaged packet counts as an error (3 in a row = fail)
    integer errs;
    task note_error(input [8*40-1:0] what);
        begin
            errs = errs + 1;
            usb_retries = usb_retries + 1;
            if (errs >= 3) ufail(what);
            #2000;
        end
    endtask

    // DATA stage OUT packet of n bytes (htx[1..n] filled by the caller) with retries; returns on ACK.
    task out_pkt(input [6:0] addr, input [3:0] ep, input [7:0] pid, input integer n, input integer max_naks);
        reg [15:0] c16;
        reg done;
        integer naks, i;
        reg [7:0] save [0:65];
        begin
            for (i = 0; i < n; i = i + 1) save[i] = htx[1 + i];
            done = 0; errs = 0; naks = 0;
            while (!done) begin
                send_tok(8'hE1, addr, ep);
                #(3.0 * UBIT);
                htx[0] = pid;
                for (i = 0; i < n; i = i + 1) htx[1 + i] = save[i];
                c16 = crc16_htx(1, n);
                htx[1 + n] = c16[7:0];
                htx[2 + n] = c16[15:8];
                h_send(n + 3);
                h_recv(16);
                if ($test$plusargs("trace")) $display("[TRACE %0t] OUT ep%0d n=%0d pid=%02x -> hrn=%0d %02x tx_ready=%02x", $time, ep, n, pid, hrn, hrx[0], ram8(12'h0B2));
                if (hrn == 1 && hrx[0] === 8'hD2) begin
                    done = 1;
                end else if (hrn == 1 && hrx[0] === 8'h5A) begin
                    naks = naks + 1;
                    errs = 0;
                    if (naks > max_naks) ufail("OUT: too many NAKs");
                    #5000;
                end else begin
                    note_error("OUT: no handshake");
                end
            end
            #1000;
        end
    endtask

    // IN transaction: returns 1 with data in hrx[1..len] (got_len), 0 on NAK. Checks PID and CRC, sends ACK.
    integer got_len;
    task in_pkt(input [3:0] ep, input [7:0] exp_pid, output reg got);
        reg [15:0] c16;
        reg done;
        begin
            done = 0; errs = 0; got = 0;
            while (!done) begin
                send_tok(8'h69, DEV_ADDR, ep);
                h_recv(16);
                if ($test$plusargs("trace") && ep == 4'd1 && dbg_in < 12 && dbg_rr == 8'h01) begin
                    dbg_in = dbg_in + 1;
                    $display("[TRACE %0t] EP1 IN -> hrn=%0d pid=%02x", $time, hrn, hrx[0]);
                end
                if (hrn == 1 && hrx[0] === 8'h5A) begin
                    done = 1;
                end else if (hrn >= 3 && (hrx[0] === 8'hC3 || hrx[0] === 8'h4B)) begin
                    got_len = hrn - 3;
                    c16 = crc16_hrx(1, got_len);
                    if (hrx[1 + got_len] !== c16[7:0] || hrx[2 + got_len] !== c16[15:8]) begin
                        note_error("IN: bad CRC16");
                    end else begin
                        if (hrx[0] !== exp_pid) ufail("IN: wrong DATA PID (toggle)");
                        send_hs(8'hD2);
                        got = 1;
                        done = 1;
                    end
                end else if (hrn == 1 && hrx[0] === 8'h1E) begin
                    ufail("IN: unexpected STALL");
                end else begin
                    note_error("IN: no answer");
                end
            end
            #1000;
        end
    endtask

    // ---- control transfers
    reg [7:0] ctl [0:255];
    integer ctl_n;

    task setup_pkt(input [7:0] b0, input [7:0] b1, input [7:0] b2, input [7:0] b3,
                   input [7:0] b4, input [7:0] b5, input [7:0] b6, input [7:0] b7, input [6:0] addr);
        reg [15:0] c16;
        reg done;
        begin
            done = 0; errs = 0;
            while (!done) begin
                send_tok(8'h2D, addr, 4'd0);
                #(3.0 * UBIT);
                htx[0] = 8'hC3;
                htx[1] = b0; htx[2] = b1; htx[3] = b2; htx[4] = b3;
                htx[5] = b4; htx[6] = b5; htx[7] = b6; htx[8] = b7;
                c16 = crc16_htx(1, 8);
                htx[9]  = c16[7:0];
                htx[10] = c16[15:8];
                h_send(11);
                h_recv(16);
                if (hrn == 1 && hrx[0] === 8'hD2) done = 1;
                else note_error("SETUP: no ACK");
            end
            #2000;
        end
    endtask

    // Control IN request: data stage into ctl[0..ctl_n-1], then OUT ZLP status. stall_ok: expect STALL.
    task ctrl_in(input [7:0] b0, input [7:0] b1, input [7:0] b2, input [7:0] b3,
                 input [7:0] b4, input [7:0] b5, input [7:0] b6, input [7:0] b7,
                 input [6:0] addr, input expect_stall);
        reg [7:0] pid;
        reg fin, got;
        integer i, naks;
        begin
            setup_pkt(b0, b1, b2, b3, b4, b5, b6, b7, addr);
            ctl_n = 0; pid = 8'h4B; fin = 0; naks = 0; errs = 0;
            while (!fin) begin
                send_tok(8'h69, addr, 4'd0);
                h_recv(16);
                if (hrn == 1 && hrx[0] === 8'h1E) begin
                    if (!expect_stall) ufail("control IN: unexpected STALL");
                    fin = 1;
                end else if (hrn == 1 && hrx[0] === 8'h5A) begin
                    naks = naks + 1;
                    if (naks > 50) ufail("control IN: too many NAKs");
                    #3000;
                end else if (hrn >= 3 && hrx[0] === pid) begin
                    if (crc16_hrx(1, hrn - 3) !== {hrx[hrn - 1], hrx[hrn - 2]}) ufail("control IN: bad CRC16");
                    for (i = 0; i < hrn - 3; i = i + 1) ctl[ctl_n + i] = hrx[1 + i];
                    ctl_n = ctl_n + hrn - 3;
                    send_hs(8'hD2);
                    #3000;
                    pid = pid ^ 8'h88;
                    if (hrn - 3 < 64 || ctl_n >= {b7, b6}) fin = 1;
                end else if (hrn == -1) begin
                    note_error("control IN: no answer");
                end else begin
                    ufail("control IN: bad data packet");
                end
            end
            if (expect_stall) begin
                if (hrx[0] !== 8'h1E) ufail("control IN: expected STALL");
            end else begin
                // status stage: OUT ZLP DATA1
                out_pkt(addr, 4'd0, 8'h4B, 0, 50);
            end
            #3000;
        end
    endtask

    // Control request without data stage: status stage IN ZLP DATA1.
    task ctrl_nodata(input [7:0] b0, input [7:0] b1, input [7:0] b2, input [7:0] b3,
                     input [7:0] b4, input [7:0] b5, input [6:0] addr);
        reg got;
        integer naks;
        begin
            setup_pkt(b0, b1, b2, b3, b4, b5, 8'h00, 8'h00, addr);
            got = 0; naks = 0; errs = 0;
            while (!got) begin
                send_tok(8'h69, addr, 4'd0);
                h_recv(16);
                if (hrn == -1) begin
                    note_error("status IN: no answer");
                end else if (hrn == 3 && hrx[0] === 8'h4B) begin
                    send_hs(8'hD2);
                    got = 1;
                end else if (hrn == 1 && hrx[0] === 8'h5A) begin
                    naks = naks + 1;
                    if (naks > 50) ufail("status IN: too many NAKs");
                    #3000;
                end else begin
                    ufail("status IN: expected DATA1 ZLP");
                end
            end
            #5000;
        end
    endtask

    // ---- bulk frames
    reg [7:0] uf [0:2047];      // frame for USB -> wire
    reg [7:0] ur [0:2047];      // frame received over USB IN
    integer ur_n;
    reg [7:0] out_tog = 8'hC3;
    reg [7:0] in_tog  = 8'hC3;

    // ending: 0 = short packet or ZLP (a multiple of 64 ends with a ZLP), 1 = Linux style: one pad byte
    task usb_send_frame(input integer n, input integer ending);
        integer off, c, i;
        begin
            if (ending == 1 && (n % 64) == 0) begin
                uf[n] = 8'h00;
                n = n + 1;
            end
            off = 0;
            while (off < n || (off == n && (n % 64) == 0)) begin
                c = (n - off > 64) ? 64 : (n - off);
                for (i = 0; i < c; i = i + 1) htx[1 + i] = uf[off + i];
                out_pkt(DEV_ADDR, 4'd1, out_tog, c, 2000);
                out_tog = out_tog ^ 8'h88;
                off = off + c;
                if (c < 64) off = n + 1;
            end
        end
    endtask

    // Poll EP1 IN until a whole frame has arrived (ends with a short packet); fail after max_naks NAKs.
    task usb_recv_frame(input integer max_naks);
        reg got, fin;
        integer naks, i;
        begin
            ur_n = 0; fin = 0; naks = 0;
            while (!fin) begin
                in_pkt(4'd1, in_tog, got);
                if (!got) begin
                    naks = naks + 1;
                    if (naks > max_naks) ufail("bulk IN: no frame (NAK timeout)");
                    #4000;
                end else begin
                    in_tog = in_tog ^ 8'h88;
                    for (i = 0; i < got_len; i = i + 1) ur[ur_n + i] = hrx[1 + i];
                    ur_n = ur_n + got_len;
                    if (got_len < 64) fin = 1;
                end
            end
        end
    endtask

    // Expect no frame on EP1 IN for `polls` polls
    task usb_expect_none(input integer polls);
        reg got;
        integer k;
        begin
            for (k = 0; k < polls; k = k + 1) begin
                in_pkt(4'd1, in_tog, got);
                if (got) ufail("bulk IN: unexpected frame");
                #4000;
            end
        end
    endtask

    // ------------------------------------------------------------------ 10BASE-T link partner
    localparam [47:0] HOST_MAC  = 48'h02C0FFEE0012;    // MAC of the USB host's interface (iMACAddress)
    localparam [47:0] PEER_MAC  = 48'h020A0B0C0D0E;
    localparam [47:0] OTHER_MAC = 48'h020A0B0C0D99;
    localparam [47:0] BCAST_MAC = 48'hFFFFFFFFFFFF;
    localparam [47:0] MCAST_MAC = 48'h01005E000001;

    reg [7:0] emt [0:2047];
    integer emt_n = 0;
    reg [7:0] em_fcsb [0:3];

    task eth_calc_fcs(input integer which, input integer n);
        reg [31:0] r, f;
        reg [7:0] b, tb;
        reg fb;
        integer i, k, j;
        begin
            r = 32'hFFFFFFFF;
            for (i = 0; i < n; i = i + 1) begin
                b = (which == 0) ? emt[i] : emr[i];
                for (k = 0; k < 8; k = k + 1) begin
                    fb = r[31] ^ b[k];
                    r = {r[30:0], 1'b0};
                    if (fb) r = r ^ 32'h04C11DB7;
                end
            end
            f = ~r;
            for (j = 0; j < 4; j = j + 1) begin
                for (k = 0; k < 8; k = k + 1)
                    tb[k] = f[31 - (8 * j + k)];
                em_fcsb[j] = tb;
            end
        end
    endtask

    // frame for wire -> USB: dst, PEER_MAC, type 0x88B5 (local experimental), n bytes total
    task build_em(input [47:0] dst, input integer n, input [7:0] seed);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) emt[i] = dst[47 - 8 * i -: 8];
            for (i = 0; i < 6; i = i + 1) emt[6 + i] = PEER_MAC[47 - 8 * i -: 8];
            emt[12] = 8'h88; emt[13] = 8'hB5;
            for (i = 14; i < n; i = i + 1) emt[i] = (i * 7 + seed) & 8'hFF;
            emt_n = n;
        end
    endtask

    reg em_tx_bits [0:16383];
    integer em_tx_nb;

    task em_pushbyte(input [7:0] v);
        integer k;
        begin
            for (k = 0; k < 8; k = k + 1) begin
                em_tx_bits[em_tx_nb] = v[k];
                em_tx_nb = em_tx_nb + 1;
            end
        end
    endtask

    reg em_busy = 1'b0;
    task eth_send(input integer flip_bit);
        integer i;
        begin
            em_busy = 1'b1;
            eth_calc_fcs(0, emt_n);
            em_tx_nb = 0;
            for (i = 0; i < 7; i = i + 1) em_pushbyte(8'h55);
            em_pushbyte(8'hD5);
            for (i = 0; i < emt_n; i = i + 1) em_pushbyte(emt[i]);
            for (i = 0; i < 4; i = i + 1) em_pushbyte(em_fcsb[i]);
            if (flip_bit >= 0)
                em_tx_bits[64 + flip_bit] = ~em_tx_bits[64 + flip_bit];
            for (i = 0; i < em_tx_nb; i = i + 1) begin
                em_pin = ~em_tx_bits[i];
                repeat (3) @(posedge clk);
                em_pin = em_tx_bits[i];
                repeat (3) @(posedge clk);
            end
            em_pin = 1'b1; // TP_IDL
            repeat (12) @(posedge clk);
            em_pin = 1'b0;
            repeat (700) @(posedge clk); // IFG (> 9.6 us)
            em_busy = 1'b0;
        end
    endtask

    // ---- TD+ monitor: decodes frames (preamble, SFD, FCS, IFG, TP_IDL) and counts link pulses
    reg em_mon = 1'b0;
    real rm_t [0:32767];
    reg  rm_l [0:32767];
    integer rm_n = 0;
    real rm_last = 0.0, em_lastend = -1.0e9;
    reg rbit [0:16383];
    reg [7:0] emr [0:2047];
    integer emr_n = 0;
    integer em_rx_cnt = 0, em_nlp_cnt = 0;

    always @(td_pin) if (em_mon) begin
        if (rm_n < 32768) begin
            rm_t[rm_n] = $realtime;
            rm_l[rm_n] = td_pin;
            rm_n = rm_n + 1;
        end
        rm_last = $realtime;
    end

    always @(posedge clk) begin
        if (em_mon && rm_n > 0 && ($realtime - rm_last) > ((td_pin ? 8.0 : 2.5) * ETH_BT_NS))
            em_decode_carrier;
    end

    task em_decode_carrier;
        integer j, nb, jend, i, nbytes, bad, k;
        real dt_cyc, tmid, w_cyc, gap_cyc, tp_cyc;
        reg [7:0] bv;
        reg fok;
        begin
            if (rm_n == 2 && rm_l[0] == 1'b1 && rm_l[1] == 1'b0 && ((rm_t[1] - rm_t[0]) < 1.5 * ETH_BT_NS)) begin
                w_cyc = (rm_t[1] - rm_t[0]) / CLK_NS;
                em_nlp_cnt = em_nlp_cnt + 1;
                if (w_cyc < 3.5 || w_cyc > 9.5) begin
                    $display("FAIL: NLP pulse width %0.2f cycles out of range (4..9)", w_cyc);
                    $fatal(1);
                end
            end else begin
                bad = 0;
                gap_cyc = ((rm_t[0] - 0.5 * ETH_BT_NS) - em_lastend) / CLK_NS;
                if (em_lastend > -1.0e8 && gap_cyc < 576.0) begin
                    $display("FAIL: TX IFG %0.1f cycles < 576", gap_cyc);
                    bad = bad + 1;
                end
                nb = 0; jend = -1; tmid = rm_t[0];
                if (rm_l[0] != 1'b1) begin
                    $display("FAIL: TX frame first edge not rising");
                    bad = bad + 1;
                end
                rbit[0] = 1'b1; nb = 1;
                for (j = 1; j < rm_n && jend < 0; j = j + 1) begin
                    dt_cyc = (rm_t[j] - tmid) / CLK_NS;
                    if (dt_cyc < 0.75 * ETH_BT_CYC) begin
                        // boundary edge
                    end else if (dt_cyc <= 1.25 * ETH_BT_CYC) begin
                        rbit[nb] = rm_l[j];
                        nb = nb + 1;
                        tmid = rm_t[j];
                    end else begin
                        jend = j;
                    end
                end
                if (td_pin === 1'b1 || rm_l[rm_n - 1] == 1'b1) begin
                    $display("FAIL: TX line stayed high after frame");
                    bad = bad + 1;
                    tp_cyc = 0.0;
                end else begin
                    tp_cyc = (rm_t[rm_n - 1] - rm_t[rm_n - 2]) / CLK_NS;
                end
                if (tp_cyc < 12.0) begin
                    $display("FAIL: TX TP_IDL %0.2f cycles < 12", tp_cyc);
                    bad = bad + 1;
                end
                fok = 1'b1;
                for (i = 0; i < 56 && i < nb; i = i + 1)
                    if (rbit[i] != ((i % 2) == 0)) fok = 1'b0;
                bv = 8'h00;
                for (i = 0; i < 8; i = i + 1)
                    if (56 + i < nb) bv[i] = rbit[56 + i];
                if (nb < 64 || !fok || bv !== 8'hD5) begin
                    $display("FAIL: TX bad preamble/SFD (%0d bits, SFD=%02x)", nb, bv);
                    bad = bad + 1;
                end
                nbytes = (nb - 64) / 8;
                if (((nb - 64) % 8) != 0 || nbytes < 64) begin
                    $display("FAIL: TX alignment/length error (nb=%0d, bytes=%0d)", nb, nbytes);
                    bad = bad + 1;
                end else begin
                    for (i = 0; i < nbytes; i = i + 1) begin
                        for (k = 0; k < 8; k = k + 1)
                            bv[k] = rbit[64 + 8 * i + k];
                        emr[i] = bv;
                    end
                    emr_n = nbytes;
                    eth_calc_fcs(1, emr_n - 4);
                    for (i = 0; i < 4; i = i + 1)
                        if (emr[emr_n - 4 + i] !== em_fcsb[i]) begin
                            $display("FAIL: TX FCS mismatch");
                            bad = bad + 1;
                        end
                end
                if (bad != 0) $fatal(1);
                em_rx_cnt = em_rx_cnt + 1;
                em_lastend = rm_t[rm_n - 1];
            end
            rm_n = 0;
        end
    endtask

    task wait_wire_frame(input integer prev_cnt, input integer max_wait_cyc);
        integer t;
        begin
            t = 0;
            while (em_rx_cnt == prev_cnt && t < max_wait_cyc) begin
                @(posedge clk);
                t = t + 1;
            end
            if (em_rx_cnt == prev_cnt) begin
                $display("FAIL: timed out waiting for a frame on TD+ (frames=%0d nlp=%0d)", em_rx_cnt, em_nlp_cnt);
                $fatal(1);
            end
        end
    endtask

    // USB -> wire: send uf[0..n-1] over USB, expect it on TD+ (padded with zeros to 60 bytes)
    task check_usb_to_wire(input integer n, input integer ending, input integer wire_n);
        integer prev, i;
        begin
            prev = em_rx_cnt;
            usb_send_frame(n, ending);
            wait_wire_frame(prev, 400000);
            if (emr_n - 4 != wire_n) begin
                $display("FAIL: wire frame %0d bytes, expected %0d", emr_n - 4, wire_n);
                $fatal(1);
            end
            for (i = 0; i < wire_n; i = i + 1)
                if (emr[i] !== ((i < n) ? uf[i] : ((ending == 1 && i == n) ? 8'h00 : 8'h00))) begin
                    $display("FAIL: wire frame byte %0d = %02x, expected %02x", i, emr[i], uf[i]);
                    $fatal(1);
                end
        end
    endtask

    task fill_uf(input [47:0] dst, input integer n, input [7:0] seed);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) uf[i] = dst[47 - 8 * i -: 8];
            for (i = 0; i < 6; i = i + 1) uf[6 + i] = HOST_MAC[47 - 8 * i -: 8];
            uf[12] = 8'h88; uf[13] = 8'hB5;
            for (i = 14; i < n; i = i + 1) uf[i] = (i * 13 + seed) & 8'hFF;
        end
    endtask

    // wire -> USB: emt[] was sent; expect the same bytes over EP1 IN
    task check_wire_to_usb(input integer max_naks);
        integer i;
        begin
            usb_recv_frame(max_naks);
            if (ur_n != emt_n) begin
                $display("FAIL: USB frame %0d bytes, expected %0d", ur_n, emt_n);
                $fatal(1);
            end
            for (i = 0; i < emt_n; i = i + 1)
                if (ur[i] !== emt[i]) begin
                    $display("FAIL: USB frame byte %0d = %02x, expected %02x", i, ur[i], emt[i]);
                    $fatal(1);
                end
        end
    endtask

    // ------------------------------------------------------------------ test sequence
    reg [8*256-1:0] fw0_path, fw1_path;
    integer k, t_wait, prev;

    initial begin
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/sim/core0.hex";
        if (!$value$plusargs("fw1=%s", fw1_path)) fw1_path = "build/sim/core1.hex";

        ena = 1'b1; rst_n = 1'b0; ui_in = 8'b00000010;
        host_usb_oe = 1'b0; host_dp = 1'b1; host_dm = 1'b0;
        em_pin = 1'b0;
        #200; rst_n = 1'b1; #200;

        load_hex_at(16'h4000, fw0_path, 0);
        load_hex_at(16'h4800, fw1_path, 1);
        host_control(8'h01); #200;
        for (k = 0; k < 16; k = k + 1) host_inject(16'hE50A | ((k & 15) << 4));
        host_control(8'h80); #200;
        host_control(8'h00);

        repeat (6000) @(posedge clk);
        em_mon = 1'b1;

        // 1. Normal Link Pulses on TD+ (sim OCR=25: every 53.3 us)
        t_wait = 0;
        while (em_nlp_cnt < 2 && t_wait < 20000) begin
            @(posedge clk);
            t_wait = t_wait + 1;
        end
        if (em_nlp_cnt < 2) begin
            $display("FAIL: expected >= 2 NLP link pulses, got %0d", em_nlp_cnt);
            $fatal(1);
        end
        $display("[SIM] 1. Link pulses on TD+ (%0d)", em_nlp_cnt);

        // 2. Enumeration as CDC-ECM
        ctrl_in(8'h80, 8'h06, 8'h00, 8'h01, 8'h00, 8'h00, 8'd8, 8'h00, 7'd0, 0);
        if (ctl_n !== 8 || ctl[7] !== 8'd64) ufail("8-byte device descriptor probe");
        ctrl_nodata(8'h00, 8'h05, {1'b0, DEV_ADDR}, 8'h00, 8'h00, 8'h00, 7'd0);
        ctrl_in(8'h80, 8'h06, 8'h00, 8'h01, 8'h00, 8'h00, 8'd18, 8'h00, DEV_ADDR, 0);
        if (ctl_n !== 18 || ctl[4] !== 8'h02 || {ctl[9], ctl[8], ctl[11], ctl[10]} !== 32'h1209C012)
            ufail("device descriptor (class 02, 1209:C012)");
        ctrl_in(8'h80, 8'h06, 8'h00, 8'h02, 8'h00, 8'h00, 8'd9, 8'h00, DEV_ADDR, 0);
        if (ctl_n !== 9 || ctl[2] !== 8'd73) ufail("configuration descriptor wTotalLength");
        ctrl_in(8'h80, 8'h06, 8'h00, 8'h02, 8'h00, 8'h00, 8'hFF, 8'h00, DEV_ADDR, 0);
        if (ctl_n !== 73 || ctl[14] !== 8'h02 || ctl[15] !== 8'h06 || ctl[30] !== 8'h0F || ctl[31] !== 8'd3 ||
            {ctl[37], ctl[36]} !== 16'd1514 || ctl[52] !== 8'd1 || ctl[53] !== 8'd1 || ctl[54] !== 8'd2 ||
            ctl[61] !== 8'h81 || ctl[68] !== 8'h01)
            ufail("configuration descriptor (73 bytes, ECM, wMaxSegmentSize 1514)");
        $display("[SIM] 2. Device and 73-byte configuration descriptor (2 packets) OK");

        ctrl_in(8'h80, 8'h06, 8'h03, 8'h03, 8'h09, 8'h04, 8'hFF, 8'h00, DEV_ADDR, 0);
        if (ctl_n !== 26 || ctl[2] !== "0" || ctl[4] !== "2" || ctl[6] !== "C" || ctl[8] !== "0" ||
            ctl[20] !== "0" || ctl[22] !== "1" || ctl[24] !== "2")
            ufail("iMACAddress string 02C0FFEE0012");
        ctrl_in(8'h80, 8'h06, 8'h00, 8'h03, 8'h00, 8'h00, 8'hFF, 8'h00, DEV_ADDR, 0);
        if (ctl_n !== 4 || ctl[2] !== 8'h09 || ctl[3] !== 8'h04) ufail("language string");
        ctrl_in(8'h80, 8'h06, 8'h00, 8'h06, 8'h00, 8'h00, 8'd10, 8'h00, DEV_ADDR, 1);
        $display("[SIM] 3. MAC string 02C0FFEE0012, LangID, DEVICE_QUALIFIER STALL OK");

        ctrl_nodata(8'h00, 8'h09, 8'd1, 8'h00, 8'h00, 8'h00, DEV_ADDR);             // SET_CONFIGURATION(1)
        ctrl_nodata(8'h01, 8'h0B, 8'd1, 8'h00, 8'd1, 8'h00, DEV_ADDR);              // SET_INTERFACE(1, alt 1)
        ctrl_nodata(8'h21, 8'h43, 8'h0C, 8'h00, 8'd0, 8'h00, DEV_ADDR);             // packet filter: directed + broadcast
        ctrl_in(8'h81, 8'h0A, 8'h00, 8'h00, 8'd1, 8'h00, 8'd1, 8'h00, DEV_ADDR, 0); // GET_INTERFACE(1)
        if (ctl_n !== 1 || ctl[0] !== 8'd1) ufail("GET_INTERFACE");
        out_tog = 8'hC3; in_tog = 8'hC3;
        usb_expect_none(3);
        $display("[SIM] 4. SET_CONFIGURATION, SET_INTERFACE alt 1, packet filter, idle bulk IN NAK OK");

        // 5. USB -> wire
        if (!$test$plusargs("skip5")) begin
        fill_uf(BCAST_MAC, 42, 8'd1);                    // ARP-sized: padded to 60 on the wire
        check_usb_to_wire(42, 0, 60);
        fill_uf(PEER_MAC, 100, 8'd2);                    // 64 + 36
        check_usb_to_wire(100, 0, 100);
        fill_uf(PEER_MAC, 128, 8'd3);                    // 64 + 64 + ZLP
        check_usb_to_wire(128, 0, 128);
        fill_uf(PEER_MAC, 192, 8'd4);                    // 64 + 64 + 64 + 1 pad byte (Linux cdc_ether)
        check_usb_to_wire(192, 1, 193);
        fill_uf(PEER_MAC, 1514, 8'd5);                   // 23 x 64 + 42
        check_usb_to_wire(1514, 0, 1514);
        $display("[SIM] 5. USB -> wire: 42 (padded to 60), 100, 128 + ZLP, 192 + pad byte, 1514 bytes OK (%0d frames)", em_rx_cnt);
        end

        // 6. wire -> USB
        build_em(HOST_MAC, 100, 8'd11);
        eth_send(-1);
        check_wire_to_usb(400);
        build_em(BCAST_MAC, 60, 8'd12);
        eth_send(-1);
        check_wire_to_usb(400);
        build_em(OTHER_MAC, 80, 8'd13);                  // other station: filtered
        eth_send(-1);
        build_em(HOST_MAC, 80, 8'd14);                   // bad FCS: dropped
        eth_send(200);
        build_em(MCAST_MAC, 70, 8'd15);                  // multicast, filter has no multicast bit
        eth_send(-1);
        usb_expect_none(40);
        $display("[SIM] 6. wire -> USB: 100 B unicast, 60 B broadcast OK; other MAC, bad FCS, multicast dropped");

        ctrl_nodata(8'h21, 8'h43, 8'h0E, 8'h00, 8'd0, 8'h00, DEV_ADDR);             // + all multicast
        build_em(MCAST_MAC, 70, 8'd16);
        eth_send(-1);
        check_wire_to_usb(400);
        build_em(HOST_MAC, 128, 8'd17);                  // 64 + 64 + ZLP
        eth_send(-1);
        check_wire_to_usb(400);
        build_em(HOST_MAC, 1514, 8'd18);                 // 23 x 64 + 42
        eth_send(-1);
        check_wire_to_usb(800);
        $display("[SIM] 7. wire -> USB: multicast after filter change, 128 B (+ ZLP), 1514 B OK");

        // 8. Both directions at the same time: a 1000-byte frame from the wire while the host sends 600 bytes
        build_em(HOST_MAC, 1000, 8'd21);
        fill_uf(PEER_MAC, 600, 8'd22);
        prev = em_rx_cnt;
        fork
            eth_send(-1);
            usb_send_frame(600, 0);
        join
        check_wire_to_usb(800);
        wait_wire_frame(prev, 400000);
        if (emr_n - 4 != 600) ufail("concurrent: wire frame length");
        for (k = 0; k < 600; k = k + 1)
            if (emr[k] !== uf[k]) ufail("concurrent: wire frame data");
        $display("[SIM] 8. Both directions at once (1000 B wire -> USB, 600 B USB -> wire) OK");

        $display("USB_ETH_BRIDGE SIM PASS (wire frames=%0d, nlp=%0d, usb retries=%0d, answer %.2f..%.2f bit)",
                 em_rx_cnt, em_nlp_cnt, usb_retries, ans_min, ans_max);
        $finish(0);
    end

    initial begin
        #200000000;
        $display("FAIL: global timeout");
        $fatal(1);
    end

endmodule
