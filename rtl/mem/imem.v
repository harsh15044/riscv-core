`default_nettype none

module imem #(
    parameter integer XLEN = 32,
    parameter [XLEN-1:0] BASE_ADDR = 0,
    parameter integer DEPTH = 4096,
    parameter INIT = ""
) (
    input  wire [XLEN-1:0] addr,
    output reg  [31:0]     instr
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

endmodule
