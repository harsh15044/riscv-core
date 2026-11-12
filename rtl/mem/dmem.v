`default_nettype none

module dmem #(
    parameter integer XLEN = 32,
    parameter [XLEN-1:0] BASE_ADDR = 'h00010000,
    parameter integer DEPTH = 16384 / (XLEN / 8),
    parameter INIT = ""
) (
    input  wire              clk,
    input  wire [XLEN-1:0]   addr,
    input  wire              we,
    input  wire [XLEN-1:0]   wdata,
    input  wire [XLEN/8-1:0] wmask,
    output reg  [XLEN-1:0]   rdata
);

    localparam integer BYTE_LANES = XLEN / 8;
    localparam integer WORD_SHIFT = (XLEN == 64) ? 3 : 2;
    localparam integer INDEX_BITS = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam [XLEN:0] MEMORY_BYTES = DEPTH * BYTE_LANES;
    reg [XLEN-1:0] mem [0:DEPTH-1];
    integer lane;

    //the extra bit keeps an address below the base from wrapping into a valid offset.
    wire [XLEN:0] offset = {1'b0, addr} - {1'b0, BASE_ADDR};
    wire in_range = (offset < MEMORY_BYTES);
    wire [INDEX_BITS-1:0] word_index = offset[INDEX_BITS+WORD_SHIFT-1:WORD_SHIFT];

    //load the data image once; stored values remain across CPU reset.
    initial begin
        if (INIT != "")
            $readmemh(INIT, mem);
    end

    //return the whole aligned word; lsu_align selects and extends load bytes.
    always @(*) begin
        rdata = {XLEN{1'b0}};
        if (in_range)
            rdata = mem[word_index];
    end

    //write enabled byte lanes on the rising edge and preserve all other bytes.
    always @(posedge clk) begin
        if (we && in_range) begin
            for (lane = 0; lane < BYTE_LANES; lane = lane + 1) begin
                if (wmask[lane])
                    mem[word_index][8*lane +: 8] <= wdata[8*lane +: 8];
            end
        end
    end

endmodule
