`default_nettype none

module reset_sync (
    input  wire clk,
    input  wire reset_req,
    output wire rst
);

    (* ASYNC_REG = "TRUE" *)
    reg [1:0] reset_ff = 2'b11;

    //assert reset immediately; release it after two clock edges.
    always @(posedge clk or posedge reset_req) begin
        if (reset_req)
            reset_ff <= 2'b11;
        else
            reset_ff <= {reset_ff[0], 1'b0};
    end

    assign rst = reset_ff[1];

endmodule
