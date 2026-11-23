`default_nettype none

module top_arty #(
    parameter integer XLEN = 32,
    parameter integer M_EXT = 1,
    parameter IMEM_INIT = "imem.mem",
    parameter DMEM_INIT = "dmem.mem",
    parameter integer LOADER_EN = 0
) (
    input  wire       CLK100MHZ,
    input  wire       btn_reset,
    input  wire [3:0] sw,
    input  wire       uart_txd_in,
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
    wire app_tx, loader_hold, loader_we, loader_accept;
    wire [XLEN-1:0] loader_addr;
    wire [7:0] loader_data;
    wire [1:0] completion_reason;
    wire [31:0] completion_status;
    localparam [63:0] DMEM_BASE = 64'h0000000000010000;
    localparam [63:0] MMIO_BASE = 64'h0000000010000000;

    generate
        if (LOADER_EN != 0) begin : gen_loader
            wire loader_rst, rx_valid, rx_error, tx_start, tx_busy, tx;
            wire [7:0] rx_data, tx_data;
            wire image_valid;
            (* ASYNC_REG = "TRUE" *) reg [1:0] mode_sync;
            //BTN0 resets the application, not the loaded-image validity or serial controller.
            reset_sync loader_reset (
                .clk(clk50), .reset_req(!locked), .rst(loader_rst)
            );
            always @(posedge clk50) begin
                if (loader_rst) mode_sync <= 2'b00;
                else mode_sync <= {mode_sync[0], sw[3]};
            end
            uart_rx #(.CLK_FREQ(50000000), .BAUD(115200)) receiver (
                .clk(clk50), .rst(loader_rst), .rx(uart_txd_in),
                .data(rx_data), .valid(rx_valid), .framing_error(rx_error)
            );
            uart_loader #(.XLEN(XLEN), .M_EXT(M_EXT), .CLK_FREQ(50000000),
                .DMEM_BASE(DMEM_BASE[XLEN-1:0])) loader (
                .clk(clk50), .rst(loader_rst), .load_mode(mode_sync[1]),
                .rx_data(rx_data), .rx_valid(rx_valid), .rx_error(rx_error),
                .tx_busy(tx_busy), .mem_accept(loader_accept),
                .tx_data(tx_data), .tx_start(tx_start), .cpu_hold(loader_hold),
                .image_valid(image_valid), .mem_we(loader_we), .mem_addr(loader_addr),
                .mem_data(loader_data)
            );
            uart_tx #(.CLK_FREQ(50000000), .BAUD(115200)) response_uart (
                .clk(clk50), .rst(loader_rst), .start(tx_start), .data(tx_data),
                .busy(tx_busy), .tx(tx)
            );
            assign uart_rxd_out = loader_hold ? tx : app_tx;
            wire unused_image = &{1'b0, image_valid};
        end else begin : no_loader
            assign loader_hold = 1'b0;
            assign loader_we = 1'b0;
            assign loader_addr = {XLEN{1'b0}};
            assign loader_data = 8'd0;
            assign uart_rxd_out = app_tx;
            wire unused_rx = &{1'b0, uart_txd_in, loader_accept};
        end
    endgenerate

    //connect the existing pipelined system to the board signals.
    soc_top #(
        .XLEN(XLEN), .PIPELINED(1), .M_EXT(M_EXT), .LOADER_EN(LOADER_EN),
        .IMEM_BASE({XLEN{1'b0}}), .RESET_PC({XLEN{1'b0}}),
        .DMEM_BASE(DMEM_BASE[XLEN-1:0]), .MMIO_BASE(MMIO_BASE[XLEN-1:0]),
        .IMEM_INIT(IMEM_INIT), .DMEM_INIT(DMEM_INIT),
        .CLK_FREQ(50000000), .BAUD(115200)
    ) system (
        .clk(clk50), .rst(rst), .switches(sw), .leds(led),
        .uart_tx(app_tx), .uart_busy(uart_busy),
        .completed(completed), .completion_reason(completion_reason),
        .completion_status(completion_status), .illegal_seen(illegal_seen),
        .access_error(access_error), .loader_active(loader_hold), .loader_we(loader_we),
        .loader_addr(loader_addr), .loader_data(loader_data), .loader_accept(loader_accept)
    );

    reg [25:0] heartbeat;

    //a blinking blue LED shows that the clock is running.
    always @(posedge clk50) begin
        if (rst || loader_hold)
            heartbeat <= 26'd0;
        else
            heartbeat <= heartbeat + 26'd1;
    end

    localparam [1:0] COMPLETE_TOHOST = 2'd1;

    //show the final result only after the UART finishes its last byte.
    wire finished = completed && !uart_busy && !rst && !loader_hold;
    wire fault = illegal_seen || access_error;
    wire reported = (completion_reason == COMPLETE_TOHOST);
    wire passed = reported && (completion_status == 32'd1);
    wire halted = !reported;

    assign led0_r = finished && (fault || !passed);
    assign led0_g = finished && !fault && (passed || halted);
    assign led0_b = !rst && !loader_hold && !finished && heartbeat[25];

endmodule
