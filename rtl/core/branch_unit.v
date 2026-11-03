`default_nettype none

module branch_unit #(
    parameter integer XLEN = 32
)(
    input wire [XLEN-1:0] a,
    input wire [XLEN-1:0] b,
    input wire [2:0] funct3,
    input wire is_branch,
    input wire [XLEN-1:0] pc,
    input wire [XLEN-1:0] imm,


    output reg branch_taken,
    output wire [XLEN-1:0] branch_target
);

    //immediate from imm_gen is already of size XLEN
    assign branch_target = pc + imm;

    always @(*) begin
        //let default be branch not taken
        branch_taken = 1'b0;

        if(is_branch) begin
            case(funct3)
                //BEQ
                3'b000 : branch_taken  = (a==b);

                //BNE
                3'b001 : branch_taken = (a!=b);

                //BLT 
                3'b100 : branch_taken = ($signed(a)<$signed(b));

                //BGE 
                3'b101 : branch_taken = !($signed(a)<$signed(b));

                //BLTU (unsigned)
                3'b110 : branch_taken = (a<b);

                //BGEU (unsigned)
                3'b111 : branch_taken = !(a<b);

                default : branch_taken = 1'b0;

            endcase
        end
    end


endmodule
