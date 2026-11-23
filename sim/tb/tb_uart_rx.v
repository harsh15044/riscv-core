`timescale 1ns/1ps
`default_nettype none

module tb_uart_rx;
    parameter integer CLOCK_RATE = 50000000;
    parameter integer BAUD = 115200;
    localparam integer BIT_CLOCKS = (CLOCK_RATE + BAUD/2) / BAUD;
    reg clk = 0, rst = 1, rx = 1;
    wire [7:0] data;
    wire valid, framing_error;
    reg [7:0] expected [0:511];
    integer sent = 0, got = 0, errors = 0, checks = 0, n;
    reg valid_before = 0, error_before = 0;
    always #10 clk = !clk;
    uart_rx #(.CLK_FREQ(CLOCK_RATE), .BAUD(BAUD)) dut (
        .clk(clk), .rst(rst), .rx(rx), .data(data), .valid(valid), .framing_error(framing_error)
    );
    task check;
        input condition;
        input [511:0] message;
        begin
            checks = checks + 1;
            if (condition !== 1'b1) begin
                $display("FAIL uart_rx %0s", message);
                $finish_and_return(1);
            end
        end
    endtask
    always @(negedge clk) begin
        if (!rst) begin
            check(!(valid && valid_before), "valid lasted more than one clock");
            check(!(framing_error && error_before), "error lasted more than one clock");
            if (valid) begin
                check(got < sent, "unexpected received byte");
                check(data === expected[got], "wrong received byte");
                got = got + 1;
            end
            if (framing_error) errors = errors + 1;
        end
        valid_before = valid;
        error_before = framing_error;
    end
    task bit_value;
        input value;
        input integer duration;
        begin
            @(negedge clk); #1; rx = value;
            repeat (duration-1) @(negedge clk);
        end
    endtask
    task byte_value;
        input [7:0] value;
        input integer delta;
        integer bit_id;
        begin
            expected[sent] = value;
            sent = sent + 1;
            bit_value(0, BIT_CLOCKS + delta);
            for (bit_id = 0; bit_id < 8; bit_id = bit_id + 1)
                bit_value(value[bit_id], BIT_CLOCKS + delta);
            bit_value(1, BIT_CLOCKS + delta);
        end
    endtask
    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        repeat (4) @(negedge clk);
        //all byte values, sent back-to-back; no transmitter RTL is used to generate them.
        for (n = 0; n < 256; n = n + 1) byte_value(n[7:0], 0);
        if (BIT_CLOCKS > 100) begin
            byte_value(8'h55, BIT_CLOCKS/50);
            byte_value(8'haa, -BIT_CLOCKS/50);
        end
        repeat (BIT_CLOCKS*2) @(negedge clk);
        check(got == sent, "missing byte");
        check(errors == 0, "error on valid frames");
        //a false start is ignored; a held-low break reports once and waits for idle.
        bit_value(0, BIT_CLOCKS/4);
        bit_value(1, BIT_CLOCKS*2);
        check(got == sent && errors == 0, "short start pulse accepted");
        bit_value(0, BIT_CLOCKS*25);
        bit_value(1, BIT_CLOCKS*2);
        check(errors == 1, "break did not produce exactly one framing error");
        byte_value(8'h96, 0);
        repeat (BIT_CLOCKS*2) @(negedge clk);
        check(got == sent && errors == 1, "receiver did not recover after break");
        bit_value(0, BIT_CLOCKS*3);
        @(negedge clk); #1; rst = 1; rx = 1;
        repeat (4) @(negedge clk);
        #1; rst = 0;
        repeat (BIT_CLOCKS*2) @(negedge clk);
        check(got == sent && errors == 1 && !valid, "reset emitted a stale byte");
        byte_value(8'h37, 0);
        repeat (BIT_CLOCKS*2) @(negedge clk);
        check(got == sent, "receiver did not restart after reset");
        $display("UART_RX_PASS CLOCKS=%0d BYTES=%0d ERRORS=%0d CHECKS=%0d", BIT_CLOCKS, got, errors, checks);
        $finish;
    end
    initial begin
        #100000000;
        $display("FAIL uart_rx timeout");
        $finish_and_return(1);
    end
endmodule
