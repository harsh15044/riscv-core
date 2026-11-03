`default_nettype none

module tb_imm_gen;
    parameter integer XLEN = 32;
    reg [31:0] instr;
    wire [XLEN-1:0] imm;
    `include "rv_defs.vh"

    integer file, count, fields, index, opcode, checks, failures, rv64_only;
    reg [8*512-1:0] vector_path;
    reg [31:0] instruction_word, mask, extra;
    reg [63:0] expected64;
    reg [XLEN-1:0] expected;

    imm_gen #(.XLEN(XLEN)) dut (.instr(instr), .imm(imm));

    // Flip only fields outside the immediate, including register numbers.
    function [31:0] other_fields;
        input [6:0] op;
        begin
            case (op)
                OPCODE_LOAD, OPCODE_OP_IMM, OPCODE_JALR, OPCODE_OP_IMM_32:
                    other_fields = 32'h000fff80;
                OPCODE_STORE, OPCODE_BRANCH:
                    other_fields = 32'h01fff000;
                OPCODE_LUI, OPCODE_AUIPC, OPCODE_JAL:
                    other_fields = 32'h00000f80;
                default: other_fields = 32'b0;
            endcase
        end
    endfunction

    task check_case;
        input [31:0] word;
        input [XLEN-1:0] answer;
        begin
            instr = word;
            #1;
            checks = checks + 1;
            if (imm !== answer) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL case=%0d instr=%h expected=%h actual=%h",
                             index, word, answer, imm);
            end
        end
    endtask

    initial begin
        instr = 0; checks = 0; failures = 0;
        if (((XLEN != 32) && (XLEN != 64)) ||
            !$value$plusargs("VECTORS=%s", vector_path) ||
            !$value$plusargs("CASES=%d", count)) begin
            $display("FAIL missing vectors/count or unsupported XLEN");
            $finish;
        end
        file = $fopen(vector_path, "r");
        if ((file == 0) || (count <= 0)) begin
            $display("FAIL cannot read vector file");
            $finish;
        end

        // Each line contains objdump's word, the expected value, and an RV64-only flag.
        for (index = 0; index < count; index = index + 1) begin
            fields = $fscanf(file, "%h %h %d", instruction_word, expected64, rv64_only);
            if ((fields != 3) || ((rv64_only != 0) && (rv64_only != 1))) begin
                $display("FAIL malformed or truncated vectors at case=%0d", index);
                $finish;
            end
            expected = expected64[XLEN-1:0];
            if ((XLEN == 32) && rv64_only)
                expected = {XLEN{1'b0}};
            check_case(instruction_word, expected);
            mask = other_fields(instruction_word[6:0]);
            check_case(instruction_word ^ mask, expected);
        end
        fields = $fscanf(file, "%h", extra);
        // Icarus can return zero at a whitespace-only end of file.
        if ((fields == 1) || !$feof(file)) begin
            $display("FAIL unexpected trailing vector data");
            $finish;
        end
        $fclose(file);

        // All 119 unhandled opcodes must return zero, regardless of upper bits.
        for (opcode = 0; opcode < 128; opcode = opcode + 1)
            case (opcode[6:0])
                OPCODE_LOAD, OPCODE_OP_IMM, OPCODE_JALR, OPCODE_OP_IMM_32,
                OPCODE_STORE, OPCODE_BRANCH, OPCODE_LUI, OPCODE_AUIPC, OPCODE_JAL: ;
                default: begin
                    check_case({25'b0, opcode[6:0]}, {XLEN{1'b0}});
                    check_case({25'h1ffffff, opcode[6:0]}, {XLEN{1'b0}});
                end
            endcase

        $display("IMM_RESULT XLEN=%0d FIXTURES=%0d CHECKS=%0d PASS=%0d FAIL=%0d",
                 XLEN, count, checks, checks-failures, failures);
        $finish;
    end
endmodule
