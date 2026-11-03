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

//instruction opcodes used by the immediate generator.
localparam [6:0] OPCODE_LOAD      = 7'b0000011;
localparam [6:0] OPCODE_OP_IMM    = 7'b0010011;
localparam [6:0] OPCODE_JALR      = 7'b1100111;
localparam [6:0] OPCODE_OP_IMM_32 = 7'b0011011;

localparam [6:0] OPCODE_STORE     = 7'b0100011;
localparam [6:0] OPCODE_BRANCH    = 7'b1100011;
localparam [6:0] OPCODE_LUI       = 7'b0110111;
localparam [6:0] OPCODE_AUIPC     = 7'b0010111;
localparam [6:0] OPCODE_JAL       = 7'b1101111;
/* verilator lint_on UNUSEDPARAM */
