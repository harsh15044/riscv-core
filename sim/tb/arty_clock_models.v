`default_nettype none

//simulation stand-ins only; Vivado uses the real FPGA primitives instead.
/* verilator lint_off DECLFILENAME */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNUSEDSIGNAL */
module PLLE2_BASE #(
    parameter real CLKIN1_PERIOD = 10.0,
    parameter integer DIVCLK_DIVIDE = 1,
    parameter integer CLKFBOUT_MULT = 10,
    parameter integer CLKOUT0_DIVIDE = 20,
    parameter STARTUP_WAIT = "FALSE"
) (
    input wire CLKIN1, CLKFBIN, PWRDWN, RST,
    output wire CLKFBOUT,
    output reg CLKOUT0 = 1'b0,
    output wire CLKOUT1, CLKOUT2, CLKOUT3, CLKOUT4, CLKOUT5,
    output reg LOCKED = 1'b0
);

    integer edges = 0;
    initial begin
        if ((CLKIN1_PERIOD != 10.0) || (DIVCLK_DIVIDE != 1) ||
            (CLKFBOUT_MULT != 10) || (CLKOUT0_DIVIDE != 20) ||
            (STARTUP_WAIT != "FALSE")) begin
            $display("FAIL unsupported PLL simulation configuration");
            $finish;
        end
    end

    //model the selected divide-by-two output and delayed lock, not analogue behaviour.
    always @(posedge CLKIN1) begin
        if (RST || PWRDWN) begin
            CLKOUT0 <= 1'b0;
            LOCKED <= 1'b0;
            edges <= 0;
        end else begin
            CLKOUT0 <= !CLKOUT0;
            if (edges < 6)
                edges <= edges + 1;
            else
                LOCKED <= 1'b1;
        end
    end

    assign CLKFBOUT = CLKIN1;
    assign {CLKOUT1, CLKOUT2, CLKOUT3, CLKOUT4, CLKOUT5} = 5'b00000;

endmodule

module BUFG (
    input wire I,
    output wire O
);
    assign O = I;
endmodule
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on UNUSEDPARAM */
/* verilator lint_on DECLFILENAME */
