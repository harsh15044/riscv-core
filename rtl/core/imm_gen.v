`default_nettype none

module imm_gen #(
    parameter integer XLEN = 32
) (
    input  wire [31:0]     instr,
    output reg  [XLEN-1:0] imm
);

    `include "rv_defs.vh"
    //enable OP-IMM-32 immediate extraction only for RV64.
    wire [XLEN-1:0] rv64_i_imm;

    generate
        if (XLEN == 64) begin : gen_rv64_i
            assign rv64_i_imm = {{(XLEN-12){instr[31]}},
                                 instr[31:20]};
        end else begin : gen_rv32_i
            assign rv64_i_imm = {XLEN{1'b0}};
        end
    endgenerate

    always @(*) begin
        imm = {XLEN{1'b0}};

        case (instr[6:0])
            //I-format
            OPCODE_LOAD,
            OPCODE_OP_IMM,
            OPCODE_JALR:
                imm = {{(XLEN-12){instr[31]}}, instr[31:20]};
            //S-format
            OPCODE_STORE:
                imm = {{(XLEN-12){instr[31]}},
                       instr[31:25], instr[11:7]};

            //B-format
            OPCODE_BRANCH:
                imm = {{(XLEN-13){instr[31]}},
                       instr[31], instr[7], instr[30:25],
                       instr[11:8], 1'b0};

            //U-format
            OPCODE_LUI,
            OPCODE_AUIPC:
                imm = {{(XLEN-32){instr[31]}},
                       instr[31:12], 12'b0};
            //J-format
            OPCODE_JAL:
                imm = {{(XLEN-21){instr[31]}},
                       instr[31], instr[19:12], instr[20],
                       instr[30:21], 1'b0};
            //RV64 OP-IMM-32 handling(eg: addiw)
            OPCODE_OP_IMM_32:
                imm = rv64_i_imm;
            default:
                imm = {XLEN{1'b0}};
        endcase
    end

endmodule
