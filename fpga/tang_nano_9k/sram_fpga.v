// SPDX-License-Identifier: Apache-2.0
// FPGA replacement for the IHP SRAM macro RM_IHPSG13_1P_1024x32_c2_bm_bist (alpha-lite unified 4 KB SRAM).
// Same module name and ports, so rsoc8/rtl/rpe_top_lite.v is used unchanged. Yosys maps the four byte-lane
// arrays to Gowin block RAM. BIST pins and A_DLY are ignored.
//
// Behaviour as the IHP model: synchronous read, A_DOUT holds its value when no read happens. Difference: a
// read and a write in the same cycle returns the old data here (the IHP model returns the written data).
// rsingle never issues both together; tb_check.v asserts that in simulation.
`default_nettype none
module RM_IHPSG13_1P_1024x32_c2_bm_bist (
    input  wire        A_CLK,
    input  wire        A_MEN,
    input  wire        A_WEN,
    input  wire        A_REN,
    input  wire [9:0]  A_ADDR,
    input  wire [31:0] A_DIN,
    input  wire        A_DLY,
    output wire [31:0] A_DOUT,
    input  wire [31:0] A_BM,
    input  wire        A_BIST_CLK,
    input  wire        A_BIST_EN,
    input  wire        A_BIST_MEN,
    input  wire        A_BIST_WEN,
    input  wire        A_BIST_REN,
    input  wire [9:0]  A_BIST_ADDR,
    input  wire [31:0] A_BIST_DIN,
    input  wire [31:0] A_BIST_BM
);
    reg [7:0] m0 [0:1023];
    reg [7:0] m1 [0:1023];
    reg [7:0] m2 [0:1023];
    reg [7:0] m3 [0:1023];
    reg [31:0] dr = 32'd0;
    wire wr = A_MEN & A_WEN;
    wire rd = A_MEN & A_REN;

    always @(posedge A_CLK) begin
        if (wr & A_BM[0])  m0[A_ADDR] <= A_DIN[7:0];
        if (wr & A_BM[8])  m1[A_ADDR] <= A_DIN[15:8];
        if (wr & A_BM[16]) m2[A_ADDR] <= A_DIN[23:16];
        if (wr & A_BM[24]) m3[A_ADDR] <= A_DIN[31:24];
    end
    always @(posedge A_CLK) if (rd) dr <= {m3[A_ADDR], m2[A_ADDR], m1[A_ADDR], m0[A_ADDR]};

    assign A_DOUT = dr;

    wire unused = &{1'b0, A_DLY, A_BIST_CLK, A_BIST_EN, A_BIST_MEN, A_BIST_WEN, A_BIST_REN,
                    A_BIST_ADDR, A_BIST_DIN, A_BIST_BM, A_BM[7:1], A_BM[15:9], A_BM[23:17], A_BM[31:25]};
endmodule
`default_nettype wire
