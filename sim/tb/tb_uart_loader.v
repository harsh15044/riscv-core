`timescale 1ns/1ps
`default_nettype none

module tb_uart_loader;
    parameter integer XLEN = 32;
    parameter integer M_EXT = 1;
    parameter [XLEN-1:0] IMEM_BASE = 0;
    parameter [XLEN-1:0] DMEM_BASE = 'h10000;
    localparam integer IBYTES = 512, DBYTES = 64;
    reg clk = 0, rst = 1, button = 0, load_mode = 0;
    reg [7:0] rx_data = 0;
    reg rx_valid = 0, rx_error = 0, tx_busy = 0, refuse = 0;
    wire [7:0] tx_data, mem_data;
    wire tx_start, hold_cpu, image_valid, mem_we, mem_accept, soc_accept;
    wire [XLEN-1:0] mem_addr;
    wire [3:0] leds;
    wire uart, uart_busy, completed, illegal_seen, access_error;
    wire [1:0] reason;
    wire [31:0] status;
    reg [7:0] expected [0:32767];
    integer descriptor, expected_file, scan, action, count, limit;
    integer checks = 0, writes = 0, replies = 0, tx_count = 0, runs = 0;
    integer expected_count = 0;
    integer uart_count = 0, uart_bit;
    reg [7:0] uart_byte = 0;
    reg [63:0] value;
    reg [1023:0] commands_path, expected_path;
    reg [7:0] byte_read;
    always #10 clk = !clk;

    uart_loader #(.XLEN(XLEN), .M_EXT(M_EXT), .CLK_FREQ(40000),
        .IMEM_BASE(IMEM_BASE), .IMEM_BYTES(IBYTES), .DMEM_BASE(DMEM_BASE), .DMEM_BYTES(DBYTES)) loader (
        .clk(clk), .rst(rst), .load_mode(load_mode), .rx_data(rx_data), .rx_valid(rx_valid),
        .rx_error(rx_error), .tx_busy(tx_busy), .mem_accept(mem_accept), .tx_data(tx_data),
        .tx_start(tx_start), .cpu_hold(hold_cpu), .image_valid(image_valid),
        .mem_we(mem_we), .mem_addr(mem_addr), .mem_data(mem_data)
    );
    assign mem_accept = soc_accept && !refuse;
    soc_top #(.XLEN(XLEN), .M_EXT(M_EXT), .PIPELINED(1), .LOADER_EN(1),
        .IMEM_BASE(IMEM_BASE), .RESET_PC(IMEM_BASE), .DMEM_BASE(DMEM_BASE),
        .IMEM_BYTES(IBYTES), .DMEM_BYTES(DBYTES), .CLK_FREQ(16), .BAUD(1)) system (
        .clk(clk), .rst(rst || button), .switches(4'd3), .leds(leds), .uart_tx(uart),
        .uart_busy(uart_busy), .completed(completed), .completion_reason(reason),
        .completion_status(status), .illegal_seen(illegal_seen), .access_error(access_error),
        .loader_active(hold_cpu), .loader_we(mem_we && !refuse),
        .loader_addr(mem_addr), .loader_data(mem_data), .loader_accept(soc_accept)
    );
    task check;
        input condition;
        input [767:0] message;
        begin
            checks = checks + 1;
            if (condition !== 1'b1) begin
                $display("FAIL uart_loader action=%0d writes=%0d replies=%0d %0s", action, writes, replies, message);
                $finish_and_return(1);
            end
        end
    endtask
    //Responses are checked byte-for-byte against Python's independently framed expectations.
    always @(posedge clk) begin
        if (rst) begin tx_busy <= 0; tx_count <= 0; end
        else begin
            if (tx_start) begin
                check(!tx_busy, "start while response transmitter busy");
                check(replies < expected_count && tx_data === expected[replies], "wrong response byte or CRC");
                replies = replies + 1;
                tx_busy <= 1;
                tx_count <= 2;
            end else if (tx_busy) begin
                if (tx_count == 0) tx_busy <= 0;
                else tx_count <= tx_count - 1;
            end
            if (mem_we && mem_accept) writes = writes + 1;
            if (hold_cpu) begin
                check(!system.dmem_valid, "CPU requested a memory effect during upload");
                check(!system.gen_pipe.cpu.wb_reg_write, "CPU wrote a register during upload");
            end
        end
    end
    //Decode application UART bits independently of its internal shift register.
    always @(negedge uart) begin
        if (!rst && !button && !hold_cpu) begin
            repeat (8) @(negedge clk);
            check(uart === 1'b0, "application UART start");
            for (uart_bit = 0; uart_bit < 8; uart_bit = uart_bit + 1) begin
                repeat (16) @(negedge clk);
                uart_byte[uart_bit] = uart;
            end
            repeat (16) @(negedge clk);
            check(uart === 1'b1, "application UART stop");
            uart_count = uart_count + 1;
        end
    end
    initial begin
        if (!$value$plusargs("COMMANDS=%s", commands_path) ||
            !$value$plusargs("EXPECTED=%s", expected_path) ||
            !$value$plusargs("REPLIES=%d", expected_count)) begin
            $display("FAIL uart_loader missing fixture paths"); $finish_and_return(1);
        end
        expected_file = $fopen(expected_path, "r");
        check(expected_file != 0, "expected reply file missing");
        for (count = 0; count < expected_count; count = count + 1) begin
            scan = $fscanf(expected_file, "%h\n", expected[count]);
            check(scan == 1, "truncated reply fixture");
        end
        $fclose(expected_file);
        descriptor = $fopen(commands_path, "r");
        check(descriptor != 0, "command file missing");
        repeat (4) @(negedge clk);
        rst = 0;
        while (!$feof(descriptor)) begin
            scan = $fscanf(descriptor, "%h %h %h\n", action, value, count);
            check(scan == 3, "malformed command fixture");
            @(negedge clk); #1;
            case (action)
                0: begin rx_data = value[7:0]; rx_valid = 1; @(negedge clk); #1; rx_valid = 0; end
                1: repeat (count) @(negedge clk);
                2: begin load_mode = value[0]; repeat (3) @(negedge clk); end
                3: begin
                    limit = 0;
                    while (replies < count && limit < 2000) begin @(negedge clk); limit = limit + 1; end
                    check(replies == count, "reply missing");
                    repeat (12) @(negedge clk);
                end
                4: check(writes == count, "incorrect write count; duplicate or unverified packet committed");
                5: check(hold_cpu === value[0], "wrong CPU hold state");
                6: begin
                    limit = 0;
                    while ((!completed || uart_busy) && limit < 10000) begin @(negedge clk); limit = limit + 1; end
                    check(completed && status == 1 && reason == 1, "uploaded program did not PASS");
                    check(!illegal_seen && !access_error && leds == value[3:0], "wrong program state or diagnostics");
                    check(uart_count == runs+1 && uart_byte == value[15:8], "missing, wrong or repeated program UART byte");
                    runs = runs + 1;
                end
                7: begin button = 1; repeat (4) @(negedge clk); #1; button = 0; end
                8: begin
                    if ((value >= IMEM_BASE) && (value < {1'b0, IMEM_BASE} + IBYTES))
                        byte_read = system.instruction_mem.mem[(value-IMEM_BASE)/4] >> (8*((value-IMEM_BASE)%4));
                    else
                        byte_read = system.data_mem.mem[(value-DMEM_BASE)/(XLEN/8)] >> (8*((value-DMEM_BASE)%(XLEN/8)));
                    check(byte_read === count[7:0], "wrong loaded or retained memory byte");
                end
                9: begin rx_error = 1; @(negedge clk); #1; rx_error = 0; end
                10: refuse = value[0];
                11: begin rst = 1; repeat (4) @(negedge clk); #1; rst = 0; repeat (4) @(negedge clk); end
                default: begin $display("FAIL uart_loader unknown action"); $finish_and_return(1); end
            endcase
        end
        $fclose(descriptor);
        check(replies == expected_count && runs == 3, "incomplete fixture or application runs");
        $display("UART_LOADER_PASS XLEN=%0d M=%0d CHECKS=%0d WRITES=%0d REPLIES=%0d RUNS=%0d", XLEN, M_EXT, checks, writes, replies, runs);
        $finish;
    end
    initial begin
        #100000000;
        $display("FAIL uart_loader timeout");
        $finish_and_return(1);
    end
endmodule
