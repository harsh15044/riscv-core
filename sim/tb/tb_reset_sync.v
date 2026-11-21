`timescale 1ns/1ps
`default_nettype none

module tb_reset_sync;
    reg clk = 1'b0;
    reg clock_enabled = 1'b1;
    reg reset_req = 1'b0;
    wire rst;
    integer checks = 0;
    integer phase;

    reset_sync dut (.clk(clk), .reset_req(reset_req), .rst(rst));
    always #10 if (clock_enabled) clk = !clk;

    task check;
        input condition;
        input [511:0] message;
        begin
            checks = checks + 1;
            if (condition !== 1'b1) begin
                $display("FAIL reset_sync %0s", message);
                $finish;
            end
        end
    endtask

    task check_release;
        begin
            @(posedge clk); #0.001;
            check(rst === 1'b1, "reset released before the second edge");
            @(posedge clk); #0.001;
            check(rst === 1'b0, "reset did not release on the second edge");
        end
    endtask

    initial begin
        #0.001;
        check(rst === 1'b1, "startup reset is not asserted");
        check_release;

        //short pulses at different positions in a cycle must all restart the release delay.
        for (phase = 0; phase < 20; phase = phase + 1) begin
            @(negedge clk); #(phase + 0.25);
            reset_req = 1'b1;
            #0.001;
            check(rst === 1'b1, "assertion waited for a clock edge");
            #0.5;
            reset_req = 1'b0;
            check_release;
        end

        @(negedge clk); #1;
        reset_req = 1'b1;
        repeat (4) begin
            @(posedge clk); #0.001;
            check(rst === 1'b1, "held request did not hold reset");
        end
        @(negedge clk); #1;
        reset_req = 1'b0;
        @(posedge clk); #0.001;
        check(rst === 1'b1, "first release edge");
        #1 reset_req = 1'b1;
        #0.001;
        check(rst === 1'b1, "reassertion during release");
        #1 reset_req = 1'b0;
        check_release;

        //reset must assert even if the CPU clock has stopped.
        @(negedge clk); #1;
        clock_enabled = 1'b0;
        reset_req = 1'b1;
        #0.001;
        check(rst === 1'b1, "stopped-clock assertion");
        #1 reset_req = 1'b0;
        #100;
        check(rst === 1'b1, "stopped clock released reset");
        clock_enabled = 1'b1;
        check_release;

        $display("RESET_SYNC_RESULT CHECKS=%0d PASS=%0d FAIL=0", checks, checks);
        $finish;
    end

    initial begin
        #10000;
        $display("FAIL reset_sync timeout");
        $finish;
    end
endmodule
