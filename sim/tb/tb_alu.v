`default_nettype none

// Coverage groups D1-D5 and R1 are summarized in docs/verification.md.
module tb_alu;
    parameter integer XLEN = 32;
    localparam integer RANDOM_CASES = 10000;
    localparam integer TEST_SEED = 324508639;

    reg [XLEN-1:0] a, b;
    reg [3:0] alu_op;
    reg is_word;
    wire [XLEN-1:0] y;
    `include "rv_defs.vh"

    integer checks, failures, directed, seed, i, j, k, n;
    reg [31:0] random_hi, random_lo, control;
    reg [XLEN-1:0] random_a, random_b;
    reg [3:0] random_op;
    reg random_word;
    reg [XLEN-1:0] edge_value [0:5];

    alu #(.XLEN(XLEN)) dut (
        .a(a), .b(b), .alu_op(alu_op), .is_word(is_word), .y(y)
    );

    // A 64-bit reference model: normalize operands first, then evaluate.
    // Word arithmetic is evaluated wide and truncated/sign-extended afterwards.
    function [XLEN-1:0] reference_result;
        input [3:0] op;
        input [XLEN-1:0] va, vb;
        input word_mode;
        reg [63:0] ua, ub, raw;
        reg signed [63:0] sa, sb;
        integer shamt;
        begin
            ua = va;
            ub = vb;
            sa = $signed(va);
            sb = $signed(vb);
            shamt = (XLEN == 64) ? (ub % 64) : (ub % 32);

            if ((XLEN == 64) && word_mode) begin
                ua = {32'b0, va[31:0]};
                ub = {32'b0, vb[31:0]};
                sa = $signed(va[31:0]);
                sb = $signed(vb[31:0]);
                shamt = ub % 32;
            end

            raw = 64'b0;
            case (op)
                ALU_ADD: raw = ua + ub;
                ALU_SUB: raw = ua - ub;
                ALU_SLL: raw = ua << shamt;
                ALU_SRL: raw = ua >> shamt;
                ALU_SRA: raw = sa >>> shamt;
                ALU_SLT: if (sa < sb) raw = 64'd1;
                ALU_SLTU: if (ua < ub) raw = 64'd1;
                ALU_XOR: raw = ua ^ ub;
                ALU_OR: raw = ua | ub;
                ALU_AND: raw = ua & ub;
                ALU_PASS_B: raw = ub;
                default: raw = 64'b0;
            endcase

            if ((XLEN == 64) && word_mode) begin
                case (op)
                    ALU_ADD, ALU_SUB, ALU_SLL, ALU_SRL, ALU_SRA:
                        raw = {{32{raw[31]}}, raw[31:0]};
                    default: raw = 64'b0;
                endcase
            end
            reference_result = raw[XLEN-1:0];
        end
    endfunction

    function [3:0] word_operation;
        input integer index;
        begin
            case (index)
                0: word_operation = ALU_ADD;
                1: word_operation = ALU_SUB;
                2: word_operation = ALU_SLL;
                3: word_operation = ALU_SRL;
                default: word_operation = ALU_SRA;
            endcase
        end
    endfunction

    task check_case;
        input [8*40-1:0] name;
        input [3:0] op;
        input [XLEN-1:0] va, vb;
        input word_mode;
        input [XLEN-1:0] expected;
        begin
            a = va; b = vb; alu_op = op; is_word = word_mode;
            #1;
            checks = checks + 1;
            if (y !== expected) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s op=%0d word=%b a=%h b=%h expected=%h actual=%h",
                             name, op, word_mode, va, vb, expected, y);
            end
        end
    endtask

    initial begin
        checks = 0; failures = 0; seed = TEST_SEED;
        a = 0; b = 0; alu_op = ALU_ADD; is_word = 0;

        if ((XLEN != 32) && (XLEN != 64)) begin
            $display("FAIL unsupported XLEN=%0d", XLEN);
            $finish;
        end

        edge_value[0] = {XLEN{1'b0}};
        edge_value[1] = {{(XLEN-1){1'b0}}, 1'b1};
        edge_value[2] = {XLEN{1'b1}};
        edge_value[3] = {1'b1, {(XLEN-1){1'b0}}};
        edge_value[4] = {1'b0, {(XLEN-1){1'b1}}};
        edge_value[5] = {(XLEN/2){2'b10}};

        // D1: explicit expected constants anchor the reference-model checks.
        check_case("D1 ADD", ALU_ADD, 12, 5, 0, 17);
        check_case("D1 SUB", ALU_SUB, 12, 5, 0, 7);
        check_case("D1 AND", ALU_AND, 12, 5, 0, 4);
        check_case("D1 OR", ALU_OR, 12, 5, 0, 13);
        check_case("D1 XOR", ALU_XOR, 12, 5, 0, 9);
        check_case("D1 PASS_B", ALU_PASS_B, 12, 5, 0, 5);
        check_case("D1 SLL", ALU_SLL, 12, 5, 0, 384);
        check_case("D1 SRL", ALU_SRL, 12, 2, 0, 3);
        check_case("D1 SRA", ALU_SRA, edge_value[2], 1, 0, edge_value[2]);
        check_case("D1 signed less", ALU_SLT, edge_value[2], 1, 0, 1);
        check_case("D1 unsigned greater", ALU_SLTU, edge_value[2], 1, 0, 0);
        check_case("D1 add wrap", ALU_ADD, edge_value[2], 1, 0, 0);
        check_case("D1 subtract wrap", ALU_SUB, 0, 1, 0, edge_value[2]);
        check_case("D1 signed overflow", ALU_ADD, edge_value[4], 1, 0, edge_value[3]);
        check_case("D1 shift by XLEN masks to zero", ALU_SLL, 1, XLEN, 0, 1);

        // D2: every normal operation across six boundary operands, all pairs.
        for (i = 0; i < 6; i = i + 1)
            for (j = 0; j < 6; j = j + 1)
                for (k = 0; k < 11; k = k + 1) begin
                    check_case("D2 boundaries", k[3:0], edge_value[i], edge_value[j], 0,
                               reference_result(k[3:0], edge_value[i], edge_value[j], 0));
                    if (XLEN == 32)
                        check_case("D2 RV32 ignores word flag", k[3:0],
                                   edge_value[i], edge_value[j], 1,
                                   reference_result(k[3:0], edge_value[i], edge_value[j], 0));
                end

        // D3: every legal shift amount, including garbage in higher amount bits.
        for (i = 0; i < XLEN; i = i + 1)
            for (k = 2; k < 5; k = k + 1) begin
                check_case("D3 shift", word_operation(k), edge_value[5], i, 0,
                           reference_result(word_operation(k), edge_value[5], i, 0));
                check_case("D3 masked shift", word_operation(k), edge_value[3], i + XLEN, 0,
                           reference_result(word_operation(k), edge_value[3], i + XLEN, 0));
            end

        // D4: RV64 W operations, discarded upper halves and sign-extension.
        if (XLEN == 64) begin
            check_case("D4 ADDW sign", ALU_ADD, 64'hdeadbeef_7fffffff, 1, 1, 64'hffffffff_80000000);
            check_case("D4 SUBW sign", ALU_SUB, 64'h12345678_80000000, 1, 1, 64'h00000000_7fffffff);
            check_case("D4 ADDW wrap", ALU_ADD, 64'hdeadbeef_ffffffff, 1, 1, 0);
            check_case("D4 SLLW sign", ALU_SLL, 64'hdeadbeef_00000001, 31, 1, 64'hffffffff_80000000);
            check_case("D4 SRLW zero shift sign", ALU_SRL, 64'hdeadbeef_80000000, 0, 1, 64'hffffffff_80000000);
            check_case("D4 SRLW zero fill", ALU_SRL, 64'hdeadbeef_80000000, 1, 1, 64'h00000000_40000000);
            check_case("D4 SRAW negative low word", ALU_SRA, 64'h00000000_80000000, 1, 1, 64'hffffffff_c0000000);
            check_case("D4 SRAW positive low word", ALU_SRA, 64'h80000000_40000000, 1, 1, 64'h00000000_20000000);
            check_case("D4 word shift 32 is zero", ALU_SLL, 1, 32, 1, 1);
            check_case("D4 word shift 63 is 31", ALU_SLL, 1, 63, 1, 64'hffffffff_80000000);
            check_case("D4 upper half discarded", ALU_ADD, 64'hffffffff_00000000, 0, 1, 0);
            for (i = 0; i < 6; i = i + 1)
                for (j = 0; j < 6; j = j + 1)
                    for (k = 0; k < 5; k = k + 1)
                        check_case("D4 word boundaries", word_operation(k),
                                   edge_value[i], edge_value[j], 1,
                                   reference_result(word_operation(k), edge_value[i], edge_value[j], 1));
            for (i = 0; i < 32; i = i + 1)
                for (k = 2; k < 5; k = k + 1)
                    check_case("D4 masked word shift", word_operation(k),
                               64'h12345678_80000001, i + 32, 1,
                               reference_result(word_operation(k), 64'h12345678_80000001, i + 32, 1));
            for (k = 0; k < 11; k = k + 1)
                if ((k != ALU_ADD) && (k != ALU_SUB) && (k != ALU_SLL) &&
                    (k != ALU_SRL) && (k != ALU_SRA))
                    check_case("D4 unsupported word control", k[3:0], 12, 5, 1, 0);
        end

        // D5: the five unused control codes return zero in either mode.
        for (k = 11; k < 16; k = k + 1) begin
            check_case("D5 unused control", k[3:0], edge_value[2], 1, 0, 0);
            check_case("D5 unused word control", k[3:0], edge_value[2], 1, 1, 0);
        end
        directed = checks;

        // R1: 10,000 repeatable vectors per width; valid normal/W operations.
        for (n = 0; n < RANDOM_CASES; n = n + 1) begin
            random_hi = $random(seed); random_lo = $random(seed);
            random_a = {random_hi, random_lo};
            random_hi = $random(seed); random_lo = $random(seed);
            random_b = {random_hi, random_lo};
            control = $random(seed);
            random_word = control[8];
            if ((XLEN == 64) && random_word)
                random_op = word_operation(control % 5);
            else begin
                k = control % 11;
                random_op = k[3:0];
            end
            check_case("R1 random", random_op, random_a, random_b, random_word,
                       reference_result(random_op, random_a, random_b, random_word));
        end

        $display("ALU_RESULT XLEN=%0d DIRECTED=%0d RANDOM=%0d PASS=%0d FAIL=%0d SEED=%0d",
                 XLEN, directed, RANDOM_CASES, checks-failures, failures, TEST_SEED);
        $finish;
    end
endmodule
