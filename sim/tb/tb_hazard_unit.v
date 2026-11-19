`default_nettype none

module tb_hazard_unit;
    reg id_valid, id_uses_rs1, id_uses_rs2, ex_valid, ex_mem_read, ex_reg_write;
    reg [4:0] id_rs1, id_rs2, ex_rd;
    wire pc_stall, ifid_stall, idex_flush;
    reg rst, ex_redirect_req, ex_halt, mem_complete, completion_pending, completed;
    reg md_wait;
    wire idex_stall, md_cancel;
    wire pc_redirect, ifid_flush, exmem_flush, fetch_stop;
    wire [6:0] actions = {pc_redirect, pc_stall, ifid_stall, ifid_flush,
                          idex_flush, exmem_flush, fetch_stop};
    integer requests, dependency, md_waiting;
    integer checks, failures, source1, source2, destination, controls;
    reg expected;

    hazard_unit dut (
        .id_valid(id_valid), .id_uses_rs1(id_uses_rs1), .id_uses_rs2(id_uses_rs2),
        .id_rs1(id_rs1), .id_rs2(id_rs2), .ex_valid(ex_valid), .ex_mem_read(ex_mem_read),
        .ex_reg_write(ex_reg_write), .ex_rd(ex_rd), .pc_stall(pc_stall),
        .ifid_stall(ifid_stall), .idex_flush(idex_flush), .rst(rst),
        .ex_redirect_req(ex_redirect_req), .ex_halt(ex_halt), .mem_complete(mem_complete),
        .completion_pending(completion_pending), .completed(completed),
        .pc_redirect(pc_redirect), .ifid_flush(ifid_flush), .exmem_flush(exmem_flush),
        .fetch_stop(fetch_stop), .md_wait(md_wait), .idex_stall(idex_stall), .md_cancel(md_cancel)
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
            if ((actions !== (want_stall ? 7'b0110100 : 7'b0000000)) ||
                (idex_stall !== 1'b0) || (md_cancel !== 1'b0)) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s flags=%b rs1=%d rs2=%d rd=%d got=%b%b%b expected=%b",
                             name, flags, rs1, rs2, rd, pc_stall, ifid_stall, idex_flush, want_stall);
            end
        end
    endtask

    //all combinations, including requests that cannot come from one real EX instruction.
    task check_control;
        input [5:0] flags; //reset, completed, MEM completion, pending, EX halt, EX redirect
        input dependent;
        input m_wait;
        reg [6:0] want_actions;
        reg want_hold, want_cancel;
        begin
            {rst, completed, mem_complete, completion_pending, ex_halt, ex_redirect_req} = flags;
            {ex_reg_write, ex_mem_read, ex_valid, id_uses_rs2, id_uses_rs1, id_valid} = 6'b111011;
            ex_rd = 5;
            id_rs1 = dependent ? 5 : 6;
            id_rs2 = 0;
            md_wait = m_wait;
            want_hold = 0;
            want_cancel = (flags != 0);
            casez (flags)
                6'b1?????, 6'b?1????, 6'b??1???, 6'b???1??: want_actions = 7'b0101111;
                6'b00001?: want_actions = 7'b0101101;
                6'b000001: want_actions = 7'b1001100;
                default: begin
                    want_actions = m_wait ? 7'b0110010 : dependent ? 7'b0110100 : 7'b0000000;
                    want_hold = m_wait;
                end
            endcase
            #1;
            checks = checks + 1;
            if ((actions !== want_actions) || (idex_stall !== want_hold) || (md_cancel !== want_cancel)) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL priority flags=%b dependency=%b got=%b expected=%b",
                             flags, dependent, actions, want_actions);
            end
        end
    endtask

    initial begin
        checks = 0;
        failures = 0;
        md_wait = 0;
        {rst, completed, mem_complete, completion_pending, ex_halt, ex_redirect_req} = 0;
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

        for (requests = 0; requests < 64; requests = requests + 1)
            for (dependency = 0; dependency < 2; dependency = dependency + 1)
                for (md_waiting = 0; md_waiting < 2; md_waiting = md_waiting + 1)
                    check_control(requests[5:0], dependency[0], md_waiting[0]);

        $display("HAZARD_RESULT CHECKS=%0d PASS=%0d FAIL=%0d", checks, checks-failures, failures);
        if (failures != 0 || checks != 2097424)
            $fatal(1, "FAIL hazard checks incomplete or mismatched");
        $finish;
    end
endmodule
