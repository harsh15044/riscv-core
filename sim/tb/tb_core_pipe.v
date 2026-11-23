`timescale 1ns/1ps
`default_nettype none

// Image-driven simulation of the pipelined core with the same behavioural devices and report
// lines as tb_cpu. Cycles without a retirement are allowed; retirement order must stay exact.
module tb_core_pipe;
    parameter integer XLEN = 32;
    parameter integer M_EXT = 0;
    parameter [XLEN-1:0] IMEM_BASE = 0;
    parameter [XLEN-1:0] DMEM_BASE = 'h10000;
    parameter [XLEN-1:0] MMIO_BASE = 'h10000000;
    parameter [XLEN-1:0] RESET_PC = IMEM_BASE;
    parameter integer IMEM_BYTES = 16384;
    parameter integer DMEM_BYTES = 16384;
    localparam integer B = XLEN / 8;
    localparam integer IWORDS = IMEM_BYTES / 4;
    localparam integer DWORDS = DMEM_BYTES / B;
    localparam [XLEN:0] LIMIT = {1'b1, {XLEN{1'b0}}};
    localparam [XLEN:0] IEND = {1'b0, IMEM_BASE} + IMEM_BYTES;
    localparam [XLEN:0] DEND = {1'b0, DMEM_BASE} + DMEM_BYTES;
    localparam [XLEN:0] MEND = {1'b0, MMIO_BASE} + 64;
    localparam [XLEN-1:0] TOHOST_ADDR = MMIO_BASE + 'h10;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    wire [XLEN-1:0] imem_addr, dmem_addr, dmem_wdata, ram_rdata;
    wire [31:0] imem_instr;
    wire dmem_valid, dmem_write;
    wire [1:0] dmem_size;
    wire [B-1:0] dmem_wmask;
    reg imem_access_ok, dmem_access_ok, ram_hit;
    reg [XLEN-1:0] dmem_rdata;
    wire completed, completion_pending, illegal_seen, access_error;
    wire [1:0] completion_reason;
    wire [31:0] completion_status;
    wire [XLEN-1:0] mmio_rdata;
    reg [XLEN:0] ia, da, mo;
    integer transfer_bytes;

    reg [3:0] leds;
    integer switches, uart_busy, uart_count, store_count;
    integer run_id, runs, cycles, retired, max_cycles, expected_illegal, expected_error, expected_reason;
    integer pending_seen;
    integer load_stalls, cancelled_loaduses, reset_stalls, reset_on_load_use, reset_wait;
    integer killed_redirects;
    integer md_starts, md_stalls, md_cancelled, md_resets, reset_on_m_busy;
    reg held_id_valid;
    wire [4*XLEN+69:0] idex_packet = {dut.idex_valid, dut.idex_fetch_err, dut.idex_illegal,
        dut.idex_pc, dut.idex_rs1_val, dut.idex_rs2_val, dut.idex_imm, dut.idex_instr,
        dut.idex_rs1, dut.idex_rs2, dut.idex_rd, dut.idex_alu_a_sel, dut.idex_mem_size,
        dut.idex_alu_op, dut.idex_alu_b_sel, dut.idex_is_word, dut.idex_branch, dut.idex_jal,
        dut.idex_jalr, dut.idex_mem_read, dut.idex_mem_write, dut.idex_mem_unsigned,
        dut.idex_reg_write, dut.idex_wb_sel, dut.idex_halt, dut.idex_is_muldiv};
    reg [4*XLEN+69:0] held_idex_packet;
    reg saved_redirect;
    reg [XLEN-1:0] saved_target;
    reg want_load_use;
    reg [6:0] expected_actions;
    wire load_dependency = dut.idex_valid && dut.idex_mem_read && dut.idex_reg_write &&
                           (dut.idex_rd != 0) && dut.ifid_valid &&
                           ((dut.id_uses_rs1 && (dut.ifid_instr[19:15] == dut.idex_rd)) ||
                            (dut.id_uses_rs2 && (dut.ifid_instr[24:20] == dut.idex_rd)));
    reg [XLEN-1:0] held_pc, held_id_pc, advancing_pc, advancing_address;
    reg [31:0] held_instr, advancing_instr;
    reg held_fetch_err;
    reg [4:0] advancing_rd;
    reg [31:0] expected_status;
    integer index, handle, trace_fd, ignored, freeze;
    reg [63:0] expected_order;
    reg [XLEN-1:0] frozen_pc;
    reg [1:0] frozen_reason;
    reg [31:0] frozen_status;
    reg [8*1024-1:0] imem_file, dmem_file, trace_file, vcd_file;

    wire accepted = dmem_valid && dmem_access_ok && !rst && !completed;
    wire ram_we = accepted && dmem_write && ram_hit;
    wire [XLEN-1:0] store_payload = dmem_wdata >> (8 * (dmem_addr % B));

    core_pipe #(.XLEN(XLEN), .M_EXT(M_EXT), .RESET_PC(RESET_PC), .TOHOST_ADDR(TOHOST_ADDR)) dut (
        .clk(clk), .rst(rst), .imem_addr(imem_addr), .imem_instr(imem_instr),
        .imem_access_ok(imem_access_ok), .dmem_valid(dmem_valid), .dmem_write(dmem_write),
        .dmem_addr(dmem_addr), .dmem_size(dmem_size), .dmem_wdata(dmem_wdata),
        .dmem_wmask(dmem_wmask), .dmem_rdata(dmem_rdata), .dmem_access_ok(dmem_access_ok),
        .completion_pending(completion_pending), .completed(completed),
        .completion_reason(completion_reason), .completion_status(completion_status),
        .illegal_seen(illegal_seen), .access_error(access_error)
    );
    imem #(.XLEN(XLEN), .BASE_ADDR(IMEM_BASE), .DEPTH(IWORDS), .INIT("")) instruction_mem (
        .addr(imem_addr), .instr(imem_instr), .clk(clk), .loader_we(1'b0),
        .loader_addr({XLEN{1'b0}}), .loader_data(8'd0)
    );
    dmem #(.XLEN(XLEN), .BASE_ADDR(DMEM_BASE), .DEPTH(DWORDS), .INIT("")) data_mem (
        .clk(clk), .addr(dmem_addr), .we(ram_we), .wdata(dmem_wdata),
        .wmask(dmem_wmask), .rdata(ram_rdata)
    );

    // Read-only data for a complete 32-bit slot, without load extraction.
    function [31:0] read_slot;
        input [5:0] offset;
        input busy;
        input [3:0] led_value, switch_value;
        begin
            read_slot = 0;
            case (offset)
                6'h04: read_slot = {31'b0, busy};
                6'h08: read_slot = {28'b0, led_value};
                6'h0c: read_slot = {28'b0, switch_value};
                default: read_slot = 0;
            endcase
        end
    endfunction
    generate
        if (XLEN == 64) begin : read64
            assign mmio_rdata = {read_slot({dmem_addr[5:3], 3'b100}, uart_busy[0], leds, switches[3:0]),
                                 read_slot({dmem_addr[5:3], 3'b000}, uart_busy[0], leds, switches[3:0])};
        end else begin : read32
            assign mmio_rdata = read_slot({dmem_addr[5:2], 2'b00}, uart_busy[0], leds, switches[3:0]);
        end
    endgenerate

    // Extended unsigned addresses prevent subtraction/addition wraparound.
    always @(*) begin
        ia = {1'b0, imem_addr};
        da = {1'b0, dmem_addr};
        mo = da - {1'b0, MMIO_BASE};
        transfer_bytes = 1 << dmem_size;
        imem_access_ok = (ia >= {1'b0, IMEM_BASE}) && (ia + 4 <= IEND) &&
                         (imem_addr[1:0] == 0);
        ram_hit = (da >= {1'b0, DMEM_BASE}) && (da + transfer_bytes <= DEND) &&
                  (transfer_bytes <= B) && ((dmem_addr % transfer_bytes) == 0);
        dmem_access_ok = ram_hit;
        dmem_rdata = ram_hit ? ram_rdata : {XLEN{1'b0}};
        if (mo < 64) begin
            if ((dmem_size == 2) && (dmem_addr[1:0] == 0)) begin
                if (!dmem_write) begin
                    case (mo)
                        0, 4, 8, 12, 16: dmem_access_ok = 1;
                        default: dmem_access_ok = 0;
                    endcase
                end else begin
                    case (mo)
                        0: dmem_access_ok = !uart_busy;
                        8, 16: dmem_access_ok = 1;
                        default: dmem_access_ok = 0;
                    endcase
                end
            end else if ((dmem_size == 0) && dmem_write && (mo == 0)) begin
                dmem_access_ok = !uart_busy;
            end
            if (dmem_access_ok) dmem_rdata = mmio_rdata;
        end
    end

    // The early UART sink accepts bytes immediately; it has no serial waveform.
    always @(posedge clk) begin
        if (rst) begin
            leds <= 0;
            uart_count = 0;
            store_count = 0;
        end else if (accepted && dmem_write) begin
            store_count = store_count + 1;
            if (dmem_addr == MMIO_BASE) begin
                uart_count = uart_count + 1;
                $display("CPU_UART RUN=%0d BYTE=%02h", run_id, store_payload[7:0]);
            end
            if (dmem_addr == MMIO_BASE + 8)
                leds <= store_payload[3:0];
        end
    end

    task fail;
        input [8*100-1:0] message;
        begin
            $display("FAIL PIPE RUN=%0d CYCLE=%0d %0s", run_id, cycles, message);
            if (trace_fd != 0) $fclose(trace_fd);
            $finish_and_return(1);
        end
    endtask

    //check the actual edge: the consumer stays in ID, a bubble enters EX, and the load advances.
    always @(posedge clk) begin
        if (rst) begin
            load_stalls = 0;
            cancelled_loaduses = 0;
            killed_redirects = 0;
            md_starts = 0; md_stalls = 0; md_cancelled = 0;
            if (dut.md_busy === 1'b1) begin
                md_resets = md_resets + 1;
                #1;
                if (dut.md_busy || dut.md_done || (dut.md_result !== 0)) fail("M state survived reset");
            end
            if (load_dependency === 1'b1) begin
                reset_stalls = reset_stalls + 1;
                #1;
                if ((imem_addr !== RESET_PC) || dut.ifid_valid || dut.idex_valid ||
                    dut.exmem_valid || dut.memwb_valid || completed || completion_pending || dmem_valid)
                    fail("reset lost priority over load-use stall");
            end
        end else begin
            want_load_use = load_dependency;
            //literal actions: redirect, PC hold, IF/ID hold, IF/ID flush, ID/EX flush,
            //EX/MEM flush, fetch stop. Requests are checked before the edge changes stages.
            expected_actions = dut.md_wait ? 7'b0110010 : want_load_use ? 7'b0110100 : 7'b0000000;
            if (dut.ex_redirect_req) expected_actions = 7'b1001100;
            if (dut.ex_halt) expected_actions = 7'b0101101;
            if (dut.mem_complete || completion_pending || completed) expected_actions = 7'b0101111;
            if ({dut.ex_redirect, dut.pc_stall, dut.ifid_hold, dut.front_flush,
                 dut.idex_flush, dut.exmem_flush, dut.fetch_stop} !== expected_actions)
                fail("incorrect pipeline control or priority");
            if ((dut.idex_hold !== (dut.md_wait && !dut.fetch_stop && !dut.ex_redirect)) ||
                (dut.md_cancel !== (dut.fetch_stop || dut.ex_redirect)))
                fail("incorrect M hold/cancel priority");
            if (dut.md_start) begin
                if (dut.md_busy || dut.md_done || dut.md_cancel || !dut.idex_valid || !dut.idex_is_muldiv)
                    fail("M start without an eligible EX instruction");
                md_starts = md_starts + 1;
            end
            if (dut.mem_complete && dut.idex_valid && dut.idex_is_muldiv) begin
                md_cancelled = md_cancelled + 1;
                if (dut.md_start || !dut.md_cancel) fail("younger M started despite older completion");
            end
            if (dut.mem_complete && dut.ex_redirect_req) killed_redirects = killed_redirects + 1;
            if (dut.mem_complete || completion_pending || completed) begin
                held_pc = imem_addr;
                #1;
                if ((imem_addr !== held_pc) || dut.ifid_valid || dut.idex_valid || dut.exmem_valid)
                    fail("completion changed PC or retained younger pipeline work");
            end else if (dut.ex_halt || dut.ex_redirect) begin
                held_pc = imem_addr;
                saved_redirect = dut.ex_redirect;
                saved_target = dut.ex_target;
                advancing_pc = dut.idex_pc;
                advancing_instr = dut.idex_instr;
                #1;
                if (dut.ifid_valid || dut.idex_valid || !dut.exmem_valid ||
                    (dut.exmem_pc !== advancing_pc) || (dut.exmem_instr !== advancing_instr) ||
                    (imem_addr !== (saved_redirect ? saved_target : held_pc)))
                    fail("redirect/halt did not flush younger work and advance itself");
            end else if (dut.md_wait) begin
                md_stalls = md_stalls + 1;
                held_pc = imem_addr;
                held_id_valid = dut.ifid_valid;
                held_id_pc = dut.ifid_pc;
                held_instr = dut.ifid_instr;
                held_fetch_err = dut.ifid_fetch_err;
                held_idex_packet = idex_packet;
                #1;
                if ((imem_addr !== held_pc) || (dut.ifid_valid !== held_id_valid) ||
                    (dut.ifid_pc !== held_id_pc) || (dut.ifid_instr !== held_instr) ||
                    (dut.ifid_fetch_err !== held_fetch_err) || (idex_packet !== held_idex_packet) ||
                    dut.exmem_valid || dut.exmem_reg_write || dut.exmem_mem_write || dut.exmem_mem_read)
                    fail("M wait changed held state or replayed EX into MEM");
            end
            if (want_load_use) begin
                if (dut.fetch_stop || dut.front_flush) begin
                    cancelled_loaduses = cancelled_loaduses + 1;
                    #1;
                    if (dut.ifid_valid || dut.idex_valid || dut.exmem_valid)
                        fail("completion lost priority over load-use stall");
                end else begin
                    load_stalls = load_stalls + 1;
                    held_pc = imem_addr;
                    held_id_pc = dut.ifid_pc;
                    held_instr = dut.ifid_instr;
                    held_fetch_err = dut.ifid_fetch_err;
                    advancing_pc = dut.idex_pc;
                    advancing_instr = dut.idex_instr;
                    advancing_rd = dut.idex_rd;
                    advancing_address = dut.ex_result;
                    #1;
                    if ((imem_addr !== held_pc) || (dut.ifid_valid !== 1'b1) ||
                        (dut.ifid_pc !== held_id_pc) || (dut.ifid_instr !== held_instr) ||
                        (dut.ifid_fetch_err !== held_fetch_err))
                        fail("PC or IF/ID changed during load-use hold");
                    if ({dut.idex_valid, dut.idex_fetch_err, dut.idex_illegal, dut.idex_branch,
                         dut.idex_jal, dut.idex_jalr, dut.idex_mem_read, dut.idex_mem_write,
                         dut.idex_reg_write, dut.idex_halt, dut.idex_is_muldiv} !== 11'b0)
                        fail("load-use bubble retained an instruction or side effect");
                    if ((dut.exmem_valid !== 1'b1) || !dut.exmem_mem_read || !dut.exmem_reg_write ||
                        (dut.exmem_pc !== advancing_pc) || (dut.exmem_instr !== advancing_instr) ||
                        (dut.exmem_rd !== advancing_rd) || (dut.exmem_ex_result !== advancing_address))
                        fail("load failed to advance during load-use hold");
                end
            end
        end
    end

    initial begin
        run_id = 0; cycles = 0; trace_fd = 0;
        load_stalls = 0; cancelled_loaduses = 0; reset_stalls = 0; reset_on_load_use = 0;
        killed_redirects = 0;
        md_starts = 0; md_stalls = 0; md_cancelled = 0; md_resets = 0; reset_on_m_busy = 0;
        runs = 1; max_cycles = 10000; switches = 0; uart_busy = 0;
        expected_illegal = 0; expected_error = 0;
        expected_reason = 1; expected_status = 1;
        ignored = $value$plusargs("RUNS=%d", runs);
        ignored = $value$plusargs("MAX_CYCLES=%d", max_cycles);
        ignored = $value$plusargs("SWITCHES=%d", switches);
        ignored = $value$plusargs("UART_BUSY=%d", uart_busy);
        ignored = $value$plusargs("EXPECT_ILLEGAL=%d", expected_illegal);
        ignored = $value$plusargs("EXPECT_ERROR=%d", expected_error);
        ignored = $value$plusargs("EXPECT_REASON=%d", expected_reason);
        ignored = $value$plusargs("EXPECT_STATUS=%h", expected_status);
        ignored = $value$plusargs("RESET_ON_LOAD_USE=%d", reset_on_load_use);
        ignored = $value$plusargs("RESET_ON_M_BUSY=%d", reset_on_m_busy);
        if (((XLEN != 32) && (XLEN != 64)) || (IMEM_BYTES <= 0) || (DMEM_BYTES <= 0) ||
            (IMEM_BYTES % B) || (DMEM_BYTES % B) || (IMEM_BASE % B) || (DMEM_BASE % B) ||
            (MMIO_BASE % 64) || (RESET_PC % 4) || ({1'b0, RESET_PC} < {1'b0, IMEM_BASE}) ||
            ({1'b0, RESET_PC} + 4 > IEND) || (IEND > LIMIT) || (DEND > LIMIT) || (MEND > LIMIT) ||
            (({1'b0, IMEM_BASE} < DEND) && ({1'b0, DMEM_BASE} < IEND)) ||
            (({1'b0, IMEM_BASE} < MEND) && ({1'b0, MMIO_BASE} < IEND)) ||
            (({1'b0, DMEM_BASE} < MEND) && ({1'b0, MMIO_BASE} < DEND)))
            fail("invalid memory-map configuration");
        if ((runs < 1) || (max_cycles < 1) || (switches < 0) || (switches > 15) ||
            ((uart_busy != 0) && (uart_busy != 1)) ||
            ((expected_illegal != 0) && (expected_illegal != 1)) ||
            ((expected_error != 0) && (expected_error != 1)) ||
            ((reset_on_load_use != 0) && (reset_on_load_use != 1)) ||
            ((reset_on_m_busy != 0) && (reset_on_m_busy != 1)) ||
            (reset_on_m_busy && ((M_EXT == 0) || reset_on_load_use)) ||
            (expected_reason < 1) || (expected_reason > 3)) fail("invalid run options");

        // Initialise only once: reset-only repeats deliberately retain RAM.
        for (index = 0; index < IWORDS; index = index + 1) instruction_mem.mem[index] = 0;
        for (index = 0; index < DWORDS; index = index + 1) data_mem.mem[index] = 0;
        if (!$value$plusargs("IMEM=%s", imem_file)) fail("missing +IMEM=image.hex");
        handle = $fopen(imem_file, "r");
        if (handle == 0) fail("cannot open instruction image");
        $fclose(handle);
        $readmemh(imem_file, instruction_mem.mem);
        if ($value$plusargs("DMEM=%s", dmem_file)) begin
            handle = $fopen(dmem_file, "r");
            if (handle == 0) fail("cannot open data image");
            $fclose(handle);
            $readmemh(dmem_file, data_mem.mem);
        end
        if ($value$plusargs("TRACE=%s", trace_file)) begin
            trace_fd = $fopen(trace_file, "w");
            if (trace_fd == 0) fail("cannot open trace output");
            $fdisplay(trace_fd, "run order pc instr next_pc rd_we rd rd_value mem_we mem_addr mem_size mem_mask mem_data halt_reason");
        end
        if ($value$plusargs("VCD=%s", vcd_file)) begin
            $dumpfile(vcd_file);
            $dumpvars(0, tb_core_pipe);
        end

        for (run_id = 1; run_id <= runs; run_id = run_id + 1) begin
            reset_stalls = 0;
            md_resets = 0;
            rst = 1;
            repeat (2) @(negedge clk);
            if ((completed !== 0) || (dut.retire_valid !== 0) || (dmem_valid !== 0) ||
                (completion_pending !== 0) || (illegal_seen !== 0) || (access_error !== 0))
                fail("reset did not clear CPU state");
            for (index = 0; index < 32; index = index + 1)
                if (dut.regs.registers[index] !== {XLEN{1'b0}}) fail("reset did not clear registers");
            if (reset_on_load_use || reset_on_m_busy) begin
                //restart at the first dependency, before its stall edge; RAM is not reloaded.
                rst = 0;
                begin : find_load_use
                    for (reset_wait = 0; reset_wait < max_cycles; reset_wait = reset_wait + 1) begin
                        @(negedge clk);
                        if ((reset_on_load_use && (load_dependency === 1'b1)) ||
                            (reset_on_m_busy && (dut.md_busy === 1'b1))) disable find_load_use;
                    end
                    fail("no load-use request before reset timeout");
                end
                if (reset_on_m_busy) repeat (3) @(negedge clk);
                rst = 1;
                repeat (2) @(negedge clk);
                if ((reset_stalls != reset_on_load_use) || (md_resets != reset_on_m_busy) ||
                    dut.md_busy || dut.md_done || (imem_addr !== RESET_PC) || dut.ifid_valid ||
                    dut.idex_valid || dut.exmem_valid || dut.memwb_valid || dut.retire_valid ||
                    illegal_seen || access_error || completed || completion_pending || dmem_valid)
                    fail("reset did not clear interrupted load-use sequence");
                for (index = 0; index < 32; index = index + 1)
                    if (dut.regs.registers[index] !== {XLEN{1'b0}}) fail("reset did not clear registers");
            end
            rst = 0; cycles = 0; retired = 0; expected_order = 0; pending_seen = 0;
            begin : execute
                forever begin
                    @(negedge clk);
                    cycles = cycles + 1;
                    if ((dut.retire_valid !== 0) && (dut.retire_valid !== 1)) fail("unknown retirement flag");
                    if (dut.retire_valid === 1) begin
                        if (dut.retire_order !== expected_order) fail("nonsequential retirement order");
                        expected_order = expected_order + 1;
                        retired = retired + 1;
                        if (trace_fd != 0)
                            $fdisplay(trace_fd, "%0d %h %h %h %h %h %h %h %h %h %h %h %h %h",
                                run_id, dut.retire_order, dut.retire_pc, dut.retire_instr, dut.retire_next_pc,
                                dut.retire_rd_we, dut.retire_rd, dut.retire_rd_value, dut.retire_mem_we,
                                dut.retire_mem_addr, dut.retire_mem_size, dut.retire_mem_mask,
                                dut.retire_mem_data, dut.retire_halt_reason);
                    end else if (dut.retire_halt_reason !== 0) begin
                        fail("record fields set without a retirement");
                    end
                    // A completion request is pending from the halt/TOHOST until it retires.
                    if (completion_pending === 1) pending_seen = 1;
                    else if (completion_pending !== 0) fail("unknown completion_pending");
                    if (completed === 1) disable execute;
                    if (cycles >= max_cycles) fail("execution timeout");
                end
            end
            if ((illegal_seen !== expected_illegal[0]) || (access_error !== expected_error[0]))
                fail("unexpected illegal/access diagnostic");
            if ((dut.retire_valid !== 1) || (dut.retire_halt_reason !== completion_reason) ||
                (completion_reason == 0)) fail("completion did not coincide with final retirement");
            if ((completion_pending !== 0) || (pending_seen != 1))
                fail("completion_pending not raised before completion or not cleared at completion");
            if ((completion_reason !== expected_reason[1:0]) || (completion_status !== expected_status))
                fail("unexpected completion reason/status");
            frozen_pc = imem_addr; frozen_reason = completion_reason; frozen_status = completion_status;
            freeze = store_count;
            repeat (3) begin
                @(negedge clk);
                if ((completed !== 1) || (dut.retire_valid !== 0) || (dmem_valid !== 0) ||
                    (completion_pending !== 0) ||
                    (imem_addr !== frozen_pc) || (store_count != freeze) ||
                    (completion_reason !== frozen_reason) || (completion_status !== frozen_status))
                    fail("CPU effects continued after completion");
            end
            for (index = 0; index < 32; index = index + 1) begin
                if ((^dut.regs.registers[index]) === 1'bx) fail("unknown register value");
                $display("CPU_REG RUN=%0d INDEX=%0d VALUE=%h", run_id, index, dut.regs.registers[index]);
            end
            for (index = 0; index < DWORDS; index = index + 1) begin
                if ((^data_mem.mem[index]) === 1'bx) fail("unknown memory value");
                if (data_mem.mem[index] != 0)
                    $display("CPU_MEM RUN=%0d INDEX=%0d VALUE=%h", run_id, index, data_mem.mem[index]);
            end
            if (completion_reason == 1) begin
                if (completion_status == 1) $display("CPU_OUTCOME RUN=%0d PASS", run_id);
                else if (completion_status[0]) $display("CPU_OUTCOME RUN=%0d FAIL", run_id);
                else $display("CPU_OUTCOME RUN=%0d PROTOCOL_ERROR", run_id);
            end else $display("CPU_OUTCOME RUN=%0d HALTED", run_id);
            $display("PIPE_CYCLES RUN=%0d CYCLES=%0d RETIRED=%0d", run_id, cycles, retired);
            $display("PIPE_HAZARDS RUN=%0d STALLS=%0d CANCELLED=%0d RESETS=%0d",
                     run_id, load_stalls, cancelled_loaduses, reset_stalls);
            $display("PIPE_CONTROL RUN=%0d KILLED_REDIRECTS=%0d", run_id, killed_redirects);
            $display("PIPE_MD RUN=%0d STARTS=%0d STALLS=%0d CANCELLED=%0d RESETS=%0d",
                     run_id, md_starts, md_stalls, md_cancelled, md_resets);
            $display("CPU_RESULT RUN=%0d XLEN=%0d RETIRED=%0d REASON=%0d STATUS=%h ILLEGAL=%0d ERROR=%0d LEDS=%h UART=%0d STORES=%0d WORDS=%0d",
                run_id, XLEN, retired, completion_reason, completion_status, illegal_seen, access_error,
                leds, uart_count, store_count, DWORDS);
        end
        if (trace_fd != 0) $fclose(trace_fd);
        $display("CPU_DONE RUNS=%0d", runs);
        $finish;
    end
endmodule
