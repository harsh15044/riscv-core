//include inside a module to declare its ALU operation constants
//our internal control encoding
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
