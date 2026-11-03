`default_nettype none

module tb_branch_unit;
    parameter integer XLEN = 32;
    localparam [XLEN-1:0] ZERO = {XLEN{1'b0}};
    localparam [XLEN-1:0] ONE = {{(XLEN-1){1'b0}}, 1'b1};
    localparam [XLEN-1:0] ALL_ONES = {XLEN{1'b1}};
    localparam [XLEN-1:0] SIGNED_MIN = {1'b1, {(XLEN-1){1'b0}}};
    localparam [XLEN-1:0] SIGNED_MAX = {1'b0, {(XLEN-1){1'b1}}};
    localparam [XLEN-1:0] NEG_FOUR = {{(XLEN-2){1'b1}}, 2'b00};
    localparam integer EXPECTED_CHECKS = 16 * (16 + 3 * XLEN) + 12;

    reg [XLEN-1:0] a, b, pc, imm;
    reg [2:0] funct3;
    reg is_branch;
    wire branch_taken;
    wire [XLEN-1:0] branch_target;
    integer checks, failures, bit_index;
    reg [XLEN-1:0] walking_one;

    branch_unit #(.XLEN(XLEN)) dut (
        .a(a), .b(b), .funct3(funct3), .is_branch(is_branch),
        .pc(pc), .imm(imm),
        .branch_taken(branch_taken), .branch_target(branch_target)
    );

    // Drive inputs, allow combinational logic to settle, then check BOTH outputs.
    // Case inequality also reports unexpected X/Z values as failures.
    task check_case;
        input [8*40-1:0] name;
        input [XLEN-1:0] va, vb;
        input [2:0] operation;
        input enable;
        input [XLEN-1:0] vpc, vimm;
        input expected_taken;
        input [XLEN-1:0] expected_target;
        begin
            a = va; b = vb; funct3 = operation; is_branch = enable;
            pc = vpc; imm = vimm;
            #1;
            checks = checks + 1;
            if ((branch_taken !== expected_taken) ||
                (branch_target !== expected_target)) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s funct3=%b enable=%b a=%h b=%h pc=%h imm=%h taken=%b expected=%b target=%h expected=%h",
                             name, operation, enable, va, vb, vpc, vimm,
                             branch_taken, expected_taken,
                             branch_target, expected_target);
            end
        end
    endtask

    // Each pair specifies its expected relationships explicitly, independently
    // of the DUT comparisons. Exercise all eight funct3 values and both enables.
    task check_pair;
        input [8*40-1:0] name;
        input [XLEN-1:0] va, vb;
        input equal_expected, signed_less_expected, unsigned_less_expected;
        integer operation;
        reg expected;
        begin
            for (operation = 0; operation < 8; operation = operation + 1) begin
                case (operation)
                    0: expected = equal_expected;          // BEQ
                    1: expected = !equal_expected;         // BNE
                    4: expected = signed_less_expected;    // BLT
                    5: expected = !signed_less_expected;   // BGE
                    6: expected = unsigned_less_expected;  // BLTU
                    7: expected = !unsigned_less_expected; // BGEU
                    default: expected = 1'b0;              // reserved 010/011
                endcase
                check_case(name, va, vb, operation[2:0], 1'b1,
                           'h100, 'h10, expected, 'h110);
                // Disable immediately after the enabled case to catch stale taken.
                check_case(name, va, vb, operation[2:0], 1'b0,
                           'h100, 'h10, 1'b0, 'h110);
            end
        end
    endtask

    initial begin
        checks = 0; failures = 0;
        a = ZERO; b = ZERO; pc = ZERO; imm = ZERO;
        funct3 = 3'b000; is_branch = 1'b0;

        if ((XLEN != 32) && (XLEN != 64)) begin
            $display("FAIL unsupported XLEN=%0d", XLEN);
            $finish_and_return(1);
        end

        // D1: fixed equality, ordinary ordering and signed/unsigned boundaries.
        check_pair("zero equals zero", ZERO, ZERO, 1, 0, 0);
        check_pair("one equals one", ONE, ONE, 1, 0, 0);
        check_pair("one below two", 1, 2, 0, 1, 1);
        check_pair("two above one", 2, 1, 0, 0, 0);
        check_pair("minus one vs one", ALL_ONES, ONE, 0, 1, 0);
        check_pair("one vs minus one", ONE, ALL_ONES, 0, 0, 1);
        check_pair("signed min vs max", SIGNED_MIN, SIGNED_MAX, 0, 1, 0);
        check_pair("signed max vs min", SIGNED_MAX, SIGNED_MIN, 0, 0, 1);
        check_pair("signed min vs zero", SIGNED_MIN, ZERO, 0, 1, 0);
        check_pair("zero vs signed min", ZERO, SIGNED_MIN, 0, 0, 1);
        check_pair("signed max equals itself", SIGNED_MAX, SIGNED_MAX, 1, 0, 0);
        check_pair("signed min equals itself", SIGNED_MIN, SIGNED_MIN, 1, 0, 0);
        check_pair("minus one vs signed min", ALL_ONES, SIGNED_MIN, 0, 0, 0);
        check_pair("signed min vs minus one", SIGNED_MIN, ALL_ONES, 0, 1, 1);
        check_pair("minus two vs minus one", ALL_ONES - ONE, ALL_ONES, 0, 1, 1);
        check_pair("minus one vs minus two", ALL_ONES, ALL_ONES - ONE, 0, 0, 0);

        // D2: every operand bit, including RV64 bits above bit 31.
        // Only the highest single bit represents a negative signed number.
        for (bit_index = 0; bit_index < XLEN; bit_index = bit_index + 1) begin
            walking_one = ONE << bit_index;
            check_pair("single bit vs zero", walking_one, ZERO,
                       0, bit_index == XLEN-1, 0);
            check_pair("zero vs single bit", ZERO, walking_one,
                       0, bit_index != XLEN-1, 1);
            check_pair("single bit equals itself", walking_one, walking_one, 1, 0, 0);
        end

        // D3: literal target expectations; no instruction execution is implied.
        // The target is always computed, even when branch_taken is zero.
        check_case("zero offset", 0, 0, 3'b000, 1, 'h1000, 0, 1, 'h1000);
        check_case("forward offset", 0, 0, 3'b000, 1, 'h1000, 4, 1, 'h1004);
        check_case("backward offset", 0, 0, 3'b000, 1, 'h1000, NEG_FOUR, 1, 'h0ffc);
        check_case("largest B offset", 0, 0, 3'b000, 1, 'h1000, 4094, 1, 'h1ffe);
        check_case("smallest B offset", 0, 0, 3'b000, 1, 'h1000, -4096, 1, 0);
        check_case("negative target wraps", 0, 0, 3'b000, 1, 0, NEG_FOUR, 1, NEG_FOUR);
        check_case("positive target wraps", 0, 0, 3'b000, 1, NEG_FOUR, 8, 1, 4);
        check_case("full width addition wraps", 0, 0, 3'b000, 1, SIGNED_MIN, SIGNED_MIN, 1, 0);
        check_case("high PC bits preserved", 0, 0, 3'b000, 1, SIGNED_MIN + 4, 4, 1, SIGNED_MIN + 8);
        check_case("high immediate bits preserved", 0, 0, 3'b000, 1, 4, SIGNED_MIN, 1, SIGNED_MIN + 4);
        check_case("target while disabled", 0, 0, 3'b000, 0, 'h2000, 32, 0, 'h2020);
        check_case("target with reserved control", 0, 0, 3'b010, 1, 'h2000, -16, 0, 'h1ff0);

        if (checks != EXPECTED_CHECKS) begin
            $display("FAIL incomplete coverage: expected=%0d actual=%0d", EXPECTED_CHECKS, checks);
            failures = failures + 1;
        end
        $display("BRANCH_RESULT XLEN=%0d CHECKS=%0d PASS=%0d FAIL=%0d",
                 XLEN, checks, checks-failures, failures);
        // Icarus-specific exit status; the design itself uses plain Verilog-2005.
        if (failures != 0)
            $finish_and_return(1);
        $finish;
    end
endmodule
