`default_nettype none

module clk_gen (
    input  wire clk100,
    output wire clk50,
    output wire locked
);

    wire feedback_raw, feedback;
    wire clk50_raw;

    //100 MHz * 10 / 20 = 50 MHz; use the FPGA's dedicated PLL.
    /* verilator lint_off PINCONNECTEMPTY */
    PLLE2_BASE #(
        .CLKIN1_PERIOD(10.0),
        .DIVCLK_DIVIDE(1),
        .CLKFBOUT_MULT(10),
        .CLKOUT0_DIVIDE(20),
        .STARTUP_WAIT("FALSE")
    ) pll (
        .CLKIN1(clk100), .CLKFBIN(feedback), .CLKFBOUT(feedback_raw),
        .CLKOUT0(clk50_raw), .CLKOUT1(), .CLKOUT2(), .CLKOUT3(),
        .CLKOUT4(), .CLKOUT5(), .LOCKED(locked), .PWRDWN(1'b0), .RST(1'b0)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    //use clock buffers for feedback and CPU clock distribution.
    BUFG feedback_buffer (.I(feedback_raw), .O(feedback));
    BUFG cpu_clock_buffer (.I(clk50_raw), .O(clk50));

endmodule
