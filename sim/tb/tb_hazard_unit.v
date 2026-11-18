`default_nettype none

module tb_hazard_unit;
    reg id_valid, id_uses_rs1, id_uses_rs2, ex_valid, ex_mem_read, ex_reg_write;
    reg [4:0] id_rs1, id_rs2, ex_rd;
    wire pc_stall, ifid_stall, idex_flush;
    integer checks, failures, source1, source2, destination, controls;
    reg expected;

    hazard_unit dut (
        .id_valid(id_valid), .id_uses_rs1(id_uses_rs1), .id_uses_rs2(id_uses_rs2),
        .id_rs1(id_rs1), .id_rs2(id_rs2), .ex_valid(ex_valid), .ex_mem_read(ex_mem_read),
        .ex_reg_write(ex_reg_write), .ex_rd(ex_rd), .pc_stall(pc_stall),
        .ifid_stall(ifid_stall), .idex_flush(idex_flush)
    );

    task check_case;
        input [8*32-1:0] name;
        input [5:0] flags; //EX write/load/valid, ID rs2 used/rs1 used/valid
        input [4:0] rs1, rs2, rd;
        input want_stall;
        begin
            {ex_reg_write, ex_mem_read, ex_valid, id_uses_rs2, id_uses_rs1, id_valid} = flags;
            id_rs1 = rs1;
            id_rs2 = rs2;
            ex_rd = rd;
            #1;
            checks = checks + 1;
            if ({pc_stall, ifid_stall, idex_flush} !== {3{want_stall}}) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s flags=%b rs1=%d rs2=%d rd=%d got=%b%b%b expected=%b",
                             name, flags, rs1, rs2, rd, pc_stall, ifid_stall, idex_flush, want_stall);
            end
        end
    endtask

    initial begin
        checks = 0;
        failures = 0;
        check_case("rs1 load use",       6'b111011, 5, 6, 5, 1);
        check_case("rs2 load use",       6'b111101, 6, 5, 5, 1);
        check_case("both sources",       6'b111111, 5, 5, 5, 1);
        check_case("independent",        6'b111111, 6, 7, 5, 0);
        check_case("x0 destination",     6'b111111, 0, 0, 0, 0);
        check_case("invalid ID",         6'b111110, 5, 5, 5, 0);
        check_case("invalid EX",         6'b110111, 5, 5, 5, 0);
        check_case("not a load",         6'b101111, 5, 5, 5, 0);
        check_case("no register write",  6'b011111, 5, 5, 5, 0);
        check_case("unused rs1 field",   6'b111101, 5, 6, 5, 0);
        check_case("unused rs2 field",   6'b111011, 6, 5, 5, 0);
        check_case("no sources",         6'b111001, 5, 5, 5, 0);
        check_case("highest register",   6'b111011, 31, 0, 31, 1);
        check_case("source zero",        6'b111011, 0, 0, 31, 0);
        check_case("new dependency",     6'b111101, 0, 31, 31, 1);
        check_case("remove dependency",  6'b000000, 31, 31, 31, 0);

        //all source/destination triples and all six valid/use/load/write control bits.
        //build the expectation by first identifying a live load, then its actual readers.
        for (source1 = 0; source1 < 32; source1 = source1 + 1)
            for (source2 = 0; source2 < 32; source2 = source2 + 1)
                for (destination = 0; destination < 32; destination = destination + 1)
                    for (controls = 0; controls < 64; controls = controls + 1) begin
                        expected = 0;
                        if ((controls[5:3] == 3'b111) && controls[0] && destination != 0) begin
                            if (controls[1] && source1 == destination) expected = 1;
                            if (controls[2] && source2 == destination) expected = 1;
                        end
                        check_case("register/control sweep", controls[5:0], source1[4:0],
                                   source2[4:0], destination[4:0], expected);
                    end

        $display("HAZARD_RESULT CHECKS=%0d PASS=%0d FAIL=%0d", checks, checks-failures, failures);
        if (failures != 0 || checks != 2097168)
            $fatal(1, "FAIL load-use checks incomplete or mismatched");
        $finish;
    end
endmodule
