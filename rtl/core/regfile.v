`default_nettype none

module regfile #(
    parameter integer XLEN = 32,
    parameter integer WB_BYPASS = 0
)(
    input wire clk,
    input wire rst,
    input wire we,
    input wire [4:0] waddr,
    input wire [XLEN-1:0] wdata,
    input wire [4:0] raddr1,
    input wire [4:0] raddr2,
    output reg [XLEN-1:0] rdata1,
    output reg [XLEN-1:0] rdata2
);
    //storage for 32 registers, each XLEN bits wide
    reg [XLEN-1:0] registers [0:31];

    integer i;


    //On the rising clock edge, writes and reset happens
    always @(posedge clk) begin
        if(rst) begin
            for(i=0; i<32; i=i+1) begin
                registers[i] <= {XLEN{1'b0}};
            end
        end else if(we && (waddr!=5'd0)) begin
            registers[waddr] <= wdata;
        end
    end

    //reads are combination, clock not required
    always @(*) begin
        rdata1 = {XLEN{1'b0}};
        rdata2 = {XLEN{1'b0}};

        if(raddr1 != 5'd0) begin
            rdata1 = registers[raddr1];
            if((WB_BYPASS!=0) && !rst && we && waddr==raddr1) begin
                rdata1 = wdata;
            end
        end

        if(raddr2 != 5'd0) begin
            rdata2 = registers[raddr2];
            if((WB_BYPASS!=0) && !rst && we && waddr==raddr2) begin
                rdata2 = wdata;
            end
        end

    end


endmodule
