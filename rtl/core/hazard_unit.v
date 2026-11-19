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
    input  wire       rst,
    input  wire       ex_redirect_req,
    input  wire       ex_halt,
    input  wire       mem_complete,
    input  wire       completion_pending,
    input  wire       completed,
    input  wire       md_wait,
    output reg        pc_redirect,
    output reg        pc_stall,
    output reg        ifid_stall,
    output reg        ifid_flush,
    output reg        idex_flush,
    output reg        exmem_flush,
    output reg        fetch_stop,
    output reg        idex_stall,
    output reg        md_cancel
);
    //only a real load writing a nonzero register can make the next instruction wait.
    wire load_writer = ex_valid && ex_mem_read && ex_reg_write && (ex_rd != 5'd0);
    wire source_match = (id_uses_rs1 && (id_rs1 == ex_rd)) ||
                        (id_uses_rs2 && (id_rs2 == ex_rd));

    //oldest action wins; clearing a stage input does not stop its old contents advancing.
    always @(*) begin
        pc_redirect = 1'b0;
        pc_stall = 1'b0;
        ifid_stall = 1'b0;
        ifid_flush = 1'b0;
        idex_flush = 1'b0;
        exmem_flush = 1'b0;
        fetch_stop = 1'b0;
        idex_stall = 1'b0;
        md_cancel = 1'b0;

        if (rst || completed || mem_complete || completion_pending) begin
            pc_stall = 1'b1;
            ifid_flush = 1'b1;
            idex_flush = 1'b1;
            exmem_flush = 1'b1;
            fetch_stop = 1'b1;
            md_cancel = 1'b1;
        end else if (ex_halt) begin
            //the EX halt itself must reach MEM/WB; remove only instructions behind it.
            pc_stall = 1'b1;
            ifid_flush = 1'b1;
            idex_flush = 1'b1;
            fetch_stop = 1'b1;
            md_cancel = 1'b1;
        end else if (ex_redirect_req) begin
            pc_redirect = 1'b1;
            ifid_flush = 1'b1;
            idex_flush = 1'b1;
            md_cancel = 1'b1;
        end else if (md_wait) begin
            //keep this EX instruction, but let older MEM/WB drain without replaying it.
            pc_stall = 1'b1;
            ifid_stall = 1'b1;
            idex_stall = 1'b1;
            exmem_flush = 1'b1;
        end else if (id_valid && load_writer && source_match) begin
            //the load advances while the consumer waits and EX receives a bubble.
            pc_stall = 1'b1;
            ifid_stall = 1'b1;
            idex_flush = 1'b1;
        end
    end

endmodule
