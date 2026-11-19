`timescale 1ns/1ps
`default_nettype none

module tb_muldiv;
    parameter integer XLEN = 32;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst = 1, cancel = 0, start = 0, is_word = 0;
    reg [2:0] funct3 = 0;
    reg [XLEN-1:0] a = 0, b = 0;
    wire busy, done;
    wire [XLEN-1:0] result;
    integer vectors, handshakes, expected_count, fd, fields, word_flag, latency;
    integer op, w, mode, cut_case, cut;
    reg [2:0] input_op;
    reg [XLEN-1:0] input_a, input_b, expected;
    reg [8*1024-1:0] case_file;

    muldiv #(.XLEN(XLEN)) dut (
        .clk(clk), .rst(rst), .cancel(cancel), .start(start), .funct3(funct3),
        .is_word(is_word), .a(a), .b(b), .busy(busy), .done(done), .result(result)
    );

    task fail;
        input [8*100-1:0] message;
        begin
            $display("FAIL MULDIV XLEN=%0d VECTOR=%0d %0s", XLEN, vectors, message);
            $fatal(1, "FAIL multiply/divide check");
        end
    endtask

    //direct Verilog arithmetic cross-checks the Python fixture oracle, independently of the DUT FSM.
    function [XLEN-1:0] reference_model;
        input [XLEN-1:0] left, right;
        input [2:0] operation;
        input word_mode;
        reg [XLEN-1:0] ua, ub, value, minimum;
        reg [2*XLEN-1:0] full_product;
        begin
            ua = left;
            ub = right;
            minimum = {1'b1, {(XLEN-1){1'b0}}};
            if ((XLEN == 64) && word_mode) begin
                ua = {{(XLEN-32){((operation == 3'd4) || (operation == 3'd6)) && left[31]}}, left[31:0]};
                ub = {{(XLEN-32){((operation == 3'd4) || (operation == 3'd6)) && right[31]}}, right[31:0]};
                minimum = {{(XLEN-32){1'b1}}, 32'h80000000};
            end
            full_product = {2*XLEN{1'b0}};
            value = {XLEN{1'b0}};
            case (operation)
                3'd0: begin full_product = ua * ub; value = full_product[XLEN-1:0]; end
                3'd1: begin full_product = $signed(ua) * $signed(ub); value = full_product[2*XLEN-1:XLEN]; end
                3'd2: begin
                    full_product = $signed({ua[XLEN-1], ua}) * $signed({1'b0, ub});
                    value = full_product[2*XLEN-1:XLEN];
                end
                3'd3: begin full_product = ua * ub; value = full_product[2*XLEN-1:XLEN]; end
                3'd4: begin
                    if (ub == 0) value = {XLEN{1'b1}};
                    else if ((ua == minimum) && (ub == {XLEN{1'b1}})) value = minimum;
                    else value = $signed(ua) / $signed(ub);
                end
                3'd5: value = (ub == 0) ? {XLEN{1'b1}} : ua / ub;
                3'd6: begin
                    if (ub == 0) value = ua;
                    else if ((ua == minimum) && (ub == {XLEN{1'b1}})) value = 0;
                    else value = $signed(ua) % $signed(ub);
                end
                3'd7: value = (ub == 0) ? ua : ua % ub;
                default: value = {XLEN{1'b0}};
            endcase
            reference_model = value;
            if ((XLEN == 64) && word_mode)
                reference_model = {{(XLEN-32){value[31]}}, value[31:0]};
        end
    endfunction

    task execute_case;
        input [2:0] operation;
        input word_mode;
        input [XLEN-1:0] left, right, want;
        input integer want_cycles;
        integer cycles;
        begin
            @(negedge clk);
            a = left; b = right; funct3 = operation; is_word = word_mode; start = 1;
            @(posedge clk); #1;
            cycles = 0;
            while (done !== 1'b1) begin
                if ((done !== 1'b0) || (busy !== 1'b1)) fail("unknown/incorrect busy or done");
                if (cycles > XLEN + 3) fail("operation timeout");
                @(negedge clk);
                //new inputs and starts while busy must not alter the captured operation.
                a = ~a; b = b + 1; funct3 = funct3 ^ 3'b111; is_word = !is_word;
                start = 1;
                @(posedge clk); #1;
                cycles = cycles + 1;
            end
            if ((result !== want) || (busy !== 1'b0) || cycles != want_cycles) begin
                $display("op=%0d word=%b a=%h b=%h got=%h expected=%h cycles=%0d expected_cycles=%0d",
                         operation, word_mode, left, right, result, want, cycles, want_cycles);
                fail("wrong result or latency");
            end
            @(negedge clk); start = 0;
            @(posedge clk); #1;
            if ((done !== 0) || (busy !== 0) || (result !== want)) fail("done did not pulse or result changed in idle");
            vectors = vectors + 1;
        end
    endtask

    task interrupt_case;
        input [2:0] operation;
        input word_mode, reset_mode;
        input integer cycles_before;
        integer n;
        reg old_busy, old_done;
        reg [XLEN-1:0] old_result;
        begin
            @(negedge clk);
            a = {XLEN{1'b1}} - 16; b = 3; funct3 = operation; is_word = word_mode; start = 1;
            @(posedge clk); #1;
            @(negedge clk); start = 0;
            for (n = 0; n < cycles_before; n = n + 1) begin @(posedge clk); #1; end
            @(negedge clk);
            old_busy = busy; old_done = done; old_result = result;
            rst = reset_mode; cancel = !reset_mode; start = 1;
            #1;
            if ((busy !== old_busy) || (done !== old_done) || (result !== old_result))
                fail("reset/cancel changed state before clock edge");
            @(posedge clk); #1;
            if ((busy !== 0) || (done !== 0) || (result !== 0)) fail("reset/cancel did not win over start/work");
            @(negedge clk); rst = 0; cancel = 0; start = 0;
            repeat (XLEN + 4) begin
                @(posedge clk); #1;
                if ((busy !== 0) || (done !== 0) || (result !== 0)) fail("cancelled operation reappeared");
            end
            //a fresh operation must work after every interruption.
            @(negedge clk); a = 7; b = 3; funct3 = 0; is_word = 0; start = 1;
            @(posedge clk); #1;
            @(negedge clk); start = 0;
            repeat (2) begin @(posedge clk); #1; end
            if ((result !== 21) || (busy !== 0) || (done !== 1)) fail("failed to restart after reset/cancel");
            @(posedge clk); #1;
            if (done !== 0) fail("restart done was not a pulse");
            handshakes = handshakes + 1;
        end
    endtask

    initial begin
        vectors = 0; handshakes = 0; expected_count = 0;
        if (!$value$plusargs("CASES=%s", case_file) || !$value$plusargs("COUNT=%d", expected_count) || expected_count < 1)
            fail("missing case file/count");
        fd = $fopen(case_file, "r");
        if (fd == 0) fail("cannot open cases");
        repeat (2) @(negedge clk);
        if ((busy !== 0) || (done !== 0) || (result !== 0)) fail("initial reset failed");
        rst = 0;
        begin : read_cases
            forever begin
                fields = $fscanf(fd, "%h %d %h %h %h %d\n", input_op, word_flag, input_a, input_b, expected, latency);
                if (fields == -1) disable read_cases;
                if (fields != 6) fail("malformed case");
                if (reference_model(input_a, input_b, input_op, word_flag[0]) !== expected)
                    fail("Python and Verilog reference results disagree");
                execute_case(input_op, word_flag[0], input_a, input_b, expected, latency);
            end
        end
        $fclose(fd);
        for (w = 0; w < ((XLEN == 64) ? 2 : 1); w = w + 1)
            for (op = 0; op < 8; op = op + 1)
                if (w == 0 || op == 0 || op >= 4)
                    for (mode = 0; mode < 2; mode = mode + 1)
                        for (cut_case = 0; cut_case < 4; cut_case = cut_case + 1) begin
                            cut = cut_case == 3 ? (w == 1 ? 32 : XLEN) : cut_case;
                            interrupt_case(op[2:0], w[0], mode[0], cut);
                        end
        if (vectors != expected_count || handshakes != ((XLEN == 64) ? 104 : 64)) fail("incomplete coverage");
        $display("MULDIV_RESULT VECTORS=%0d HANDSHAKES=%0d FAIL=0", vectors, handshakes);
        $finish;
    end
endmodule
