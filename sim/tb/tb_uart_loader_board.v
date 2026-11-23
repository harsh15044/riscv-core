`timescale 1ns/1ps
`default_nettype none

module tb_uart_loader_board;
    parameter integer XLEN = 64;
    parameter integer M_EXT = 1;
    parameter integer FAST = 1;
    localparam integer BIT_CLOCKS = FAST ? 16 : 434;
    reg CLK100MHZ = 0, button = 0, rx = 1;
    reg [3:0] sw = 0;
    wire [3:0] leds;
    wire tx, red, green, blue;
    reg [7:0] expected [0:16383];
    reg [7:0] received;
    reg [63:0] value;
    reg [1023:0] command_path, reply_path;
    integer fd, ef, scan, action, count, n, bit_id, limit, expected_count, expected_runs;
    integer checks = 0, replies = 0, writes = 0, runs = 0;
    reg [7:0] byte_read;
    always #5 CLK100MHZ = !CLK100MHZ;
    top_arty #(.XLEN(XLEN), .M_EXT(M_EXT), .LOADER_EN(1), .IMEM_INIT(""), .DMEM_INIT("")) dut (
        .CLK100MHZ(CLK100MHZ), .btn_reset(button), .sw(sw), .uart_txd_in(rx),
        .led(leds), .uart_rxd_out(tx), .led0_r(red), .led0_g(green), .led0_b(blue)
    );
    //Only serial divisors are accelerated for full-image simulation. The CPU clock remains 50MHz.
    defparam dut.gen_loader.receiver.BAUD = FAST ? 3125000 : 115200;
    defparam dut.gen_loader.response_uart.BAUD = FAST ? 3125000 : 115200;
    defparam dut.system.io.uart.BAUD = FAST ? 3125000 : 115200;
    task check;
        input condition;
        input [767:0] message;
        begin
            checks = checks + 1;
            if (condition !== 1'b1) begin
                $display("FAIL uart_board action=%0d replies=%0d writes=%0d %0s", action, replies, writes, message);
                $finish_and_return(1);
            end
        end
    endtask
    always @(posedge dut.clk50) begin
        if (dut.loader_we && dut.loader_accept) writes = writes + 1;
        if (!dut.rst && dut.loader_hold) begin
            check(!dut.system.dmem_valid, "CPU memory effect while uploading");
            check(!dut.system.gen_pipe.cpu.wb_reg_write, "CPU register write while uploading");
        end
    end
    //Decode the physical top-level TX pin, including its loader/application mux.
    always @(negedge tx) begin
        if (!dut.rst) begin
            repeat (BIT_CLOCKS/2) @(negedge dut.clk50);
            check(tx === 1'b0, "TX start bit");
            for (bit_id = 0; bit_id < 8; bit_id = bit_id + 1) begin
                repeat (BIT_CLOCKS) @(negedge dut.clk50);
                received[bit_id] = tx;
            end
            repeat (BIT_CLOCKS) @(negedge dut.clk50);
            check(tx === 1'b1, "TX stop bit");
            check(replies < expected_count && received === expected[replies], "wrong physical TX byte or source");
            replies = replies + 1;
        end
    end
    task serial_byte;
        input [7:0] data;
        integer bit_index;
        begin
            @(negedge dut.clk50); #1; rx = 0;
            repeat (BIT_CLOCKS) @(negedge dut.clk50);
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                #1; rx = data[bit_index];
                repeat (BIT_CLOCKS) @(negedge dut.clk50);
            end
            #1; rx = 1;
            repeat (BIT_CLOCKS) @(negedge dut.clk50);
        end
    endtask
    initial begin
        if (!$value$plusargs("COMMANDS=%s", command_path) || !$value$plusargs("EXPECTED=%s", reply_path) ||
            !$value$plusargs("REPLIES=%d", expected_count) || !$value$plusargs("RUNS=%d", expected_runs)) begin
            $display("FAIL uart_board missing fixtures"); $finish_and_return(1);
        end
        ef = $fopen(reply_path, "r");
        check(ef != 0, "reply fixture missing");
        for (n = 0; n < expected_count; n = n + 1) begin
            scan = $fscanf(ef, "%h\n", expected[n]);
            check(scan == 1, "truncated reply fixture");
        end
        $fclose(ef);
        fd = $fopen(command_path, "r");
        check(fd != 0, "command fixture missing");
        repeat (40) @(negedge dut.clk50);
        check(dut.system.io.uart.CYCLES_PER_BIT == BIT_CLOCKS &&
              dut.gen_loader.response_uart.CYCLES_PER_BIT == BIT_CLOCKS,
              "test UART rates disagree");
        check(!dut.rst && dut.loader_hold && !dut.completed, "enabled board did not wait for upload");
        while (!$feof(fd)) begin
            scan = $fscanf(fd, "%h %h %h\n", action, value, count);
            check(scan == 3, "malformed command fixture");
            @(negedge dut.clk50); #1;
            case (action)
                0: serial_byte(value[7:0]);
                1: repeat (count) @(negedge dut.clk50);
                2: begin sw[3] = value[0]; repeat (5) @(negedge dut.clk50); end
                3: begin
                    limit = 0;
                    while (replies < count && limit < 500000) begin @(negedge dut.clk50); limit = limit + 1; end
                    check(replies == count, "physical serial reply missing");
                    repeat (BIT_CLOCKS*2) @(negedge dut.clk50);
                end
                4: check(writes == count, "wrong memory write count");
                5: check(dut.loader_hold === value[0], "wrong load/run state");
                6: begin
                    limit = 0;
                    while (!dut.finished && limit < 10000) begin @(negedge dut.clk50); limit = limit + 1; end
                    check(dut.finished && !red && green && !blue && leds == value[3:0], "wrong application result/RGB");
                    check(!dut.illegal_seen && !dut.access_error && dut.completion_status == 1, "application fault");
                    runs = runs + 1;
                end
                7: begin
                    button = 1;
                    repeat (4) @(negedge dut.clk50);
                    check(dut.gen_loader.image_valid, "BTN0 erased the upload validity");
                    #1; button = 0;
                    repeat (4) @(negedge dut.clk50);
                end
                8: begin
                    if (value < 16384)
                        byte_read = dut.system.instruction_mem.mem[value/4] >> (8*(value%4));
                    else
                        byte_read = dut.system.data_mem.mem[(value-65536)/(XLEN/8)] >> (8*((value-65536)%(XLEN/8)));
                    check(byte_read === count[7:0], "wrong board memory byte");
                end
                default: begin $display("FAIL uart_board action"); $finish_and_return(1); end
            endcase
        end
        $fclose(fd);
        check(runs == expected_runs && replies == expected_count, "incomplete board test");
        $display("UART_BOARD_PASS XLEN=%0d M=%0d FAST=%0d CHECKS=%0d WRITES=%0d BYTES=%0d RUNS=%0d", XLEN, M_EXT, FAST, checks, writes, replies, runs);
        $finish;
    end
    initial begin
        #2000000000;
        $display("FAIL uart_board timeout"); $finish_and_return(1);
    end
endmodule
