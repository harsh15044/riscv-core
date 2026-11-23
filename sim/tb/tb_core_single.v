`default_nettype none

module tb_core_single;
    parameter integer XLEN = 32;
    parameter [XLEN-1:0] RESET_PC = 0;
    parameter [XLEN-1:0] TOHOST_ADDR = 'h10000010;
    localparam integer B = XLEN / 8;
    localparam integer IWORDS = 128;
    localparam integer DWORDS = 16;
    localparam [XLEN-1:0] DATA_BASE = 'h10000;
    localparam [XLEN-1:0] ONE = {{(XLEN-1){1'b0}}, 1'b1};
    localparam [XLEN-1:0] ALL_ONES = {XLEN{1'b1}};
    localparam [B-1:0] ALL_BYTES = {B{1'b1}};

    reg clk, rst, inspect, deny_first_fetch, write_image, allow_other_tohost_sizes, deny_tohost;
    reg [XLEN-1:0] inspect_addr, probe_addr;
    wire [XLEN-1:0] imem_addr, dmem_addr, dmem_wdata, dmem_rdata, ram_rdata;
    wire [31:0] imem_instr;
    wire dmem_valid, dmem_write;
    wire [1:0] dmem_size;
    wire [B-1:0] dmem_wmask;
    reg imem_access_ok, dmem_access_ok;
    wire completion_pending, completed, illegal_seen, access_error, retire_valid, retire_rd_we, retire_mem_we;
    wire [1:0] completion_reason, retire_mem_size, retire_halt_reason;
    wire [31:0] completion_status, retire_instr;
    wire [63:0] retire_order;
    wire [XLEN-1:0] retire_pc, retire_next_pc, retire_rd_value, retire_mem_addr, retire_mem_data;
    wire [4:0] retire_rd;
    wire [B-1:0] retire_mem_mask;
    wire [106+5*XLEN+B:0] record_fields = {retire_order, retire_pc, retire_instr, retire_next_pc,
        retire_rd_we, retire_rd, retire_rd_value, retire_mem_we, retire_mem_addr,
        retire_mem_size, retire_mem_mask, retire_mem_data, retire_halt_reason};
    reg [XLEN:0] wide_i, wide_d, end_d;
    integer transfer_bytes;

    integer checks, failures, runs, retired, count, position, row, index, lane, fn, base, attempt;
    integer actual_stores, expected_stores;
    reg golden_illegal, golden_error;
    reg [8*40-1:0] run_name;
    reg [XLEN-1:0] expected_regs [0:31];
    reg [7:0] expected_bytes [0:DWORDS*B-1];
    reg [XLEN-1:0] ref_pc [0:255], ref_next [0:255], ref_value [0:255];
    reg [31:0] ref_instr [0:255], ref_status [0:255];
    reg [4:0] ref_rd [0:255];
    reg [1:0] ref_req [0:255], ref_size [0:255], ref_reason [0:255];
    reg [XLEN-1:0] ref_addr [0:255], ref_payload [0:255];
    reg ref_accepted [0:255], ref_illegal [0:255], ref_error [0:255];
    reg [XLEN-1:0] expected_word, saved_pc, before_reset_pc;
    reg [B-1:0] expected_mask;
    reg [XLEN-1:0] expected_positioned;
    integer true_rs1 [0:5], true_rs2 [0:5], false_rs1 [0:5], false_rs2 [0:5], branch_fn [0:5];

    core_single #(.XLEN(XLEN), .RESET_PC(RESET_PC), .TOHOST_ADDR(TOHOST_ADDR)) dut (
        .clk(clk), .rst(rst), .imem_addr(imem_addr), .imem_instr(imem_instr),
        .imem_access_ok(imem_access_ok), .dmem_valid(dmem_valid), .dmem_write(dmem_write),
        .dmem_addr(dmem_addr), .dmem_size(dmem_size), .dmem_wdata(dmem_wdata),
        .dmem_wmask(dmem_wmask), .dmem_rdata(dmem_rdata), .dmem_access_ok(dmem_access_ok),
        .completion_pending(completion_pending), .completed(completed),
        .completion_reason(completion_reason), .completion_status(completion_status),
        .illegal_seen(illegal_seen), .access_error(access_error),
        .retire_valid(retire_valid), .retire_order(retire_order), .retire_pc(retire_pc),
        .retire_instr(retire_instr), .retire_next_pc(retire_next_pc),
        .retire_rd_we(retire_rd_we), .retire_rd(retire_rd), .retire_rd_value(retire_rd_value),
        .retire_mem_we(retire_mem_we), .retire_mem_addr(retire_mem_addr),
        .retire_mem_size(retire_mem_size), .retire_mem_mask(retire_mem_mask),
        .retire_mem_data(retire_mem_data), .retire_halt_reason(retire_halt_reason)
    );
    imem #(.XLEN(XLEN), .BASE_ADDR(RESET_PC), .DEPTH(IWORDS)) instruction_mem (
        .addr(imem_addr), .instr(imem_instr), .clk(clk), .loader_we(1'b0),
        .loader_addr({XLEN{1'b0}}), .loader_data(8'd0)
    );
    dmem #(.XLEN(XLEN), .BASE_ADDR(DATA_BASE), .DEPTH(DWORDS)) data_mem (
        .clk(clk), .addr(inspect ? inspect_addr : dmem_addr),
        .we(dmem_valid && dmem_write && dmem_access_ok && !inspect),
        .wdata(dmem_wdata), .wmask(dmem_wmask), .rdata(ram_rdata)
    );
    assign dmem_rdata = ram_rdata;

    //Minimal test responder, not the final SoC/MMIO implementation.
    //Word 2 is deliberately denied while its physical RAM data remains nonzero.
    always @(*) begin
        wide_i = {1'b0, imem_addr};
        wide_d = {1'b0, dmem_addr};
        end_d = {1'b0, DATA_BASE} + DWORDS * B;
        transfer_bytes = 1 << dmem_size;
        imem_access_ok = (wide_i >= {1'b0, RESET_PC}) &&
                         (wide_i + 4 <= {1'b0, RESET_PC} + IWORDS * 4) &&
                         !(deny_first_fetch && (imem_addr == RESET_PC));
        dmem_access_ok = (wide_d >= {1'b0, DATA_BASE}) &&
                         (wide_d + transfer_bytes <= end_d) &&
                         (transfer_bytes <= B) && ((dmem_addr % transfer_bytes) == 0) &&
                         (((dmem_addr - DATA_BASE) / B) != 2);
        if (((dmem_addr == TOHOST_ADDR) || (dmem_addr == probe_addr)) &&
            dmem_write && ((dmem_size == 2) || allow_other_tohost_sizes) && !deny_tohost)
            dmem_access_ok = 1;
    end

    always @(posedge clk)
        if (!rst && dmem_valid && dmem_write && dmem_access_ok)
            actual_stores = actual_stores + 1;

    function [XLEN-1:0] pc_at;
        input integer number;
        begin pc_at = RESET_PC + number * 4; end
    endfunction
    function [31:0] ri;
        input integer f7, rs2, rs1, f3, rd, opcode;
        begin ri = {f7[6:0], rs2[4:0], rs1[4:0], f3[2:0], rd[4:0], opcode[6:0]}; end
    endfunction
    function [31:0] ii;
        input integer value, rs1, f3, rd, opcode;
        begin ii = {value[11:0], rs1[4:0], f3[2:0], rd[4:0], opcode[6:0]}; end
    endfunction
    function [31:0] si;
        input integer value, rs2, rs1, f3;
        begin si = {value[11:5], rs2[4:0], rs1[4:0], f3[2:0], value[4:0], 7'h23}; end
    endfunction
    function [31:0] bi;
        input integer value, rs2, rs1, f3;
        begin bi = {value[12], value[10:5], rs2[4:0], rs1[4:0], f3[2:0], value[4:1], value[11], 7'h63}; end
    endfunction
    function [31:0] ui;
        input integer value, rd, opcode;
        begin ui = {value[19:0], rd[4:0], opcode[6:0]}; end
    endfunction
    function [31:0] ji;
        input integer value, rd;
        begin ji = {value[20], value[10:1], value[11], value[19:12], rd[4:0], 7'h6f}; end
    endfunction

    task check;
        input condition;
        input [8*60-1:0] name;
        begin
            checks = checks + 1;
            if (condition !== 1'b1) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s row=%0d %0s pc=%h instr=%h", run_name, row, name, retire_pc, retire_instr);
            end
        end
    endtask

    task begin_run;
        input [8*40-1:0] name;
        input fresh_image;
        begin
            before_reset_pc = imem_addr;
            clk = 0; rst = 1; inspect = 0; deny_first_fetch = 0;
            allow_other_tohost_sizes = 0; deny_tohost = 0;
            write_image = fresh_image; run_name = name; count = 0; position = 0;
            golden_illegal = 0; golden_error = 0;
            actual_stores = 0; expected_stores = 0;
            probe_addr = TOHOST_ADDR ^ (ONE << ((XLEN == 64) ? 32 : 5));
            for (index = 0; index < 32; index = index + 1)
                expected_regs[index] = 0;
            if (fresh_image) begin
                for (index = 0; index < IWORDS; index = index + 1)
                    instruction_mem.mem[index] = 32'h00000013;
                for (index = 0; index < DWORDS; index = index + 1)
                    data_mem.mem[index] = (index == 2) ? {B{8'ha5}} : {XLEN{1'b0}};
                for (index = 0; index < DWORDS*B; index = index + 1)
                    expected_bytes[index] = ((index / B) == 2) ? 8'ha5 : 8'h00;
            end
        end
    endtask

    task emit;
        input [31:0] word;
        begin
            if (write_image) instruction_mem.mem[position] = word;
            position = position + 1;
        end
    endtask

    //Expected values are supplied by each directed case; this is not an ISA interpreter.
    task add_alu;
        input [31:0] word;
        input [4:0] rd;
        input [XLEN-1:0] value;
        begin
            ref_pc[count] = pc_at(position); ref_next[count] = pc_at(position+1);
            ref_instr[count] = word; ref_rd[count] = rd; ref_value[count] = value;
            ref_req[count] = 0; ref_addr[count] = 0; ref_size[count] = 0;
            ref_payload[count] = 0; ref_accepted[count] = 0;
            ref_reason[count] = 0; ref_status[count] = 0;
            ref_illegal[count] = golden_illegal; ref_error[count] = golden_error;
            emit(word); count = count + 1;
        end
    endtask
    task add_memory;
        input [31:0] word;
        input [4:0] rd;
        input [XLEN-1:0] value;
        input [1:0] request_kind;
        input [XLEN-1:0] address;
        input [1:0] size;
        input [XLEN-1:0] payload;
        input accepted;
        begin
            add_alu(word, rd, value);
            ref_req[count-1] = request_kind; ref_addr[count-1] = address;
            ref_size[count-1] = size; ref_payload[count-1] = payload;
            ref_accepted[count-1] = accepted;
        end
    endtask
    task add_jump;
        input [31:0] word;
        input integer target, rd;
        input [XLEN-1:0] value;
        begin
            add_alu(word, rd[4:0], value);
            ref_next[count-1] = pc_at(target);
        end
    endtask
    task add_halt;
        input ebreak_mode;
        begin
            add_alu(ebreak_mode ? 32'h00100073 : 32'h00000073, 0, 0);
            ref_reason[count-1] = ebreak_mode ? 3 : 2;
            //This younger store must never become a request or a retirement record.
            emit(si(0, 2, 1, 2));
        end
    endtask

    task tohost_base;
        begin
            add_alu(ui('h10000, 1, 'h37), 1, 'h10000000);
            add_alu(ii(TOHOST_ADDR[11:0], 1, 0, 1, 'h13), 1,
                    {{(XLEN-32){1'b0}}, TOHOST_ADDR[31:0]});
            if ((XLEN == 64) && ((TOHOST_ADDR >> 32) != 0)) begin
                add_alu(ii(TOHOST_ADDR >> 32, 0, 0, 4, 'h13), 4, TOHOST_ADDR >> 32);
                add_alu(ii(32, 4, 1, 4, 'h13), 4, TOHOST_ADDR & (ALL_ONES << 32));
                add_alu(ri(0, 4, 1, 6, 1, 'h33), 1, TOHOST_ADDR);
            end
        end
    endtask

    task execute_run;
        integer byte_index, word_index;
        reg [XLEN-1:0] expected_mem_addr, expected_mem_data, expected_rd_data;
        reg [1:0] expected_mem_size;
        reg expected_mem_we;
        begin
            runs = runs + 1;
            #1;
            if (runs > 1) check(imem_addr === before_reset_pc, "reset waits for rising edge");
            clk = 1; #1;
            check(!dmem_valid && !retire_valid && !completed && !illegal_seen && !access_error &&
                  !completion_pending && (imem_addr == RESET_PC) &&
                  (completion_reason == 0) && (completion_status == 0) &&
                  (record_fields === {(107+5*XLEN+B){1'b0}}), "reset state and no effects");
            for (index = 0; index < 32; index = index + 1)
                check(dut.regs.registers[index] === {XLEN{1'b0}}, "register reset");
            clk = 0; #1; rst = 0; #1;
            for (row = 0; row < count; row = row + 1) begin
                expected_mask = 0; expected_positioned = 0;
                if (ref_req[row] == 2) begin
                    expected_mask = ((1 << (1 << ref_size[row])) - 1) << (ref_addr[row] % B);
                    expected_positioned = ref_payload[row] << (8 * (ref_addr[row] % B));
                end
                check((imem_addr === ref_pc[row]) &&
                      (dmem_valid === (ref_req[row] != 0)) &&
                      ((ref_req[row] == 0) ||
                       ((dmem_addr === ref_addr[row]) && (dmem_size === ref_size[row]) &&
                        (dmem_write === (ref_req[row] == 2)))) &&
                      ((ref_req[row] != 2) || (dmem_wmask === expected_mask)), "pre-edge memory request");
                if (ref_rd[row] != 0) expected_regs[ref_rd[row]] = ref_value[row];
                expected_mem_we = (ref_req[row] == 2) && ref_accepted[row];
                expected_mem_addr = expected_mem_we ? ref_addr[row] : {XLEN{1'b0}};
                expected_mem_size = expected_mem_we ? ref_size[row] : 2'd0;
                expected_mem_data = expected_mem_we ? ref_payload[row] : {XLEN{1'b0}};
                if (expected_mem_we) begin
                    expected_stores = expected_stores + 1;
                    if ((ref_addr[row] >= DATA_BASE) && (ref_addr[row] < DATA_BASE + DWORDS*B))
                        for (byte_index = 0; byte_index < (1 << ref_size[row]); byte_index = byte_index + 1)
                            expected_bytes[ref_addr[row]-DATA_BASE+byte_index] = ref_payload[row][8*byte_index +: 8];
                end
                //Check enabled data lanes separately; bytes outside the store mask are ignored.
                if (ref_req[row] == 2)
                    for (byte_index = 0; byte_index < B; byte_index = byte_index + 1)
                        if (expected_mask[byte_index])
                            check(dmem_wdata[8*byte_index +: 8] === expected_positioned[8*byte_index +: 8],
                                  "positioned store byte");
                #1; clk = 1; #1; clk = 0; #1;
                expected_rd_data = (ref_rd[row] != 0) ? ref_value[row] : {XLEN{1'b0}};
                check(retire_valid && (retire_order === row) && (retire_pc === ref_pc[row]) &&
                      (retire_instr === ref_instr[row]) && (retire_next_pc === ref_next[row]) &&
                      (retire_rd_we === (ref_rd[row] != 0)) && (retire_rd === ref_rd[row]) &&
                      (retire_rd_value === expected_rd_data) && (retire_mem_we === expected_mem_we) &&
                      (retire_mem_addr === expected_mem_addr) && (retire_mem_size === expected_mem_size) &&
                      (retire_mem_mask === (expected_mem_we ? expected_mask : {B{1'b0}})) &&
                      (retire_mem_data === expected_mem_data) && (retire_halt_reason === ref_reason[row]) &&
                      (illegal_seen === ref_illegal[row]) && (access_error === ref_error[row]) &&
                      (completed === (ref_reason[row] != 0)) &&
                      (completion_reason === ref_reason[row]) && (completion_status === ref_status[row]) &&
                      !completion_pending && (actual_stores == expected_stores), "retirement and completion");
                retired = retired + 1;
            end
            saved_pc = ref_next[count-1];
            if (ref_reason[count-1] != 0)
                for (index = 0; index < 3; index = index + 1) begin
                    #1; clk = 1; #1; clk = 0; #1;
                    check(completed && !retire_valid && !dmem_valid && (imem_addr === saved_pc) &&
                          (record_fields === {(107+5*XLEN+B){1'b0}}) &&
                          (completion_reason === ref_reason[count-1]) &&
                          (completion_status === ref_status[count-1]) &&
                          (illegal_seen === golden_illegal) && (access_error === golden_error) &&
                          (actual_stores == expected_stores), "no effects after completion");
                end
            for (index = 0; index < 32; index = index + 1)
                check(dut.regs.registers[index] === expected_regs[index], "final register state");
            inspect = 1;
            for (word_index = 0; word_index < DWORDS; word_index = word_index + 1) begin
                inspect_addr = DATA_BASE + word_index * B;
                for (byte_index = 0; byte_index < B; byte_index = byte_index + 1)
                    expected_word[8*byte_index +: 8] = expected_bytes[word_index*B+byte_index];
                #1;
                check(ram_rdata === expected_word, "final memory word");
            end
            inspect = 0;
            $display("CORE_RUN %0s RETIRED=%0d FAIL=%0d", run_name, count, failures);
        end
    endtask

    initial begin
        checks = 0; failures = 0; runs = 0; retired = 0; clk = 0; rst = 1;
        inspect = 0; deny_first_fetch = 0; probe_addr = 0; actual_stores = 0;
        if (((XLEN != 32) && (XLEN != 64)) || (RESET_PC % 4) || (TOHOST_ADDR % 4)) begin
            $display("FAIL invalid core configuration");
            $finish_and_return(1);
        end

        //D1: normal ALU operations, immediate operations, upper immediates and x0.
        begin_run("arithmetic", 1);
        add_alu(ii(-8, 0, 0, 1, 'h13), 1, -8);
        add_alu(ii(3, 0, 0, 2, 'h13), 2, 3);
        add_alu(ri(0, 2, 1, 0, 3, 'h33), 3, -5);
        add_alu(ri(32, 2, 1, 0, 4, 'h33), 4, -11);
        add_alu(ri(0, 2, 1, 1, 5, 'h33), 5, -64);
        add_alu(ri(0, 2, 1, 2, 6, 'h33), 6, 1);
        add_alu(ri(0, 2, 1, 3, 7, 'h33), 7, 0);
        add_alu(ri(0, 2, 1, 4, 8, 'h33), 8, -5);
        add_alu(ri(0, 2, 1, 5, 9, 'h33), 9, (ONE << (XLEN-3))-1);
        add_alu(ri(32, 2, 1, 5, 10, 'h33), 10, ALL_ONES);
        add_alu(ri(0, 2, 1, 6, 11, 'h33), 11, -5);
        add_alu(ri(0, 2, 1, 7, 12, 'h33), 12, 0);
        add_alu(ii(5, 2, 0, 13, 'h13), 13, 8);
        add_alu(ii(5, 2, 2, 14, 'h13), 14, 1);
        add_alu(ii(5, 2, 3, 15, 'h13), 15, 1);
        add_alu(ii(5, 2, 4, 16, 'h13), 16, 6);
        add_alu(ii(5, 2, 6, 17, 'h13), 17, 7);
        add_alu(ii(5, 2, 7, 18, 'h13), 18, 1);
        add_alu(ii(31, 2, 1, 19, 'h13), 19,
                (XLEN == 64) ? 64'h180000000 : 64'h80000000);
        add_alu(ii(1, 1, 5, 20, 'h13), 20, (ONE << (XLEN-1))-4);
        add_alu(ii(1025, 1, 5, 21, 'h13), 21, -4);
        if (XLEN == 64) begin
            add_alu(ii(32, 2, 1, 22, 'h13), 22, 64'h300000000);
            add_alu(ii(63, 1, 5, 23, 'h13), 23, 1);
            add_alu(ii(1087, 1, 5, 24, 'h13), 24, ALL_ONES);
        end
        add_alu(ui('h80000, 25, 'h37), 25, {{(XLEN-32){1'b1}}, 32'h80000000});
        add_alu(ui(1, 26, 'h17), 26, pc_at(position) + 4096);
        add_alu(ii(9, 0, 0, 0, 'h13), 0, 0);
        add_alu(ii(1, 2, 0, 2, 'h13), 2, 4);
        add_alu(32'h0000000f, 0, 0);
        add_halt(0);
        execute_run;

        //D2: each branch condition taken/not taken, wrong-path halt/store, JAL and JALR.
        begin_run("branches and jumps", 1);
        add_alu(ii(-1, 0, 0, 1, 'h13), 1, ALL_ONES);
        add_alu(ii(1, 0, 0, 2, 'h13), 2, 1);
        branch_fn[0]=0; branch_fn[1]=1; branch_fn[2]=4; branch_fn[3]=5; branch_fn[4]=6; branch_fn[5]=7;
        true_rs1[0]=1; true_rs2[0]=1; false_rs1[0]=1; false_rs2[0]=2;
        true_rs1[1]=1; true_rs2[1]=2; false_rs1[1]=1; false_rs2[1]=1;
        true_rs1[2]=1; true_rs2[2]=2; false_rs1[2]=2; false_rs2[2]=1;
        true_rs1[3]=2; true_rs2[3]=1; false_rs1[3]=1; false_rs2[3]=2;
        true_rs1[4]=2; true_rs2[4]=1; false_rs1[4]=1; false_rs2[4]=2;
        true_rs1[5]=1; true_rs2[5]=2; false_rs1[5]=2; false_rs2[5]=1;
        for (fn = 0; fn < 6; fn = fn + 1) begin
            base = position;
            add_jump(bi(8, true_rs2[fn], true_rs1[fn], branch_fn[fn]), base+2, 0, 0);
            emit(32'h00000073);
            add_jump(bi(8, false_rs2[fn], false_rs1[fn], branch_fn[fn]), base+3, 0, 0);
            add_alu(ii(1, 3, 0, 3, 'h13), 3, fn+1);
            add_jump(ji(8, 0), base+6, 0, 0);
            emit(si(0, 2, 1, 2));
        end
        base = position;
        add_jump(ji(8, 4), base+2, 4, pc_at(base+1));
        emit(32'h00100073);
        add_alu(ui(0, 5, 'h17), 5, pc_at(base+2));
        add_alu(ii(17, 5, 0, 5, 'h13), 5, pc_at(base+6)+1);
        add_jump(ii(0, 5, 0, 5, 'h67), base+6, 5, pc_at(base+5));
        emit(si(0, 2, 1, 2));
        add_alu(ii(6, 0, 0, 6, 'h13), 6, 6);
        add_halt(1);
        execute_run;

        //D3: all byte lanes, signed/unsigned loads and upper-lane wider stores.
        begin_run("loads and stores", 1);
        add_alu(ui('h10, 1, 'h37), 1, DATA_BASE);
        for (lane = 0; lane < B; lane = lane + 1) begin
            add_alu(ii(128+lane, 0, 0, 2, 'h13), 2, 128+lane);
            add_memory(si(lane, 2, 1, 0), 0, 0, 2, DATA_BASE+lane, 0, 128+lane, 1);
            add_memory(ii(lane, 1, 4, 3, 'h03), 3, 128+lane, 1, DATA_BASE+lane, 0, 0, 1);
            add_memory(ii(lane, 1, 0, 4, 'h03), 4, -128+lane, 1, DATA_BASE+lane, 0, 0, 1);
        end
        add_alu(ii(-128, 0, 0, 2, 'h13), 2, -128);
        add_memory(si(B-2, 2, 1, 1), 0, 0, 2, DATA_BASE+B-2, 1, 'hff80, 1);
        add_memory(ii(B-2, 1, 5, 5, 'h03), 5, 'hff80, 1, DATA_BASE+B-2, 1, 0, 1);
        add_memory(ii(B-2, 1, 1, 6, 'h03), 6, -128, 1, DATA_BASE+B-2, 1, 0, 1);
        add_memory(si(B-4, 2, 1, 2), 0, 0, 2, DATA_BASE+B-4, 2, 32'hffffff80, 1);
        add_memory(ii(B-4, 1, 2, 7, 'h03), 7, -128, 1, DATA_BASE+B-4, 2, 0, 1);
        if (XLEN == 64) begin
            add_memory(ii(B-4, 1, 6, 8, 'h03), 8, 64'hffffff80, 1, DATA_BASE+B-4, 2, 0, 1);
            add_memory(si(0, 2, 1, 3), 0, 0, 2, DATA_BASE, 3, -128, 1);
            add_memory(ii(0, 1, 3, 9, 'h03), 9, -128, 1, DATA_BASE, 3, 0, 1);
        end
        add_halt(0);
        execute_run;

        //D4: RV64 W instructions; the same encodings must be harmless illegal instructions in RV32.
        begin_run("word instructions", 1);
        add_alu(ui('h80000, 1, 'h37), 1, {{(XLEN-32){1'b1}}, 32'h80000000});
        if (XLEN == 32) golden_illegal = 1;
        add_alu(ii(-1, 1, 0, 2, 'h1b), (XLEN == 64) ? 2 : 0, (XLEN == 64) ? 'h7fffffff : 0);
        add_alu(ri(0, 1, 1, 0, 3, 'h3b), (XLEN == 64) ? 3 : 0, 0);
        add_alu(ri(32, 2, 1, 0, 4, 'h3b), (XLEN == 64) ? 4 : 0, (XLEN == 64) ? 1 : 0);
        add_alu(ii(1, 2, 1, 5, 'h1b), (XLEN == 64) ? 5 : 0, (XLEN == 64) ? 64'hfffffffffffffffe : 0);
        add_alu(ii(1, 1, 5, 6, 'h1b), (XLEN == 64) ? 6 : 0, (XLEN == 64) ? 'h40000000 : 0);
        add_alu(ii(1025, 1, 5, 7, 'h1b), (XLEN == 64) ? 7 : 0, (XLEN == 64) ? 64'hffffffffc0000000 : 0);
        add_alu(ii(33, 0, 0, 8, 'h13), 8, 33);
        add_alu(ri(0, 8, 2, 1, 9, 'h3b), (XLEN == 64) ? 9 : 0, (XLEN == 64) ? 64'hfffffffffffffffe : 0);
        add_alu(ri(0, 8, 1, 5, 10, 'h3b), (XLEN == 64) ? 10 : 0, (XLEN == 64) ? 'h40000000 : 0);
        add_alu(ri(32, 8, 1, 5, 11, 'h3b), (XLEN == 64) ? 11 : 0, (XLEN == 64) ? 64'hffffffffc0000000 : 0);
        add_halt(0);
        execute_run;

        //D5: failed loads write zero; rejected stores and illegal words have no effects.
        begin_run("errors and sticky flags", 1);
        add_alu(ui('h10, 1, 'h37), 1, DATA_BASE);
        golden_error = 1;
        add_memory(ii(1, 1, 2, 2, 'h03), 2, 0, 0, 0, 0, 0, 0);
        add_memory(si(1, 2, 1, 2), 0, 0, 0, 0, 0, 0, 0);
        add_memory(ii(2*B, 1, 2, 2, 'h03), 2, 0, 1, DATA_BASE+2*B, 2, 0, 0);
        add_memory(si(2*B, 2, 1, 2), 0, 0, 2, DATA_BASE+2*B, 2, 0, 0);
        add_alu(ui('h20, 1, 'h37), 1, 'h20000);
        add_memory(ii(0, 1, 2, 2, 'h03), 2, 0, 1, 'h20000, 2, 0, 0);
        add_memory(si(0, 2, 1, 2), 0, 0, 2, 'h20000, 2, 0, 0);
        if (XLEN == 64) begin
            add_alu(ui('h10, 1, 'h37), 1, DATA_BASE);
            add_alu(ii(1, 0, 0, 3, 'h13), 3, 1);
            add_alu(ii(32, 3, 1, 3, 'h13), 3, 64'h100000000);
            add_alu(ri(0, 3, 1, 6, 1, 'h33), 1, 64'h100010000);
            add_memory(ii(0, 1, 2, 2, 'h03), 2, 0, 1, 64'h100010000, 2, 0, 0);
            add_memory(si(0, 2, 1, 2), 0, 0, 2, 64'h100010000, 2, 0, 0);
        end
        golden_illegal = 1;
        add_alu(32'hffffffff, 0, 0);
        add_alu(ri(1, 2, 1, 0, 3, 'h33), 0, 0);
        add_alu(32'h00008073, 0, 0);
        add_alu(ii(9, 0, 0, 4, 'h13), 4, 9);
        add_halt(1);
        execute_run;

        //D6: deny a fetch containing ECALL; it must execute a NOP and continue.
        begin_run("denied instruction fetch", 1);
        deny_first_fetch = 1; golden_error = 1;
        add_alu(32'h00000073, 0, 0); ref_instr[0] = 32'h00000013;
        add_alu(ii(9, 0, 0, 3, 'h13), 3, 9);
        add_halt(1);
        execute_run;

        //D7: JALR clears bit zero only; a remaining bit-one misalignment is diagnosed on fetch.
        begin_run("misaligned instruction fetch", 1);
        add_alu(ii(2, 0, 0, 1, 'h13), 1, 2);
        //Use a PC-relative register value so this also works with a relocated instruction image.
        instruction_mem.mem[0] = ui(0, 1, 'h17); ref_instr[0] = ui(0, 1, 'h17);
        ref_value[0] = RESET_PC;
        add_alu(ii(2, 1, 0, 1, 'h13), 1, RESET_PC+2);
        add_jump(ii(0, 1, 0, 0, 'h67), 0, 0, 0); ref_next[count-1] = RESET_PC+2;
        golden_error = 1;
        add_alu(32'h00000013, 0, 0);
        ref_pc[count-1] = RESET_PC+2; ref_next[count-1] = RESET_PC+6;
        execute_run;

        //D8: zero TOHOST continues; PASS, FAIL and protocol-error status all complete exactly once.
        for (attempt = 0; attempt < 4; attempt = attempt + 1) begin
            begin_run("TOHOST statuses", 1);
            tohost_base;
            base = (attempt == 2) ? 3 : ((attempt == 3) ? 2 : attempt);
            add_alu(ii(base, 0, 0, 2, 'h13), 2, base);
            if (XLEN == 64) begin
                add_alu(ii(1, 0, 0, 4, 'h13), 4, 1);
                add_alu(ii(32, 4, 1, 4, 'h13), 4, 64'h100000000);
                add_alu(ri(0, 4, 2, 6, 2, 'h33), 2, 64'h100000000 | base);
            end
            add_memory(si(0, 2, 1, 2), 0, 0, 2, TOHOST_ADDR, 2, base, 1);
            if (base != 0) begin
                ref_reason[count-1] = 1; ref_status[count-1] = base;
                emit(ii(99, 0, 0, 3, 'h13));
            end else begin
                add_alu(ii(7, 0, 0, 3, 'h13), 3, 7);
                add_halt(0);
            end
            execute_run;
        end

        //D9: an acknowledged store to a different full address must not complete.
        begin_run("TOHOST full address comparison", 1);
        tohost_base;
        if (XLEN == 64) begin
            add_alu(ii(1, 0, 0, 4, 'h13), 4, 1);
            add_alu(ii(32, 4, 1, 4, 'h13), 4, 64'h100000000);
            add_alu(ri(0, 4, 1, 4, 1, 'h33), 1, probe_addr);
        end else begin
            add_alu(ii(32, 1, 4, 1, 'h13), 1, probe_addr);
        end
        add_alu(ii(1, 0, 0, 2, 'h13), 2, 1);
        add_memory(si(0, 2, 1, 2), 0, 0, 2, probe_addr, 2, 1, 1);
        add_halt(0);
        execute_run;

        //Even a permissive responder must not make a byte store a completion instruction.
        begin_run("TOHOST requires SW", 1);
        allow_other_tohost_sizes = 1;
        tohost_base;
        add_alu(ii(1, 0, 0, 2, 'h13), 2, 1);
        add_memory(si(0, 2, 1, 0), 0, 0, 2, TOHOST_ADDR, 0, 1, 1);
        add_halt(0);
        execute_run;

        begin_run("denied TOHOST is not completion", 1);
        deny_tohost = 1;
        tohost_base;
        add_alu(ii(1, 0, 0, 2, 'h13), 2, 1);
        golden_error = 1;
        add_memory(si(0, 2, 1, 2), 0, 0, 2, TOHOST_ADDR, 2, 1, 0);
        add_halt(0);
        execute_run;

        //D10: rerun the same loaded image after core reset, without touching either memory.
        for (attempt = 0; attempt < 2; attempt = attempt + 1) begin
            begin_run("reset keeps memory", attempt == 0);
            add_alu(ui('h10, 1, 'h37), 1, DATA_BASE);
            add_memory(ii(0, 1, 2, 2, 'h03), 2, attempt, 1, DATA_BASE, 2, 0, 1);
            add_alu(ii(1, 2, 0, 2, 'h13), 2, attempt+1);
            add_memory(si(0, 2, 1, 2), 0, 0, 2, DATA_BASE, 2, attempt+1, 1);
            add_halt(0);
            execute_run;
        end

        if (runs != 16) begin
            $display("FAIL incomplete run count %0d", runs);
            failures = failures + 1;
        end
        $display("CORE_RESULT XLEN=%0d RUNS=%0d RETIRED=%0d CHECKS=%0d PASS=%0d FAIL=%0d",
                 XLEN, runs, retired, checks, checks-failures, failures);
        if (failures != 0) $finish_and_return(1);
        $finish;
    end
endmodule
