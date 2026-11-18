`default_nettype none

module forward_unit (
    input  wire       ex_valid,
    input  wire [4:0] ex_rs1,
    input  wire [4:0] ex_rs2,
    input  wire       exmem_valid,
    input  wire       exmem_reg_write,
    input  wire       exmem_mem_read,
    input  wire [4:0] exmem_rd,
    input  wire       memwb_valid,
    input  wire       memwb_reg_write,
    input  wire [4:0] memwb_rd,
    output reg  [1:0] forward_a,
    output reg  [1:0] forward_b
);
    `include "rv_defs.vh"

    //a load's EX/MEM result is its address; only its final WB data can be forwarded.
    wire exmem_ready = exmem_valid && exmem_reg_write && !exmem_mem_read && (exmem_rd != 5'd0);
    wire memwb_ready = memwb_valid && memwb_reg_write && (memwb_rd != 5'd0);

    //choose each source independently; the newer EX/MEM result takes priority.
    always @(*) begin
        forward_a = FORWARD_REG;
        forward_b = FORWARD_REG;

        if (ex_valid) begin
            if (exmem_ready && (exmem_rd == ex_rs1))
                forward_a = FORWARD_EXMEM;
            else if (memwb_ready && (memwb_rd == ex_rs1))
                forward_a = FORWARD_MEMWB;

            if (exmem_ready && (exmem_rd == ex_rs2))
                forward_b = FORWARD_EXMEM;
            else if (memwb_ready && (memwb_rd == ex_rs2))
                forward_b = FORWARD_MEMWB;
        end
    end

endmodule
