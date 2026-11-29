// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// End-to-end dual-core pin-level RTL testbench for examples/03_eth_ws2812:
//   - Clocks chip at 60.000 MHz
//   - Loads core0.hex (0x4000) and core1.hex (0x4800) via Host Link SPI
//   - Exercises 10BASE-T NLP link pulses, ARP, ICMP Ping, ArtPoll/ArtPollReply,
//     bad-FCS & wrong-universe rejection, ArtDmx RGB->GRB output on WS2812,
//     concurrent double-buffered zero-tearing update + ping, and a full 170-LED
//     (510-byte / 512-channel) DMX universe frame.

`default_nettype none
`timescale 1ns/1ps

module tb_eth_ws2812;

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

    reg em_pin; // drives uio[1] (10BASE-T RD+)

    wire td_pin  = (uio_oe[0] === 1'b1) ? uio_out[0] : 1'b0;
    wire ws_pin  = (uio_oe[2] === 1'b1) ? uio_out[2] : 1'b0;
    wire act_led = (uio_oe[3] === 1'b1) ? uio_out[3] : 1'b0;
    wire [7:0] uio_in = {4'b0000, act_led, ws_pin, em_pin, td_pin};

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

    task host_inject(input [15:0] word);
        reg [7:0] dummy;
        begin
            host_start;
            host_byte(8'h06, dummy);
            host_byte(word[15:8], dummy);
            host_byte(word[7:0], dummy);
            host_stop;
        end
    endtask

    task load_hex_at(input [15:0] base_addr, input [8*128-1:0] path, input integer core_id);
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

    // ------------------------------------------------------------------ 10BASE-T BFM
    localparam [47:0] CHIP_MAC  = 48'h02C0FFEE0003;
    localparam [31:0] CHIP_IP   = {8'd192, 8'd168, 8'd4, 8'd2};
    localparam [47:0] HOST_MAC  = 48'h020A0B0C0D0E;
    localparam [31:0] HOST_IP   = {8'd192, 8'd168, 8'd4, 8'd1};
    localparam [47:0] BCAST_MAC = 48'hFFFFFFFFFFFF;

    reg [7:0] emt [0:1023];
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

    function [15:0] eth_csum(input integer which, input integer start, input integer len);
        integer i, s, w0, w1;
        begin
            s = 0;
            for (i = 0; i < len; i = i + 2) begin
                w0 = (which == 0) ? emt[start + i] : emr[start + i];
                w1 = (i + 1 < len) ? ((which == 0) ? emt[start + i + 1] : emr[start + i + 1]) : 0;
                s = s + w0 * 256 + w1;
            end
            while (s > 65535)
                s = (s & 65535) + (s >> 16);
            eth_csum = s[15:0];
        end
    endfunction

    task emb(input [7:0] v);
        begin emt[emt_n] = v; emt_n = emt_n + 1; end
    endtask
    task emw(input [15:0] v);
        begin emb(v[15:8]); emb(v[7:0]); end
    endtask
    task em6(input [47:0] v);
        begin emw(v[47:32]); emw(v[31:16]); emw(v[15:0]); end
    endtask
    task em4(input [31:0] v);
        begin emw(v[31:16]); emw(v[15:0]); end
    endtask
    task empad(input integer min_len);
        begin while (emt_n < min_len) emb(8'h00); end
    endtask

    reg em_tx_bits [0:10000];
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

    task eth_send(input integer flip_bit);
        integer i;
        begin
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
            repeat (700) @(posedge clk); // IFG (> 9.6 us = 576 cyc)
        end
    endtask

    // ------------------------------------------------------------------ 10BASE-T RX monitor (TD+ = td_pin)
    reg em_mon = 1'b0;
    real rm_t [0:16383];
    reg  rm_l [0:16383];
    integer rm_n = 0;
    real rm_last = 0.0, em_lastend = -1.0e9;
    reg rbit [0:8191];
    reg [7:0] emr [0:1023];
    integer emr_n = 0;
    integer em_rx_cnt = 0, em_nlp_cnt = 0, em_err_cnt = 0;
    reg em_rx_flag = 1'b0;

    always @(td_pin) if (em_mon) begin
        if (rm_n < 16384) begin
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
                    for (i = 0; i < 4; i = i + 1) begin
                        if (emr[emr_n - 4 + i] !== em_fcsb[i]) begin
                            $display("FAIL: TX FCS mismatch");
                            bad = bad + 1;
                        end
                    end
                end

                if (bad != 0) begin
                    em_err_cnt = em_err_cnt + bad;
                    $fatal(1);
                end
                em_rx_cnt = em_rx_cnt + 1;
                em_rx_flag = 1'b1;
                em_lastend = rm_t[rm_n - 1];
            end
            rm_n = 0;
        end
    endtask

    task wait_chip_tx(input integer prev_cnt, input integer max_wait_cyc);
        integer t;
        begin
            t = 0;
            while (em_rx_cnt == prev_cnt && t < max_wait_cyc) begin
                @(posedge clk);
                t = t + 1;
            end
            if (em_rx_cnt == prev_cnt) begin
                $display("FAIL: timed out waiting for chip Ethernet TX (act=%b w_nframes=%0d w_nbytes=%0d w_inframe=%0d f1=%0d em_rx=%0d nlp=%0d)",
                         act_led, w_nframes, w_nbytes, w_inframe, w_fbytes[1], em_rx_cnt, em_nlp_cnt);
                $fatal(1);
            end
        end
    endtask

    // ------------------------------------------------------------------ Frame Builders
    task build_arp_req;
        begin
            emt_n = 0;
            em6(BCAST_MAC); em6(HOST_MAC); emw(16'h0806);
            emw(16'h0001); emw(16'h0800); emb(6); emb(4); emw(16'h0001);
            em6(HOST_MAC); em4(HOST_IP); em6(48'd0); em4(CHIP_IP);
            empad(60);
        end
    endtask

    task build_icmp_echo(input integer payload_len, input [15:0] id, input [15:0] seq);
        integer i, tot;
        reg [15:0] c;
        begin
            emt_n = 0;
            tot = 28 + payload_len;
            em6(CHIP_MAC); em6(HOST_MAC); emw(16'h0800);
            emb(8'h45); emb(8'h00); emw(tot); emw(16'h1234); emw(16'h0000);
            emb(8'h40); emb(8'h01); emw(16'h0000);
            em4(HOST_IP); em4(CHIP_IP);
            c = ~eth_csum(0, 14, 20);
            emt[24] = c[15:8]; emt[25] = c[7:0];
            emb(8'h08); emb(8'h00); emw(16'h0000); emw(id); emw(seq);
            for (i = 0; i < payload_len; i = i + 1)
                emb((8'hA0 + i) & 8'hFF);
            c = ~eth_csum(0, 34, 8 + payload_len);
            emt[36] = c[15:8]; emt[37] = c[7:0];
            empad(60);
        end
    endtask

    task build_artpoll;
        integer tot, ulen;
        reg [15:0] c;
        begin
            emt_n = 0;
            ulen = 8 + 14;
            tot  = 20 + ulen;
            em6(BCAST_MAC); em6(HOST_MAC); emw(16'h0800);
            emb(8'h45); emb(8'h00); emw(tot); emw(16'h0001); emw(16'h0000);
            emb(8'h40); emb(8'd17); emw(16'h0000);
            em4(HOST_IP); em4(32'hFFFFFFFF);
            c = ~eth_csum(0, 14, 20);
            emt[24] = c[15:8]; emt[25] = c[7:0];
            emw(16'd6454); emw(16'd6454); emw(ulen); emw(16'h0000);
            // "Art-Net\0" + OpPoll(0x2000 LE) + ProtVer(14) + Flags + DiagPriority
            emb("A"); emb("r"); emb("t"); emb("-"); emb("N"); emb("e"); emb("t"); emb(0);
            emb(8'h00); emb(8'h20);
            emb(8'h00); emb(8'h0E);
            emb(8'h00); emb(8'h00);
            empad(60);
        end
    endtask

    reg [7:0] dmx_tx_data [0:511];
    task build_artdmx(input [15:0] universe, input integer dmx_len, input [7:0] seq);
        integer i, tot, ulen;
        reg [15:0] c;
        begin
            emt_n = 0;
            ulen = 8 + 18 + dmx_len;
            tot  = 20 + ulen;
            em6(CHIP_MAC); em6(HOST_MAC); emw(16'h0800);
            emb(8'h45); emb(8'h00); emw(tot); emw(16'h0002); emw(16'h0000);
            emb(8'h40); emb(8'd17); emw(16'h0000);
            em4(HOST_IP); em4(CHIP_IP);
            c = ~eth_csum(0, 14, 20);
            emt[24] = c[15:8]; emt[25] = c[7:0];
            emw(16'd6454); emw(16'd6454); emw(ulen); emw(16'h0000);
            emb("A"); emb("r"); emb("t"); emb("-"); emb("N"); emb("e"); emb("t"); emb(0);
            emb(8'h00); emb(8'h50);                 // OpDmx (0x5000 LE)
            emb(8'h00); emb(8'h0E);                 // ProtVer 14
            emb(seq); emb(8'h00);                   // Sequence, Physical
            emb(universe[7:0]); emb(universe[14:8]);// SubUni, Net
            emb(dmx_len[15:8]); emb(dmx_len[7:0]);  // Length BE
            for (i = 0; i < dmx_len; i = i + 1)
                emb(dmx_tx_data[i]);
            empad(60);
        end
    endtask

    // ------------------------------------------------------------------ WS2812 Pin Receiver (uio[2])
    localparam real W_T0H = 24.0, W_T1H = 48.0, W_PER = 75.0, W_TOL = 6.0, W_RESET = 3000.0;
    reg w_on = 1'b0;
    real w_trise = 0.0, w_tfall = 0.0, w_tprev = 0.0;
    integer w_bitn = 0, w_nbytes = 0, w_nframes = 0, w_inframe = 0, w_errs = 0, w_have_prev = 0;
    reg [7:0] w_sh = 8'h00;
    reg [7:0] w_b [0:4095];
    integer w_fstart [0:31];
    integer w_fbytes [0:31];
    integer wi;
    initial begin
        for (wi = 0; wi < 32; wi = wi + 1) begin
            w_fstart[wi] = 0;
            w_fbytes[wi] = 0;
        end
    end

    task w_end_frame;
        begin
            if (w_inframe) begin
                if (w_bitn != 0) begin
                    $display("FAIL: WS2812 partial byte (%0d bits)", w_bitn);
                    w_errs = w_errs + 1;
                end
                if (w_nframes < 32)
                    w_fbytes[w_nframes] = w_nbytes - w_fstart[w_nframes];
                w_nframes = w_nframes + 1;
                w_inframe = 0;
                w_bitn = 0;
                w_have_prev = 0;
            end
        end
    endtask

    always @(posedge clk) begin
        if (w_on && w_inframe && ws_pin === 1'b0 && (($realtime / CLK_NS - w_tfall) >= W_RESET))
            w_end_frame;
    end

    always @(ws_pin) if (w_on) begin : ws_edge
        real t, hi, per, low;
        t = $realtime / CLK_NS;
        if (ws_pin === 1'b1) begin
            if (w_inframe) begin
                low = t - w_tfall;
                if (low >= W_RESET)
                    w_end_frame;
            end
            if (!w_inframe) begin
                w_inframe = 1;
                w_have_prev = 0;
                w_bitn = 0;
                if (w_nframes < 32)
                    w_fstart[w_nframes] = w_nbytes;
            end
            if (w_have_prev) begin
                per = t - w_tprev;
                if (w_bitn != 0) begin
                    if (per < W_PER - W_TOL || per > W_PER + W_TOL) begin
                        $display("FAIL: WS2812 bit period %0.2f cyc (exp %0.0f)", per, W_PER);
                        w_errs = w_errs + 1;
                    end
                end else if (per < W_PER - W_TOL) begin
                    $display("FAIL: WS2812 byte gap period %0.2f cyc", per);
                    w_errs = w_errs + 1;
                end
            end
            w_trise = t; w_tprev = t; w_have_prev = 1;
        end else if (ws_pin === 1'b0 && w_inframe) begin
            hi = t - w_trise;
            w_tfall = t;
            if (hi >= W_T0H - W_TOL && hi <= W_T0H + W_TOL)
                w_sh = {w_sh[6:0], 1'b0};
            else if (hi >= W_T1H - W_TOL && hi <= W_T1H + W_TOL)
                w_sh = {w_sh[6:0], 1'b1};
            else begin
                $display("FAIL: WS2812 pulse width %0.2f cyc", hi);
                w_errs = w_errs + 1;
                w_sh = {w_sh[6:0], 1'b0};
            end
            w_bitn = w_bitn + 1;
            if (w_bitn == 8) begin
                if (w_nbytes < 4096) w_b[w_nbytes] = w_sh;
                w_nbytes = w_nbytes + 1;
                w_bitn = 0;
            end
        end
    end

    task wait_ws_frames(input integer target_frames, input integer max_wait_cyc);
        integer t;
        begin
            t = 0;
            while (w_nframes < target_frames && t < max_wait_cyc) begin
                @(posedge clk);
                t = t + 1;
            end
            if (w_nframes < target_frames) begin
                $display("FAIL: WS2812 frame timeout (got %0d/%0d frames, w_nbytes=%0d, w_inframe=%0d, f0=%0d, f1=%0d, em_rx=%0d)",
                         w_nframes, target_frames, w_nbytes, w_inframe, w_fbytes[0], w_fbytes[1], em_rx_cnt);
                $fatal(1);
            end
        end
    endtask

    // ------------------------------------------------------------------ Test Sequence
    reg [8*128-1:0] fw0_path, fw1_path;
    integer k, prev_tx, t_wait, r_exp, g_exp, b_exp;
    reg prev_led;

    initial begin
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/sim/core0.hex";
        if (!$value$plusargs("fw1=%s", fw1_path)) fw1_path = "build/sim/core1.hex";

        ena = 1'b1;
        rst_n = 1'b0;
        ui_in = 8'b00000010;
        em_pin = 1'b0;

        #200;
        rst_n = 1'b1;
        #200;

        load_hex_at(16'h4000, fw0_path, 0);
        load_hex_at(16'h4800, fw1_path, 1);

        // Seed Core 0 register file, reset, and release
        host_control(8'h01);
        #200;
        for (k = 0; k < 16; k = k + 1)
            host_inject(16'hE50A | ((k & 15) << 4));
        host_control(8'h80);
        #200;
        host_control(8'h00);

        // Wait for dual-core init to finish before enabling line monitors
        repeat (6000) @(posedge clk);
        em_mon = 1'b1;
        w_on   = 1'b1;

        // 1. Verify periodic 10BASE-T Normal Link Pulses (sim OCR=25 -> 53.3 us = 3200 cyc)
        t_wait = 0;
        while (em_nlp_cnt < 2 && t_wait < 20000) begin
            @(posedge clk);
            t_wait = t_wait + 1;
        end
        if (em_nlp_cnt < 2) begin
            $display("FAIL: expected >= 2 NLP link pulses, got %0d", em_nlp_cnt);
            $fatal(1);
        end
        $display("[SIM] 1. Periodic NLP verified (%0d pulses, valid ~100 ns width)", em_nlp_cnt);

        // 2. Broadcast ARP Request
        prev_tx = em_rx_cnt;
        build_arp_req;
        eth_send(-1);
        wait_chip_tx(prev_tx, 50000);
        if (emr_n !== 64 || emr[12] !== 8'h08 || emr[13] !== 8'h06 || emr[21] !== 8'h02 ||
            {emr[22], emr[23], emr[24], emr[25], emr[26], emr[27]} !== CHIP_MAC ||
            {emr[28], emr[29], emr[30], emr[31]} !== CHIP_IP) begin
            $display("FAIL: invalid ARP reply");
            $fatal(1);
        end
        $display("[SIM] 2. ARP Reply OK (60 B + FCS)");

        // 3. ICMP Ping (32 B payload)
        prev_tx = em_rx_cnt;
        build_icmp_echo(32, 16'hBEEF, 16'h0001);
        eth_send(-1);
        wait_chip_tx(prev_tx, 50000);
        if (emr[23] !== 8'd1 || emr[34] !== 8'h00 || emr[35] !== 8'h00 ||
            eth_csum(1, 14, 20) !== 16'hFFFF || eth_csum(1, 34, 40) !== 16'hFFFF ||
            emr[42] !== 8'hA0 || emr[73] !== 8'hBF) begin
            $display("FAIL: invalid ICMP Ping reply");
            $fatal(1);
        end
        $display("[SIM] 3. ICMP Echo Reply OK");

        // 4. ArtPoll -> ArtPollReply
        prev_tx = em_rx_cnt;
        build_artpoll;
        eth_send(-1);
        wait_chip_tx(prev_tx, 50000);
        if (emr[23] !== 8'd17 || {emr[36], emr[37]} !== 16'd6454 ||
            emr[50] !== 8'h00 || emr[51] !== 8'h21 || emr[215] !== 8'd1 ||
            emr[68] !== "C" || emr[69] !== "h") begin
            $display("FAIL: invalid ArtPollReply (proto=%0d op=%02x%02x)", emr[23], emr[51], emr[50]);
            $fatal(1);
        end
        $display("[SIM] 4. ArtPollReply OK (%0d bytes)", emr_n - 4);

        // 5. Fault injection: corrupted FCS & wrong Art-Net universe must be ignored
        dmx_tx_data[0] = 8'hFF; dmx_tx_data[1] = 8'h00; dmx_tx_data[2] = 8'h00;
        dmx_tx_data[3] = 8'h00; dmx_tx_data[4] = 8'hFF; dmx_tx_data[5] = 8'h00;
        build_artdmx(16'd0, 6, 8'd1);
        eth_send(100); // flip bit 100 -> bad FCS
        build_artdmx(16'd1, 6, 8'd2); // wrong universe 1
        eth_send(-1);
        repeat (5000) @(posedge clk);
        if (w_nframes !== 0 || w_inframe !== 0) begin
            $display("FAIL: bad FCS or wrong universe triggered WS2812 output");
            $fatal(1);
        end
        $display("[SIM] 5. Bad FCS + wrong universe cleanly ignored");

        // 6. ArtDmx Frame #1 (4 pixels = 12 B) + activity LED toggle check
        prev_led = act_led;
        for (k = 0; k < 4; k = k + 1) begin
            dmx_tx_data[3*k + 0] = 8'h10 + k; // R
            dmx_tx_data[3*k + 1] = 8'h50 + k; // G
            dmx_tx_data[3*k + 2] = 8'h90 + k; // B
        end
        build_artdmx(16'd0, 12, 8'd3);
        eth_send(-1);
        wait_ws_frames(1, 30000);
        if (w_fbytes[0] !== 12 || act_led === prev_led) begin
            $display("FAIL: Frame #1 bytes=%0d led=%b->%b", w_fbytes[0], prev_led, act_led);
            $fatal(1);
        end
        for (k = 0; k < 4; k = k + 1) begin
            if (w_b[w_fstart[0] + 3*k + 0] !== dmx_tx_data[3*k + 1] ||
                w_b[w_fstart[0] + 3*k + 1] !== dmx_tx_data[3*k + 0] ||
                w_b[w_fstart[0] + 3*k + 2] !== dmx_tx_data[3*k + 2]) begin
                $display("FAIL: Frame #1 RGB->GRB mismatch at LED %0d", k);
                $fatal(1);
            end
        end
        $display("[SIM] 6. ArtDmx Frame #1 OK (4 LEDs, GRB verified, ACT LED toggled)");

        // 7. Concurrent double-buffer zero-tearing + mid-stream Ping stress
        // Frame #2: 16 LEDs (48 B), tag bit 7 = 0
        for (k = 0; k < 48; k = k + 1)
            dmx_tx_data[k] = k & 8'h7F;
        build_artdmx(16'd0, 48, 8'd4);
        eth_send(-1);

        // Wait until Core 1 starts shifting Frame #2 on uio[2] (past first 6 bytes)
        t_wait = 0;
        while ((!w_inframe || (w_nbytes - w_fstart[1]) < 6) && t_wait < 50000) begin
            @(posedge clk);
            t_wait = t_wait + 1;
        end
        if (!w_inframe || (w_nbytes - w_fstart[1]) < 6) begin
            $display("FAIL: Core 1 did not begin Frame #2 transmission in time");
            $fatal(1);
        end

        // Mid-WS2812-frame: send Frame #3 (16 LEDs, tag 0x80 | k) + ICMP Ping
        for (k = 0; k < 48; k = k + 1)
            dmx_tx_data[k] = 8'h80 | (k & 8'h7F);
        build_artdmx(16'd0, 48, 8'd5);
        eth_send(-1);

        prev_tx = em_rx_cnt;
        build_icmp_echo(16, 16'hCAFE, 16'h0002);
        eth_send(-1);
        wait_chip_tx(prev_tx, 50000);

        wait_ws_frames(3, 120000);
        if (w_fbytes[1] !== 48 || w_fbytes[2] !== 48) begin
            $display("FAIL: concurrent frame lengths f1=%0d f2=%0d", w_fbytes[1], w_fbytes[2]);
            $fatal(1);
        end
        for (k = 0; k < 16; k = k + 1) begin
            if (w_b[w_fstart[1] + 3*k + 0] !== ((3*k + 1) & 8'h7F) ||
                w_b[w_fstart[1] + 3*k + 1] !== ((3*k + 0) & 8'h7F) ||
                w_b[w_fstart[1] + 3*k + 2] !== ((3*k + 2) & 8'h7F)) begin
                $display("FAIL: Frame #2 TEARING detected at LED %0d", k);
                $fatal(1);
            end
            if (w_b[w_fstart[2] + 3*k + 0] !== (8'h80 | ((3*k + 1) & 8'h7F)) ||
                w_b[w_fstart[2] + 3*k + 1] !== (8'h80 | ((3*k + 0) & 8'h7F)) ||
                w_b[w_fstart[2] + 3*k + 2] !== (8'h80 | ((3*k + 2) & 8'h7F))) begin
                $display("FAIL: Frame #3 corruption at LED %0d", k);
                $fatal(1);
            end
        end
        $display("[SIM] 7. Concurrent double-buffer zero-tearing + mid-stream Ping OK");

        // 8. Full DMX Universe: 512 DMX channels = 170 RGB LEDs = 510 wire bytes (576 B Eth frame)
        for (k = 0; k < 512; k = k + 1)
            dmx_tx_data[k] = ((k * 37 + 19) & 8'hFF);
        build_artdmx(16'd0, 512, 8'd6);
        eth_send(-1);
        wait_ws_frames(4, 450000);
        if (w_fbytes[3] !== 510) begin
            $display("FAIL: full-universe expected 510 wire bytes (170 LEDs), got %0d", w_fbytes[3]);
            $fatal(1);
        end
        for (k = 0; k < 170; k = k + 1) begin
            r_exp = ((3*k + 0) * 37 + 19) & 8'hFF;
            g_exp = ((3*k + 1) * 37 + 19) & 8'hFF;
            b_exp = ((3*k + 2) * 37 + 19) & 8'hFF;
            if (w_b[w_fstart[3] + 3*k + 0] !== g_exp[7:0] ||
                w_b[w_fstart[3] + 3*k + 1] !== r_exp[7:0] ||
                w_b[w_fstart[3] + 3*k + 2] !== b_exp[7:0]) begin
                $display("FAIL: full-universe mismatch at LED %0d", k);
                $fatal(1);
            end
        end

        if (w_errs !== 0 || em_err_cnt !== 0) begin
            $display("FAIL: timing/protocol errors w_errs=%0d em_err_cnt=%0d", w_errs, em_err_cnt);
            $fatal(1);
        end

        $display("ETH_WS2812 SIM PASS (nlps=%0d, frames=%0d, full_universe=170 LEDs, ws_errs=%0d)",
                 em_nlp_cnt, w_nframes, w_errs);
        $finish(0);
    end

endmodule
