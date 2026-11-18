// Shared encodings; modules intentionally use different subsets.
/* verilator lint_off UNUSEDPARAM */
localparam [3:0] ALU_ADD    = 4'd0;
localparam [3:0] ALU_SUB    = 4'd1;
localparam [3:0] ALU_SLL    = 4'd2;
localparam [3:0] ALU_SLT    = 4'd3;
localparam [3:0] ALU_SLTU   = 4'd4;
localparam [3:0] ALU_XOR    = 4'd5;
localparam [3:0] ALU_SRL    = 4'd6;
localparam [3:0] ALU_SRA    = 4'd7;
localparam [3:0] ALU_OR     = 4'd8;
localparam [3:0] ALU_AND    = 4'd9;
localparam [3:0] ALU_PASS_B = 4'd10;

//instruction opcodes used by the immediate generator and decoder.
localparam [6:0] OPCODE_LOAD      = 7'b0000011;
localparam [6:0] OPCODE_OP_IMM    = 7'b0010011;
localparam [6:0] OPCODE_JALR      = 7'b1100111;
localparam [6:0] OPCODE_OP_IMM_32 = 7'b0011011;

localparam [6:0] OPCODE_STORE     = 7'b0100011;
localparam [6:0] OPCODE_BRANCH    = 7'b1100011;
localparam [6:0] OPCODE_LUI       = 7'b0110111;
localparam [6:0] OPCODE_AUIPC     = 7'b0010111;
localparam [6:0] OPCODE_JAL       = 7'b1101111;

localparam [6:0] OPCODE_OP        = 7'b0110011;
localparam [6:0] OPCODE_OP_32     = 7'b0111011;
localparam [6:0] OPCODE_MISC_MEM  = 7'b0001111;
localparam [6:0] OPCODE_SYSTEM    = 7'b1110011;

//operand, memory-size and writeback selections.
localparam [1:0] ALU_A_RS1  = 2'd0;
localparam [1:0] ALU_A_PC   = 2'd1;
localparam [1:0] ALU_A_ZERO = 2'd2;
localparam       ALU_B_RS2  = 1'b0;
localparam       ALU_B_IMM  = 1'b1;

localparam [1:0] MEM_BYTE   = 2'd0;
localparam [1:0] MEM_HALF   = 2'd1;
localparam [1:0] MEM_WORD   = 2'd2;
localparam [1:0] MEM_DOUBLE = 2'd3;
localparam       WB_EXEC    = 1'b0;
localparam       WB_MEM     = 1'b1;

//EX source values: register read, previous execution result or final writeback data.
localparam [1:0] FORWARD_REG   = 2'd0;
localparam [1:0] FORWARD_EXMEM = 2'd1;
localparam [1:0] FORWARD_MEMWB = 2'd2;

//completion reasons shared by the core and its instruction record.
localparam [1:0] COMPLETE_NONE   = 2'd0;
localparam [1:0] COMPLETE_TOHOST = 2'd1;
localparam [1:0] COMPLETE_ECALL  = 2'd2;
localparam [1:0] COMPLETE_EBREAK = 2'd3;
/* verilator lint_on UNUSEDPARAM */
