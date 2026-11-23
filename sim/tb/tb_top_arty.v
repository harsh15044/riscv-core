`timescale 1ns/1ps
`default_nettype none

module tb_top_arty;
    parameter integer XLEN = 32;
    parameter integer M_EXT = 1;
    reg CLK100MHZ = 1'b0;
    reg btn_reset = 1'b0;
    reg [3:0] sw = 4'ha;
    wire [3:0] led;
    wire uart_rxd_out, led0_r, led0_g, led0_b;
    integer checks = 0;
    integer run_id, cycles, uart_count, drain_cycles;
    integer reason = 1, status = 1, illegal = 0, access = 0, colour = 2;
    integer interrupt_run = 0;
    integer ram_before;
    reg [7:0] received;
    reg [1:0] colours;
    reg monitor = 1'b0;
    reg receiving = 1'b0;
    time last_clock = 0;
    integer bit_index;

    top_arty #(
        .XLEN(XLEN), .M_EXT(M_EXT),
        .IMEM_INIT("build/arty/imem.mem"), .DMEM_INIT("build/arty/dmem.mem")
    ) dut (
        .CLK100MHZ(CLK100MHZ), .btn_reset(btn_reset), .sw(sw), .uart_txd_in(1'b1), .led(led),
        .uart_rxd_out(uart_rxd_out), .led0_r(led0_r), .led0_g(led0_g), .led0_b(led0_b)
    );

    always #5 CLK100MHZ = !CLK100MHZ;

    task check;
        input condition;
        input [767:0] message;
        begin
            checks = checks + 1;
            if (condition !== 1'b1) begin
                $display("FAIL top_arty RUN=%0d %0s", run_id, message);
                $finish;
            end
        end
    endtask

    //decode the physical TX output using time, independently of the transmitter state.
    always @(negedge uart_rxd_out) begin
        if (monitor && !receiving && !dut.rst) begin
            receiving = 1'b1;
            #(434 * 20 / 2);
            check(uart_rxd_out === 1'b0, "UART start bit");
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                #(434 * 20);
                received[bit_index] = uart_rxd_out;
            end
            #(434 * 20);
            check(uart_rxd_out === 1'b1, "UART stop bit");
            check(received === ((uart_count == 0) ? 8'h41 : 8'h42), "wrong/duplicate UART byte");
            check(uart_count < 2, "extra UART byte");
            uart_count = uart_count + 1;
            receiving = 1'b0;
        end
    end

    //the PLL stand-in must still be wired through both real BUFG instances.
    always @(negedge dut.clk50) begin
        if (last_clock != 0)
            check(($time - last_clock) == 20, "modelled CPU clock is not 50 MHz");
        last_clock = $time;
        check(dut.clock_unit.feedback === dut.clock_unit.feedback_raw, "PLL feedback buffer");
        if (monitor && !dut.rst) begin
            if (!dut.finished)
                check({led0_r, led0_g} === 2'b00, "result LED before completion/UART drain");
            if (dut.system.uart_busy)
                check(!dut.finished, "UART drain was skipped");
        end
    end

    task release_reset;
        begin
            @(negedge dut.clk50); #2;
            btn_reset = 1'b0;
            @(posedge dut.clk50); #0.001;
            check(dut.rst === 1'b1, "button release skipped first reset edge");
            @(posedge dut.clk50); #0.001;
            check(dut.rst === 1'b0, "button release did not finish on second edge");
        end
    endtask

    task press_reset;
        begin
            @(negedge dut.clk50); #2;
            btn_reset = 1'b1;
            #0.001;
            check(dut.rst === 1'b1, "button did not assert reset immediately");
            check({led0_r, led0_g, led0_b} === 3'b000, "RGB not cleared in reset");
            repeat (3) @(posedge dut.clk50);
            #0.001;
            check(!dut.completed && !dut.uart_busy && (led == 0) && uart_rxd_out,
                  "CPU/peripheral state did not reset");
        end
    endtask

    initial begin
        if ($value$plusargs("REASON=%d", reason)) begin end
        if ($value$plusargs("STATUS=%d", status)) begin end
        if ($value$plusargs("ILLEGAL=%d", illegal)) begin end
        if ($value$plusargs("ACCESS=%d", access)) begin end
        if ($value$plusargs("COLOUR=%d", colour)) begin end
        if ($value$plusargs("INTERRUPT=%d", interrupt_run)) begin end
        colours = colour[1:0];
        run_id = 0;
        #0.001;
        check(dut.rst === 1'b1, "startup reset missing with button released");
        repeat (3) begin
            @(negedge dut.clk50);
            check(!dut.locked && dut.rst, "CPU not held before PLL lock");
        end
        wait (dut.locked);
        @(posedge dut.clk50); #0.001;
        check(dut.rst, "lock skipped first release edge");
        @(posedge dut.clk50); #0.001;
        check(!dut.rst, "clock lock did not release reset");

        //exercise the heartbeat rollover without simulating 2^25 idle cycles.
        @(negedge dut.clk50);
        dut.heartbeat = 26'h1ffffff;
        @(posedge dut.clk50); #0.001;
        check(led0_b, "blue heartbeat did not rise on counter rollover");

        if (interrupt_run != 0) begin
            if (interrupt_run == 1)
                wait (dut.uart_busy);
            else
                wait (dut.system.gen_pipe.cpu.md_busy);
            press_reset;
        end else begin
            press_reset;
        end

        //two full runs with no memory reload; the first RAM word increments each time.
        for (run_id = 1; run_id <= 2; run_id = run_id + 1) begin
            ram_before = dut.system.data_mem.mem[0][31:0];
            uart_count = 0;
            receiving = 1'b0;
            monitor = 1'b1;
            release_reset;
            cycles = 0;
            while (!dut.completed && (cycles < 20000)) begin
                @(negedge dut.clk50);
                cycles = cycles + 1;
            end
            check(dut.completed, "program timeout");
            check(dut.completion_reason === reason[1:0], "wrong completion reason");
            check(dut.completion_status === status[31:0], "wrong completion status");
            check(dut.illegal_seen === illegal[0], "wrong illegal diagnostic");
            check(dut.access_error === access[0], "wrong access diagnostic");
            check(dut.uart_busy, "fixture did not complete during the final UART byte");
            check(led === sw, "switch value did not reach program-controlled LEDs");
            check(dut.system.data_mem.mem[0][31:0] === (ram_before + 32'd1),
                  "RAM was reloaded or program did not update retained RAM");
            check(dut.system.data_mem.mem[8 / (XLEN / 8)][31:0] === 32'd65,
                  "base/M calculation did not reach RAM");
            drain_cycles = 0;
            while ((dut.uart_busy || receiving) && (drain_cycles < 5000)) begin
                @(negedge dut.clk50);
                drain_cycles = drain_cycles + 1;
            end
            check(!dut.uart_busy && !receiving, "UART drain timeout");
            #0.001;
            check(uart_count == 2, "missing UART bytes");
            check({led0_r, led0_g} === colours, "wrong final RGB indication");
            check(!led0_b, "blue heartbeat continued after completion");
            repeat (20) @(negedge dut.clk50);
            check(uart_count == 2 && (led === sw), "side effect after completion");
            monitor = 1'b0;
            press_reset;
            sw = 4'h5;
        end

        //loss of PLL lock asserts reset even between CPU clock edges.
        release_reset;
        @(negedge dut.clk50); #2;
        force dut.clock_unit.pll.LOCKED = 1'b0;
        #0.001;
        check(dut.rst, "loss of lock did not assert reset");
        repeat (3) @(posedge dut.clk50);
        #0.001;
        check(!dut.completed && (led == 0), "loss of lock did not reset the system");
        @(negedge dut.clk50); #2;
        release dut.clock_unit.pll.LOCKED;
        wait (dut.locked);
        @(posedge dut.clk50); #0.001;
        check(dut.rst, "relock skipped first reset release edge");
        @(posedge dut.clk50); #0.001;
        check(!dut.rst, "relock did not release reset");

        $display("ARTY_RESULT XLEN=%0d M_EXT=%0d RUNS=2 UART=4 CHECKS=%0d FAIL=0", XLEN, M_EXT, checks);
        $finish;
    end

    initial begin
        #2000000;
        $display("FAIL top_arty simulation timeout");
        $finish;
    end
endmodule
