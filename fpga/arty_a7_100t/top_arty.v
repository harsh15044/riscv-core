`default_nettype none

module top_arty #(
    parameter integer XLEN = 32,
    parameter integer M_EXT = 1,
    parameter IMEM_INIT = "imem.mem",
    parameter DMEM_INIT = "dmem.mem"
) (
    input  wire       CLK100MHZ,
    input  wire       btn_reset,
    input  wire [3:0] sw,
    output wire [3:0] led,
    output wire       uart_rxd_out,
    output wire       led0_r,
    output wire       led0_g,
    output wire       led0_b
);

    wire clk50, locked, rst;

    //generate the CPU clock from the board clock.
    clk_gen clock_unit (
        .clk100(CLK100MHZ), .clk50(clk50), .locked(locked)
    );

    //hold reset while the button is pressed or the clock is not ready.
    reset_sync reset_unit (
        .clk(clk50), .reset_req(btn_reset || !locked), .rst(rst)
    );

    wire uart_busy, completed, illegal_seen, access_error;
    wire [1:0] completion_reason;
    wire [31:0] completion_status;
    localparam [63:0] DMEM_BASE = 64'h0000000000010000;
    localparam [63:0] MMIO_BASE = 64'h0000000010000000;

    //connect the existing pipelined system to the board signals.
    soc_top #(
        .XLEN(XLEN), .PIPELINED(1), .M_EXT(M_EXT),
        .IMEM_BASE({XLEN{1'b0}}), .RESET_PC({XLEN{1'b0}}),
        .DMEM_BASE(DMEM_BASE[XLEN-1:0]), .MMIO_BASE(MMIO_BASE[XLEN-1:0]),
        .IMEM_INIT(IMEM_INIT), .DMEM_INIT(DMEM_INIT),
        .CLK_FREQ(50000000), .BAUD(115200)
    ) system (
        .clk(clk50), .rst(rst), .switches(sw), .leds(led),
        .uart_tx(uart_rxd_out), .uart_busy(uart_busy),
        .completed(completed), .completion_reason(completion_reason),
        .completion_status(completion_status), .illegal_seen(illegal_seen),
        .access_error(access_error)
    );

    reg [25:0] heartbeat;

    //a blinking blue LED shows that the clock is running.
    always @(posedge clk50) begin
        if (rst)
            heartbeat <= 26'd0;
        else
            heartbeat <= heartbeat + 26'd1;
    end

    localparam [1:0] COMPLETE_TOHOST = 2'd1;

    //show the final result only after the UART finishes its last byte.
    wire finished = completed && !uart_busy && !rst;
    wire fault = illegal_seen || access_error;
    wire reported = (completion_reason == COMPLETE_TOHOST);
    wire passed = reported && (completion_status == 32'd1);
    wire halted = !reported;

    assign led0_r = finished && (fault || !passed);
    assign led0_g = finished && !fault && (passed || halted);
    assign led0_b = !rst && !finished && heartbeat[25];

endmodule
