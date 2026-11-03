`default_nettype none

module alu #(
    parameter integer XLEN = 32
) (
    input  wire [XLEN-1:0] a,
    input  wire [XLEN-1:0] b,
    input  wire [3:0]      alu_op,
    input  wire            is_word,
    output reg  [XLEN-1:0] y
);

    `include "rv_defs.vh"
    //compute RV64 word-mode results and sign-extend them to 64 bits; output zero for this path in RV32.
    wire [XLEN-1:0] word_result;
    generate
        if (XLEN == 64) begin : gen_rv64_word
            reg [31:0] result32;

            always @(*) begin
                result32 = 32'b0;

                case (alu_op)
                    ALU_ADD: result32 = a[31:0] + b[31:0];
                    ALU_SUB: result32 = a[31:0] - b[31:0];
                    ALU_SLL: result32 = a[31:0] << b[4:0];
                    ALU_SRL: result32 = a[31:0] >> b[4:0];
                    ALU_SRA: result32 = $signed(a[31:0]) >>> b[4:0];
                    default: result32 = 32'b0;
                endcase
            end

            assign word_result = {{32{result32[31]}}, result32};

        end else begin : gen_rv32_word
            assign word_result = {XLEN{1'b0}};
        end
    endgenerate
    //calculation logic
    always @(*) begin
        y = {XLEN{1'b0}};

        case (alu_op)
            ALU_ADD:    y = a + b;
            ALU_SUB:    y = a - b;
            ALU_PASS_B: y = b;
            ALU_AND: y = a & b;
            ALU_OR:  y = a | b;
            ALU_XOR: y = a ^ b;
            ALU_SLT:
                y = {{(XLEN-1){1'b0}}, ($signed(a) < $signed(b))};

            ALU_SLTU:
                y = {{(XLEN-1){1'b0}}, (a < b)};

            ALU_SLL:
                y = a << ((XLEN == 64) ? b[5:0] : {1'b0, b[4:0]});

            ALU_SRL:
                y = a >> ((XLEN == 64) ? b[5:0] : {1'b0, b[4:0]});

            ALU_SRA:
                y = $signed(a) >>> ((XLEN == 64) ? b[5:0] : {1'b0, b[4:0]});
            default:    y = {XLEN{1'b0}}; //default case: all zeros
        endcase
        if ((XLEN == 64) && is_word)
            y = word_result;
    end

endmodule
