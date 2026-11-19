`default_nettype none

module decoder #(
    parameter integer XLEN = 32,
    parameter integer M_EXT = 0
) (
    input  wire [31:0] instr,
    output reg        reg_write,
    output reg  [1:0] alu_a_sel,
    output reg        alu_b_sel,
    output reg  [3:0] alu_op,
    output reg        is_word,
    output reg        mem_read,
    output reg        mem_write,
    output reg  [1:0] mem_size,
    output reg        mem_unsigned,
    output reg        branch,
    output reg        jal,
    output reg        jalr,
    output reg        wb_sel,
    output reg        is_muldiv,
    output reg        halt,
    output reg        illegal,
    output reg        uses_rs1,
    output reg        uses_rs2
);

    `include "rv_defs.vh"

    wire [6:0] opcode = instr[6:0];
    wire [2:0] funct3 = instr[14:12];
    wire [6:0] funct7 = instr[31:25];
    wire shift_left_valid, shift_right_valid;
    wire extra_load_valid, extra_store_valid;
    wire word_valid;
    wire [3:0] word_alu_op;

    //check RV64-only instructions and the different immediate shift widths.
    generate
        if (XLEN == 64) begin : gen_rv64_decode
            reg valid_word;
            reg [3:0] word_operation;
            assign word_valid = valid_word;
            assign word_alu_op = word_operation;
            assign shift_left_valid = (instr[31:26] == 6'b000000);
            assign shift_right_valid = (instr[31:26] == 6'b000000) ||
                                       (instr[31:26] == 6'b010000);
            assign extra_load_valid = (funct3 == 3'b011) || (funct3 == 3'b110);
            assign extra_store_valid = (funct3 == 3'b011);

            always @(*) begin
                valid_word = 1'b0;
                word_operation = ALU_ADD;

                case (opcode)
                    OPCODE_OP_IMM_32: begin
                        case (funct3)
                            3'b000: valid_word = 1'b1; //ADDIW: all immediate bits are data.
                            3'b001: begin
                                valid_word = (funct7 == 7'b0000000);
                                word_operation = ALU_SLL;
                            end
                            3'b101: begin
                                valid_word = (funct7 == 7'b0000000) || (funct7 == 7'b0100000);
                                word_operation = instr[30] ? ALU_SRA : ALU_SRL;
                            end
                            default: valid_word = 1'b0;
                        endcase
                    end
                    OPCODE_OP_32: begin
                        case (funct3)
                            3'b000: begin
                                valid_word = (funct7 == 7'b0000000) || (funct7 == 7'b0100000);
                                word_operation = instr[30] ? ALU_SUB : ALU_ADD;
                            end
                            3'b001: begin
                                valid_word = (funct7 == 7'b0000000);
                                word_operation = ALU_SLL;
                            end
                            3'b101: begin
                                valid_word = (funct7 == 7'b0000000) || (funct7 == 7'b0100000);
                                word_operation = instr[30] ? ALU_SRA : ALU_SRL;
                            end
                            default: valid_word = 1'b0;
                        endcase
                    end
                    default: valid_word = 1'b0;
                endcase
            end
        end else begin : gen_rv32_decode
            assign shift_left_valid = (funct7 == 7'b0000000);
            assign shift_right_valid = (funct7 == 7'b0000000) || (funct7 == 7'b0100000);
            assign extra_load_valid = 1'b0;
            assign extra_store_valid = 1'b0;

            assign word_valid = 1'b0;
            assign word_alu_op = ALU_ADD;
        end
    endgenerate

    //control logic: start inactive and accept only supported instruction encodings.
    always @(*) begin
        reg_write = 1'b0;
        alu_a_sel = ALU_A_RS1;
        alu_b_sel = ALU_B_RS2;
        alu_op = ALU_ADD;
        is_word = 1'b0;
        mem_read = 1'b0;
        mem_write = 1'b0;
        mem_size = MEM_BYTE;
        mem_unsigned = 1'b0;
        branch = 1'b0;
        jal = 1'b0;
        jalr = 1'b0;
        wb_sel = WB_EXEC;
        is_muldiv = 1'b0;
        halt = 1'b0;
        illegal = 1'b1;
        uses_rs1 = 1'b0;
        uses_rs2 = 1'b0;

        case (opcode)
            OPCODE_LUI: begin
                illegal = 1'b0;
                reg_write = 1'b1;
                alu_a_sel = ALU_A_ZERO;
                alu_b_sel = ALU_B_IMM;
                alu_op = ALU_PASS_B;
            end
            OPCODE_AUIPC, OPCODE_JAL: begin
                illegal = 1'b0;
                reg_write = 1'b1;
                alu_a_sel = ALU_A_PC;
                alu_b_sel = ALU_B_IMM;
                jal = (opcode == OPCODE_JAL);
                //the core selects PC+4 as JAL/JALR's writeback execution result.
            end
            OPCODE_JALR: begin
                illegal = (funct3 != 3'b000);
                reg_write = 1'b1;
                uses_rs1 = 1'b1;
                alu_b_sel = ALU_B_IMM;
                jalr = 1'b1;
            end
            OPCODE_BRANCH: begin
                illegal = !((funct3 == 3'b000) || (funct3 == 3'b001) ||
                            (funct3 == 3'b100) || (funct3 == 3'b101) ||
                            (funct3 == 3'b110) || (funct3 == 3'b111));
                branch = 1'b1;
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                alu_a_sel = ALU_A_PC;
                alu_b_sel = ALU_B_IMM;
            end
            OPCODE_LOAD: begin
                illegal = !((funct3 == 3'b000) || (funct3 == 3'b001) ||
                            (funct3 == 3'b010) || (funct3 == 3'b100) ||
                            (funct3 == 3'b101) || extra_load_valid);
                reg_write = 1'b1;
                uses_rs1 = 1'b1;
                alu_b_sel = ALU_B_IMM;
                mem_read = 1'b1;
                mem_size = funct3[1:0];
                mem_unsigned = funct3[2];
                wb_sel = WB_MEM;
            end
            OPCODE_STORE: begin
                illegal = !((funct3 == 3'b000) || (funct3 == 3'b001) ||
                            (funct3 == 3'b010) || extra_store_valid);
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                alu_b_sel = ALU_B_IMM;
                mem_write = 1'b1;
                mem_size = funct3[1:0];
            end
            OPCODE_OP_IMM: begin
                illegal = 1'b0;
                reg_write = 1'b1;
                uses_rs1 = 1'b1;
                alu_b_sel = ALU_B_IMM;
                case (funct3)
                    3'b000: alu_op = ALU_ADD;
                    3'b010: alu_op = ALU_SLT;
                    3'b011: alu_op = ALU_SLTU;
                    3'b100: alu_op = ALU_XOR;
                    3'b110: alu_op = ALU_OR;
                    3'b111: alu_op = ALU_AND;
                    3'b001: begin
                        illegal = !shift_left_valid;
                        alu_op = ALU_SLL;
                    end
                    3'b101: begin
                        illegal = !shift_right_valid;
                        alu_op = instr[30] ? ALU_SRA : ALU_SRL;
                    end
                    default: illegal = 1'b1;
                endcase
            end
            OPCODE_OP: begin
                illegal = (funct7 != 7'b0000000);
                reg_write = 1'b1;
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                case (funct3)
                    3'b000: begin
                        illegal = !((funct7 == 7'b0000000) || (funct7 == 7'b0100000));
                        alu_op = instr[30] ? ALU_SUB : ALU_ADD;
                    end
                    3'b001: alu_op = ALU_SLL;
                    3'b010: alu_op = ALU_SLT;
                    3'b011: alu_op = ALU_SLTU;
                    3'b100: alu_op = ALU_XOR;
                    3'b101: begin
                        illegal = !((funct7 == 7'b0000000) || (funct7 == 7'b0100000));
                        alu_op = instr[30] ? ALU_SRA : ALU_SRL;
                    end
                    3'b110: alu_op = ALU_OR;
                    3'b111: alu_op = ALU_AND;
                    default: illegal = 1'b1;
                endcase
            end
            OPCODE_OP_IMM_32, OPCODE_OP_32: begin
                illegal = !word_valid;
                reg_write = 1'b1;
                uses_rs1 = 1'b1;
                uses_rs2 = (opcode == OPCODE_OP_32);
                alu_b_sel = (opcode == OPCODE_OP_IMM_32) ? ALU_B_IMM : ALU_B_RS2;
                alu_op = word_alu_op;
                is_word = 1'b1;
            end
            OPCODE_MISC_MEM: begin
                illegal = (funct3 != 3'b000); //FENCE is a no-op; FENCE.I is unsupported.
            end
            OPCODE_SYSTEM: begin
                if ((instr == 32'h00000073) || (instr == 32'h00100073)) begin
                    illegal = 1'b0;
                    halt = 1'b1; //request an ordered halt; the core completes it at retirement.
                end
            end
            default: illegal = 1'b1;
        endcase

        //M uses register operands and normal execution writeback; reserved W rows stay illegal.
        if ((M_EXT != 0) && (funct7 == 7'b0000001) &&
            ((opcode == OPCODE_OP) || ((XLEN == 64) && (opcode == OPCODE_OP_32) &&
             ((funct3 == 3'b000) || funct3[2])))) begin
            illegal = 1'b0;
            reg_write = 1'b1;
            uses_rs1 = 1'b1;
            uses_rs2 = 1'b1;
            alu_op = ALU_ADD;
            is_word = (opcode == OPCODE_OP_32);
            is_muldiv = 1'b1;
        end

        //illegal instructions act as no-ops; the diagnostic is not a trap or halt request.
        if (illegal) begin
            reg_write = 1'b0;
            alu_a_sel = ALU_A_RS1;
            alu_b_sel = ALU_B_RS2;
            alu_op = ALU_ADD;
            is_word = 1'b0;
            mem_read = 1'b0;
            mem_write = 1'b0;
            mem_size = MEM_BYTE;
            mem_unsigned = 1'b0;
            branch = 1'b0;
            jal = 1'b0;
            jalr = 1'b0;
            wb_sel = WB_EXEC;
            is_muldiv = 1'b0;
            halt = 1'b0;
            uses_rs1 = 1'b0;
            uses_rs2 = 1'b0;
        end
    end

endmodule
