`default_nettype none

module imem #(
    parameter integer XLEN = 32,
    parameter [XLEN-1:0] BASE_ADDR = 0,
    parameter integer DEPTH = 4096,
    parameter INIT = "",
    parameter integer LOADER_EN = 0
) (
    input  wire [XLEN-1:0] addr,
    output reg  [31:0]     instr,
    input  wire            clk,
    input  wire            loader_we,
    input  wire [XLEN-1:0] loader_addr,
    input  wire [7:0]      loader_data
);

    localparam integer INDEX_BITS = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam [XLEN:0] MEMORY_BYTES = DEPTH * 4;
    reg [31:0] mem [0:DEPTH-1];

    //the extra bit keeps an address below the base from wrapping into a valid offset.
    wire [XLEN:0] offset = {1'b0, addr} - {1'b0, BASE_ADDR};
    wire in_range = (offset < MEMORY_BYTES);
    wire [INDEX_BITS-1:0] word_index = offset[INDEX_BITS+1:2];

    //load the program image once; CPU reset does not reload this memory.
    initial begin
        if (INIT != "")
            $readmemh(INIT, mem);
    end

    //check the full byte address before using the smaller array index.
    always @(*) begin
        instr = 32'h00000013; //invalid fetch address: NOP; the core records the error.
        if (in_range && (addr[1:0] == 2'b00))
            instr = mem[word_index];
    end

    generate
        if (LOADER_EN != 0) begin : gen_loader
            wire [XLEN:0] load_offset = {1'b0, loader_addr} - {1'b0, BASE_ADDR};
            wire [INDEX_BITS-1:0] load_index = load_offset[INDEX_BITS+1:2];
            //the CPU is held reset by the SoC while these byte writes are enabled.
            always @(posedge clk) begin
                if (loader_we && (load_offset < MEMORY_BYTES))
                    mem[load_index][8*load_offset[1:0] +: 8] <= loader_data;
            end
        end else begin : no_loader
            wire unused_loader = &{1'b0, clk, loader_we, loader_addr, loader_data};
        end
    endgenerate

endmodule
