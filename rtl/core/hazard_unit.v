`default_nettype none

module hazard_unit (
    input  wire       id_valid,
    input  wire       id_uses_rs1,
    input  wire       id_uses_rs2,
    input  wire [4:0] id_rs1,
    input  wire [4:0] id_rs2,
    input  wire       ex_valid,
    input  wire       ex_mem_read,
    input  wire       ex_reg_write,
    input  wire [4:0] ex_rd,
    output wire       pc_stall,
    output wire       ifid_stall,
    output wire       idex_flush
);
    //only a real load writing a nonzero register can make the next instruction wait.
    wire load_writer = ex_valid && ex_mem_read && ex_reg_write && (ex_rd != 5'd0);
    wire source_match = (id_uses_rs1 && (id_rs1 == ex_rd)) ||
                        (id_uses_rs2 && (id_rs2 == ex_rd));

    //hold the consumer for one cycle; the load moves on while EX receives a bubble.
    assign pc_stall = id_valid && load_writer && source_match;
    assign ifid_stall = pc_stall;
    assign idex_flush = pc_stall;

endmodule
