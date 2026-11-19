`default_nettype none

module core_single #(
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
    localparam integer ADDR_BITS = (XLEN == 64) ? 3 : 2;
    reg [XLEN-1:0] pc;
    reg [63:0] order;
    wire running = !rst && !completed;
    wire fetch_ok = imem_access_ok && (pc[1:0] == 2'b00);
    wire [31:0] instr = fetch_ok ? imem_instr : 32'h00000013;
    wire [XLEN-1:0] pc_plus4 = pc + {{(XLEN-3){1'b0}}, 3'b100};
    wire reg_write, alu_b_sel, is_word, mem_read, mem_write, mem_unsigned;
    wire branch, jal, jalr, wb_sel, is_muldiv, halt, decoded_illegal, uses_rs1, uses_rs2;
    wire [1:0] alu_a_sel, mem_size;
    wire [3:0] alu_op;
    wire instruction_illegal = decoded_illegal || (is_muldiv && (M_EXT == 0));
    wire [XLEN-1:0] rs1, rs2, imm, alu_result, branch_target, load_data;
    wire branch_taken, align_error;
    reg [XLEN-1:0] alu_a;
    wire [XLEN-1:0] alu_b = alu_b_sel ? imm : rs2;
    wire [XLEN-1:0] next_pc = (branch_taken || jal) ? branch_target :
                            jalr ? (alu_result & {{(XLEN-1){1'b1}}, 1'b0}) : pc_plus4;
    wire [XLEN-1:0] m_result;
    wire [XLEN-1:0] ex_result = is_muldiv ? m_result : (jal || jalr) ? pc_plus4 : alu_result;
    wire memory_accepted = dmem_valid && dmem_access_ok;
    wire accepted_store = memory_accepted && mem_write;
    wire [XLEN-1:0] wb_data = wb_sel ? (memory_accepted ? load_data : {XLEN{1'b0}}) : ex_result;
    wire rf_we = running && fetch_ok && !instruction_illegal && reg_write && (instr[11:7] != 0);
    wire data_error = (mem_read || mem_write) && (align_error || !dmem_access_ok);
    wire tohost_complete = accepted_store && (mem_size == MEM_WORD) &&
                           (alu_result == TOHOST_ADDR) && (rs2[31:0] != 0);
    wire [1:0] halt_reason = tohost_complete ? COMPLETE_TOHOST :
                            halt ? (instr[20] ? COMPLETE_EBREAK : COMPLETE_ECALL) : COMPLETE_NONE;
    reg [XLEN-1:0] store_payload;

    decoder #(.XLEN(XLEN), .M_EXT(M_EXT)) decode (
        .instr(instr), .reg_write(reg_write), .alu_a_sel(alu_a_sel), .alu_b_sel(alu_b_sel),
        .alu_op(alu_op), .is_word(is_word), .mem_read(mem_read), .mem_write(mem_write),
        .mem_size(mem_size), .mem_unsigned(mem_unsigned), .branch(branch), .jal(jal), .jalr(jalr),
        .wb_sel(wb_sel), .is_muldiv(is_muldiv), .halt(halt), .illegal(decoded_illegal),
        .uses_rs1(uses_rs1), .uses_rs2(uses_rs2)
    );
    regfile #(.XLEN(XLEN), .WB_BYPASS(0)) regs (
        .clk(clk), .rst(rst), .we(rf_we), .waddr(instr[11:7]), .wdata(wb_data),
        .raddr1(uses_rs1 ? instr[19:15] : 5'd0), .raddr2(uses_rs2 ? instr[24:20] : 5'd0),
        .rdata1(rs1), .rdata2(rs2)
    );
    imm_gen #(.XLEN(XLEN)) immediate (.instr(instr), .imm(imm));
    alu #(.XLEN(XLEN)) execute (.a(alu_a), .b(alu_b), .alu_op(alu_op), .is_word(is_word), .y(alu_result));
    branch_unit #(.XLEN(XLEN)) branches (
        .a(rs1), .b(rs2), .funct3(instr[14:12]), .is_branch(branch), .pc(pc), .imm(imm),
        .branch_taken(branch_taken), .branch_target(branch_target)
    );
    lsu_align #(.XLEN(XLEN)) alignment (
        .addr_low(alu_result[ADDR_BITS-1:0]), .mem_read(mem_read), .mem_write(mem_write),
        .mem_size(mem_size), .mem_unsigned(mem_unsigned), .store_data(rs2), .mem_rdata(dmem_rdata),
        .store_wdata(dmem_wdata), .store_mask(dmem_wmask), .load_data(load_data), .access_error(align_error)
    );

    generate
        if (M_EXT != 0) begin : gen_m_reference
`ifdef SYNTHESIS
            //M in core_single is a simulation reference, not the FPGA arithmetic implementation.
            core_single_m_reference_is_simulation_only stop();
