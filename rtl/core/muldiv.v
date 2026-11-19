`default_nettype none

module muldiv #(
    parameter integer XLEN = 32
) (
    input  wire            clk,
    input  wire            rst,
    input  wire            cancel,
    input  wire            start,
    input  wire [2:0]      funct3,
    input  wire            is_word,
    input  wire [XLEN-1:0] a,
    input  wire [XLEN-1:0] b,
    output reg             busy,
    output reg             done,
    output reg  [XLEN-1:0] result
);
    localparam [2:0] IDLE = 3'd0, MUL_PRODUCT = 3'd1, MUL_FINISH = 3'd2,
                     DIV_RUN = 3'd3, DIV_FINISH = 3'd4;
    localparam [6:0] FULL_STEPS = (XLEN == 64) ? 7'd64 : 7'd32;
    reg [2:0] state, operation;
    reg word_operation, negative_quotient, negative_remainder;
    reg signed [XLEN:0] multiply_a, multiply_b;
    reg signed [2*XLEN-1:0] product;
    reg [XLEN-1:0] quotient, divisor;
    reg [XLEN-1:0] remainder;
    reg [6:0] steps;

    wire word_mode = (XLEN == 64) && is_word;
    wire signed_divide = !funct3[0];
    reg [XLEN-1:0] selected_a, selected_b;
    //W division uses only low 32 bits; signed division first extends their signs.
    always @(*) begin
        selected_a = a;
        selected_b = b;
        if (word_mode) begin
            selected_a = {{(XLEN-32){1'b0}}, a[31:0]};
            selected_b = {{(XLEN-32){1'b0}}, b[31:0]};
            if (funct3[2] && signed_divide) begin
                selected_a = {{(XLEN-32){a[31]}}, a[31:0]};
                selected_b = {{(XLEN-32){b[31]}}, b[31:0]};
            end
        end
    end

    wire sign_a = signed_divide && selected_a[XLEN-1];
    wire sign_b = signed_divide && selected_b[XLEN-1];
    wire [XLEN-1:0] magnitude_a = sign_a ? (~selected_a + {{(XLEN-1){1'b0}}, 1'b1}) : selected_a;
    wire [XLEN-1:0] magnitude_b = sign_b ? (~selected_b + {{(XLEN-1){1'b0}}, 1'b1}) : selected_b;
    wire [XLEN-1:0] minimum = word_mode ? {{(XLEN-32){1'b1}}, 32'h80000000} :
                                           {1'b1, {(XLEN-1){1'b0}}};
    wire [XLEN:0] trial_remainder = {remainder, quotient[XLEN-1]};
    wire subtract_divisor = trial_remainder >= {1'b0, divisor};
    wire [XLEN-1:0] signed_quotient = negative_quotient ?
        (~quotient + {{(XLEN-1){1'b0}}, 1'b1}) : quotient;
    wire [XLEN-1:0] signed_remainder = negative_remainder ?
        (~remainder[XLEN-1:0] + {{(XLEN-1){1'b0}}, 1'b1}) : remainder[XLEN-1:0];

    function [XLEN-1:0] finish_value;
        input [XLEN-1:0] value;
        input word_result;
        begin
            finish_value = value;
            if ((XLEN == 64) && word_result)
                finish_value = {{(XLEN-32){value[31]}}, value[31:0]};
        end
    endfunction

    always @(posedge clk) begin
        if (rst || cancel) begin
            state <= IDLE;
            operation <= 3'd0;
            word_operation <= 1'b0;
            negative_quotient <= 1'b0;
            negative_remainder <= 1'b0;
            multiply_a <= {(XLEN+1){1'b0}};
            multiply_b <= {(XLEN+1){1'b0}};
            product <= {(2*XLEN){1'b0}};
            quotient <= {XLEN{1'b0}};
            divisor <= {XLEN{1'b0}};
            remainder <= {XLEN{1'b0}};
            steps <= 7'd0;
            busy <= 1'b0;
            done <= 1'b0;
            result <= {XLEN{1'b0}};
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: begin
                    busy <= 1'b0;
                    if (start) begin
                        operation <= funct3;
                        word_operation <= word_mode;
                        if (!funct3[2]) begin
                            //the extra sign bit supports signed/signed, signed/unsigned and unsigned products.
                            multiply_a <= {((funct3 == 3'd1) || (funct3 == 3'd2)) && selected_a[XLEN-1], selected_a};
                            multiply_b <= {(funct3 == 3'd1) && selected_b[XLEN-1], selected_b};
                            busy <= 1'b1;
                            state <= MUL_PRODUCT;
                        end else if (selected_b == {XLEN{1'b0}}) begin
                            result <= finish_value(funct3[1] ? selected_a : {XLEN{1'b1}}, word_mode);
                            done <= 1'b1;
                        end else if (signed_divide && (selected_a == minimum) &&
                                     (selected_b == {XLEN{1'b1}})) begin
                            result <= finish_value(funct3[1] ? {XLEN{1'b0}} : minimum, word_mode);
                            done <= 1'b1;
                        end else begin
                            negative_quotient <= sign_a ^ sign_b;
                            negative_remainder <= sign_a;
                            //align a W dividend with the top bit so only 32 iterations are needed.
                            quotient <= word_mode ? magnitude_a << (XLEN-32) : magnitude_a;
                            divisor <= magnitude_b;
                            remainder <= {XLEN{1'b0}};
                            steps <= word_mode ? 7'd32 : FULL_STEPS;
                            busy <= 1'b1;
                            state <= DIV_RUN;
                        end
                    end
                end
                MUL_PRODUCT: begin
                    product <= multiply_a * multiply_b;
                    state <= MUL_FINISH;
                end
                MUL_FINISH: begin
                    result <= finish_value((operation == 3'd0) ? product[XLEN-1:0] :
                                                                 product[2*XLEN-1:XLEN], word_operation);
                    busy <= 1'b0;
                    done <= 1'b1;
                    state <= IDLE;
                end
                DIV_RUN: begin
                    quotient <= {quotient[XLEN-2:0], subtract_divisor};
                    //after subtraction the remainder is below divisor and fits in XLEN bits.
                    remainder <= subtract_divisor ? trial_remainder[XLEN-1:0] - divisor : trial_remainder[XLEN-1:0];
                    steps <= steps - 7'd1;
                    if (steps == 7'd1) state <= DIV_FINISH;
                end
                DIV_FINISH: begin
                    result <= finish_value(operation[1] ? signed_remainder : signed_quotient, word_operation);
                    busy <= 1'b0;
                    done <= 1'b1;
                    state <= IDLE;
                end
                default: begin
                    state <= IDLE;
                    busy <= 1'b0;
                end
            endcase
        end
    end
endmodule
