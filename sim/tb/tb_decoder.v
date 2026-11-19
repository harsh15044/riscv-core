`default_nettype none

module tb_decoder;
    parameter integer XLEN = 32;
    parameter integer M_EXT = 0;
    localparam integer EXPECTED_CHECKS = 24241;

    reg [31:0] instr;
    wire reg_write, alu_b_sel, is_word, mem_read, mem_write, mem_unsigned;
    wire branch, jal, jalr, wb_sel, is_muldiv, halt, illegal, uses_rs1, uses_rs2;
    wire [1:0] alu_a_sel, mem_size;
    wire [3:0] alu_op;
    wire [22:0] controls;
    integer checks, failures, fn, field, group_index, pattern, index;
    reg [31:0] instruction_word, terminal_word;
    reg [22:0] expected, normal_expected, word_expected;
    reg [3:0] normal_ops [0:7];
    reg [22:0] load_controls [0:7];
    reg [22:0] store_controls [0:7];
    reg [22:0] branch_controls [0:7];

    //Expected control bits are literal contract values, independent of rv_defs.vh.
    localparam [22:0] C_WRITE    = 23'd1 << 22;
    localparam [22:0] C_PC       = 23'd1 << 20;
    localparam [22:0] C_ZERO     = 23'd2 << 20;
    localparam [22:0] C_IMM      = 23'd1 << 19;
    localparam [22:0] C_PASS_B   = 23'd10 << 15;
    localparam [22:0] C_IS_WORD  = 23'd1 << 14;
    localparam [22:0] C_READ     = 23'd1 << 13;
    localparam [22:0] C_MEMWRITE = 23'd1 << 12;
    localparam [22:0] C_HALF     = 23'd1 << 10;
    localparam [22:0] C_WORD     = 23'd2 << 10;
    localparam [22:0] C_DOUBLE   = 23'd3 << 10;
    localparam [22:0] C_UNSIGNED = 23'd1 << 9;
    localparam [22:0] C_BR       = 23'd1 << 8;
    localparam [22:0] C_JAL      = 23'd1 << 7;
    localparam [22:0] C_JALR     = 23'd1 << 6;
    localparam [22:0] C_WB_MEM   = 23'd1 << 5;
    localparam [22:0] C_HALT     = 23'd1 << 3;
    localparam [22:0] C_ILLEGAL  = 23'd1 << 2;
    localparam [22:0] C_RS1      = 23'd1 << 1;
    localparam [22:0] C_RS2      = 23'd1;
    localparam [22:0] C_LOAD = C_WRITE | C_RS1 | C_IMM | C_READ | C_WB_MEM;
    localparam [22:0] C_STORE = C_RS1 | C_RS2 | C_IMM | C_MEMWRITE;
    localparam [22:0] C_BRANCH = C_RS1 | C_RS2 | C_PC | C_IMM | C_BR;

    decoder #(.XLEN(XLEN), .M_EXT(M_EXT)) dut (
        .instr(instr), .reg_write(reg_write), .alu_a_sel(alu_a_sel),
        .alu_b_sel(alu_b_sel), .alu_op(alu_op), .is_word(is_word),
        .mem_read(mem_read), .mem_write(mem_write), .mem_size(mem_size),
        .mem_unsigned(mem_unsigned), .branch(branch), .jal(jal), .jalr(jalr),
        .wb_sel(wb_sel), .is_muldiv(is_muldiv), .halt(halt), .illegal(illegal),
        .uses_rs1(uses_rs1), .uses_rs2(uses_rs2)
    );

    assign controls = {reg_write, alu_a_sel, alu_b_sel, alu_op, is_word,
                       mem_read, mem_write, mem_size, mem_unsigned,
                       branch, jal, jalr, wb_sel, is_muldiv, halt, illegal,
                       uses_rs1, uses_rs2};

    function [22:0] alu_controls;
        input [3:0] operation;
        input immediate_mode, word_mode;
        begin
            alu_controls = C_WRITE | C_RS1 | ({19'd0, operation} << 15);
            if (immediate_mode)
                alu_controls = alu_controls | C_IMM;
            else
                alu_controls = alu_controls | C_RS2;
            if (word_mode)
                alu_controls = alu_controls | C_IS_WORD;
        end
    endfunction

    //Drive an instruction and check every output, including inactive defaults and X/Z.
    task check_case;
        input [8*40-1:0] name;
        input [31:0] word;
        input [22:0] answer;
        begin
            instr = word;
            if ((M_EXT != 0) && (word[31:25] == 7'd1) &&
                ((word[6:0] == 7'h33) || ((XLEN == 64) && (word[6:0] == 7'h3b) &&
                 ((word[14:12] == 0) || word[14]))))
                answer = C_WRITE | C_RS1 | C_RS2 | (23'd1 << 4) |
                         ((word[6:0] == 7'h3b) ? C_IS_WORD : 23'd0);
            #1;
            checks = checks + 1;
            if (controls !== answer) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s instr=%h controls=%h expected=%h",
                             name, word, controls, answer);
            end
        end
    endtask

    //Vary only data/register fields: their values must not change the controls.
    task fixture;
        input [8*40-1:0] name;
        input [31:0] word;
        input [22:0] answer32, answer64;
        input [31:0] data_mask;
        integer bit_index;
        reg [22:0] answer;
        begin
            answer = (XLEN == 64) ? answer64 : answer32;
            check_case(name, word, answer);
            if (data_mask != 0) begin
                check_case(name, word ^ data_mask, answer);
                check_case(name, word & ~data_mask, answer);
                check_case(name, word | data_mask, answer);
                for (bit_index = 0; bit_index < 32; bit_index = bit_index + 1)
                    if (data_mask[bit_index])
                        check_case(name, word ^ (32'd1 << bit_index), answer);
            end
        end
    endtask

    initial begin
        checks = 0; failures = 0; instr = 0;
        if ((XLEN != 32) && (XLEN != 64)) begin
            $display("FAIL unsupported XLEN=%0d", XLEN);
            $finish_and_return(1);
        end

        normal_ops[0] = 0; normal_ops[1] = 2; normal_ops[2] = 3; normal_ops[3] = 4;
        normal_ops[4] = 5; normal_ops[5] = 6; normal_ops[6] = 8; normal_ops[7] = 9;
        for (fn = 0; fn < 8; fn = fn + 1) begin
            load_controls[fn] = C_ILLEGAL;
            store_controls[fn] = C_ILLEGAL;
            branch_controls[fn] = C_BRANCH;
        end
        load_controls[0] = C_LOAD;
        load_controls[1] = C_LOAD | C_HALF;
        load_controls[2] = C_LOAD | C_WORD;
        load_controls[4] = C_LOAD | C_UNSIGNED;
        load_controls[5] = C_LOAD | C_HALF | C_UNSIGNED;
        store_controls[0] = C_STORE;
        store_controls[1] = C_STORE | C_HALF;
        store_controls[2] = C_STORE | C_WORD;
        branch_controls[2] = C_ILLEGAL;
        branch_controls[3] = C_ILLEGAL;
        if (XLEN == 64) begin
            load_controls[3] = C_LOAD | C_DOUBLE;
            load_controls[6] = C_LOAD | C_WORD | C_UNSIGNED;
            store_controls[3] = C_STORE | C_DOUBLE;
        end

        //D1: 52 named instruction fixtures, plus data/register-field variations.
        fixture("add", 32'h007302b3,
                alu_controls(4'd0, 1'b0, 1'b0), alu_controls(4'd0, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("sub", 32'h407302b3,
                alu_controls(4'd1, 1'b0, 1'b0), alu_controls(4'd1, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("sll", 32'h007312b3,
                alu_controls(4'd2, 1'b0, 1'b0), alu_controls(4'd2, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("slt", 32'h007322b3,
                alu_controls(4'd3, 1'b0, 1'b0), alu_controls(4'd3, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("sltu", 32'h007332b3,
                alu_controls(4'd4, 1'b0, 1'b0), alu_controls(4'd4, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("xor", 32'h007342b3,
                alu_controls(4'd5, 1'b0, 1'b0), alu_controls(4'd5, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("srl", 32'h007352b3,
                alu_controls(4'd6, 1'b0, 1'b0), alu_controls(4'd6, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("sra", 32'h407352b3,
                alu_controls(4'd7, 1'b0, 1'b0), alu_controls(4'd7, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("or", 32'h007362b3,
                alu_controls(4'd8, 1'b0, 1'b0), alu_controls(4'd8, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("and", 32'h007372b3,
                alu_controls(4'd9, 1'b0, 1'b0), alu_controls(4'd9, 1'b0, 1'b0), 32'h01ff8f80);
        fixture("addi", 32'h00830293,
                alu_controls(4'd0, 1'b1, 1'b0), alu_controls(4'd0, 1'b1, 1'b0), 32'hffff8f80);
        fixture("slti", 32'h00832293,
                alu_controls(4'd3, 1'b1, 1'b0), alu_controls(4'd3, 1'b1, 1'b0), 32'hffff8f80);
        fixture("sltiu", 32'h00833293,
                alu_controls(4'd4, 1'b1, 1'b0), alu_controls(4'd4, 1'b1, 1'b0), 32'hffff8f80);
        fixture("xori", 32'h00834293,
                alu_controls(4'd5, 1'b1, 1'b0), alu_controls(4'd5, 1'b1, 1'b0), 32'hffff8f80);
        fixture("ori", 32'h00836293,
                alu_controls(4'd8, 1'b1, 1'b0), alu_controls(4'd8, 1'b1, 1'b0), 32'hffff8f80);
        fixture("andi", 32'h00837293,
                alu_controls(4'd9, 1'b1, 1'b0), alu_controls(4'd9, 1'b1, 1'b0), 32'hffff8f80);
        fixture("slli", 32'h01f31293,
                alu_controls(4'd2, 1'b1, 1'b0), alu_controls(4'd2, 1'b1, 1'b0), 32'h01ff8f80);
        fixture("srli", 32'h01f35293,
                alu_controls(4'd6, 1'b1, 1'b0), alu_controls(4'd6, 1'b1, 1'b0), 32'h01ff8f80);
        fixture("srai", 32'h41f35293,
                alu_controls(4'd7, 1'b1, 1'b0), alu_controls(4'd7, 1'b1, 1'b0), 32'h01ff8f80);
        fixture("lui", 32'h123452b7,
                C_WRITE | C_ZERO | C_IMM | C_PASS_B, C_WRITE | C_ZERO | C_IMM | C_PASS_B, 32'hffffff80);
        fixture("auipc", 32'h12345297,
                C_WRITE | C_PC | C_IMM, C_WRITE | C_PC | C_IMM, 32'hffffff80);
        fixture("jal", 32'h008002ef,
                C_WRITE | C_PC | C_IMM | C_JAL, C_WRITE | C_PC | C_IMM | C_JAL, 32'hffffff80);
        fixture("jalr", 32'h008302e7,
                C_WRITE | C_RS1 | C_IMM | C_JALR, C_WRITE | C_RS1 | C_IMM | C_JALR, 32'hffff8f80);
        fixture("lb", 32'h00830283,
                C_LOAD | 23'd0, C_LOAD | 23'd0, 32'hffff8f80);
        fixture("lh", 32'h00831283,
                C_LOAD | C_HALF, C_LOAD | C_HALF, 32'hffff8f80);
        fixture("lw", 32'h00832283,
                C_LOAD | C_WORD, C_LOAD | C_WORD, 32'hffff8f80);
        fixture("lbu", 32'h00834283,
                C_LOAD | C_UNSIGNED, C_LOAD | C_UNSIGNED, 32'hffff8f80);
        fixture("lhu", 32'h00835283,
                C_LOAD | C_HALF | C_UNSIGNED, C_LOAD | C_HALF | C_UNSIGNED, 32'hffff8f80);
        fixture("sb", 32'h00730423,
                C_STORE | 23'd0, C_STORE | 23'd0, 32'hffff8f80);
        fixture("sh", 32'h00731423,
                C_STORE | C_HALF, C_STORE | C_HALF, 32'hffff8f80);
        fixture("sw", 32'h00732423,
                C_STORE | C_WORD, C_STORE | C_WORD, 32'hffff8f80);
        fixture("beq", 32'h00730463,
                C_BRANCH, C_BRANCH, 32'hffff8f80);
        fixture("bne", 32'h00731463,
                C_BRANCH, C_BRANCH, 32'hffff8f80);
        fixture("blt", 32'h00734463,
                C_BRANCH, C_BRANCH, 32'hffff8f80);
        fixture("bge", 32'h00735463,
                C_BRANCH, C_BRANCH, 32'hffff8f80);
        fixture("bltu", 32'h00736463,
                C_BRANCH, C_BRANCH, 32'hffff8f80);
        fixture("bgeu", 32'h00737463,
                C_BRANCH, C_BRANCH, 32'hffff8f80);
        fixture("fence", 32'h0000000f,
                23'd0, 23'd0, 32'hffff8f80);
        fixture("ecall", 32'h00000073,
                C_HALT, C_HALT, 32'd0);
        fixture("ebreak", 32'h00100073,
                C_HALT, C_HALT, 32'd0);
        fixture("ld", 32'h00833283,
                C_ILLEGAL, C_LOAD | C_DOUBLE, 32'hffff8f80);
        fixture("lwu", 32'h00836283,
                C_ILLEGAL, C_LOAD | C_WORD | C_UNSIGNED, 32'hffff8f80);
        fixture("sd", 32'h00733423,
                C_ILLEGAL, C_STORE | C_DOUBLE, 32'hffff8f80);
        fixture("addiw", 32'h0083029b,
                C_ILLEGAL, alu_controls(4'd0, 1'b1, 1'b1), 32'hffff8f80);
        fixture("slliw", 32'h01f3129b,
                C_ILLEGAL, alu_controls(4'd2, 1'b1, 1'b1), 32'h01ff8f80);
        fixture("srliw", 32'h01f3529b,
                C_ILLEGAL, alu_controls(4'd6, 1'b1, 1'b1), 32'h01ff8f80);
        fixture("sraiw", 32'h41f3529b,
                C_ILLEGAL, alu_controls(4'd7, 1'b1, 1'b1), 32'h01ff8f80);
        fixture("addw", 32'h007302bb,
                C_ILLEGAL, alu_controls(4'd0, 1'b0, 1'b1), 32'h01ff8f80);
        fixture("subw", 32'h407302bb,
                C_ILLEGAL, alu_controls(4'd1, 1'b0, 1'b1), 32'h01ff8f80);
        fixture("sllw", 32'h007312bb,
                C_ILLEGAL, alu_controls(4'd2, 1'b0, 1'b1), 32'h01ff8f80);
        fixture("srlw", 32'h007352bb,
                C_ILLEGAL, alu_controls(4'd6, 1'b0, 1'b1), 32'h01ff8f80);
        fixture("sraw", 32'h407352bb,
                C_ILLEGAL, alu_controls(4'd7, 1'b0, 1'b1), 32'h01ff8f80);

        //D2: all funct7/funct3 combinations for OP and OP-32, including every M row.
        for (field = 0; field < 128; field = field + 1) begin
            for (fn = 0; fn < 8; fn = fn + 1) begin
                normal_expected = C_ILLEGAL;
                word_expected = C_ILLEGAL;
                if (field == 0)
                    normal_expected = alu_controls(normal_ops[fn], 0, 0);
                if ((field == 32) && (fn == 0))
                    normal_expected = alu_controls(1, 0, 0);
                if ((field == 32) && (fn == 5))
                    normal_expected = alu_controls(7, 0, 0);
                if ((XLEN == 64) && ((fn == 0) || (fn == 1) || (fn == 5))) begin
                    if (field == 0)
                        word_expected = alu_controls(normal_ops[fn], 0, 1);
                    if ((field == 32) && (fn == 0))
                        word_expected = alu_controls(1, 0, 1);
                    if ((field == 32) && (fn == 5))
                        word_expected = alu_controls(7, 0, 1);
                end
                instruction_word = (field << 25) | (fn << 12) | 32'h007302b3;
                check_case("OP function matrix", instruction_word, normal_expected);
                check_case("OP-32 function matrix", instruction_word ^ 32'h00000008, word_expected);
            end
        end

        //D3: every 12-bit shift field, using numeric valid ranges rather than RTL slices.
        for (field = 0; field < 4096; field = field + 1) begin
            for (group_index = 0; group_index < 2; group_index = group_index + 1) begin
                fn = (group_index == 0) ? 1 : 5;
                normal_expected = C_ILLEGAL;
                word_expected = C_ILLEGAL;
                if (field < XLEN)
                    normal_expected = alu_controls((fn == 1) ? 2 : 6, 1, 0);
                if ((fn == 5) && (field >= 1024) && (field < 1024 + XLEN))
                    normal_expected = alu_controls(7, 1, 0);
                if (XLEN == 64) begin
                    if (field < 32)
                        word_expected = alu_controls((fn == 1) ? 2 : 6, 1, 1);
                    if ((fn == 5) && (field >= 1024) && (field < 1056))
                        word_expected = alu_controls(7, 1, 1);
                end
                instruction_word = (field << 20) | (fn << 12) | 32'h00030293;
                check_case("shift immediate matrix", instruction_word, normal_expected);
                check_case("word shift immediate matrix", instruction_word ^ 32'h00000008, word_expected);
            end
        end

        //D4: every funct3 for memory, branch, JALR, FENCE and immediate groups.
        for (pattern = 0; pattern < 2; pattern = pattern + 1) begin
            for (fn = 0; fn < 8; fn = fn + 1) begin
                instruction_word = ((pattern == 0) ? 32'd0 : 32'hffff8f80) | (fn << 12);
                check_case("load sizes", instruction_word | 32'h03, load_controls[fn]);
                check_case("store sizes", instruction_word | 32'h23, store_controls[fn]);
                check_case("branch conditions", instruction_word | 32'h63, branch_controls[fn]);
                check_case("JALR function", instruction_word | 32'h67,
                           (fn == 0) ? (C_WRITE | C_RS1 | C_IMM | C_JALR) : C_ILLEGAL);
                check_case("FENCE vs unsupported", instruction_word | 32'h0f,
                           (fn == 0) ? 23'd0 : C_ILLEGAL);
                expected = C_ILLEGAL;
                if ((fn != 1) && (fn != 5))
                    expected = alu_controls(normal_ops[fn], 1, 0);
                if ((pattern == 0) && ((fn == 1) || (fn == 5)))
                    expected = alu_controls(normal_ops[fn], 1, 0);
                check_case("OP-IMM function", instruction_word | 32'h13, expected);
                expected = C_ILLEGAL;
                if (XLEN == 64) begin
                    if (fn == 0)
                        expected = alu_controls(0, 1, 1);
                    if ((pattern == 0) && ((fn == 1) || (fn == 5)))
                        expected = alu_controls(normal_ops[fn], 1, 1);
                end
                check_case("OP-IMM-32 function", instruction_word | 32'h1b, expected);
            end
        end

        //D5: every unhandled opcode with its upper bits all zero and all one.
        for (index = 0; index < 128; index = index + 1) begin
            case (index)
                'h03, 'h13, 'h67, 'h1b, 'h23, 'h63, 'h37,
                'h17, 'h6f, 'h33, 'h3b, 'h0f, 'h73: begin end
                default: begin
                    check_case("unknown opcode zero", index, C_ILLEGAL);
                    check_case("unknown opcode ones", 32'hffffff80 | index, C_ILLEGAL);
                end
            endcase
        end

        //D6: only exact ECALL/EBREAK halt; CSR, other SYSTEM words and near-matches do not.
        for (field = 0; field < 4096; field = field + 1)
            check_case("SYSTEM immediate", (field << 20) | 32'h73,
                       (field < 2) ? C_HALT : C_ILLEGAL);
        for (pattern = 0; pattern < 2; pattern = pattern + 1) begin
            terminal_word = (pattern == 0) ? 32'h00000073 : 32'h00100073;
            for (index = 0; index < 32; index = index + 1) begin
                instruction_word = terminal_word ^ (32'd1 << index);
                //Opcode changes can become a branch or ADD, but only bit 20 gives another halt.
                expected = C_ILLEGAL;
                if (index == 20) expected = C_HALT;
                if (index == 4) expected = C_BRANCH;
                if (index == 6) expected = alu_controls(0, 0, 0);
                check_case("halt single-bit changes", instruction_word,
                           expected);
            end
            for (index = 1; index < 32; index = index + 1) begin
                check_case("halt with nonzero rd", terminal_word | (index << 7), C_ILLEGAL);
                check_case("halt with nonzero rs1", terminal_word | (index << 15), C_ILLEGAL);
            end
        end
        for (fn = 1; fn < 8; fn = fn + 1)
            check_case("SYSTEM nonzero funct3", (fn << 12) | 32'h73, C_ILLEGAL);

        //D7: alternate effectful instructions, no-ops, halt and invalid words to catch stale controls.
        check_case("store before illegal", 32'h00732423, C_STORE | C_WORD);
        check_case("illegal after store", 32'hffffffff, C_ILLEGAL);
        check_case("load before halt", 32'h00835283, C_LOAD | C_HALF | C_UNSIGNED);
        check_case("halt after load", 32'h00100073, C_HALT);
        check_case("JAL after halt", 32'h008002ef, C_WRITE | C_PC | C_IMM | C_JAL);
        check_case("FENCE after JAL", 32'h0000000f, 23'd0);
        check_case("branch after FENCE", 32'h00730463, C_BRANCH);
        check_case("JALR after branch", 32'h008302e7, C_WRITE | C_RS1 | C_IMM | C_JALR);
        check_case("word after JALR", 32'h007302bb,
                   (XLEN == 64) ? alu_controls(0, 0, 1) : C_ILLEGAL);
        check_case("bad word after word", 32'h027302bb, C_ILLEGAL);
        check_case("ADD after illegal", 32'h007302b3, alu_controls(0, 0, 0));
        check_case("ECALL after ADD", 32'h00000073, C_HALT);

        if (checks != EXPECTED_CHECKS) begin
            $display("FAIL incomplete coverage: expected=%0d actual=%0d", EXPECTED_CHECKS, checks);
            failures = failures + 1;
        end
        $display("DECODER_RESULT XLEN=%0d CHECKS=%0d PASS=%0d FAIL=%0d",
                 XLEN, checks, checks-failures, failures);
        if (failures != 0)
            $finish_and_return(1);
        $finish;
    end
endmodule