`else
            function [XLEN-1:0] reference_result;
                input [XLEN-1:0] left, right;
                input [2:0] operation;
                input word_mode;
                reg [XLEN-1:0] ua, ub, value, minimum;
                reg [2*XLEN-1:0] full_product;
                begin
                    ua = left;
                    ub = right;
                    minimum = {1'b1, {(XLEN-1){1'b0}}};
                    if ((XLEN == 64) && word_mode) begin
                        ua = {{(XLEN-32){((operation == 3'd4) || (operation == 3'd6)) && left[31]}}, left[31:0]};
                        ub = {{(XLEN-32){((operation == 3'd4) || (operation == 3'd6)) && right[31]}}, right[31:0]};
                        minimum = {{(XLEN-32){1'b1}}, 32'h80000000};
                    end
                    full_product = {2*XLEN{1'b0}};
                    value = {XLEN{1'b0}};
                    case (operation)
                        3'd0: begin full_product = ua * ub; value = full_product[XLEN-1:0]; end
                        3'd1: begin full_product = $signed(ua) * $signed(ub); value = full_product[2*XLEN-1:XLEN]; end
                        3'd2: begin
                            full_product = $signed({ua[XLEN-1], ua}) * $signed({1'b0, ub});
                            value = full_product[2*XLEN-1:XLEN];
                        end
                        3'd3: begin full_product = ua * ub; value = full_product[2*XLEN-1:XLEN]; end
                        3'd4: begin
                            if (ub == 0) value = {XLEN{1'b1}};
                            else if ((ua == minimum) && (ub == {XLEN{1'b1}})) value = minimum;
                            else value = $signed(ua) / $signed(ub);
                        end
                        3'd5: value = (ub == 0) ? {XLEN{1'b1}} : ua / ub;
                        3'd6: begin
                            if (ub == 0) value = ua;
                            else if ((ua == minimum) && (ub == {XLEN{1'b1}})) value = 0;
                            else value = $signed(ua) % $signed(ub);
                        end
                        3'd7: value = (ub == 0) ? ua : ua % ub;
                        default: value = {XLEN{1'b0}};
                    endcase
                    reference_result = value;
                    if ((XLEN == 64) && word_mode)
                        reference_result = {{(XLEN-32){value[31]}}, value[31:0]};
                end
            endfunction
            assign m_result = reference_result(rs1, rs2, instr[14:12], is_word);
`endif
        end else begin : gen_base_i
            assign m_result = {XLEN{1'b0}};
        end
    endgenerate

    assign imem_addr = pc;
    assign dmem_addr = alu_result;
    assign dmem_size = mem_size;
    assign dmem_write = mem_write;
    assign dmem_valid = running && fetch_ok && !instruction_illegal && !align_error && (mem_read || mem_write);
    assign completion_pending = 1'b0; //no pipeline needs draining in the single-cycle core.

    //select ALU inputs and keep only the original store-size bytes for the instruction record.
    always @(*) begin
        alu_a = {XLEN{1'b0}};
        case (alu_a_sel)
            ALU_A_RS1: alu_a = rs1;
            ALU_A_PC: alu_a = pc;
            default: alu_a = {XLEN{1'b0}};
        endcase
        store_payload = {XLEN{1'b0}};
        case (mem_size)
            MEM_BYTE: store_payload = {{(XLEN-8){1'b0}}, rs2[7:0]};
            MEM_HALF: store_payload = {{(XLEN-16){1'b0}}, rs2[15:0]};
            MEM_WORD: store_payload = {{(XLEN-32){1'b0}}, rs2[31:0]};
            MEM_DOUBLE: store_payload = rs2;
            default: store_payload = {XLEN{1'b0}};
        endcase
    end

    //apply one instruction and register its record on the same rising edge.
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
            pc <= RESET_PC;
            order <= 64'd0;
            completed <= 1'b0;
            completion_reason <= COMPLETE_NONE;
            completion_status <= 32'b0;
            illegal_seen <= 1'b0;
            access_error <= 1'b0;
        end else if (!completed) begin
            pc <= next_pc;
            order <= order + 64'd1;
            retire_valid <= 1'b1;
            retire_order <= order;
            retire_pc <= pc;
            retire_instr <= instr;
            retire_next_pc <= next_pc;
            retire_rd_we <= rf_we;
            retire_rd <= rf_we ? instr[11:7] : 5'd0;
            retire_rd_value <= rf_we ? wb_data : {XLEN{1'b0}};
            if (accepted_store) begin
                retire_mem_we <= 1'b1;
                retire_mem_addr <= alu_result;
                retire_mem_size <= mem_size;
                retire_mem_mask <= dmem_wmask;
                retire_mem_data <= store_payload;
            end
            retire_halt_reason <= halt_reason;
            if (!fetch_ok || (fetch_ok && !instruction_illegal && data_error))
                access_error <= 1'b1;
            if (instruction_illegal)
                illegal_seen <= 1'b1;
            if (halt_reason != COMPLETE_NONE) begin
                completed <= 1'b1;
                completion_reason <= halt_reason;
                completion_status <= tohost_complete ? rs2[31:0] : 32'b0;
            end
        end
    end

endmodule
