`default_nettype none

module lsu_align #(
    parameter integer XLEN = 32
) (
    input  wire [((XLEN == 64) ? 3 : 2)-1:0] addr_low,
    input  wire            mem_read,
    input  wire            mem_write,
    input  wire [1:0]      mem_size,
    input  wire            mem_unsigned,
    input  wire [XLEN-1:0] store_data,
    input  wire [XLEN-1:0] mem_rdata,
    output reg  [XLEN-1:0] store_wdata,
    output reg  [XLEN/8-1:0] store_mask,
    output reg  [XLEN-1:0] load_data,
    output reg             access_error
);

    `include "rv_defs.vh"
    localparam integer BYTE_LANES = XLEN / 8;

    wire [2:0] lane;
    wire [XLEN-1:0] shifted_load;
    wire [XLEN-1:0] double_load;
    wire double_supported;
    reg size_supported, aligned;
    reg [BYTE_LANES-1:0] base_mask;
    reg [XLEN-1:0] extended_load;

    //use three lane bits in RV64; RV32 has four lanes and no doubleword access.
    generate
        if (XLEN == 64) begin : gen_rv64_align
            assign lane = addr_low;
            assign double_load = shifted_load;
            assign double_supported = 1'b1;
        end else begin : gen_rv32_align
            assign lane = {1'b0, addr_low};
            assign double_load = {XLEN{1'b0}};
            assign double_supported = 1'b0;
        end
    endgenerate

    assign shifted_load = mem_rdata >> {lane, 3'b000};

    //select the transfer size, check alignment and prepare the extended load value.
    always @(*) begin
        size_supported = 1'b1;
        aligned = 1'b1;
        base_mask = {BYTE_LANES{1'b0}};
        extended_load = {XLEN{1'b0}};

        case (mem_size)
            MEM_BYTE: begin
                base_mask = {{(BYTE_LANES-1){1'b0}}, 1'b1};
                extended_load = mem_unsigned ? {{(XLEN-8){1'b0}}, shifted_load[7:0]} :
                                              {{(XLEN-8){shifted_load[7]}}, shifted_load[7:0]};
            end
            MEM_HALF: begin
                aligned = (lane[0] == 1'b0);
                base_mask = {{(BYTE_LANES-2){1'b0}}, 2'b11};
                extended_load = mem_unsigned ? {{(XLEN-16){1'b0}}, shifted_load[15:0]} :
                                              {{(XLEN-16){shifted_load[15]}}, shifted_load[15:0]};
            end
            MEM_WORD: begin
                aligned = (lane[1:0] == 2'b00);
                base_mask = {{(BYTE_LANES-4){1'b0}}, 4'b1111};
                extended_load = mem_unsigned ? {{(XLEN-32){1'b0}}, shifted_load[31:0]} :
                                              {{(XLEN-32){shifted_load[31]}}, shifted_load[31:0]};
            end
            MEM_DOUBLE: begin
                size_supported = double_supported;
                aligned = (lane == 3'b000);
                base_mask = {BYTE_LANES{1'b1}};
                extended_load = double_load;
            end
            default: size_supported = 1'b0;
        endcase

        store_wdata = {XLEN{1'b0}};
        store_mask = {BYTE_LANES{1'b0}};
        load_data = {XLEN{1'b0}};
        access_error = 1'b0;

        if (mem_read || mem_write) begin
            //natural alignment and a supported size keep the access in one bus word.
            if ((mem_read && mem_write) || !size_supported || !aligned) begin
                access_error = 1'b1; //the core blocks the bus effect and records the error.
            end else if (mem_write) begin
                store_wdata = store_data << {lane, 3'b000};
                store_mask = base_mask << lane;
            end else begin
                load_data = extended_load;
            end
        end
    end

endmodule
