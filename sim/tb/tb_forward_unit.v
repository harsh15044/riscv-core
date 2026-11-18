`default_nettype none

module tb_forward_unit;
    reg ex_valid, exmem_valid, exmem_reg_write, exmem_mem_read;
    reg memwb_valid, memwb_reg_write;
    reg [4:0] ex_rs1, ex_rs2, exmem_rd, memwb_rd;
    wire [1:0] forward_a, forward_b;
    integer checks, failures, source, newer, older, controls;

    forward_unit dut (
        .ex_valid(ex_valid), .ex_rs1(ex_rs1), .ex_rs2(ex_rs2),
        .exmem_valid(exmem_valid), .exmem_reg_write(exmem_reg_write),
        .exmem_mem_read(exmem_mem_read), .exmem_rd(exmem_rd),
        .memwb_valid(memwb_valid), .memwb_reg_write(memwb_reg_write), .memwb_rd(memwb_rd),
        .forward_a(forward_a), .forward_b(forward_b)
    );

    //literal selector expectations also check that changing inputs removes an old selection.
    task check_case;
        input [8*32-1:0] name;
        input [5:0] flags; //WB write/valid, EX load/write/valid, consumer valid
        input [4:0] rs1, rs2, new_rd, old_rd;
        input [1:0] expected_a, expected_b;
        begin
            {memwb_reg_write, memwb_valid, exmem_mem_read,
             exmem_reg_write, exmem_valid, ex_valid} = flags;
            ex_rs1 = rs1;
            ex_rs2 = rs2;
            exmem_rd = new_rd;
            memwb_rd = old_rd;
            #1;
            checks = checks + 1;
            if ((forward_a !== expected_a) || (forward_b !== expected_b)) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s flags=%b rs1=%d rs2=%d new=%d old=%d got=%d/%d expected=%d/%d",
                             name, flags, rs1, rs2, new_rd, old_rd,
                             forward_a, forward_b, expected_a, expected_b);
            end
        end
    endtask

    //truth table: consumer present, matching usable newer writer, matching usable older writer.
    function [1:0] expected;
        input consumer, new_match, old_match;
        begin
            case ({consumer, new_match, old_match})
                3'b110, 3'b111: expected = 2'd1;
                3'b101: expected = 2'd2;
                default: expected = 2'd0;
            endcase
        end
    endfunction

    initial begin
        checks = 0;
        failures = 0;
        check_case("register values", 6'b000001, 5, 6, 5, 6, 0, 0);
        check_case("EX both",         6'b000111, 5, 5, 5, 6, 1, 1);
        check_case("WB both",         6'b110001, 6, 6, 5, 6, 2, 2);
        check_case("mixed stages",    6'b110111, 5, 6, 5, 6, 1, 2);
        check_case("newest wins",     6'b110111, 5, 5, 5, 5, 1, 1);
        check_case("no load address", 6'b001111, 5, 5, 5, 6, 0, 0);
        check_case("load plus WB",    6'b111111, 5, 5, 5, 5, 2, 2);
        check_case("invalid EX",      6'b110110, 5, 6, 5, 6, 0, 0);
        check_case("invalid newer",   6'b110101, 5, 5, 5, 5, 2, 2);
        check_case("no newer write",  6'b110011, 5, 5, 5, 5, 2, 2);
        check_case("x0",              6'b110111, 0, 0, 0, 0, 0, 0);
        check_case("back to default", 6'b110111, 8, 9, 5, 6, 0, 0);

        //all 32 source numbers and both producer destinations, with every control combination.
        //rs2 walks in the opposite direction, checking that the two outputs are independent.
        for (source = 0; source < 32; source = source + 1)
            for (newer = 0; newer < 32; newer = newer + 1)
                for (older = 0; older < 32; older = older + 1)
                    for (controls = 0; controls < 64; controls = controls + 1)
                        check_case("register/control sweep", controls[5:0], source[4:0], 5'd31-source[4:0],
                            newer[4:0], older[4:0],
                            expected(controls[0],
                                controls[1] && controls[2] && !controls[3] && newer != 0 && newer == source,
                                controls[4] && controls[5] && older != 0 && older == source),
                            expected(controls[0],
                                controls[1] && controls[2] && !controls[3] && newer != 0 && newer == 31-source,
                                controls[4] && controls[5] && older != 0 && older == 31-source));

        $display("FORWARD_RESULT CHECKS=%0d PASS=%0d FAIL=%0d", checks, checks-failures, failures);
        if (failures != 0 || checks != 2097164)
            $fatal(1, "FAIL forwarding checks incomplete or mismatched");
        $finish;
    end
endmodule
