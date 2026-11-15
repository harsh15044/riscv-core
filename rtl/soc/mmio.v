`default_nettype none

module mmio #(
    parameter integer XLEN = 32,
    parameter integer CLK_FREQ = 50000000,
    parameter integer BAUD = 115200
)(
    input wire clk,
    input wire rst,
    input wire valid,
    input wire write,
    input wire [5:0] offset,
    input wire [1:0] size,
    input wire [XLEN-1:0] wdata,
    input wire [3:0] switches_in,

    output reg access_ok,
    output wire [XLEN-1:0] rdata,
    output reg [3:0] leds, 
    output wire uart_tx,
    output wire uart_busy
);

    localparam [5:0] UART_TX     = 6'h00;
    localparam [5:0] UART_STATUS = 6'h04;
    localparam [5:0] LEDS        = 6'h08;
    localparam [5:0] SWITCHES    = 6'h0C;
    localparam [5:0] TOHOST      = 6'h10;
    localparam [1:0] SIZE_BYTE   = 2'b00;
    localparam [1:0] SIZE_WORD   = 2'b10;

    reg [3:0] switches_meta, switches;
    //writable slots (0, 8, 16) start at a multiple of 8, so store data is always in lane 0.
    wire accept_write = valid && write && access_ok;
    wire uart_start = accept_write && (offset == UART_TX);
    wire unused_wdata = &{1'b0, wdata[XLEN-1:8]};

    //which accesses each slot supports; UART_TX refuses a write while a byte is being sent.
    always @(*) begin
        access_ok = 1'b0;
        if ((size == SIZE_WORD) && !write) begin
            case (offset)
                UART_TX, UART_STATUS, LEDS, SWITCHES, TOHOST: access_ok = 1'b1;
                default: access_ok = 1'b0;
            endcase
        end else if ((size == SIZE_WORD) && write) begin
            case (offset)
                UART_TX: access_ok = !uart_busy;
                LEDS, TOHOST: access_ok = 1'b1;
                default: access_ok = 1'b0;
            endcase
        end else if ((size == SIZE_BYTE) && write && (offset == UART_TX)) begin
            access_ok = !uart_busy;
        end
    end

    //read value of one 32-bit slot; write-only and reserved slots read as zero.
    //register values are passed in so the assign below updates when they change.
    function [31:0] read_slot;
        input [5:0] slot;
        input       busy;
        input [3:0] led_value, switch_value;
        begin
            case (slot)
                UART_STATUS: read_slot = {31'd0, busy};
                LEDS:        read_slot = {28'd0, led_value};
                SWITCHES:    read_slot = {28'd0, switch_value};
                default:     read_slot = 32'd0;
            endcase
        end
    endfunction

    //return the whole bus word; lsu_align picks the addressed slot.
    generate
        if (XLEN == 64) begin : read64
            assign rdata = {read_slot({offset[5:3], 3'b100}, uart_busy, leds, switches),
                            read_slot({offset[5:3], 3'b000}, uart_busy, leds, switches)};
        end else begin : read32
            assign rdata = read_slot({offset[5:2], 2'b00}, uart_busy, leds, switches);
        end
    endgenerate

    always @(posedge clk) begin
        if (rst) begin
            leds <= 4'd0;
            switches_meta <= 4'd0;
            switches <= 4'd0;
        end else begin
            //two flip-flops before the switches are used.
            switches_meta <= switches_in;
            switches <= switches_meta;
            if (accept_write && (offset == LEDS))
                leds <= wdata[3:0];
        end
    end

    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) uart (
        .clk(clk), .rst(rst), .start(uart_start), .data(wdata[7:0]),
        .busy(uart_busy), .tx(uart_tx)
    );

endmodule
