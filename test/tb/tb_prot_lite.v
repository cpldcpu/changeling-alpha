// SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
// SPDX-License-Identifier: Apache-2.0
// Block test of rprot. stimulus (hex): addr[3] we wd host unlock pa[3] pw ph
// output: rd prot pm_we_ok
`timescale 1ns/1ps
module tb_prot;
    reg clk = 0, rst_n = 0; always #5 clk = ~clk;
    reg we, host, unl, pw, ph; reg [8:0] addr; reg [7:0] wd; reg [10:0] pa;
    wire [7:0] rd; wire prot, ok;
    rprot dut (.clk(clk), .rst_n(rst_n), .io_addr(addr), .io_host(host), .io_we(we), .io_wdata(wd), .io_rdata(rd), .io_unlock(unl),
        .io_prot(prot), .pm_addr(pa), .pm_we(pw), .pm_host(ph), .pm_we_ok(ok));
    integer fi, fo; reg [1023:0] fin, fout;
    reg [15:0] s [0:7];
    initial begin
        if (!$value$plusargs("in=%s", fin)) fin = "build/prot.in";
        if (!$value$plusargs("out=%s", fout)) fout = "build/prot.out";
        fi = $fopen(fin, "r"); fo = $fopen(fout, "w");
        addr = 0; we = 0; wd = 0; host = 0; unl = 0; pa = 0; pw = 0; ph = 0;
        @(negedge clk); rst_n = 1;
        while ($fscanf(fi, "%h %h %h %h %h %h %h %h\n", s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]) == 8) begin
            addr = s[0][8:0]; we = s[1][0]; wd = s[2][7:0]; host = s[3][0]; unl = s[4][0]; pa = s[5][10:0];
            pw = s[6][0]; ph = s[7][0];
            #4 $fdisplay(fo, "%02x %b %b", rd, prot, ok);
            @(negedge clk);
        end
        $fclose(fo); $finish;
    end
endmodule
