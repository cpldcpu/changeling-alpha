// SPDX-License-Identifier: Apache-2.0
// Changeling-alpha-lite on the Sipeed Tang Nano 9K (GW1NR-9C).
//
//   27 MHz crystal = system clock of the chip (the ASIC runs at 60 MHz, the FPGA is too slow for that).
//   `define USE_PLL for a 60 MHz PLL clock (experiments only).
//   S2 (pin 4, active low)   reset.        S1 (pin 3, active low)   pulls uio[0] low (button input).
//   BL702 USB-UART (17/18)   1-wire host link on uio[7] (chload.py --mode 1w); ui[1] (CS_N) is pulled high.
//   LED1                      heartbeat (2^26 clocks per period = 2.5 s at 27 MHz), lit only while the chip is out of reset
//   LED2..LED6                uo[3]..uo[7]   (uo[5..7] are the PWM outputs, example 07_rgb_pwm uses LED4..LED6)
//   Header pins               ui[7:0], uo[7:0], uio[6:0] of the chip, see tn9k.cst. ui[3] (clock strap) is pulled
//                             low: external clock = the FPGA clock. The analog oscillator macro does not exist here.
`default_nettype none

module tn9k_top (
    input  wire       clk27,
    input  wire       s1_n,
    input  wire       s2_n,
    input  wire       uart_rx,      // from the BL702 (PC TX)
    output wire       uart_tx,      // to the BL702 (PC RX)
    output wire [5:0] led_n,
    input  wire [7:0] ui,
    output wire [7:0] uo,
    inout  wire [6:0] uio
);
    // ---------------------------------------------------------------- clock and reset
    wire clk, locked;
`ifdef USE_PLL
    // 27 MHz * (FBDIV+1) / (IDIV+1) = 60 MHz. Does NOT meet timing on this FPGA (see README), for experiments only.
    rPLL #(
        .FCLKIN("27.0"),
        .IDIV_SEL(8),       // PFD 3 MHz
        .FBDIV_SEL(19),     // 60 MHz out
        .ODIV_SEL(8)        // VCO 480 MHz
    ) pll (
        .CLKIN(clk27), .CLKOUT(clk), .LOCK(locked),
        .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(), .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0), .FBDSEL(6'b0),
        .IDSEL(6'b0), .ODSEL(6'b0), .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0)
    );
`else
    // the 27 MHz crystal directly: the core runs at 13.5 MHz with the default CLKCDIV = 1
    assign clk = clk27;
    assign locked = 1'b1;
`endif

    // power-on reset: hold for 2^20 clocks (about 17 ms) after the PLL has locked, button S2 resets again
    reg [19:0] por = 20'd0;
    reg [1:0]  btn = 2'b00;
    always @(posedge clk) begin
        btn <= {btn[0], s2_n};
        if (!locked || !btn[1]) por <= 20'd0;
        else if (!(&por))       por <= por + 20'd1;
    end
    reg rst_n = 1'b0;                  // registered: the reset net has a large fanout
    always @(posedge clk) rst_n <= &por;

    reg [25:0] hb = 26'd0;
    always @(posedge clk) hb <= hb + 26'd1;

    // ---------------------------------------------------------------- chip
    wire [7:0] uo_out, uio_out, uio_oe, uio_in;
    wire [7:0] ui_in = ui;

    // 1-wire host link: open-drain bus with pull-up. The PC sees its own transmission (echo), as with the
    // documented wiring of a USB-UART with TX and RX on one line.
    wire ow = uart_rx & ~(uio_oe[7] & ~uio_out[7]);
    assign uart_tx = ow;

    genvar i;
    generate
        for (i = 0; i < 7; i = i + 1) begin : g_uio
            assign uio[i] = uio_oe[i] ? uio_out[i] : 1'bz;
        end
    endgenerate
    assign uio_in = {ow, uio[6:1], uio[0] & s1_n};

    tt_um_cpldcpu_changeling_alpha chip (
        .ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
        .ena(1'b1), .clk(clk), .rst_n(rst_n));

    assign uo = uo_out;
    assign led_n = ~{uo_out[7:3], hb[25] & rst_n};
endmodule
`default_nettype wire
