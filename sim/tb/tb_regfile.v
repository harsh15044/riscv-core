`timescale 1ns/1ps
`default_nettype none

module tb_regfile;
    parameter integer XLEN = 32;
    localparam [XLEN-1:0] ZERO = {XLEN{1'b0}};
    localparam [XLEN-1:0] ONE = {{(XLEN-1){1'b0}}, 1'b1};
    localparam [XLEN-1:0] ONES = {XLEN{1'b1}};
    localparam integer EXPECTED_CHECKS = 14768 + 186 * XLEN;

    reg clk, rst, we;
    reg [4:0] waddr, raddr1, raddr2;
    reg [XLEN-1:0] wdata;
    wire [XLEN-1:0] rdata1, rdata2;
    reg [XLEN-1:0] expected [0:31];
    reg [31:0] random_state;
    reg [63:0] random_data;
    reg [31:0] controls;
    integer checks, failures, address, bit_index, iteration;

    regfile #(.XLEN(XLEN)) dut (
        .clk(clk), .rst(rst), .we(we), .waddr(waddr), .wdata(wdata),
        .raddr1(raddr1), .raddr2(raddr2), .rdata1(rdata1), .rdata2(rdata2)
    );

    // Only the public read ports are inspected; unknown outputs are failures.
    task check_ports;
        input [255:0] label;
        reg [XLEN-1:0] want1, want2;
        begin
            want1 = (raddr1 == 0) ? ZERO : expected[raddr1];
            want2 = (raddr2 == 0) ? ZERO : expected[raddr2];
            checks = checks + 1;
            if ((rdata1 !== want1) || (rdata2 !== want2)) begin
                if (failures < 10)
                    $display("FAIL %0s check=%0d r1=%0d got=%h want=%h r2=%0d got=%h want=%h",
                             label, checks, raddr1, rdata1, want1, raddr2, rdata2, want2);
                failures = failures + 1;
            end
        end
    endtask

    // Drive on low clock, check old values, then commit the abstract state
    // at the rising edge. Delays allow the DUT's nonblocking writes to settle.
    task cycle;
        input reset_value, write_enable;
        input [4:0] destination;
        input [XLEN-1:0] value;
        input [4:0] source1, source2;
        integer reg_index;
        begin
            rst = reset_value; we = write_enable;
            waddr = destination; wdata = value;
            raddr1 = source1; raddr2 = source2;
            #1;
            check_ports("before rising edge");
            clk = 1;
            if (reset_value)
                for (reg_index = 0; reg_index < 32; reg_index = reg_index + 1)
                    expected[reg_index] = ZERO;
            else if (write_enable && (destination != 0))
                expected[destination] = value;
            #1;
            check_ports("after rising edge");
            clk = 0;
            #1;
            check_ports("after falling edge");
        end
    endtask

    // Exercise every pair of addresses without clock edges. This also checks
    // that reading one port cannot change the value selected by the other.
    task sweep_reads;
        integer source1, source2;
        begin
            for (source1 = 0; source1 < 32; source1 = source1 + 1)
                for (source2 = 0; source2 < 32; source2 = source2 + 1) begin
                    raddr1 = source1[4:0]; raddr2 = source2[4:0];
                    #1;
                    check_ports("all address pairs");
                end
        end
    endtask

    // Explicit xorshift32 state gives the same stream on every simulator.
    task next_random;
        begin
            random_state = random_state ^ (random_state << 13);
            random_state = random_state ^ (random_state >> 17);
            random_state = random_state ^ (random_state << 5);
        end
    endtask

    initial begin
        checks = 0; failures = 0;
        clk = 0; rst = 0; we = 0;
        waddr = 0; wdata = ZERO; raddr1 = 0; raddr2 = 0;
        random_state = 32'h51a7e123;
        for (address = 0; address < 32; address = address + 1)
            expected[address] = ZERO;

        if ((XLEN != 32) && (XLEN != 64)) begin
            $display("FAIL unsupported XLEN=%0d", XLEN);
            $finish_and_return(1);
        end

        // Only x0 is specified before the first reset edge.
        #1;
        check_ports("x0 before reset");
        cycle(1, 1, 31, ONES, 0, 0);
        sweep_reads;

        // Distinct contents expose address aliasing and port swaps.
        for (address = 1; address < 32; address = address + 1)
            cycle(0, 1, address[4:0], ONES ^ (ONE << address),
                  address[4:0], address[4:0]);
        sweep_reads;

        for (address = 0; address < 32; address = address + 1)
            cycle(0, 1, 0, ONES, 0, address[4:0]);
        for (address = 1; address < 32; address = address + 1)
            cycle(0, 0, address[4:0], ZERO, address[4:0], 0);
        for (address = 1; address < 32; address = address + 1)
            cycle(0, 1, address[4:0], ONE << address, address[4:0], 31);
        sweep_reads;

        // Every data bit at every writable address, walking ones and zeros.
        for (address = 1; address < 32; address = address + 1)
            for (bit_index = 0; bit_index < XLEN; bit_index = bit_index + 1) begin
                cycle(0, 1, address[4:0], ONE << bit_index,
                      address[4:0], address[4:0]);
                cycle(0, 1, address[4:0], ~(ONE << bit_index),
                      address[4:0], 0);
            end
        sweep_reads;

        // Reset must wait for the rising edge and beat a simultaneous write.
        cycle(1, 1, 31, ONES, 31, 1);
        sweep_reads;
        for (address = 0; address < 32; address = address + 1)
            cycle(1, address[0], address[4:0], ONES, address[4:0], 31);
        for (address = 1; address < 32; address = address + 1)
            cycle(0, 1, address[4:0], ONES ^ (ONE << address), address[4:0], 0);

        // A reset pulse wholly between edges must preserve all storage.
        rst = 1;
        #1;
        check_ports("reset pulse asserted");
        rst = 0;
        #1;
        check_ports("reset pulse deasserted");
        sweep_reads;

        // Mixed writes, disabled writes, resets and unrelated read addresses.
        for (iteration = 0; iteration < 2000; iteration = iteration + 1) begin
            next_random; controls = random_state;
            next_random; random_data[63:32] = random_state;
            next_random; random_data[31:0] = random_state;
            cycle(controls[23:16] == 0, controls[15], controls[4:0],
                  random_data[XLEN-1:0], controls[9:5], controls[14:10]);
        end
        sweep_reads;
        cycle(1, 0, 1, ONES, 1, 31);
        sweep_reads;

        if (checks != EXPECTED_CHECKS) begin
            $display("FAIL incomplete coverage: expected=%0d actual=%0d", EXPECTED_CHECKS, checks);
            failures = failures + 1;
        end
        $display("REGFILE_RESULT XLEN=%0d CHECKS=%0d PASS=%0d FAIL=%0d",
                 XLEN, checks, checks-failures, failures);
        if (failures != 0)
            $finish_and_return(1);
        $finish;
    end
endmodule
