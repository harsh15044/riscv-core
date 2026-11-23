`default_nettype none

module uart_rx #(
    parameter integer CLK_FREQ = 50000000,
    parameter integer BAUD = 115200
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid,
    output reg        framing_error
);
    localparam [2:0] IDLE = 3'd0, START = 3'd1, DATA = 3'd2,
                     STOP = 3'd3, WAIT_HIGH = 3'd4;
    localparam [31:0] CLOCK_RATE = CLK_FREQ;
    localparam [31:0] SAMPLE_RATE = BAUD * 16;
    generate
        if ((BAUD <= 0) || (CLK_FREQ < BAUD * 16)) begin : bad_rate
            uart_rx_invalid_baud_rate stop();
        end
    endgenerate

    (* ASYNC_REG = "TRUE" *) reg [1:0] rx_sync;
    reg [31:0] phase;
    reg [2:0] state, bit_index;
    reg [3:0] ticks_left;
    reg [7:0] shift;
    //fractional timing keeps the average sample rate at 16 times the baud rate.
    wire [31:0] next_phase = phase + SAMPLE_RATE;
    wire sample_tick = next_phase >= CLOCK_RATE;

    always @(posedge clk) begin
        if (rst) begin
            rx_sync <= 2'b11;
            phase <= 32'd0;
            state <= IDLE;
            bit_index <= 3'd0;
            ticks_left <= 4'd0;
            shift <= 8'd0;
            data <= 8'd0;
            valid <= 1'b0;
            framing_error <= 1'b0;
        end else begin
            rx_sync <= {rx_sync[0], rx};
            phase <= sample_tick ? next_phase - CLOCK_RATE : next_phase;
            valid <= 1'b0;
            framing_error <= 1'b0;
            case (state)
                IDLE: begin
                    if (!rx_sync[1]) begin
                        ticks_left <= 4'd7;
                        state <= START;
                    end
                end
                START: begin
                    if (sample_tick) begin
                        if (ticks_left != 4'd0)
                            ticks_left <= ticks_left - 4'd1;
                        else if (!rx_sync[1]) begin
                            bit_index <= 3'd0;
                            ticks_left <= 4'd15;
                            state <= DATA;
                        end else state <= IDLE; //a short low pulse was not a start bit.
                    end
                end
                DATA: begin
                    if (sample_tick) begin
                        if (ticks_left != 4'd0)
                            ticks_left <= ticks_left - 4'd1;
                        else begin
                            shift[bit_index] <= rx_sync[1];
                            ticks_left <= 4'd15;
                            if (bit_index == 3'd7) state <= STOP;
                            else bit_index <= bit_index + 3'd1;
                        end
                    end
                end
                STOP: begin
                    if (sample_tick) begin
                        if (ticks_left != 4'd0)
                            ticks_left <= ticks_left - 4'd1;
                        else if (rx_sync[1]) begin
                            data <= shift;
                            valid <= 1'b1;
                            state <= IDLE;
                        end else begin
                            framing_error <= 1'b1;
                            state <= WAIT_HIGH;
                        end
                    end
                end
                default: begin
                    //a break produces one error, then waits for an idle line.
                    if (rx_sync[1]) state <= IDLE;
                end
            endcase
        end
    end
endmodule
