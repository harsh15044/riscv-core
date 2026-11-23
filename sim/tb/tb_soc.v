`timescale 1ns/1ps
`default_nettype none

// Image-driven simulation of the synthesizable SoC. Report lines match tb_cpu, but UART bytes
// are decoded from the serial line and every device is the real RTL.
module tb_soc;
    parameter integer XLEN = 32;
    parameter integer PIPELINED = 0;
    parameter integer M_EXT = 0;
    parameter [XLEN-1:0] IMEM_BASE = 0;
    parameter [XLEN-1:0] DMEM_BASE = 'h10000;
    parameter [XLEN-1:0] MMIO_BASE = 'h10000000;
    parameter [XLEN-1:0] RESET_PC = IMEM_BASE;
    parameter integer IMEM_BYTES = 16384;
    parameter integer DMEM_BYTES = 16384;
    parameter IMEM_INIT = "";             // non-empty: images come from the SoC parameters
    parameter DMEM_INIT = "";
    parameter integer CYCLES_PER_BIT = 4; // UART bit time in clock cycles (BAUD = 1)
    localparam integer B = XLEN / 8;
    localparam integer IWORDS = IMEM_BYTES / 4;
    localparam integer DWORDS = DMEM_BYTES / B;
    localparam integer N = CYCLES_PER_BIT;
    localparam integer FRAME = 10 * N;

    reg clk = 0;
    reg rst = 1;
    reg [3:0] switches = 4'd0;
    always #5 clk = ~clk;

    wire [3:0] leds;
    wire uart_tx, uart_busy, completed, illegal_seen, access_error;
    wire [1:0] completion_reason;
    wire [31:0] completion_status;

    soc_top #(
        .XLEN(XLEN), .PIPELINED(PIPELINED), .M_EXT(M_EXT),
        .IMEM_BASE(IMEM_BASE), .DMEM_BASE(DMEM_BASE), .MMIO_BASE(MMIO_BASE),
        .RESET_PC(RESET_PC), .IMEM_BYTES(IMEM_BYTES), .DMEM_BYTES(DMEM_BYTES),
        .IMEM_INIT(IMEM_INIT), .DMEM_INIT(DMEM_INIT), .CLK_FREQ(CYCLES_PER_BIT), .BAUD(1)
    ) dut (
        .clk(clk), .rst(rst), .switches(switches), .leds(leds), .uart_tx(uart_tx),
        .uart_busy(uart_busy), .completed(completed), .completion_reason(completion_reason),
        .completion_status(completion_status), .illegal_seen(illegal_seen),
        .access_error(access_error), .loader_active(1'b0), .loader_we(1'b0),
        .loader_addr({XLEN{1'b0}}), .loader_data(8'd0), .loader_accept()
    );

    //testbench-only views keep the checks independent of the selected core hierarchy.
    wire  cpu_retire_valid;
    wire [63:0] cpu_retire_order;
    wire [XLEN-1:0] cpu_retire_pc;
    wire [31:0] cpu_retire_instr;
    wire [XLEN-1:0] cpu_retire_next_pc;
    wire  cpu_retire_rd_we;
    wire [4:0] cpu_retire_rd;
    wire [XLEN-1:0] cpu_retire_rd_value;
    wire  cpu_retire_mem_we;
    wire [XLEN-1:0] cpu_retire_mem_addr;
    wire [1:0] cpu_retire_mem_size;
    wire [B-1:0] cpu_retire_mem_mask;
    wire [XLEN-1:0] cpu_retire_mem_data;
    wire [1:0] cpu_retire_halt_reason;
    wire [XLEN-1:0] cpu_registers [0:31];
    wire cpu_md_start, cpu_md_wait, cpu_md_busy, cpu_md_cancelled;
    genvar reg_index;
    generate
      if (PIPELINED != 0) begin : monitor_pipe
        assign cpu_retire_valid = dut.gen_pipe.cpu.retire_valid;
        assign cpu_retire_order = dut.gen_pipe.cpu.retire_order;
        assign cpu_retire_pc = dut.gen_pipe.cpu.retire_pc;
        assign cpu_retire_instr = dut.gen_pipe.cpu.retire_instr;
        assign cpu_retire_next_pc = dut.gen_pipe.cpu.retire_next_pc;
        assign cpu_retire_rd_we = dut.gen_pipe.cpu.retire_rd_we;
        assign cpu_retire_rd = dut.gen_pipe.cpu.retire_rd;
        assign cpu_retire_rd_value = dut.gen_pipe.cpu.retire_rd_value;
        assign cpu_retire_mem_we = dut.gen_pipe.cpu.retire_mem_we;
        assign cpu_retire_mem_addr = dut.gen_pipe.cpu.retire_mem_addr;
        assign cpu_retire_mem_size = dut.gen_pipe.cpu.retire_mem_size;
        assign cpu_retire_mem_mask = dut.gen_pipe.cpu.retire_mem_mask;
        assign cpu_retire_mem_data = dut.gen_pipe.cpu.retire_mem_data;
        assign cpu_retire_halt_reason = dut.gen_pipe.cpu.retire_halt_reason;
        for (reg_index = 0; reg_index < 32; reg_index = reg_index + 1) begin : register_view
            assign cpu_registers[reg_index] = dut.gen_pipe.cpu.regs.registers[reg_index];
        end
        assign cpu_md_start = dut.gen_pipe.cpu.md_start;
        assign cpu_md_wait = dut.gen_pipe.cpu.md_wait;
        assign cpu_md_busy = dut.gen_pipe.cpu.md_busy;
        assign cpu_md_cancelled = dut.gen_pipe.cpu.mem_complete && dut.gen_pipe.cpu.idex_valid && dut.gen_pipe.cpu.idex_is_muldiv;
      end else begin : monitor_single
        assign cpu_retire_valid = dut.gen_single.cpu.retire_valid;
        assign cpu_retire_order = dut.gen_single.cpu.retire_order;
        assign cpu_retire_pc = dut.gen_single.cpu.retire_pc;
        assign cpu_retire_instr = dut.gen_single.cpu.retire_instr;
        assign cpu_retire_next_pc = dut.gen_single.cpu.retire_next_pc;
        assign cpu_retire_rd_we = dut.gen_single.cpu.retire_rd_we;
        assign cpu_retire_rd = dut.gen_single.cpu.retire_rd;
        assign cpu_retire_rd_value = dut.gen_single.cpu.retire_rd_value;
        assign cpu_retire_mem_we = dut.gen_single.cpu.retire_mem_we;
        assign cpu_retire_mem_addr = dut.gen_single.cpu.retire_mem_addr;
        assign cpu_retire_mem_size = dut.gen_single.cpu.retire_mem_size;
        assign cpu_retire_mem_mask = dut.gen_single.cpu.retire_mem_mask;
        assign cpu_retire_mem_data = dut.gen_single.cpu.retire_mem_data;
        assign cpu_retire_halt_reason = dut.gen_single.cpu.retire_halt_reason;
        for (reg_index = 0; reg_index < 32; reg_index = reg_index + 1) begin : register_view
            assign cpu_registers[reg_index] = dut.gen_single.cpu.regs.registers[reg_index];
        end
        assign cpu_md_start = 1'b0;
        assign cpu_md_wait = 1'b0;
        assign cpu_md_busy = 1'b0;
        assign cpu_md_cancelled = 1'b0;
      end
    endgenerate

    integer run_id, runs, cycles, retired, max_cycles, drain;
    integer md_starts, md_waits, md_cancelled, md_resets, reset_on_m_busy, reset_wait, pending_seen;
    integer expected_illegal, expected_error, expected_reason, switch_value, check_status;
    integer index, handle, trace_fd, ignored, uart_count, store_count, freeze;
    reg [31:0] expected_status;
    reg [63:0] expected_order;
    reg [XLEN-1:0] frozen_pc;
    reg [1:0] frozen_reason;
    reg [31:0] frozen_status;
    reg [8*1024-1:0] imem_file, dmem_file, trace_file, vcd_file;

    // Serial receiver on uart_tx; samples each bit in its middle.
    reg r_active;
    integer r_j;
    reg [7:0] r_byte;
    initial begin
        r_active = 0; r_j = 0; r_byte = 0; uart_count = 0; store_count = 0; run_id = 0;
        md_starts = 0; md_waits = 0; md_cancelled = 0; md_resets = 0;
    end

    task fail;
        input [8*100-1:0] message;
        begin
            $display("FAIL SOC RUN=%0d CYCLE=%0d %0s", run_id, cycles, message);
            if (trace_fd != 0) $fclose(trace_fd);
            $finish_and_return(1);
        end
    endtask

    always @(negedge clk) begin
        if (rst) begin
            r_active = 0;
        end else if (!r_active) begin
            if (uart_tx === 1'b0) begin
                r_active = 1;
                r_j = 0;
            end else if (uart_tx !== 1'b1) begin
                fail("unknown UART line");
            end
        end else begin
            r_j = r_j + 1;
        end
        if (!rst && r_active && ((r_j % N) == (N / 2))) begin
            if (r_j / N == 0) begin
                if (uart_tx !== 1'b0) fail("UART start bit");
            end else if (r_j / N <= 8) begin
                r_byte[r_j / N - 1] = uart_tx;
            end else begin
                if (uart_tx !== 1'b1) fail("UART stop bit");
                uart_count = uart_count + 1;
                $display("CPU_UART RUN=%0d BYTE=%02h", run_id, r_byte);
                r_active = 0;
            end
        end
    end

    // Accepted stores, counted where the core and wrapper agree on the edge.
    always @(posedge clk)
        if (!rst && dut.dmem_valid && dut.dmem_access_ok && dut.dmem_write)
            store_count = store_count + 1;

    always @(posedge clk) begin
        if (rst) begin
            md_starts = 0; md_waits = 0; md_cancelled = 0;
            if (cpu_md_busy) md_resets = md_resets + 1;
        end else begin
            if (cpu_md_start) md_starts = md_starts + 1;
            if (cpu_md_cancelled) md_cancelled = md_cancelled + 1;
            if (cpu_md_wait && !cpu_md_cancelled && !dut.completion_pending && !completed)
                md_waits = md_waits + 1;
        end
    end

    task check_frozen;
        begin
            if ((completed !== 1) || (cpu_retire_valid !== 0) || (dut.dmem_valid !== 0) ||
                (dut.imem_addr !== frozen_pc) || (store_count != freeze) ||
                (completion_reason !== frozen_reason) || (completion_status !== frozen_status))
                fail("CPU effects continued after completion");
        end
    endtask

    initial begin
        cycles = 0; trace_fd = 0;
        runs = 1; max_cycles = 100000; switch_value = 0;
        expected_illegal = 0; expected_error = 0;
        expected_reason = 1; expected_status = 1; check_status = 1;
        reset_on_m_busy = 0;
        ignored = $value$plusargs("RUNS=%d", runs);
        ignored = $value$plusargs("MAX_CYCLES=%d", max_cycles);
        ignored = $value$plusargs("SWITCHES=%d", switch_value);
        ignored = $value$plusargs("EXPECT_ILLEGAL=%d", expected_illegal);
        ignored = $value$plusargs("EXPECT_ERROR=%d", expected_error);
        ignored = $value$plusargs("EXPECT_REASON=%d", expected_reason);
        ignored = $value$plusargs("EXPECT_STATUS=%h", expected_status);
        ignored = $value$plusargs("CHECK_STATUS=%d", check_status);
        ignored = $value$plusargs("RESET_ON_M_BUSY=%d", reset_on_m_busy);
        if ((runs < 1) || (max_cycles < 1) || (switch_value < 0) || (switch_value > 15) ||
            (N < 1) || ((expected_illegal != 0) && (expected_illegal != 1)) ||
            ((expected_error != 0) && (expected_error != 1)) ||
            ((check_status != 0) && (check_status != 1)) ||
            ((reset_on_m_busy != 0) && (reset_on_m_busy != 1)) ||
            (reset_on_m_busy && ((PIPELINED == 0) || (M_EXT == 0))) ||
            (expected_reason < 1) || (expected_reason > 3)) fail("invalid run options");
        switches = switch_value[3:0];

        // Load once; reset-only repeats deliberately retain RAM.
        if (IMEM_INIT == "") begin
            for (index = 0; index < IWORDS; index = index + 1) dut.instruction_mem.mem[index] = 0;
            for (index = 0; index < DWORDS; index = index + 1) dut.data_mem.mem[index] = 0;
            if (!$value$plusargs("IMEM=%s", imem_file)) fail("missing +IMEM=image.hex");
            handle = $fopen(imem_file, "r");
            if (handle == 0) fail("cannot open instruction image");
            $fclose(handle);
            $readmemh(imem_file, dut.instruction_mem.mem);
            if ($value$plusargs("DMEM=%s", dmem_file)) begin
                handle = $fopen(dmem_file, "r");
                if (handle == 0) fail("cannot open data image");
                $fclose(handle);
                $readmemh(dmem_file, dut.data_mem.mem);
            end
        end
        if ($value$plusargs("TRACE=%s", trace_file)) begin
            trace_fd = $fopen(trace_file, "w");
            if (trace_fd == 0) fail("cannot open trace output");
            $fdisplay(trace_fd, "run order pc instr next_pc rd_we rd rd_value mem_we mem_addr mem_size mem_mask mem_data halt_reason");
        end
        if ($value$plusargs("VCD=%s", vcd_file)) begin
            $dumpfile(vcd_file);
            $dumpvars(0, tb_soc);
        end

        for (run_id = 1; run_id <= runs; run_id = run_id + 1) begin
            md_resets = 0;
            rst = 1;
            repeat (2) @(negedge clk);
            if ((completed !== 0) || (cpu_retire_valid !== 0) || (dut.dmem_valid !== 0) ||
                (illegal_seen !== 0) || (access_error !== 0) || (uart_busy !== 0) ||
                (uart_tx !== 1) || (leds !== 0)) fail("reset did not clear SoC state");
            for (index = 0; index < 32; index = index + 1)
                if (cpu_registers[index] !== {XLEN{1'b0}}) fail("reset did not clear registers");
            if (reset_on_m_busy) begin
                rst = 0;
                begin : find_m_busy
                    for (reset_wait = 0; reset_wait < max_cycles; reset_wait = reset_wait + 1) begin
                        @(negedge clk);
                        if (cpu_md_busy === 1'b1) disable find_m_busy;
                    end
                    fail("no M busy operation before reset timeout");
                end
                repeat (3) @(negedge clk);
                rst = 1;
                repeat (2) @(negedge clk);
                if (cpu_md_busy || (md_resets != 1) || completed || dut.dmem_valid ||
                    cpu_retire_valid || illegal_seen || access_error || uart_busy || (uart_tx !== 1) || (leds !== 0))
                    fail("reset did not clear busy M/system state");
                for (index = 0; index < 32; index = index + 1)
                    if (cpu_registers[index] !== {XLEN{1'b0}}) fail("busy reset did not clear registers");
            end
            rst = 0; cycles = 0; retired = 0; expected_order = 0; uart_count = 0; store_count = 0;
            pending_seen = 0;
            begin : execute
                forever begin
                    @(negedge clk);
                    cycles = cycles + 1;
                    if ((cpu_retire_valid !== 0) && (cpu_retire_valid !== 1)) fail("unknown retirement flag");
                    if (cpu_retire_valid === 1) begin
                        if (cpu_retire_order !== expected_order) fail("nonsequential retirement order");
                        expected_order = expected_order + 1;
                        retired = retired + 1;
                        if (trace_fd != 0)
                            $fdisplay(trace_fd, "%0d %h %h %h %h %h %h %h %h %h %h %h %h %h",
                                run_id, cpu_retire_order, cpu_retire_pc, cpu_retire_instr,
                                cpu_retire_next_pc, cpu_retire_rd_we, cpu_retire_rd,
                                cpu_retire_rd_value, cpu_retire_mem_we, cpu_retire_mem_addr,
                                cpu_retire_mem_size, cpu_retire_mem_mask, cpu_retire_mem_data,
                                cpu_retire_halt_reason);
                    end else if ((PIPELINED == 0) || (cpu_retire_halt_reason !== 0))
                        fail("missing single-cycle retirement or bubble retained halt");
                    if (dut.completion_pending) pending_seen = 1;
                    if (completed === 1) disable execute;
                    if (cycles >= max_cycles) fail("execution timeout");
                end
            end
            if ((illegal_seen !== expected_illegal[0]) || (access_error !== expected_error[0]))
                fail("unexpected illegal/access diagnostic");
            if ((cpu_retire_valid !== 1) || (cpu_retire_halt_reason !== completion_reason) || (completion_reason == 0))
                fail("completion did not coincide with final retirement");
            if (dut.completion_pending || ((PIPELINED != 0) && !pending_seen))
                fail("incorrect pending completion lifecycle");
            if ((completion_reason !== expected_reason[1:0]) ||
                (check_status && (completion_status !== expected_status)))
                fail("unexpected completion reason/status");

            // The CPU stays frozen while the UART finishes its last byte.
            frozen_pc = dut.imem_addr; frozen_reason = completion_reason;
            frozen_status = completion_status; freeze = store_count;
            repeat (3) begin
                @(negedge clk);
                check_frozen;
            end
            drain = 0;
            while (uart_busy || r_active) begin
                @(negedge clk);
                check_frozen;
                drain = drain + 1;
                if (drain > 2 * FRAME + 10) fail("UART drain timeout");
            end

            for (index = 0; index < 32; index = index + 1) begin
                if ((^cpu_registers[index]) === 1'bx) fail("unknown register value");
                $display("CPU_REG RUN=%0d INDEX=%0d VALUE=%h", run_id, index, cpu_registers[index]);
            end
            for (index = 0; index < DWORDS; index = index + 1) begin
                if ((^dut.data_mem.mem[index]) === 1'bx) fail("unknown memory value");
                if (dut.data_mem.mem[index] != 0)
                    $display("CPU_MEM RUN=%0d INDEX=%0d VALUE=%h", run_id, index, dut.data_mem.mem[index]);
            end
            if (completion_reason == 1) begin
                if (completion_status == 1) $display("CPU_OUTCOME RUN=%0d PASS", run_id);
                else if (completion_status[0]) $display("CPU_OUTCOME RUN=%0d FAIL", run_id);
                else $display("CPU_OUTCOME RUN=%0d PROTOCOL_ERROR", run_id);
            end else $display("CPU_OUTCOME RUN=%0d HALTED", run_id);
            $display("SOC_MD RUN=%0d STARTS=%0d WAITS=%0d CANCELLED=%0d RESETS=%0d",
                     run_id, md_starts, md_waits, md_cancelled, md_resets);
            $display("CPU_RESULT RUN=%0d XLEN=%0d RETIRED=%0d REASON=%0d STATUS=%h ILLEGAL=%0d ERROR=%0d LEDS=%h UART=%0d STORES=%0d WORDS=%0d",
                run_id, XLEN, retired, completion_reason, completion_status, illegal_seen, access_error,
                leds, uart_count, store_count, DWORDS);
        end
        if (trace_fd != 0) $fclose(trace_fd);
        $display("CPU_DONE RUNS=%0d", runs);
        $finish;
    end
endmodule
