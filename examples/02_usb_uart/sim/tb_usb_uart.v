// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
//
// End-to-end dual-core pin-level testbench for examples/02_usb_uart:
//   - Loads core0.hex (0x4000) and core1.hex (0x4800) via Host Link SPI
//   - Seeds Core 0 and Core 1 register files, starts both cores
//   - Exercises USB LS enumeration, CDC SET_LINE_CODING / GET_LINE_CODING,
//     Interrupt EP1 OUT (USB->UART), Interrupt EP1 IN (UART->USB), and
//     simultaneous full-duplex traffic at 1,000,000 bps.

`default_nettype none
`timescale 1ns/1ps

module tb_usb_uart;

    reg clk;
    reg rst_n;
    reg ena;
    reg [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    reg host_usb_oe;
    reg host_dp;
    reg host_dm;
    reg uart_rx_line; // drives chip uio[2] (UART RX into chip)

    // Pin mapping:
    //   uio[0]: USB D+ (15k pulldown idle = 0)
    //   uio[1]: USB D- (1.5k LS pullup idle = 1)
    //   uio[2]: UART RX (driven by uart_rx_line from external UART BFM)
    //   uio[3]: UART TX (driven by Core 1 LC_T1)
    wire dp_bus = host_usb_oe ? host_dp : (uio_oe[0] ? uio_out[0] : 1'b0);
    wire dm_bus = host_usb_oe ? host_dm : (uio_oe[1] ? uio_out[1] : 1'b1);
    wire uart_tx_line = (uio_oe[3] === 1'b1) ? uio_out[3] : 1'b1;
    wire [7:0] uio_in = {4'b1111, uart_tx_line, uart_rx_line, dm_bus, dp_bus};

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

    reg [8*32-1:0]  clk_mode;
    reg [8*128-1:0] fw0_path;
    reg [8*128-1:0] fw1_path;
    real clk_half_ns;

    initial begin
        if (!$value$plusargs("clk_mode=%s", clk_mode)) clk_mode = "EXT12";
        if (!$value$plusargs("fw0=%s", fw0_path)) fw0_path = "build/EXT12/core0.hex";
        if (!$value$plusargs("fw1=%s", fw1_path)) fw1_path = "build/EXT12/core1.hex";

        if (clk_mode == "EXT60")
            clk_half_ns = 8.333;
        else
            clk_half_ns = 41.667;

        clk = 1'b0;
        forever #(clk_half_ns) clk = ~clk;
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
        reg [15:0] mem [0:2047];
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
            $display("[SIM] Loaded Core %0d: %0d words (%0d bytes) from %0s", core_id, nwords, nwords * 2, path);
        end
    endtask

    // ------------------------------------------------------------------ USB LS Host BFM
    localparam real USB_BIT_NS = 666.667;

    reg nrzi_last;
    integer stuff_cnt;

    task usb_drive_j(input integer bits);
        begin
            host_usb_oe = 1'b1;
            host_dp = 1'b0;
            host_dm = 1'b1;
            #(bits * USB_BIT_NS);
        end
    endtask

    task usb_drive_se0(input integer bits);
        begin
            host_usb_oe = 1'b1;
            host_dp = 1'b0;
            host_dm = 1'b0;
            #(bits * USB_BIT_NS);
        end
    endtask

    task usb_release_idle;
        begin
            host_usb_oe = 1'b0;
            #(4 * USB_BIT_NS);
        end
    endtask

    task usb_send_nrzi_bit(input b, input enable_stuff);
        begin
            if (!b) nrzi_last = ~nrzi_last;
            host_dp = nrzi_last;
            host_dm = ~nrzi_last;
            #(USB_BIT_NS);
            if (b && enable_stuff) begin
                stuff_cnt = stuff_cnt + 1;
                if (stuff_cnt == 6) begin
                    stuff_cnt = 0;
                    nrzi_last = ~nrzi_last;
                    host_dp = nrzi_last;
                    host_dm = ~nrzi_last;
                    #(USB_BIT_NS);
                end
            end else begin
                stuff_cnt = 0;
            end
        end
    endtask

    task usb_send_raw_byte(input [7:0] v, input enable_stuff);
        integer i;
        begin
            for (i = 0; i < 8; i = i + 1)
                usb_send_nrzi_bit(v[i], enable_stuff);
        end
    endtask

    function [4:0] calc_crc5(input [10:0] d);
        integer i;
        reg [4:0] crc;
        reg fb;
        begin
            crc = 5'h1F;
            for (i = 0; i < 11; i = i + 1) begin
                fb = d[i] ^ crc[0];
                crc = crc >> 1;
                if (fb) crc = crc ^ 5'h14;
            end
            calc_crc5 = ~crc;
        end
    endfunction

    task usb_send_token(input [7:0] pid, input [6:0] addr, input [3:0] endp);
        reg [10:0] payload;
        reg [4:0] crc5;
        begin
            payload = {endp, addr};
            crc5 = calc_crc5(payload);
            host_usb_oe = 1'b1;
            nrzi_last = 1'b0;
            stuff_cnt = 0;
            usb_send_raw_byte(8'h80, 1'b0);
            usb_send_raw_byte(pid, 1'b1);
            usb_send_raw_byte(payload[7:0], 1'b1);
            usb_send_raw_byte({crc5, payload[10:8]}, 1'b1);
            usb_drive_se0(2);
            usb_drive_j(1);
            host_usb_oe = 1'b0;
        end
    endtask

    reg [7:0] tx_buf [0:15];
    task usb_send_data_pkt(input [7:0] pid, input integer nbytes);
        integer i, j;
        reg [15:0] crc16;
        reg fb;
        begin
            crc16 = 16'hFFFF;
            for (i = 0; i < nbytes; i = i + 1) begin
                for (j = 0; j < 8; j = j + 1) begin
                    fb = tx_buf[i][j] ^ crc16[0];
                    crc16 = crc16 >> 1;
                    if (fb) crc16 = crc16 ^ 16'hA001;
                end
            end
            crc16 = ~crc16;

            host_usb_oe = 1'b1;
            nrzi_last = 1'b0;
            stuff_cnt = 0;
            usb_send_raw_byte(8'h80, 1'b0);
            usb_send_raw_byte(pid, 1'b1);
            for (i = 0; i < nbytes; i = i + 1)
                usb_send_raw_byte(tx_buf[i], 1'b1);
            usb_send_raw_byte(crc16[7:0], 1'b1);
            usb_send_raw_byte(crc16[15:8], 1'b1);
            usb_drive_se0(2);
            usb_drive_j(1);
            host_usb_oe = 1'b0;
        end
    endtask

    task usb_send_ack;
        begin
            host_usb_oe = 1'b1;
            nrzi_last = 1'b0;
            stuff_cnt = 0;
            usb_send_raw_byte(8'h80, 1'b0);
            usb_send_raw_byte(8'hD2, 1'b1);
            usb_drive_se0(2);
            usb_drive_j(1);
            host_usb_oe = 1'b0;
        end
    endtask

    reg [7:0] rx_pkt [0:31];
    integer rx_len;

    task usb_dpll_step(input prev_lvl, output integer se0);
        integer t;
        reg done;
        begin
            se0 = 0;
            done = 0;
            #160;
            for (t = 0; t < 51 && !done; t = t + 1) begin
                if (dp_bus === 1'b0 && dm_bus === 1'b0) begin
                    se0 = 1;
                    done = 1;
                end else if (dp_bus !== prev_lvl) begin
                    #(USB_BIT_NS * 0.5);
                    if (dp_bus === 1'b0 && dm_bus === 1'b0) se0 = 1;
                    done = 1;
                end else begin
                    #10;
                end
            end
            if (!done && dp_bus === 1'b0 && dm_bus === 1'b0)
                se0 = 1;
        end
    endtask

    task usb_recv_pkt(output integer ok);
        integer w, bit_idx, ones, se0;
        reg prev_dp, cur_dp, dec_bit;
        reg [7:0] cur_byte;
        begin
            ok = 0;
            rx_len = 0;
            w = 0;
            while (dp_bus === 1'b0 && w < 2000) begin
                #10;
                w = w + 1;
            end
            if (dp_bus === 1'b0) begin
                ok = 0;
                disable usb_recv_pkt;
            end

            #(USB_BIT_NS * 0.5);
            prev_dp = 1'b0;
            se0 = 0;
            for (bit_idx = 0; bit_idx < 8; bit_idx = bit_idx + 1) begin
                cur_dp = dp_bus;
                cur_byte = { (cur_dp == prev_dp), cur_byte[7:1] };
                prev_dp = cur_dp;
                if (bit_idx < 7) usb_dpll_step(prev_dp, se0);
            end
            if (cur_byte !== 8'h80) begin
                $display("FAIL: bad device SYNC %02x at %0t", cur_byte, $time);
                $fatal(1);
            end

            ones = 0;
            bit_idx = 0;
            usb_dpll_step(prev_dp, se0);
            while (!se0 && rx_len < 30) begin
                cur_dp = dp_bus;
                dec_bit = (cur_dp == prev_dp);
                prev_dp = cur_dp;
                if (ones == 6) begin
                    if (dec_bit !== 1'b0) begin
                        $display("FAIL: device bit-stuff error at %0t (byte %0d)", $time, rx_len);
                        $fatal(1);
                    end
                    ones = 0;
                end else begin
                    cur_byte = {dec_bit, cur_byte[7:1]};
                    bit_idx = bit_idx + 1;
                    if (bit_idx == 8) begin
                        rx_pkt[rx_len] = cur_byte;
                        rx_len = rx_len + 1;
                        bit_idx = 0;
                    end
                    ones = dec_bit ? (ones + 1) : 0;
                end
                usb_dpll_step(prev_dp, se0);
            end
            #(USB_BIT_NS * 3.0);
            ok = (rx_len >= 1);
        end
    endtask

    reg [7:0] ctrl_data [0:63];
    integer ctrl_len;

    task usb_ctrl_in(
        input [6:0] addr,
        input [7:0] bmReq, input [7:0] bReq,
        input [15:0] wVal, input [15:0] wIdx, input [15:0] wLen
    );
        integer ok, tries, i;
        reg [7:0] exp_pid;
        begin
            tx_buf[0] = bmReq; tx_buf[1] = bReq;
            tx_buf[2] = wVal[7:0]; tx_buf[3] = wVal[15:8];
            tx_buf[4] = wIdx[7:0]; tx_buf[5] = wIdx[15:8];
            tx_buf[6] = wLen[7:0]; tx_buf[7] = wLen[15:8];

            usb_send_token(8'h2D, addr, 4'd0);
            #(USB_BIT_NS * 2.0);
            usb_send_data_pkt(8'hC3, 8);
            usb_recv_pkt(ok);
            if (!ok || rx_pkt[0] !== 8'hD2) begin
                $display("FAIL: ctrl_in SETUP ACK missing (ok=%0d pid=%02x)", ok, rx_pkt[0]);
                $fatal(1);
            end

            ctrl_len = 0;
            exp_pid = 8'h4B;
            while (ctrl_len < wLen) begin
                tries = 0;
                ok = 0;
                while (!ok && tries < 10) begin
                    #(USB_BIT_NS * 18.0);
                    usb_send_token(8'h69, addr, 4'd0);
                    usb_recv_pkt(ok);
                    if (ok && rx_pkt[0] === 8'h5A) begin
                        ok = 0;
                        tries = tries + 1;
                    end else if (!ok || rx_pkt[0] !== exp_pid) begin
                        $display("FAIL: unexpected IN ok=%0d PID %02x (expected %02x)", ok, rx_pkt[0], exp_pid);
                        $fatal(1);
                    end
                end
                if (!ok) begin
                    $display("FAIL: IN timeout");
                    $fatal(1);
                end
                #(USB_BIT_NS * 2.0);
                usb_send_ack;
                for (i = 1; i < rx_len - 2; i = i + 1) begin
                    ctrl_data[ctrl_len] = rx_pkt[i];
                    ctrl_len = ctrl_len + 1;
                end
                exp_pid = (exp_pid == 8'h4B) ? 8'hC3 : 8'h4B;
                if ((rx_len - 3) < 8) wLen = ctrl_len;
            end

            #(USB_BIT_NS * 16.0);
            usb_send_token(8'hE1, addr, 4'd0);
            #(USB_BIT_NS * 2.0);
            usb_send_data_pkt(8'h4B, 0);
            usb_recv_pkt(ok);
            if (!ok || rx_pkt[0] !== 8'hD2) begin
                $display("FAIL: Status OUT ACK missing");
                $fatal(1);
            end
            #(USB_BIT_NS * 16.0);
        end
    endtask

    reg [7:0] ctrl_out_payload [0:7];
    task usb_ctrl_out_data(
        input [6:0] addr,
        input [7:0] bmReq, input [7:0] bReq,
        input [15:0] wVal, input [15:0] wIdx, input [15:0] wLen
    );
        integer ok, tries, i;
        begin
            tx_buf[0] = bmReq; tx_buf[1] = bReq;
            tx_buf[2] = wVal[7:0]; tx_buf[3] = wVal[15:8];
            tx_buf[4] = wIdx[7:0]; tx_buf[5] = wIdx[15:8];
            tx_buf[6] = wLen[7:0]; tx_buf[7] = wLen[15:8];

            usb_send_token(8'h2D, addr, 4'd0);
            #(USB_BIT_NS * 2.0);
            usb_send_data_pkt(8'hC3, 8);
            usb_recv_pkt(ok);
            if (!ok || rx_pkt[0] !== 8'hD2) begin
                $display("FAIL: ctrl_out SETUP ACK missing");
                $fatal(1);
            end

            if (wLen > 0) begin
                #(USB_BIT_NS * 16.0);
                for (i = 0; i < wLen; i = i + 1)
                    tx_buf[i] = ctrl_out_payload[i];
                usb_send_token(8'hE1, addr, 4'd0); // EP0 OUT
                #(USB_BIT_NS * 2.0);
                usb_send_data_pkt(8'h4B, wLen);   // Control OUT Data stage is DATA1
                usb_recv_pkt(ok);
                if (!ok || rx_pkt[0] !== 8'hD2) begin
                    $display("FAIL: ctrl_out DATA1 ACK missing (ok=%0d pid=%02x)", ok, rx_pkt[0]);
                    $fatal(1);
                end
            end

            ok = 0;
            tries = 0;
            #(USB_BIT_NS * 16.0);
            while (!ok && tries < 10) begin
                #(USB_BIT_NS * 16.0);
                usb_send_token(8'h69, addr, 4'd0);
                usb_recv_pkt(ok);
                if (ok && rx_pkt[0] === 8'h5A) begin
                    ok = 0;
                    tries = tries + 1;
                end else if (!ok || rx_pkt[0] !== 8'h4B || rx_len !== 3) begin
                    $display("FAIL: ctrl_out Status IN bad reply (ok=%0d pid=%02x len=%0d)", ok, rx_pkt[0], rx_len);
                    $fatal(1);
                end
            end
            if (!ok) begin
                $display("FAIL: ctrl_out Status IN timeout");
                $fatal(1);
            end
            #(USB_BIT_NS * 2.0);
            usb_send_ack;
            #(USB_BIT_NS * 16.0);
        end
    endtask

    reg ep1_out_tog;
    reg ep1_in_tog;

    task usb_ep1_out_chunk(input [6:0] addr, input integer nbytes);
        integer ok, tries;
        reg [7:0] pid;
        begin
            pid = ep1_out_tog ? 8'h4B : 8'hC3;
            ok = 0;
            tries = 0;
            while (!ok && tries < 50) begin
                usb_send_token(8'hE1, addr, 4'd1);
                #(USB_BIT_NS * 2.0);
                usb_send_data_pkt(pid, nbytes);
                usb_recv_pkt(ok);
                if (ok && rx_pkt[0] === 8'h5A) begin
                    ok = 0;
                    tries = tries + 1;
                    #(USB_BIT_NS * 40.0);
                end else if (!ok || rx_pkt[0] !== 8'hD2) begin
                    $display("FAIL: EP1 OUT unexpected reply ok=%0d pid=%02x", ok, rx_pkt[0]);
                    $fatal(1);
                end
            end
            if (!ok) begin
                $display("FAIL: EP1 OUT NAK limit");
                $fatal(1);
            end
            ep1_out_tog = ~ep1_out_tog;
            #(USB_BIT_NS * 24.0);
        end
    endtask

    task usb_ep1_in_poll(input [6:0] addr, output integer got_len);
        integer ok, i, j;
        reg [7:0] exp_pid;
        reg [15:0] crc16;
        reg fb;
        begin
            got_len = 0;
            exp_pid = ep1_in_tog ? 8'h4B : 8'hC3;
            usb_send_token(8'h69, addr, 4'd1);
            usb_recv_pkt(ok);
            if (!ok) begin
                $display("FAIL: EP1 IN no response");
                $fatal(1);
            end
            if (rx_pkt[0] === 8'h5A) begin
                got_len = 0;
            end else if (rx_pkt[0] === exp_pid) begin
                if (rx_len < 4) begin
                    $display("FAIL: EP1 IN short packet len=%0d", rx_len);
                    $fatal(1);
                end
                crc16 = 16'hFFFF;
                for (i = 1; i < rx_len - 2; i = i + 1) begin
                    for (j = 0; j < 8; j = j + 1) begin
                        fb = rx_pkt[i][j] ^ crc16[0];
                        crc16 = crc16 >> 1;
                        if (fb) crc16 = crc16 ^ 16'hA001;
                    end
                end
                crc16 = ~crc16;
                if ({rx_pkt[rx_len - 1], rx_pkt[rx_len - 2]} !== crc16) begin
                    $display("FAIL: EP1 IN CRC16 mismatch got %04x exp %04x",
                             {rx_pkt[rx_len - 1], rx_pkt[rx_len - 2]}, crc16);
                    $fatal(1);
                end
                #(USB_BIT_NS * 2.0);
                usb_send_ack;
                got_len = rx_len - 3;
                ep1_in_tog = ~ep1_in_tog;
            end else begin
                $display("FAIL: EP1 IN wrong PID %02x (expected %02x)", rx_pkt[0], exp_pid);
                $fatal(1);
            end
            #(USB_BIT_NS * 10.0);
        end
    endtask

    // ------------------------------------------------------------------ Independent UART 8N1 BFM
    real uart_bit_ns;
    reg [7:0] uart_tx_cap [0:63];
    integer   uart_tx_cnt;
    reg       uart_mon_en;

    initial begin
        uart_tx_cnt = 0;
        uart_mon_en = 1'b0;
        uart_bit_ns = 1000000000.0 / 115200.0;
    end

    // Continuously sample UART TX out from chip (uio[3]) once enabled
    always begin : uart_tx_monitor
        integer b;
        reg [7:0] ch;
        @(negedge uart_tx_line);
        if (uart_mon_en) begin
            #(uart_bit_ns * 0.5);
            if (uart_tx_line !== 1'b0) begin
                $display("FAIL: UART TX false start bit");
                $fatal(1);
            end
            for (b = 0; b < 8; b = b + 1) begin
                #(uart_bit_ns);
                ch[b] = uart_tx_line;
            end
            #(uart_bit_ns);
            if (uart_tx_line !== 1'b1) begin
                $display("FAIL: UART TX missing stop bit (ch=%02x)", ch);
                $fatal(1);
            end
            uart_tx_cap[uart_tx_cnt] = ch;
            uart_tx_cnt = uart_tx_cnt + 1;
        end
    end

    task uart_bfm_send(input [7:0] ch);
        integer b;
        begin
            uart_rx_line = 1'b0; // start bit
            #(uart_bit_ns);
            for (b = 0; b < 8; b = b + 1) begin
                uart_rx_line = ch[b];
                #(uart_bit_ns);
            end
            uart_rx_line = 1'b1; // stop bit
            #(uart_bit_ns * 1.25);
        end
    endtask

    // ------------------------------------------------------------------ Test Sequence
    integer k, ka_count, n_got, poll_tries;
    integer vid, pid;
    reg [7:0] usb_rx_cap [0:63];
    integer   usb_rx_cnt;
    reg [8*32-1:0] msg1, msg2;

    task usb_send_string(input [6:0] addr, input [8*16-1:0] s, input integer slen);
        integer off, chunk, j;
        begin
            off = 0;
            while (off < slen) begin
                chunk = (slen - off > 8) ? 8 : (slen - off);
                for (j = 0; j < chunk; j = j + 1)
                    tx_buf[j] = s[8*(slen - 1 - (off + j)) +: 8];
                usb_ep1_out_chunk(addr, chunk);
                off = off + chunk;
            end
        end
    endtask

    task usb_collect_rx(input [6:0] addr, input integer target_bytes);
        integer j;
        begin
            poll_tries = 0;
            while (usb_rx_cnt < target_bytes && poll_tries < 400) begin
                usb_ep1_in_poll(addr, n_got);
                for (j = 0; j < n_got; j = j + 1) begin
                    usb_rx_cap[usb_rx_cnt] = rx_pkt[1 + j];
                    usb_rx_cnt = usb_rx_cnt + 1;
                end
                if (n_got == 0) begin
                    poll_tries = poll_tries + 1;
                    #(USB_BIT_NS * 40.0);
                end
            end
            if (usb_rx_cnt < target_bytes) begin
                $display("FAIL: EP1 IN timeout (got %0d/%0d)", usb_rx_cnt, target_bytes);
                $fatal(1);
            end
        end
    endtask

    initial begin
        if (!$value$plusargs("ka=%d", ka_count)) ka_count = 24;
        ena = 1'b1;
        rst_n = 1'b0;
        ui_in = 8'b00000010;
        host_usb_oe = 1'b0;
        host_dp = 1'b0;
        host_dm = 1'b1;
        uart_rx_line = 1'b1;

        #200;
        rst_n = 1'b1;
        #200;

        load_hex_at(16'h4000, fw0_path, 0);
`ifndef CHANGELING_ALPHA_LITE
        load_hex_at(16'h4800, fw1_path, 1);
`endif

        // Seed unreset Core 0 register file, reset, and release Core 0 (Core 0 starts Core 1 via CORECTL)
        host_control(8'h01); // release reset while halting Core 0
        #200;
        for (k = 0; k < 16; k = k + 1) host_inject(16'hE50A | ((k & 15) << 4));
        host_control(8'h80); // reset cleanly
        #200;
        host_control(8'h00); // release reset; Core 0 starts Core 1

        if (clk_mode == "INT36") begin
            #250000;
            $display("[SIM] Sending %0d x 1 ms Keep-Alives for INT36 lock...", ka_count);
            for (k = 0; k < ka_count; k = k + 1) begin
                usb_drive_se0(2);
                usb_release_idle;
                #(1000000.0 - 6.0 * USB_BIT_NS);
            end
        end else begin
            #250000;
        end

        uart_mon_en = 1'b1;

        // 1. Enumeration
        $display("[SIM] USB Enumeration (1209:C002, EP0 + EP1 IN/OUT)");
        usb_ctrl_in(7'd0, 8'h80, 8'h06, 16'h0100, 16'h0000, 16'd8);
        usb_ctrl_out_data(7'd0, 8'h00, 8'h05, 16'h0007, 16'h0000, 16'd0); // SET_ADDRESS(7)
        usb_ctrl_in(7'd7, 8'h80, 8'h06, 16'h0100, 16'h0000, 16'd18);
        vid = ctrl_data[8] | (ctrl_data[9] << 8);
        pid = ctrl_data[10] | (ctrl_data[11] << 8);
        if (vid !== 16'h1209 || pid !== 16'hC002) begin
            $display("FAIL: VID/PID mismatch %04x:%04x", vid, pid);
            $fatal(1);
        end
        usb_ctrl_in(7'd7, 8'h80, 8'h06, 16'h0200, 16'h0000, 16'd9);
        usb_ctrl_in(7'd7, 8'h80, 8'h06, 16'h0200, 16'h0000, 16'd32);
        if (ctrl_len !== 32 || ctrl_data[13] !== 8'd2 || ctrl_data[20] !== 8'h81 || ctrl_data[27] !== 8'h01) begin
            $display("FAIL: bad Config(32) descriptor");
            $fatal(1);
        end
        usb_ctrl_out_data(7'd7, 8'h00, 8'h09, 16'h0001, 16'h0000, 16'd0); // SET_CONFIGURATION(1)
        ep1_out_tog = 1'b0;
        ep1_in_tog  = 1'b0;

        // 2. Verify default 115200 line coding & USB<->UART transfer
        usb_ctrl_in(7'd7, 8'hA1, 8'h21, 16'h0000, 16'h0000, 16'd7);
        if (ctrl_len !== 7 || {ctrl_data[3], ctrl_data[2], ctrl_data[1], ctrl_data[0]} !== 32'd115200) begin
            $display("FAIL: default GET_LINE_CODING mismatch");
            $fatal(1);
        end

        $display("[SIM] Sending 12 B USB->UART and 11 B UART->USB @ 115200 bps");
        msg1 = "Hello UART!\n";
        usb_send_string(7'd7, msg1, 12);

        msg2 = "Changeling!";
        for (k = 0; k < 11; k = k + 1)
            uart_bfm_send(msg2[8*(10 - k) +: 8]);

        // Wait for UART TX (12 chars * 10 bits * 8.68 us ~ 1.05 ms) and collect EP1 IN
        #1200000;
        if (uart_tx_cnt !== 12) begin
            $display("FAIL: expected 12 UART TX bytes @ 115200, got %0d", uart_tx_cnt);
            $fatal(1);
        end
        for (k = 0; k < 12; k = k + 1) begin
            if (uart_tx_cap[k] !== msg1[8*(11 - k) +: 8]) begin
                $display("FAIL: UART TX mismatch[%0d]: got %02x exp %02x", k, uart_tx_cap[k], msg1[8*(11-k) +: 8]);
                $fatal(1);
            end
        end

        usb_rx_cnt = 0;
        usb_collect_rx(7'd7, 11);
        for (k = 0; k < 11; k = k + 1) begin
            if (usb_rx_cap[k] !== msg2[8*(10 - k) +: 8]) begin
                $display("FAIL: USB RX mismatch[%0d]: got %02x", k, usb_rx_cap[k]);
                $fatal(1);
            end
        end

        // 3. Switch dynamically to 1,000,000 bps via CDC SET_LINE_CODING (0x000F4240)
        $display("[SIM] CDC SET_LINE_CODING -> 1000000 bps");
        ctrl_out_payload[0] = 8'h40;
        ctrl_out_payload[1] = 8'h42;
        ctrl_out_payload[2] = 8'h0F;
        ctrl_out_payload[3] = 8'h00;
        ctrl_out_payload[4] = 8'h00; // 1 stop bit
        ctrl_out_payload[5] = 8'h00; // no parity
        ctrl_out_payload[6] = 8'h08; // 8 data bits
        usb_ctrl_out_data(7'd7, 8'h21, 8'h20, 16'h0000, 16'h0000, 16'd7);

        usb_ctrl_in(7'd7, 8'hA1, 8'h21, 16'h0000, 16'h0000, 16'd7);
        if ({ctrl_data[3], ctrl_data[2], ctrl_data[1], ctrl_data[0]} !== 32'd1000000) begin
            $display("FAIL: GET_LINE_CODING did not update to 1000000");
            $fatal(1);
        end
        uart_bit_ns = 1000.0;
        #20000; // allow Core 1 to finish baud switch cleanly

        // 4. Simultaneous full-duplex burst (16 B USB->UART + 16 B UART->USB) @ 1,000,000 bps
        $display("[SIM] Simultaneous full-duplex burst (16 B each way @ 1 Mbps)");
        fork
            begin : fd_usb_tx
                integer i;
                for (i = 0; i < 8; i = i + 1) tx_buf[i] = 8'h30 + i;
                usb_ep1_out_chunk(7'd7, 8);
                for (i = 0; i < 8; i = i + 1) tx_buf[i] = 8'h38 + i;
                usb_ep1_out_chunk(7'd7, 8);
            end
            begin : fd_uart_rx
                integer j;
                for (j = 0; j < 16; j = j + 1)
                    uart_bfm_send(8'hA0 + j);
            end
        join

        #250000;
        if (uart_tx_cnt !== 28) begin
            $display("FAIL: full-duplex TX count %0d != 28", uart_tx_cnt);
            $fatal(1);
        end
        for (k = 0; k < 16; k = k + 1) begin
            if (uart_tx_cap[12 + k] !== (8'h30 + k)) begin
                $display("FAIL: full-duplex TX[%0d] = %02x", k, uart_tx_cap[12 + k]);
                $fatal(1);
            end
        end

        usb_collect_rx(7'd7, 27);
        for (k = 0; k < 16; k = k + 1) begin
            if (usb_rx_cap[11 + k] !== (8'hA0 + k)) begin
                $display("FAIL: full-duplex RX[%0d] = %02x", k, usb_rx_cap[11 + k]);
                $fatal(1);
            end
        end

        $display("USB_UART SIM PASS (mode=%0s, tx=%0d, rx=%0d)", clk_mode, uart_tx_cnt, usb_rx_cnt);
        $finish(0);
    end

endmodule
