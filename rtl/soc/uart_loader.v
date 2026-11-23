`default_nettype none

module uart_loader #(
    parameter integer XLEN = 32,
    parameter integer M_EXT = 0,
    parameter integer CLK_FREQ = 50000000,
    parameter [XLEN-1:0] IMEM_BASE = 0,
    parameter integer IMEM_BYTES = 16384,
    parameter [XLEN-1:0] DMEM_BASE = 'h10000,
    parameter integer DMEM_BYTES = 16384
) (
    input  wire clk,
    input  wire rst,
    input  wire load_mode,
    input  wire [7:0] rx_data,
    input  wire rx_valid,
    input  wire rx_error,
    input  wire tx_busy,
    input  wire mem_accept,
    output reg [7:0] tx_data,
    output reg tx_start,
    output wire cpu_hold,
    output reg image_valid,
    output wire mem_we,
    output wire [XLEN-1:0] mem_addr,
    output wire [7:0] mem_data
);
    localparam [3:0] MAGIC0 = 4'd0, MAGIC1 = 4'd1, HEADER = 4'd2,
                     PAYLOAD = 4'd3, CRC_LOW = 4'd4, CRC_HIGH = 4'd5,
                     CHECK = 4'd6, COMMIT = 4'd7, BUILD = 4'd8,
                     BUILD_HIGH = 4'd9, SEND = 4'd10, SENT = 4'd11;
    localparam [7:0] INFO = 8'h49, BEGIN_LOAD = 8'h42, LOAD = 8'h4c,
                     GO = 8'h47, OK = 8'h4b, ERROR = 8'h45;
    localparam [31:0] I_BYTES = IMEM_BYTES, D_BYTES = DMEM_BYTES;
    localparam [31:0] TIMEOUT_LAST = (CLK_FREQ >= 4) ? CLK_FREQ / 4 - 1 : 0;
    localparam [7:0] XLEN_BYTE = XLEN[7:0];
    wire [63:0] ibase, dbase;
    generate
        if (XLEN == 64) begin : bases64
            assign ibase = IMEM_BASE;
            assign dbase = DMEM_BASE;
        end else begin : bases32
            assign ibase = {32'd0, IMEM_BASE};
            assign dbase = {32'd0, DMEM_BASE};
        end
    endgenerate

    reg [3:0] state, header_index;
    reg mode_before, session_active, data_region, complete_image;
    reg [7:0] operation;
    reg [15:0] packet_seq, length, crc, received_crc, expected_sequence;
    reg [63:0] address, expected_address;
    reg [31:0] remaining, idle_cycles;
    reg [8:0] payload_index, commit_index;
    reg [XLEN-1:0] write_address;
    reg [7:0] buffer [0:255];

    reg cached;
    reg [7:0] last_operation;
    reg [15:0] last_sequence, last_length, last_crc;
    reg [63:0] last_address;

    reg [7:0] reply_operation, reply_command, reply_error;
    reg [15:0] reply_sequence, reply_length, reply_crc;
    reg [5:0] build_index, send_index, reply_last;
    reg tx_seen;
    reg [7:0] reply [0:63];
    reg [7:0] build_byte;
    wire receiving = (state >= MAGIC1) && (state <= CRC_HIGH);
    wire duplicate = cached && (operation == last_operation) &&
        (packet_seq == last_sequence) && (address == last_address) &&
        (length == last_length) && (received_crc == last_crc);

    //memory writes occur only after a complete packet has passed every check.
    assign mem_we = (state == COMMIT) && load_mode && !rst;
    assign mem_addr = write_address;
    assign mem_data = (state == COMMIT) ? buffer[commit_index[7:0]] : 8'd0;
    assign cpu_hold = load_mode || !image_valid || (state != MAGIC0) || tx_busy || tx_start;

    function [15:0] crc_byte;
        input [15:0] previous;
        input [7:0] value;
        reg [15:0] work;
        integer bit_index;
        begin
            work = previous ^ {value, 8'd0};
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
                work = work[15] ? (work << 1) ^ 16'h1021 : work << 1;
            crc_byte = work;
        end
    endfunction

    function [7:0] capability_byte;
        input [5:0] index;
        begin
            capability_byte = 8'd0;
            case (index)
                0: capability_byte = 8'd1;
                1: capability_byte = XLEN_BYTE;
                2: capability_byte = (M_EXT != 0) ? 8'd1 : 8'd0;
                3: capability_byte = {6'd0, image_valid, load_mode};
                4: capability_byte = 8'd0; //maximum packet data length is 256.
                5: capability_byte = 8'd1;
                default: begin
                    if (index < 14) capability_byte = ibase[8*(index-6) +: 8];
                    else if (index < 18) capability_byte = I_BYTES[8*(index-14) +: 8];
                    else if (index < 26) capability_byte = dbase[8*(index-18) +: 8];
                    else if (index < 30) capability_byte = D_BYTES[8*(index-26) +: 8];
                end
            endcase
        end
    endfunction

    wire [15:0] receive_crc_next = crc_byte(crc, rx_data);
    wire [15:0] reply_crc_next = crc_byte(reply_crc, build_byte);
    always @(*) begin
        build_byte = 8'd0;
        case (build_index)
            0: build_byte = 8'h55;
            1: build_byte = 8'haa;
            2: build_byte = reply_operation;
            3: build_byte = reply_sequence[7:0];
            4: build_byte = reply_sequence[15:8];
            13: build_byte = reply_length[7:0];
            14: build_byte = reply_length[15:8];
            default: begin
                if (build_index >= 15) begin
                    if (reply_operation == INFO)
                        build_byte = capability_byte(build_index - 6'd15);
                    else build_byte = (reply_operation == OK) ? reply_command : reply_error;
                end
            end
        endcase
    end

    task respond;
        input [7:0] kind;
        input [7:0] error_code;
        begin
            reply_operation <= kind;
            reply_command <= operation;
            reply_error <= error_code;
            reply_sequence <= packet_seq;
            reply_length <= (kind == INFO) ? 16'd30 : 16'd1;
            reply_crc <= 16'hffff;
            build_index <= 6'd0;
            state <= BUILD;
        end
    endtask

    task reject;
        input [7:0] error_code;
        begin
            image_valid <= 1'b0;
            respond(ERROR, error_code);
        end
    endtask

    task remember_packet;
        begin
            cached <= 1'b1;
            last_operation <= operation;
            last_sequence <= packet_seq;
            last_address <= address;
            last_length <= length;
            last_crc <= received_crc;
        end
    endtask

    always @(posedge clk) begin
        if (rst) begin
            state <= MAGIC0;
            mode_before <= 1'b0;
            image_valid <= 1'b0;
            session_active <= 1'b0;
            data_region <= 1'b0;
            complete_image <= 1'b0;
            header_index <= 4'd0;
            operation <= 8'd0;
            packet_seq <= 16'hffff;
            address <= 64'd0;
            length <= 16'd0;
            crc <= 16'hffff;
            received_crc <= 16'd0;
            expected_sequence <= 16'd1;
            expected_address <= ibase;
            remaining <= I_BYTES;
            idle_cycles <= 32'd0;
            payload_index <= 9'd0;
            commit_index <= 9'd0;
            write_address <= {XLEN{1'b0}};
            cached <= 1'b0;
            last_operation <= 8'd0;
            last_sequence <= 16'd0;
            last_address <= 64'd0;
            last_length <= 16'd0;
            last_crc <= 16'd0;
            reply_operation <= 8'd0;
            reply_command <= 8'd0;
            reply_error <= 8'd0;
            reply_sequence <= 16'd0;
            reply_length <= 16'd0;
            reply_crc <= 16'hffff;
            build_index <= 6'd0;
            send_index <= 6'd0;
            reply_last <= 6'd0;
            tx_seen <= 1'b0;
            tx_start <= 1'b0;
            tx_data <= 8'd0;
        end else begin
            tx_start <= 1'b0;
            mode_before <= load_mode;
            if (!receiving || rx_valid) idle_cycles <= 32'd0;
            else idle_cycles <= idle_cycles + 32'd1;

            if (load_mode && !mode_before) begin
                //entering load mode invalidates the old application before any byte is written.
                image_valid <= 1'b0;
                session_active <= 1'b0;
                complete_image <= 1'b0;
                cached <= 1'b0;
                idle_cycles <= 32'd0;
                state <= MAGIC0;
            end else if (!load_mode && mode_before && (receiving || (state == CHECK) || (state == COMMIT))) begin
                image_valid <= 1'b0;
                session_active <= 1'b0;
                state <= MAGIC0;
            end else if (load_mode && rx_error && ((state <= CHECK) || (state == MAGIC0))) begin
                reject(8'd8);
            end else if (receiving && !rx_valid && (idle_cycles >= TIMEOUT_LAST)) begin
                reject(8'd9);
            end else begin
                case (state)
                    MAGIC0: if (load_mode && rx_valid && (rx_data == 8'h55)) state <= MAGIC1;
                    MAGIC1: if (rx_valid) begin
                        if (rx_data == 8'haa) begin
                            header_index <= 4'd0;
                            operation <= 8'd0;
                            packet_seq <= 16'hffff;
                            address <= 64'd0;
                            length <= 16'd0;
                            crc <= 16'hffff;
                            state <= HEADER;
                        end else if (rx_data != 8'h55) state <= MAGIC0;
                    end
                    HEADER: if (rx_valid) begin
                        crc <= receive_crc_next;
                        case (header_index)
                            0: operation <= rx_data;
                            1: packet_seq[7:0] <= rx_data;
                            2: packet_seq[15:8] <= rx_data;
                            11: length[7:0] <= rx_data;
                            12: begin
                                length[15:8] <= rx_data;
                                payload_index <= 9'd0;
                                if ({rx_data, length[7:0]} > 16'd256) reject(8'd3);
                                else state <= ({rx_data, length[7:0]} == 16'd0) ? CRC_LOW : PAYLOAD;
                            end
                            default: address[8*(header_index-4'd3) +: 8] <= rx_data;
                        endcase
                        header_index <= header_index + 4'd1;
                    end
                    PAYLOAD: if (rx_valid) begin
                        buffer[payload_index[7:0]] <= rx_data;
                        crc <= receive_crc_next;
                        payload_index <= payload_index + 9'd1;
                        if (payload_index + 9'd1 == length[8:0]) state <= CRC_LOW;
                    end
                    CRC_LOW: if (rx_valid) begin received_crc[7:0] <= rx_data; state <= CRC_HIGH; end
                    CRC_HIGH: if (rx_valid) begin received_crc[15:8] <= rx_data; state <= CHECK; end
                    CHECK: begin
                        if (!load_mode) reject(8'd6);
                        else if (received_crc != crc) reject(8'd1);
                        else if ((operation != INFO) && (operation != BEGIN_LOAD) &&
                                 (operation != LOAD) && (operation != GO)) reject(8'd2);
                        else if ((operation != LOAD) && ((length != 0) || (address != 0))) reject(8'd3);
                        else if (operation == INFO) respond(INFO, 8'd0);
                        else if (duplicate) begin
                            //an ACK may be lost; an identical retry must not write the packet twice.
                            if (operation == GO) image_valid <= 1'b1;
                            respond(OK, 8'd0);
                        end else if (operation == BEGIN_LOAD) begin
                            if (packet_seq != 16'd0) reject(8'd5);
                            else begin
                                image_valid <= 1'b0;
                                session_active <= 1'b1;
                                data_region <= 1'b0;
                                complete_image <= 1'b0;
                                expected_address <= ibase;
                                remaining <= I_BYTES;
                                expected_sequence <= 16'd1;
                                remember_packet;
                                respond(OK, 8'd0);
                            end
                        end else if (!session_active) reject(8'd6);
                        else if (packet_seq != expected_sequence) reject(8'd5);
                        else if (operation == LOAD) begin
                            if ((length == 16'd0) || (length > 16'd256)) reject(8'd3);
                            else if (complete_image || (address != expected_address) ||
                                     ({16'd0, length} > remaining)) reject(8'd4);
                            else begin
                                write_address <= address[XLEN-1:0];
                                commit_index <= 9'd0;
                                state <= COMMIT;
                            end
                        end else if (!complete_image) reject(8'd7);
                        else begin
                            image_valid <= 1'b1;
                            expected_sequence <= expected_sequence + 16'd1;
                            remember_packet;
                            respond(OK, 8'd0);
                        end
                    end
                    COMMIT: begin
                        if (!mem_accept) reject(8'd10);
                        else if (commit_index + 9'd1 == length[8:0]) begin
                            if (remaining == {16'd0, length}) begin
                                if (!data_region) begin
                                    data_region <= 1'b1;
                                    expected_address <= dbase;
                                    remaining <= D_BYTES;
                                end else begin
                                    complete_image <= 1'b1;
                                    remaining <= 32'd0;
                                end
                            end else begin
                                remaining <= remaining - {16'd0, length};
                                expected_address <= expected_address + {48'd0, length};
                            end
                            expected_sequence <= expected_sequence + 16'd1;
                            remember_packet;
                            respond(OK, 8'd0);
                        end else begin
                            commit_index <= commit_index + 9'd1;
                            write_address <= write_address + {{(XLEN-1){1'b0}}, 1'b1};
                        end
                    end
                    BUILD: begin
                        if (build_index < 6'd15 + reply_length[5:0]) begin
                            reply[build_index] <= build_byte;
                            if (build_index >= 6'd2) reply_crc <= reply_crc_next;
                            build_index <= build_index + 6'd1;
                        end else begin
                            reply[build_index] <= reply_crc[7:0];
                            state <= BUILD_HIGH;
                        end
                    end
                    BUILD_HIGH: begin
                        reply[build_index+6'd1] <= reply_crc[15:8];
                        reply_last <= build_index + 6'd1;
                        send_index <= 6'd0;
                        state <= SEND;
                    end
                    SEND: if (!tx_busy) begin
                        tx_data <= reply[send_index];
                        tx_start <= 1'b1;
                        tx_seen <= 1'b0;
                        state <= SENT;
                    end
                    SENT: begin
                        if (tx_busy) tx_seen <= 1'b1;
                        else if (tx_seen) begin
                            if (send_index == reply_last) state <= MAGIC0;
                            else begin send_index <= send_index + 6'd1; state <= SEND; end
                        end
                    end
                    default: state <= MAGIC0;
                endcase
            end
        end
    end
endmodule
