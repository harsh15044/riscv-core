`default_nettype none

module uart_tx #(
    parameter integer CLK_FREQ = 50000000, //50MHz
    parameter integer BAUD = 115200
)(
    input wire clk,
    input wire rst, 
    input wire start,
    input wire [7:0] data,
    
    output wire busy,
    output reg tx
);

    //clock cycles per bit
    localparam integer CYCLES_PER_BIT = (CLK_FREQ + BAUD / 2) / BAUD;
    localparam integer COUNT_BITS = (CYCLES_PER_BIT > 1) ? $clog2(CYCLES_PER_BIT):1;
    localparam [31:0] LAST_COUNT32 = CYCLES_PER_BIT - 1;
    localparam [31:0] ONE32 = 1;
    localparam [COUNT_BITS-1:0] LAST_COUNT = LAST_COUNT32[COUNT_BITS-1:0];
    localparam [COUNT_BITS-1:0] ONE_COUNT = ONE32[COUNT_BITS-1:0];


    reg active;
    reg [8:0] shift;
    reg [3:0] bits_left;
    reg [COUNT_BITS-1:0] count;

    assign busy = active;

    always @(posedge clk) begin
        if(rst) begin
            active <= 1'b0;
            tx <=1'b1;
            shift <= 9'd0;
            bits_left <= 4'd0;
            count <= {COUNT_BITS{1'b0}};
        end else if(!active) begin
            //idle line is high; a start request is taken only while idle.
            if(start) begin
                active <= 1'b1;
                tx <= 1'b0;
                shift <= {1'b1, data};
                bits_left <= 4'd9;
                count <= LAST_COUNT;
            end
        end else if(count != {COUNT_BITS{1'b0}}) begin
            count <= count - ONE_COUNT;
        end else if(bits_left != 4'd0) begin
            tx <= shift[0];
            shift <= {1'b0, shift[8:1]};
            bits_left <= bits_left - 4'd1;
            count <= LAST_COUNT;
        end else begin
            //the stop bit has lasted a full bit time; tx stays high.
            active <= 1'b0;
        end
    end
endmodule
