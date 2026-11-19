`default_nettype none

module core_pipe #(
    parameter integer XLEN = 32,
    parameter integer M_EXT = 0,
    parameter [XLEN-1:0] RESET_PC = 0,
    parameter [XLEN-1:0] TOHOST_ADDR = 'h10000010
) (
    input  wire clk,
    input  wire rst,
    output wire [XLEN-1:0] imem_addr,
    input  wire [31:0] imem_instr,
    input  wire imem_access_ok,
    output wire dmem_valid,
    output wire dmem_write,
    output wire [XLEN-1:0] dmem_addr,
    output wire [1:0] dmem_size,
    output wire [XLEN-1:0] dmem_wdata,
    output wire [XLEN/8-1:0] dmem_wmask,
    input  wire [XLEN-1:0] dmem_rdata,
    input  wire dmem_access_ok,
    output wire completion_pending,
    output reg completed,
    output reg [1:0] completion_reason,
    output reg [31:0] completion_status,
    output reg illegal_seen,
    output reg access_error,
    output reg retire_valid,
    output reg [63:0] retire_order,
    output reg [XLEN-1:0] retire_pc,
    output reg [31:0] retire_instr,
    output reg [XLEN-1:0] retire_next_pc,
    output reg retire_rd_we,
    output reg [4:0] retire_rd,
    output reg [XLEN-1:0] retire_rd_value,
    output reg retire_mem_we,
    output reg [XLEN-1:0] retire_mem_addr,
    output reg [1:0] retire_mem_size,
    output reg [XLEN/8-1:0] retire_mem_mask,
    output reg [XLEN-1:0] retire_mem_data,
    output reg [1:0] retire_halt_reason
);
    `include "rv_defs.vh"
    localparam [31:0] NOP = 32'h00000013;

    // Control signals by later stages
    wire ex_redirect, ex_redirect_req;
    wire [XLEN-1:0] ex_target;
    wire fetch_stop;
    wire front_flush;
    wire pc_stall, ifid_hold, exmem_flush;
    wire idex_hold, md_cancel, md_busy, md_done, md_wait, md_start;
    wire [XLEN-1:0] md_result;

    wire idex_flush;
    wire wb_reg_write;
    wire [4:0] wb_rd;
    wire [XLEN-1:0] wb_data;
    wire mem_complete;


    // ---- IF ----
    reg [XLEN-1:0] pc;
    reg ifid_valid;
    reg ifid_fetch_err;
    reg [XLEN-1:0] ifid_pc;
    reg [31:0] ifid_instr;

    wire fetch_ok = imem_access_ok && (pc[1:0] == 2'b00);
    wire [XLEN-1:0] pc_increased = pc + {{(XLEN-3){1'b0}}, 3'b100};
    assign imem_addr = pc;



    always @(posedge clk) begin
        if(rst) begin
            pc <= RESET_PC;
            ifid_valid <= 1'b0;
            ifid_pc <= {XLEN{1'b0}};
            ifid_instr <= NOP;
            ifid_fetch_err <= 1'b0;
        end else begin
            if(ex_redirect) pc <= ex_target;
            else if (!fetch_stop && !pc_stall) pc <= pc_increased;

            //flush(highest priority)
            if(front_flush) begin
                ifid_valid <= 1'b0;
                ifid_pc <= {XLEN{1'b0}};
                ifid_instr <= NOP;
                ifid_fetch_err <= 1'b0;
            end else if(!ifid_hold) begin
                ifid_valid <= 1'b1;
                ifid_pc <= pc;
                ifid_instr <= fetch_ok ? imem_instr : NOP;
                ifid_fetch_err <= !fetch_ok;
            end
        end
    end


    // ---- ID ----
        // ---- ID ----
    wire id_reg_write, id_alu_b_sel, id_is_word, id_mem_read, id_mem_write, id_mem_unsigned;
    wire id_branch, id_jal, id_jalr, id_wb_sel, id_is_muldiv, id_halt, id_decoded_illegal;
    wire id_uses_rs1, id_uses_rs2;
    wire [1:0] id_alu_a_sel, id_mem_size;
    wire [3:0] id_alu_op;
    wire [XLEN-1:0] id_rs1_val, id_rs2_val, id_imm;

    //an unused source reads and carries register 0, so it can never match a later forwarding check.
    wire [4:0] id_rs1 = id_uses_rs1 ? ifid_instr[19:15] : 5'd0;
    wire [4:0] id_rs2 = id_uses_rs2 ? ifid_instr[24:20] : 5'd0;
    //the compatibility build keeps M encodings illegal until explicitly enabled.
    wire id_illegal = id_decoded_illegal || (id_is_muldiv && (M_EXT == 0));
    wire id_ok = !id_illegal;

    decoder #(.XLEN(XLEN), .M_EXT(M_EXT)) decode (
        .instr(ifid_instr), .reg_write(id_reg_write), .alu_a_sel(id_alu_a_sel),
        .alu_b_sel(id_alu_b_sel), .alu_op(id_alu_op), .is_word(id_is_word),
        .mem_read(id_mem_read), .mem_write(id_mem_write), .mem_size(id_mem_size),
        .mem_unsigned(id_mem_unsigned), .branch(id_branch), .jal(id_jal), .jalr(id_jalr),
        .wb_sel(id_wb_sel), .is_muldiv(id_is_muldiv), .halt(id_halt),
        .illegal(id_decoded_illegal), .uses_rs1(id_uses_rs1), .uses_rs2(id_uses_rs2)
    );

    //write bypass on: a register written in WB this cycle is read with its new value in ID.
    regfile #(.XLEN(XLEN), .WB_BYPASS(1)) regs (
        .clk(clk), .rst(rst), .we(wb_reg_write), .waddr(wb_rd), .wdata(wb_data),
        .raddr1(id_rs1), .raddr2(id_rs2), .rdata1(id_rs1_val), .rdata2(id_rs2_val)
    );

    imm_gen #(.XLEN(XLEN)) immediate (.instr(ifid_instr), .imm(id_imm));

    // ---- ID/EX register ----
    reg idex_valid, idex_fetch_err, idex_illegal;
    reg [XLEN-1:0] idex_pc, idex_rs1_val, idex_rs2_val, idex_imm;
    reg [31:0] idex_instr;
    reg [4:0] idex_rs1, idex_rs2, idex_rd;
    reg [1:0] idex_alu_a_sel, idex_mem_size;
    reg [3:0] idex_alu_op;
    reg idex_alu_b_sel, idex_is_word;
    reg idex_branch, idex_jal, idex_jalr;
    reg idex_mem_read, idex_mem_write, idex_mem_unsigned;
    reg idex_reg_write, idex_wb_sel, idex_halt;
    reg idex_is_muldiv;

    always @(posedge clk) begin
        if (rst || idex_flush || (!idex_hold && !ifid_valid)) begin
            //bubble: no instruction, no control, no side effect.
            idex_valid <= 1'b0;
            idex_pc <= {XLEN{1'b0}};
            idex_instr <= NOP;
            idex_fetch_err <= 1'b0;
            idex_illegal <= 1'b0;
            idex_rs1 <= 5'd0;
            idex_rs2 <= 5'd0;
            idex_rd <= 5'd0;
            idex_rs1_val <= {XLEN{1'b0}};
            idex_rs2_val <= {XLEN{1'b0}};
            idex_imm <= {XLEN{1'b0}};
            idex_alu_a_sel <= ALU_A_RS1;
            idex_alu_b_sel <= ALU_B_RS2;
            idex_alu_op <= ALU_ADD;
            idex_is_word <= 1'b0;
            idex_branch <= 1'b0;
            idex_jal <= 1'b0;
            idex_jalr <= 1'b0;
            idex_mem_read <= 1'b0;
            idex_mem_write <= 1'b0;
            idex_mem_size <= MEM_BYTE;
            idex_mem_unsigned <= 1'b0;
            idex_reg_write <= 1'b0;
            idex_wb_sel <= WB_EXEC;
            idex_halt <= 1'b0;
            idex_is_muldiv <= 1'b0;
        end else if (!idex_hold) begin
            //an illegal instruction travels as a no-op that only carries its diagnostic.
            idex_valid <= 1'b1;
            idex_pc <= ifid_pc;
            idex_instr <= ifid_instr;
            idex_fetch_err <= ifid_fetch_err;
            idex_illegal <= id_illegal;
            idex_rs1 <= id_rs1;
            idex_rs2 <= id_rs2;
            idex_rd <= ifid_instr[11:7];
            idex_rs1_val <= id_rs1_val;
            idex_rs2_val <= id_rs2_val;
            idex_imm <= id_imm;
            idex_alu_a_sel <= id_alu_a_sel;
            idex_alu_b_sel <= id_alu_b_sel;
            idex_alu_op <= id_alu_op;
            idex_is_word <= id_is_word;
            idex_branch <= id_branch && id_ok;
            idex_jal <= id_jal && id_ok;
            idex_jalr <= id_jalr && id_ok;
            idex_mem_read <= id_mem_read && id_ok;
            idex_mem_write <= id_mem_write && id_ok;
            idex_mem_size <= id_mem_size;
            idex_mem_unsigned <= id_mem_unsigned;
            idex_reg_write <= id_reg_write && id_ok;
            idex_wb_sel <= id_wb_sel;
            idex_halt <= id_halt && id_ok;
            idex_is_muldiv <= id_is_muldiv && id_ok;
        end
    end


    // ---- EX ----
    wire [1:0] forward_a, forward_b;
    reg [XLEN-1:0] ex_rs1_val, ex_rs2_val;

    forward_unit forwarding (
        .ex_valid(idex_valid), .ex_rs1(idex_rs1), .ex_rs2(idex_rs2),
        .exmem_valid(exmem_valid), .exmem_reg_write(exmem_reg_write),
        .exmem_mem_read(exmem_mem_read), .exmem_rd(exmem_rd),
        .memwb_valid(memwb_valid), .memwb_reg_write(memwb_reg_write), .memwb_rd(memwb_rd),
        .forward_a(forward_a), .forward_b(forward_b)
    );

    //correct the register values before ALU selection, branch compare, JALR and store-data capture.
    always @(*) begin
        ex_rs1_val = idex_rs1_val;
        ex_rs2_val = idex_rs2_val;
        case (forward_a)
            FORWARD_EXMEM: ex_rs1_val = exmem_ex_result;
            FORWARD_MEMWB: ex_rs1_val = memwb_wb_data;
            default: ex_rs1_val = idex_rs1_val;
        endcase
        case (forward_b)
            FORWARD_EXMEM: ex_rs2_val = exmem_ex_result;
            FORWARD_MEMWB: ex_rs2_val = memwb_wb_data;
            default: ex_rs2_val = idex_rs2_val;
        endcase
    end

    reg  [XLEN-1:0] ex_alu_a;
    wire [XLEN-1:0] ex_alu_b = (idex_alu_b_sel == ALU_B_IMM) ? idex_imm : ex_rs2_val;
    wire [XLEN-1:0] ex_alu_result, ex_branch_target;
    wire ex_branch_taken;
    wire [XLEN-1:0] ex_pc_plus4 = idex_pc + {{(XLEN-3){1'b0}}, 3'b100};

    always @(*) begin
        case (idex_alu_a_sel)
            ALU_A_RS1: ex_alu_a = ex_rs1_val;
            ALU_A_PC:  ex_alu_a = idex_pc;
            default:   ex_alu_a = {XLEN{1'b0}};
        endcase
    end

    alu #(.XLEN(XLEN)) execute (
        .a(ex_alu_a), .b(ex_alu_b), .alu_op(idex_alu_op), .is_word(idex_is_word), .y(ex_alu_result)
    );

    branch_unit #(.XLEN(XLEN)) branches (
        .a(ex_rs1_val), .b(ex_rs2_val), .funct3(idex_instr[14:12]), .is_branch(idex_branch),
        .pc(idex_pc), .imm(idex_imm), .branch_taken(ex_branch_taken), .branch_target(ex_branch_target)
    );

    //taken branches and JAL use PC+imm; JALR clears bit 0 of rs1+imm; jumps write PC+4.
    wire [XLEN-1:0] ex_next_pc = (ex_branch_taken || idex_jal) ? ex_branch_target :
                                 idex_jalr ? (ex_alu_result & {{(XLEN-1){1'b1}}, 1'b0}) : ex_pc_plus4;
    wire [XLEN-1:0] ex_result = idex_is_muldiv ? md_result :
                               (idex_jal || idex_jalr) ? ex_pc_plus4 : ex_alu_result;
    wire [1:0] ex_halt_reason = !idex_halt ? COMPLETE_NONE :
                                idex_instr[20] ? COMPLETE_EBREAK : COMPLETE_ECALL;
    wire ex_halt = idex_valid && idex_halt;

    //the hazard unit decides whether this valid redirect survives an older completion.
    assign ex_redirect_req = idex_valid && (ex_branch_taken || idex_jal || idex_jalr);
    assign ex_target = ex_next_pc;

    // ---- EX/MEM register ----
    reg exmem_valid, exmem_fetch_err, exmem_illegal;
    reg [XLEN-1:0] exmem_pc, exmem_ex_result, exmem_store_data, exmem_next_pc;
    reg [31:0] exmem_instr;
    reg [4:0] exmem_rd;
    reg exmem_reg_write, exmem_wb_sel;
    reg exmem_mem_read, exmem_mem_write, exmem_mem_unsigned;
    reg [1:0] exmem_mem_size, exmem_halt_reason;

    always @(posedge clk) begin
        if (rst || exmem_flush || !idex_valid) begin
            //bubble; an accepted TOHOST store in MEM also removes the younger EX instruction.
            exmem_valid <= 1'b0;
            exmem_pc <= {XLEN{1'b0}};
            exmem_instr <= NOP;
            exmem_fetch_err <= 1'b0;
            exmem_illegal <= 1'b0;
            exmem_rd <= 5'd0;
            exmem_reg_write <= 1'b0;
            exmem_wb_sel <= WB_EXEC;
            exmem_mem_read <= 1'b0;
            exmem_mem_write <= 1'b0;
            exmem_mem_size <= MEM_BYTE;
            exmem_mem_unsigned <= 1'b0;
            exmem_ex_result <= {XLEN{1'b0}};
            exmem_store_data <= {XLEN{1'b0}};
            exmem_next_pc <= {XLEN{1'b0}};
            exmem_halt_reason <= COMPLETE_NONE;
        end else begin
            exmem_valid <= 1'b1;
            exmem_pc <= idex_pc;
            exmem_instr <= idex_instr;
            exmem_fetch_err <= idex_fetch_err;
            exmem_illegal <= idex_illegal;
            exmem_rd <= idex_rd;
            exmem_reg_write <= idex_reg_write;
            exmem_wb_sel <= idex_wb_sel;
            exmem_mem_read <= idex_mem_read;
            exmem_mem_write <= idex_mem_write;
            exmem_mem_size <= idex_mem_size;
            exmem_mem_unsigned <= idex_mem_unsigned;
            exmem_ex_result <= ex_result;
            exmem_store_data <= ex_rs2_val;
            exmem_next_pc <= ex_next_pc;
            exmem_halt_reason <= ex_halt_reason;
        end
    end



    // ---- MEM ----
    localparam integer ADDR_BITS = (XLEN == 64) ? 3 : 2;
    wire [XLEN-1:0] mem_load_data;
    wire mem_align_error;
    reg  [XLEN-1:0] mem_store_payload;

    //one alignment block: lane-positions store data and extracts/extends load data.
    lsu_align #(.XLEN(XLEN)) alignment (
        .addr_low(exmem_ex_result[ADDR_BITS-1:0]), .mem_read(exmem_mem_read),
        .mem_write(exmem_mem_write), .mem_size(exmem_mem_size), .mem_unsigned(exmem_mem_unsigned),
        .store_data(exmem_store_data), .mem_rdata(dmem_rdata), .store_wdata(dmem_wdata),
        .store_mask(dmem_wmask), .load_data(mem_load_data), .access_error(mem_align_error)
    );

    wire mem_access = exmem_valid && (exmem_mem_read || exmem_mem_write);
    assign dmem_addr = exmem_ex_result;
    assign dmem_size = exmem_mem_size;
    assign dmem_write = exmem_mem_write;
    //request a valid, aligned access while running; the memory system decides whether it is allowed.
    assign dmem_valid = mem_access && !mem_align_error && !rst && !completed;
    wire mem_accepted = dmem_valid && dmem_access_ok;
    wire mem_access_err = mem_access && !mem_accepted;
    wire mem_store_accepted = mem_accepted && exmem_mem_write;

    //an accepted aligned SW of a nonzero value to TOHOST completes the program when it retires.
    assign mem_complete = mem_store_accepted && (exmem_mem_size == MEM_WORD) &&
                          (exmem_ex_result == TOHOST_ADDR) && (exmem_store_data[31:0] != 32'd0);
    //a failed load writes zero, as in core_single.
    wire [XLEN-1:0] mem_wb_data = (exmem_wb_sel == WB_MEM) ?
                                  (mem_accepted ? mem_load_data : {XLEN{1'b0}}) : exmem_ex_result;

    //the record keeps the original low store-size bytes, not the lane-shifted bus data.
    always @(*) begin
        case (exmem_mem_size)
            MEM_BYTE:   mem_store_payload = {{(XLEN-8){1'b0}}, exmem_store_data[7:0]};
            MEM_HALF:   mem_store_payload = {{(XLEN-16){1'b0}}, exmem_store_data[15:0]};
            MEM_WORD:   mem_store_payload = {{(XLEN-32){1'b0}}, exmem_store_data[31:0]};
            MEM_DOUBLE: mem_store_payload = exmem_store_data;
            default:    mem_store_payload = {XLEN{1'b0}};
        endcase
    end

    // ---- MEM/WB register ----
    reg memwb_valid, memwb_reg_write, memwb_mem_we, memwb_illegal, memwb_access_err;
    reg [XLEN-1:0] memwb_pc, memwb_next_pc, memwb_wb_data, memwb_mem_addr, memwb_mem_data;
    reg [31:0] memwb_instr;
    reg [4:0] memwb_rd;
    reg [1:0] memwb_mem_size, memwb_halt_reason;
    reg [XLEN/8-1:0] memwb_mem_mask;


    always @(posedge clk) begin
        if (rst || !exmem_valid) begin
            memwb_valid <= 1'b0;
            memwb_pc <= {XLEN{1'b0}};
            memwb_instr <= NOP;
            memwb_next_pc <= {XLEN{1'b0}};
            memwb_rd <= 5'd0;
            memwb_reg_write <= 1'b0;
            memwb_wb_data <= {XLEN{1'b0}};
            memwb_mem_we <= 1'b0;
            memwb_mem_addr <= {XLEN{1'b0}};
            memwb_mem_size <= MEM_BYTE;
            memwb_mem_mask <= {XLEN/8{1'b0}};
            memwb_mem_data <= {XLEN{1'b0}};
            memwb_halt_reason <= COMPLETE_NONE;
            memwb_illegal <= 1'b0;
            memwb_access_err <= 1'b0;
        end else begin
            memwb_valid <= 1'b1;
            memwb_pc <= exmem_pc;
            memwb_instr <= exmem_instr;
            memwb_next_pc <= exmem_next_pc;
            memwb_rd <= exmem_rd;
            memwb_reg_write <= exmem_reg_write && (exmem_rd != 5'd0);
            memwb_wb_data <= mem_wb_data;
            //store fields are recorded only for a store that actually happened.
            memwb_mem_we <= mem_store_accepted;
            memwb_mem_addr <= mem_store_accepted ? exmem_ex_result : {XLEN{1'b0}};
            memwb_mem_size <= mem_store_accepted ? exmem_mem_size : MEM_BYTE;
            memwb_mem_mask <= mem_store_accepted ? dmem_wmask : {XLEN/8{1'b0}};
            memwb_mem_data <= mem_store_accepted ? mem_store_payload : {XLEN{1'b0}};
            memwb_halt_reason <= mem_complete ? COMPLETE_TOHOST : exmem_halt_reason;
            memwb_illegal <= exmem_illegal;
            memwb_access_err <= exmem_fetch_err || mem_access_err;
        end
    end


    // ---- WB ----
    reg [63:0] order;      //number of instructions retired since reset
    reg pending;           //a halt or completing store is on its way to WB

    wire wb_retire = memwb_valid && !completed;
    wire wb_completes = wb_retire && (memwb_halt_reason != COMPLETE_NONE);

    //the register write happens at the end of WB; the bypass lets ID read it in the same cycle.
    assign wb_reg_write = wb_retire && memwb_reg_write;
    assign wb_rd = memwb_rd;
    assign wb_data = memwb_wb_data;
    assign completion_pending = pending;

    //retire one instruction: register its record, diagnostics and completion on the same edge.
    always @(posedge clk) begin
        retire_valid <= 1'b0;
        retire_order <= 64'd0;
        retire_pc <= {XLEN{1'b0}};
        retire_instr <= 32'b0;
        retire_next_pc <= {XLEN{1'b0}};
        retire_rd_we <= 1'b0;
        retire_rd <= 5'd0;
        retire_rd_value <= {XLEN{1'b0}};
        retire_mem_we <= 1'b0;
        retire_mem_addr <= {XLEN{1'b0}};
        retire_mem_size <= MEM_BYTE;
        retire_mem_mask <= {XLEN/8{1'b0}};
        retire_mem_data <= {XLEN{1'b0}};
        retire_halt_reason <= COMPLETE_NONE;

        if (rst) begin
            order <= 64'd0;
            pending <= 1'b0;
            completed <= 1'b0;
            completion_reason <= COMPLETE_NONE;
            completion_status <= 32'd0;
            illegal_seen <= 1'b0;
            access_error <= 1'b0;
        end else begin
            if (wb_retire) begin
                retire_valid <= 1'b1;
                retire_order <= order;
                retire_pc <= memwb_pc;
                retire_instr <= memwb_instr;
                retire_next_pc <= memwb_next_pc;
                retire_rd_we <= memwb_reg_write;
                retire_rd <= memwb_reg_write ? memwb_rd : 5'd0;
                retire_rd_value <= memwb_reg_write ? memwb_wb_data : {XLEN{1'b0}};
                retire_mem_we <= memwb_mem_we;
                retire_mem_addr <= memwb_mem_addr;
                retire_mem_size <= memwb_mem_size;
                retire_mem_mask <= memwb_mem_mask;
                retire_mem_data <= memwb_mem_data;
                retire_halt_reason <= memwb_halt_reason;
                order <= order + 64'd1;
                if (memwb_illegal) illegal_seen <= 1'b1;
                if (memwb_access_err) access_error <= 1'b1;
            end
            if (wb_completes) begin
                completed <= 1'b1;
                completion_reason <= memwb_halt_reason;
                completion_status <= (memwb_halt_reason == COMPLETE_TOHOST) ? memwb_mem_data[31:0] : 32'd0;
                pending <= 1'b0;
            end else if (ex_halt || mem_complete) begin
                pending <= 1'b1;
            end
        end
    end

    // ---- pipeline control ----
    assign md_wait = idex_valid && idex_is_muldiv && !md_done;
    assign md_start = (M_EXT != 0) && idex_valid && idex_is_muldiv &&
                      !md_busy && !md_done && !md_cancel;
    //the unit captures forwarded operands once; they need not stay available while EX waits.
    muldiv #(.XLEN(XLEN)) arithmetic (
        .clk(clk), .rst(rst), .cancel(md_cancel), .start(md_start),
        .funct3(idex_instr[14:12]), .is_word(idex_is_word), .a(ex_rs1_val), .b(ex_rs2_val),
        .busy(md_busy), .done(md_done), .result(md_result)
    );

    hazard_unit hazards (
        .id_valid(ifid_valid), .id_uses_rs1(id_uses_rs1), .id_uses_rs2(id_uses_rs2),
        .id_rs1(id_rs1), .id_rs2(id_rs2), .ex_valid(idex_valid),
        .ex_mem_read(idex_mem_read), .ex_reg_write(idex_reg_write), .ex_rd(idex_rd),
        .rst(rst), .ex_redirect_req(ex_redirect_req), .ex_halt(ex_halt),
        .mem_complete(mem_complete), .completion_pending(pending), .completed(completed),
        .md_wait(md_wait), .idex_stall(idex_hold), .md_cancel(md_cancel),
        .pc_redirect(ex_redirect), .pc_stall(pc_stall), .ifid_stall(ifid_hold),
        .ifid_flush(front_flush), .idex_flush(idex_flush), .exmem_flush(exmem_flush),
        .fetch_stop(fetch_stop)
    );

endmodule
