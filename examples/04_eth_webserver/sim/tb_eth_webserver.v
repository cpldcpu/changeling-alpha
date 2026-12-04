// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// End-to-end dual-core pin-level RTL testbench for examples/04_eth_webserver:
//   - Clocks chip at 60.000 MHz
//   - Loads core0.hex (0x4000) and core1.hex (0x4800) via Host Link SPI
//   - Models 10BASE-T RD+/TD+ BFM (uio[1]/uio[0]), open-drain LM75 I2C sensor
//     (0x48 on uio[4:5]), PWM0..2 outputs (uo_out[5:7]), GPIO out (uio[3:2]),
//     and digital inputs (ui_in[7:5]).
//   - Verifies NLP, ARP, ICMP Ping, full TCP handshake/data/FIN HTTP requests:
//     GET /, GET /?p0=200&p1=50&p2=10&g=3 (with 32 B TCP options header), and GET /api.

`default_nettype none
`timescale 1ns/1ps

module tb_eth_webserver;

    localparam real CLK_HALF_NS = 8.333333;
    localparam real CLK_NS      = 2.0 * CLK_HALF_NS;   // 16.667 ns (60.000 MHz)
    localparam real ETH_BT_CYC  = 6.0;
    localparam real ETH_BT_NS   = ETH_BT_CYC * CLK_NS; // 100.000 ns/bit

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg em_pin;          // drives uio[1] (10BASE-T RD+)
    reg lm75_sda_low;    // open-drain LM75 SDA drive on uio[4]

    wire td_pin  = (uio_oe[0] === 1'b1) ? uio_out[0] : 1'b0;
    wire gpio2   = (uio_oe[2] === 1'b1) ? uio_out[2] : 1'b0;
    wire gpio3   = (uio_oe[3] === 1'b1) ? uio_out[3] : 1'b0;
    wire sda_bus = (!lm75_sda_low && !(uio_oe[4] === 1'b1 && uio_out[4] === 1'b0)) ? 1'b1 : 1'b0;
    wire scl_bus = !(uio_oe[5] === 1'b1 && uio_out[5] === 1'b0);

    wire [7:0] uio_in = {2'b11, scl_bus, sda_bus, gpio3, gpio2, em_pin, td_pin};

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

    // ------------------------------------------------------------------ Open-drain LM75 I2C Slave (0x48)
    reg [15:0] lm75_temp = 16'h1880; // 24.5 C default
    reg [7:0]  lm75_ptr  = 8'h00;
    reg [1:0]  i2c_ph    = 2'd0;     // 0=idle, 1=addr, 2=write, 3=read
    reg [3:0]  i2c_bit   = 4'd0;
    reg [7:0]  i2c_sh    = 8'h00;
    reg [7:0]  i2c_out   = 8'h00;
    reg        i2c_first = 1'b0;

    always @(negedge sda_bus) if (scl_bus) begin
        i2c_ph  = 2'd1;
        i2c_bit = 4'd0;
    end
    always @(posedge sda_bus) if (scl_bus) begin
        i2c_ph       = 2'd0;
        lm75_sda_low = 1'b0;
    end
    always @(posedge scl_bus) if (i2c_ph != 2'd0) begin
        if (i2c_bit < 4'd8) begin
            i2c_sh  = {i2c_sh[6:0], sda_bus};
            i2c_bit = i2c_bit + 4'd1;
        end else begin
            if (i2c_ph == 2'd3 && sda_bus)
                i2c_ph = 2'd0; // master NACK ends read
            i2c_bit = 4'd9;
        end
    end
    always @(negedge scl_bus) begin
        if (i2c_ph == 2'd0) begin
            lm75_sda_low = 1'b0;
        end else if (i2c_bit == 4'd8) begin
            if (i2c_ph == 2'd1) begin
                if (i2c_sh[7:1] == 7'h48) begin
                    lm75_sda_low = 1'b1;
                    i2c_first    = 1'b1;
                end else begin
                    i2c_ph       = 2'd0;
                    lm75_sda_low = 1'b0;
                end
            end else if (i2c_ph == 2'd2) begin
                lm75_sda_low = 1'b1;
                if (i2c_first) begin
                    lm75_ptr  = i2c_sh;
                    i2c_first = 1'b0;
                end
            end else begin
                lm75_sda_low = 1'b0; // release SDA for master ACK/NACK bit
            end
        end else if (i2c_bit == 4'd9) begin
            i2c_bit = 4'd0;
            if (i2c_ph == 2'd1) begin
                i2c_ph    = i2c_sh[0] ? 2'd3 : 2'd2;
                i2c_first = 1'b1;
            end
            if (i2c_ph == 2'd3) begin
                if (i2c_first) begin
                    i2c_out   = (lm75_ptr == 8'h00) ? lm75_temp[15:8] : 8'hFF;
                    i2c_first = 1'b0;
                end else begin
                    i2c_out   = (lm75_ptr == 8'h00) ? lm75_temp[7:0] : 8'hFF;
                end
                lm75_sda_low = ~i2c_out[7];
            end else begin
                lm75_sda_low = 1'b0;
            end
        end else if (i2c_ph == 2'd3) begin
            lm75_sda_low = ~i2c_out[7 - i2c_bit];
        end
    end

    // ------------------------------------------------------------------ Host Link SPI loader
    localparam integer SPI_HALF = 4;

    task host_start;
        begin ui_in[1] = 1'b0; repeat (SPI_HALF) @(posedge clk); end
    endtask
    task host_stop;
        begin repeat (SPI_HALF) @(posedge clk); ui_in[1] = 1'b1; repeat (4 * SPI_HALF) @(posedge clk); end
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
        reg [7:0] d;
        begin host_start; host_byte(8'h04, d); host_byte(val, d); host_stop; end
    endtask
    task host_inject(input [15:0] word);
        reg [7:0] d;
        begin host_start; host_byte(8'h06, d); host_byte(word[15:8], d); host_byte(word[7:0], d); host_stop; end
    endtask
    task load_hex_at(input [15:0] base_addr, input [8*128-1:0] path, input integer core_id);
        integer fd, nwords, idx;
        reg [15:0] mem [0:2047];
        reg [15:0] w;
        reg [7:0] d;
        begin
            fd = $fopen(path, "r");
            if (fd == 0) begin $display("FAIL: cannot open %0s", path); $fatal(1); end
            nwords = 0;
            while ($fscanf(fd, "%h", w) == 1) begin mem[nwords] = w; nwords = nwords + 1; end
            $fclose(fd);
            host_start;
            host_byte(8'h02, d);
            host_byte(base_addr[15:8], d);
            host_byte(base_addr[7:0], d);
            for (idx = 0; idx < nwords; idx = idx + 1) begin
                host_byte(mem[idx][7:0], d);
                host_byte(mem[idx][15:8], d);
            end
            host_stop;
            $display("[SIM] Loaded Core %0d: %0d words (%0d bytes)", core_id, nwords, nwords * 2);
        end
    endtask

    // ------------------------------------------------------------------ 10BASE-T BFM & Checksums
    localparam [47:0] CHIP_MAC  = 48'h02C0FFEE0004;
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
                for (k = 0; k < 8; k = k + 1) tb[k] = f[31 - (8 * j + k)];
                em_fcsb[j] = tb;
            end
        end
    endtask

    function [15:0] eth_csum_init(input integer init_s, input integer which, input integer start, input integer len);
        integer i, s, w0, w1;
        begin
            s = init_s;
            for (i = 0; i < len; i = i + 2) begin
                w0 = (which == 0) ? emt[start + i] : emr[start + i];
                w1 = (i + 1 < len) ? ((which == 0) ? emt[start + i + 1] : emr[start + i + 1]) : 0;
                s = s + w0 * 256 + w1;
            end
            while (s > 65535) s = (s & 65535) + (s >> 16);
            eth_csum_init = s[15:0];
        end
    endfunction

    function [15:0] eth_csum(input integer which, input integer start, input integer len);
        eth_csum = eth_csum_init(0, which, start, len);
    endfunction

    function [15:0] tcp_csum(input integer which, input integer ip_tot);
        integer tcp_len;
        begin
            tcp_len = ip_tot - 20;
            tcp_csum = eth_csum_init(6 + tcp_len, which, 26, 8 + tcp_len);
        end
    endfunction

    task emb(input [7:0] v); begin emt[emt_n] = v; emt_n = emt_n + 1; end endtask
    task emw(input [15:0] v); begin emb(v[15:8]); emb(v[7:0]); end endtask
    task em6(input [47:0] v); begin emw(v[47:32]); emw(v[31:16]); emw(v[15:0]); end endtask
    task em4(input [31:0] v); begin emw(v[31:16]); emw(v[15:0]); end endtask
    task empad(input integer min_len); begin while (emt_n < min_len) emb(8'h00); end endtask

    reg em_tx_bits [0:10000];
    integer em_tx_nb;
    task em_pushbyte(input [7:0] v);
        integer k;
        begin for (k = 0; k < 8; k = k + 1) begin em_tx_bits[em_tx_nb] = v[k]; em_tx_nb = em_tx_nb + 1; end end
    endtask

    task eth_send;
        integer i;
        begin
            eth_calc_fcs(0, emt_n);
            em_tx_nb = 0;
            for (i = 0; i < 7; i = i + 1) em_pushbyte(8'h55);
            em_pushbyte(8'hD5);
            for (i = 0; i < emt_n; i = i + 1) em_pushbyte(emt[i]);
            for (i = 0; i < 4; i = i + 1) em_pushbyte(em_fcsb[i]);
            for (i = 0; i < em_tx_nb; i = i + 1) begin
                em_pin = ~em_tx_bits[i];
                repeat (3) @(posedge clk);
                em_pin = em_tx_bits[i];
                repeat (3) @(posedge clk);
            end
            em_pin = 1'b1;
            repeat (12) @(posedge clk);
            em_pin = 1'b0;
            repeat (700) @(posedge clk);
        end
    endtask

    // ------------------------------------------------------------------ 10BASE-T RX Monitor
    reg em_mon = 1'b0;
    real rm_t [0:16383];
    reg  rm_l [0:16383];
    integer rm_n = 0;
    real rm_last = 0.0, em_lastend = -1.0e9;
    reg rbit [0:8191];
    reg [7:0] emr [0:1023];
    integer emr_n = 0, em_rx_cnt = 0, em_nlp_cnt = 0;

    always @(td_pin) if (em_mon) begin
        if (rm_n < 16384) begin rm_t[rm_n] = $realtime; rm_l[rm_n] = td_pin; rm_n = rm_n + 1; end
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
                    $display("FAIL: TX IFG %0.1f cycles < 576", gap_cyc); bad = bad + 1;
                end
                nb = 0; jend = -1; tmid = rm_t[0];
                if (rm_l[0] != 1'b1) begin $display("FAIL: TX frame first edge not rising"); bad = bad + 1; end
                rbit[0] = 1'b1; nb = 1;
                for (j = 1; j < rm_n && jend < 0; j = j + 1) begin
                    dt_cyc = (rm_t[j] - tmid) / CLK_NS;
                    if (dt_cyc < 0.75 * ETH_BT_CYC) begin end
                    else if (dt_cyc <= 1.25 * ETH_BT_CYC) begin rbit[nb] = rm_l[j]; nb = nb + 1; tmid = rm_t[j]; end
                    else jend = j;
                end
                if (td_pin === 1'b1 || rm_l[rm_n - 1] == 1'b1) begin
                    $display("FAIL: TX line stayed high after frame"); bad = bad + 1; tp_cyc = 0.0;
                end else tp_cyc = (rm_t[rm_n - 1] - rm_t[rm_n - 2]) / CLK_NS;
                if (tp_cyc < 12.0) begin $display("FAIL: TX TP_IDL %0.2f cycles < 12", tp_cyc); bad = bad + 1; end
                fok = 1'b1;
                for (i = 0; i < 56 && i < nb; i = i + 1) if (rbit[i] != ((i % 2) == 0)) fok = 1'b0;
                bv = 8'h00;
                for (i = 0; i < 8; i = i + 1) if (56 + i < nb) bv[i] = rbit[56 + i];
                if (nb < 64 || !fok || bv !== 8'hD5) begin $display("FAIL: TX bad preamble/SFD"); bad = bad + 1; end
                nbytes = (nb - 64) / 8;
                if (((nb - 64) % 8) != 0 || nbytes < 64) begin
                    $display("FAIL: TX alignment/length error (nb=%0d, bytes=%0d)", nb, nbytes); bad = bad + 1;
                end else begin
                    for (i = 0; i < nbytes; i = i + 1) begin
                        for (k = 0; k < 8; k = k + 1) bv[k] = rbit[64 + 8 * i + k];
                        emr[i] = bv;
                    end
                    emr_n = nbytes;
                    eth_calc_fcs(1, emr_n - 4);
                    for (i = 0; i < 4; i = i + 1)
                        if (emr[emr_n - 4 + i] !== em_fcsb[i]) begin $display("FAIL: TX FCS mismatch"); bad = bad + 1; end
                end
                if (bad != 0) $fatal(1);
                em_rx_cnt = em_rx_cnt + 1;
                em_lastend = rm_t[rm_n - 1];
            end
            rm_n = 0;
        end
    endtask

    task wait_chip_tx(input integer prev_cnt, input integer max_wait_cyc);
        integer t;
        begin
            t = 0;
            while (em_rx_cnt == prev_cnt && t < max_wait_cyc) begin @(posedge clk); t = t + 1; end
            if (em_rx_cnt == prev_cnt) begin $display("FAIL: timed out waiting for chip TX"); $fatal(1); end
        end
    endtask

    // ------------------------------------------------------------------ Protocol Builders & HTTP Checkers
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
        integer i, tot; reg [15:0] c;
        begin
            emt_n = 0; tot = 28 + payload_len;
            em6(CHIP_MAC); em6(HOST_MAC); emw(16'h0800);
            emb(8'h45); emb(8'h00); emw(tot); emw(16'h1122); emw(16'h0000);
            emb(8'h40); emb(8'h01); emw(16'h0000); em4(HOST_IP); em4(CHIP_IP);
            c = ~eth_csum(0, 14, 20); emt[24] = c[15:8]; emt[25] = c[7:0];
            emb(8'h08); emb(8'h00); emw(16'h0000); emw(id); emw(seq);
            for (i = 0; i < payload_len; i = i + 1) emb((8'h50 + i) & 8'hFF);
            c = ~eth_csum(0, 34, 8 + payload_len); emt[36] = c[15:8]; emt[37] = c[7:0];
            empad(60);
        end
    endtask

    reg [7:0] http_tx [0:255];
    reg [7:0] http_rx [0:1023];
    integer   http_rx_len = 0;

    task set_tx_str(input [8*64-1:0] s, input integer n, output integer out_n);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1)
                http_tx[i] = s[8*(n - 1 - i) +: 8];
            out_n = n;
        end
    endtask

    task build_tcp(input [15:0] sport, input [31:0] seq, input [31:0] ack,
                   input [7:0] flags, input integer opts_len, input integer plen);
        integer i, hlen, tot;
        reg [15:0] c;
        begin
            emt_n = 0;
            hlen = 20 + opts_len;
            tot  = 20 + hlen + plen;
            em6(CHIP_MAC); em6(HOST_MAC); emw(16'h0800);
            emb(8'h45); emb(8'h00); emw(tot); emw(16'h2233); emw(16'h4000);
            emb(8'h40); emb(8'd6); emw(16'h0000); em4(HOST_IP); em4(CHIP_IP);
            c = ~eth_csum(0, 14, 20); emt[24] = c[15:8]; emt[25] = c[7:0];

            emw(sport); emw(16'd80); em4(seq); em4(ack);
            emb({hlen[5:2], 4'h0}); emb(flags); emw(16'd4096); emw(16'h0000); emw(16'h0000);
            for (i = 0; i < opts_len; i = i + 1)
                emb(8'h01); // TCP NOP option padding
            for (i = 0; i < plen; i = i + 1)
                emb(http_tx[i]);

            c = ~tcp_csum(0, tot); emt[50] = c[15:8]; emt[51] = c[7:0];
            empad(60);
        end
    endtask

    task expect_http_sub(input [8*80-1:0] pat, input integer plen);
        integer i, j;
        reg found, m;
        begin
            found = 1'b0;
            for (i = 0; i <= http_rx_len - plen && !found; i = i + 1) begin
                m = 1'b1;
                for (j = 0; j < plen && m; j = j + 1) begin
                    if (http_rx[i + j] !== pat[8*(plen - 1 - j) +: 8])
                        m = 1'b0;
                end
                if (m) found = 1'b1;
            end
            if (!found) begin
                $display("FAIL: HTTP response missing expected substring (len=%0d)", http_rx_len);
                $fatal(1);
            end
        end
    endtask

    task tcp_transact(input [15:0] sport, input integer opts_len, input integer plen);
        integer prev, ip_tot, r_hlen, r_plen, i;
        reg [31:0] c_seq, srv_seq, r_seq, r_ack;
        begin
            c_seq = 32'h11223344;

            // 1. SYN -> SYN|ACK
            prev = em_rx_cnt;
            build_tcp(sport, c_seq, 32'd0, 8'h02, 0, 0);
            eth_send;
            wait_chip_tx(prev, 60000);
            ip_tot = {emr[16], emr[17]};
            if (emr[23] !== 8'd6 || eth_csum(1, 14, 20) !== 16'hFFFF || tcp_csum(1, ip_tot) !== 16'hFFFF ||
                emr[47] !== 8'h12 || {emr[42], emr[43], emr[44], emr[45]} !== (c_seq + 1)) begin
                $display("FAIL: bad SYN|ACK flags=%02x", emr[47]); $fatal(1);
            end
            srv_seq = {emr[38], emr[39], emr[40], emr[41]};

            // 2. HTTP GET (PSH|ACK) -> FIN|PSH|ACK response
            c_seq = c_seq + 1;
            prev = em_rx_cnt;
            build_tcp(sport, c_seq, srv_seq + 1, 8'h18, opts_len, plen);
            eth_send;
            wait_chip_tx(prev, 120000);
            ip_tot = {emr[16], emr[17]};
            r_hlen = {emr[46][7:4], 2'b00};
            r_plen = ip_tot - 20 - r_hlen;
            r_seq  = {emr[38], emr[39], emr[40], emr[41]};
            r_ack  = {emr[42], emr[43], emr[44], emr[45]};
            if (emr[23] !== 8'd6 || eth_csum(1, 14, 20) !== 16'hFFFF || tcp_csum(1, ip_tot) !== 16'hFFFF ||
                emr[47] !== 8'h19 || r_seq !== (srv_seq + 1) || r_ack !== (c_seq + plen) || r_plen <= 0) begin
                $display("FAIL: bad HTTP response flags=%02x r_plen=%0d", emr[47], r_plen); $fatal(1);
            end
            for (i = 0; i < r_plen; i = i + 1)
                http_rx[i] = emr[34 + r_hlen + i];
            http_rx_len = r_plen;

            // 3. FIN|ACK -> ACK
            c_seq = c_seq + plen;
            prev = em_rx_cnt;
            build_tcp(sport, c_seq, r_seq + r_plen + 1, 8'h11, 0, 0);
            eth_send;
            wait_chip_tx(prev, 60000);
            ip_tot = {emr[16], emr[17]};
            if (emr[23] !== 8'd6 || tcp_csum(1, ip_tot) !== 16'hFFFF || emr[47] !== 8'h10 ||
                {emr[42], emr[43], emr[44], emr[45]} !== (c_seq + 1)) begin
                $display("FAIL: bad FIN ACK flags=%02x", emr[47]); $fatal(1);
            end
        end
    endtask

    // ------------------------------------------------------------------ Test Sequence
    reg [8*128-1:0] fw0_path, fw1_path;
    integer k, prev_tx, t_wait, req_len;
    integer pwm0_hi, pwm1_hi, pwm2_hi;

    initial begin
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/sim/core0.hex";
`ifndef CHANGELING_ALPHA_LITE
        if (!$value$plusargs("fw1=%s", fw1_path)) fw1_path = "build/sim/core1.hex";
`endif

        ena          = 1'b1;
        rst_n        = 1'b0;
        ui_in        = 8'b10100010; // ui_in[7:5] = 3'b101 (5), CS_n = 1
        em_pin       = 1'b0;
        lm75_sda_low = 1'b0;

        #200; rst_n = 1'b1; #200;

        load_hex_at(16'h4000, fw0_path, 0);
`ifndef CHANGELING_ALPHA_LITE
        load_hex_at(16'h4800, fw1_path, 1);
`endif

        host_control(8'h01); #200;
        for (k = 0; k < 16; k = k + 1) host_inject(16'hE50A | ((k & 15) << 4));
        host_control(8'h80); #200;
        host_control(8'h00);

        // Allow Core 1 initial LM75 I2C transaction + PWM startup before enabling link monitor
        repeat (20000) @(posedge clk);
        em_mon = 1'b1;

        // 1. Periodic NLP
        t_wait = 0;
        while (em_nlp_cnt < 2 && t_wait < 20000) begin @(posedge clk); t_wait = t_wait + 1; end
        if (em_nlp_cnt < 2) begin $display("FAIL: expected >= 2 NLPs, got %0d", em_nlp_cnt); $fatal(1); end
        $display("[SIM] 1. Periodic NLP verified (%0d pulses)", em_nlp_cnt);

        // 2. ARP
        prev_tx = em_rx_cnt;
        build_arp_req;
        eth_send;
        wait_chip_tx(prev_tx, 50000);
        if (emr_n !== 64 || emr[12] !== 8'h08 || emr[13] !== 8'h06 || emr[21] !== 8'h02 ||
            {emr[22], emr[23], emr[24], emr[25], emr[26], emr[27]} !== CHIP_MAC ||
            {emr[28], emr[29], emr[30], emr[31]} !== CHIP_IP) begin
            $display("FAIL: invalid ARP reply"); $fatal(1);
        end
        $display("[SIM] 2. ARP Reply OK");

        // 3. ICMP Ping
        prev_tx = em_rx_cnt;
        build_icmp_echo(24, 16'hCAFE, 16'h0001);
        eth_send;
        wait_chip_tx(prev_tx, 50000);
        if (emr[23] !== 8'd1 || emr[34] !== 8'h00 || eth_csum(1, 14, 20) !== 16'hFFFF ||
            eth_csum(1, 34, 32) !== 16'hFFFF || emr[42] !== 8'h50) begin
            $display("FAIL: invalid ICMP Ping reply"); $fatal(1);
        end
        $display("[SIM] 3. ICMP Echo Reply OK");

        // 4. TCP GET / -> live HTML status page (24.5 C, In: 5)
        set_tx_str("GET / HTTP/1.1\r\nHost: 192.168.4.2\r\n\r\n", 37, req_len);
        tcp_transact(16'd50001, 0, req_len);
        expect_http_sub("HTTP/1.0 200 OK", 15);
        expect_http_sub("text/html", 9);
        expect_http_sub("Changeling-alpha", 16);
        expect_http_sub("24.5 C", 6);
        expect_http_sub("In: 5", 5);
        $display("[SIM] 4. TCP GET / OK (%0d B HTTP response)", http_rx_len);

        // 5. TCP GET /?p0=200&p1=50&p2=10&g=3 with 32 B TCP header (12 B options)
        set_tx_str("GET /?p0=200&p1=50&p2=10&g=3 HTTP/1.1\r\n\r\n", 41, req_len);
        tcp_transact(16'd50002, 12, req_len);
        expect_http_sub("HTTP/1.0 200 OK", 15);

        if (uio_oe[3:2] !== 2'b11 || uio_out[3:2] !== 2'b11) begin
            $display("FAIL: expected uio[3:2]==2'b11, got oe=%b out=%b", uio_oe[3:2], uio_out[3:2]);
            $fatal(1);
        end

        // Wait 1 full PWM period (4096 cyc @ PS=16, TOP=255) for shadow reload, then measure 4096 cyc
        repeat (4500) @(posedge clk);
        pwm0_hi = 0; pwm1_hi = 0; pwm2_hi = 0;
        for (k = 0; k < 4096; k = k + 1) begin
            @(posedge clk);
            if (uo_out[5]) pwm0_hi = pwm0_hi + 1;
            if (uo_out[6]) pwm1_hi = pwm1_hi + 1;
            if (uo_out[7]) pwm2_hi = pwm2_hi + 1;
        end
        if ((pwm0_hi / 16) < 198 || (pwm0_hi / 16) > 202 ||
            (pwm1_hi / 16) < 48  || (pwm1_hi / 16) > 52  ||
            (pwm2_hi / 16) < 8   || (pwm2_hi / 16) > 12) begin
            $display("FAIL: PWM duty mismatch counts=[%0d,%0d,%0d]", pwm0_hi/16, pwm1_hi/16, pwm2_hi/16);
            $fatal(1);
        end
        $display("[SIM] 5. Control GET /?p0=200&p1=50&p2=10&g=3 + 32 B TCP hdr + PWM/GPIO OK");

        // 6. Update LM75 to 31.0 C (0x1F00) and ui_in[7:5] = 3'b011 (3), query GET /api
        lm75_temp = 16'h1F00;
        ui_in[7:5] = 3'b011;
        set_tx_str("GET /api HTTP/1.1\r\n\r\n", 21, req_len);
        tcp_transact(16'd50003, 0, req_len);
        expect_http_sub("application/json", 16);
        expect_http_sub("{\"temp_c10\":310,\"i2c\":1,\"pwm\":[200,50,10],\"gpio\":3,\"in\":3,\"req\":3}", 66);
        $display("[SIM] 6. JSON /api verified (31.0 C, in=3, req=3)");

        $display("ETH_WEBSERVER SIM PASS (nlps=%0d, reqs=3, pwm=[%0d,%0d,%0d], gpio=%0d, temp=31.0C)",
                 em_nlp_cnt, pwm0_hi/16, pwm1_hi/16, pwm2_hi/16, uio_out[3:2]);
        $finish(0);
    end

endmodule
