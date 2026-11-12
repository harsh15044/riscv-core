`default_nettype none

module tb_lsu_align;
    parameter integer XLEN = 32;
    localparam integer BYTE_LANES = XLEN / 8;
    localparam integer ADDR_BITS = (XLEN == 64) ? 3 : 2;
    localparam integer EXPECTED_CHECKS = 16 + ((XLEN == 64) ? 8 : 0) +
                                        1024 * BYTE_LANES + 24 * BYTE_LANES * XLEN;
    localparam [XLEN-1:0] ZERO = {XLEN{1'b0}};
    localparam [XLEN-1:0] ONE = {{(XLEN-1){1'b0}}, 1'b1};
    localparam [XLEN-1:0] ALL_ONES = {XLEN{1'b1}};
    localparam [XLEN-1:0] SIGNED_C3 = {{(XLEN-8){1'b1}}, 8'hc3};
    localparam [XLEN-1:0] SIGNED_80C3 = {{(XLEN-16){1'b1}}, 16'h80c3};
    localparam [XLEN-1:0] SIGNED_WORD = {{(XLEN-32){1'b1}}, 32'h89abcdef};
    localparam [XLEN-1:0] TOP_BYTE_ONE = {8'h01, {(XLEN-8){1'b0}}};
    localparam [XLEN-1:0] LANE_PATTERN = 64'h807fff0180ff007f;
    localparam [BYTE_LANES-1:0] NO_BYTES = {BYTE_LANES{1'b0}};
    localparam [BYTE_LANES-1:0] ALL_BYTES = {BYTE_LANES{1'b1}};
    localparam [BYTE_LANES-1:0] TOP_BYTE = {1'b1, {(BYTE_LANES-1){1'b0}}};
    localparam [BYTE_LANES-1:0] LOW_WORD = {{(BYTE_LANES-4){1'b0}}, 4'b1111};

    reg [ADDR_BITS-1:0] addr_low;
    reg mem_read, mem_write, mem_unsigned;
    reg [1:0] mem_size;
    reg [XLEN-1:0] store_data, mem_rdata;
    wire [XLEN-1:0] store_wdata, load_data;
    wire [BYTE_LANES-1:0] store_mask;
    wire access_error;
    integer checks, failures, size_index, offset, request_index, unsigned_index;
    integer pattern_index, bit_index, invert_index, byte_value;
    reg [XLEN-1:0] edge_values [0:7];
    reg [XLEN-1:0] walking, source_word, memory_word;

    lsu_align #(.XLEN(XLEN)) dut (
        .addr_low(addr_low), .mem_read(mem_read), .mem_write(mem_write),
        .mem_size(mem_size), .mem_unsigned(mem_unsigned),
        .store_data(store_data), .mem_rdata(mem_rdata),
        .store_wdata(store_wdata), .store_mask(store_mask),
        .load_data(load_data), .access_error(access_error)
    );

    //Check every output and apply the byte enables to a test memory word.
    task check_case;
        input [8*40-1:0] name;
        input integer lane;
        input read_enable, write_enable;
        input [1:0] size;
        input unsigned_load;
        input [XLEN-1:0] source, read_word;
        input [XLEN-1:0] expected_store;
        input [BYTE_LANES-1:0] expected_mask;
        input [XLEN-1:0] expected_load;
        input expected_error;
        input [XLEN-1:0] expected_memory;
        integer byte_index;
        reg [XLEN-1:0] written_memory;
        begin
            addr_low = lane[ADDR_BITS-1:0];
            mem_read = read_enable; mem_write = write_enable;
            mem_size = size; mem_unsigned = unsigned_load;
            store_data = source; mem_rdata = read_word;
            #1;
            written_memory = read_word;
            for (byte_index = 0; byte_index < BYTE_LANES; byte_index = byte_index + 1)
                if (store_mask[byte_index])
                    written_memory[8*byte_index +: 8] = store_wdata[8*byte_index +: 8];
            checks = checks + 1;
            if ((store_wdata !== expected_store) || (store_mask !== expected_mask) ||
                (load_data !== expected_load) || (access_error !== expected_error) ||
                (written_memory !== expected_memory)) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL %0s lane=%0d read=%b write=%b size=%0d unsigned=%b store=%h/%h mask=%h/%h load=%h/%h error=%b/%b memory=%h/%h",
                             name, lane, read_enable, write_enable, size, unsigned_load,
                             store_wdata, expected_store, store_mask, expected_mask,
                             load_data, expected_load, access_error, expected_error,
                             written_memory, expected_memory);
            end
        end
    endtask

    //Build expectations byte by byte, independently of the RTL shifts and sign concatenations.
    task check_model;
        input [8*40-1:0] name;
        input integer lane;
        input read_enable, write_enable;
        input [1:0] size;
        input unsigned_load;
        input [XLEN-1:0] source, read_word;
        integer bytes, byte_index, result_bit;
        reg [XLEN-1:0] expected_store, expected_load, expected_memory;
        reg [BYTE_LANES-1:0] expected_mask;
        reg expected_error;
        begin
            case (size)
                0: bytes = 1;
                1: bytes = 2;
                2: bytes = 4;
                default: bytes = 8;
            endcase
            expected_store = ZERO; expected_load = ZERO;
            expected_mask = NO_BYTES; expected_error = 0;
            expected_memory = read_word;
            if (read_enable || write_enable) begin
                if ((read_enable && write_enable) || (bytes > BYTE_LANES) ||
                    ((lane % bytes) != 0)) begin
                    expected_error = 1;
                end else if (write_enable) begin
                    for (byte_index = lane; byte_index < BYTE_LANES; byte_index = byte_index + 1)
                        expected_store[8*byte_index +: 8] = source[8*(byte_index-lane) +: 8];
                    for (byte_index = 0; byte_index < bytes; byte_index = byte_index + 1) begin
                        expected_mask[lane+byte_index] = 1;
                        expected_memory[8*(lane+byte_index) +: 8] = source[8*byte_index +: 8];
                    end
                end else begin
                    for (byte_index = 0; byte_index < bytes; byte_index = byte_index + 1)
                        expected_load[8*byte_index +: 8] = read_word[8*(lane+byte_index) +: 8];
                    if (!unsigned_load && expected_load[8*bytes-1])
                        for (result_bit = 8*bytes; result_bit < XLEN; result_bit = result_bit + 1)
                            expected_load[result_bit] = 1;
                end
            end
            check_case(name, lane, read_enable, write_enable, size, unsigned_load,
                       source, read_word, expected_store, expected_mask,
                       expected_load, expected_error, expected_memory);
        end
    endtask

    initial begin
        checks = 0; failures = 0;
        addr_low = 0; mem_read = 0; mem_write = 0; mem_size = 0;
        mem_unsigned = 0; store_data = ZERO; mem_rdata = ZERO;
        if ((XLEN != 32) && (XLEN != 64)) begin
            $display("FAIL unsupported XLEN=%0d", XLEN);
            $finish_and_return(1);
        end

        //D1: known byte positions, signed values, inactive paths and error transitions.
        check_case("SB lane 2 preserves neighbours", 2, 0, 1, 0, 0,
                   'haa, 'h80c32211, 'h00aa0000, 'h4, ZERO, 0, 'h80aa2211);
        check_case("SH lane 2 preserves neighbours", 2, 0, 1, 1, 0,
                   'hbbaa, 'h80c32211, 'hbbaa0000, 'hc, ZERO, 0, 'hbbaa2211);
        check_case("LB lane 2 sign extension", 2, 1, 0, 0, 0,
                   ALL_ONES, 'h80c32211, ZERO, NO_BYTES, SIGNED_C3, 0, 'h80c32211);
        check_case("LBU lane 2 zero extension", 2, 1, 0, 0, 1,
                   ALL_ONES, 'h80c32211, ZERO, NO_BYTES, 'hc3, 0, 'h80c32211);
        check_case("LH lane 2 sign extension", 2, 1, 0, 1, 0,
                   ZERO, 'h80c32211, ZERO, NO_BYTES, SIGNED_80C3, 0, 'h80c32211);
        check_case("LHU lane 2 zero extension", 2, 1, 0, 1, 1,
                   ZERO, 'h80c32211, ZERO, NO_BYTES, 'h80c3, 0, 'h80c32211);
        check_case("SW low word", 0, 0, 1, 2, 0,
                   'h89abcdef, 'h11223344, 'h89abcdef, LOW_WORD, ZERO, 0, 'h89abcdef);
        check_case("LW sign extension", 0, 1, 0, 2, 0,
                   ZERO, 'h89abcdef, ZERO, NO_BYTES, SIGNED_WORD, 0, 'h89abcdef);
        check_case("misaligned halfword load", 1, 1, 0, 1, 0,
                   ALL_ONES, ALL_ONES, ZERO, NO_BYTES, ZERO, 1, ALL_ONES);
        check_case("misaligned word store", 2, 0, 1, 2, 0,
                   ALL_ONES, ALL_ONES, ZERO, NO_BYTES, ZERO, 1, ALL_ONES);
        check_case("conflicting read and write", 0, 1, 1, 0, 0,
                   ALL_ONES, ALL_ONES, ZERO, NO_BYTES, ZERO, 1, ALL_ONES);
        check_case("idle clears error", BYTE_LANES-1, 0, 0, 3, 1,
                   ALL_ONES, ALL_ONES, ZERO, NO_BYTES, ZERO, 0, ALL_ONES);
        check_case("last byte signed load", BYTE_LANES-1, 1, 0, 0, 0,
                   ZERO, ALL_ONES, ZERO, NO_BYTES, ALL_ONES, 0, ALL_ONES);
        check_case("last byte store", BYTE_LANES-1, 0, 1, 0, 0,
                   ONE, ZERO, TOP_BYTE_ONE, TOP_BYTE, ZERO, 0, TOP_BYTE_ONE);
        check_case("idle clears store outputs", 0, 0, 0, 0, 0,
                   ALL_ONES, ALL_ONES, ZERO, NO_BYTES, ZERO, 0, ALL_ONES);
        check_case("sign comes from selected byte", 0, 1, 0, 0, 0,
                   ZERO, ALL_ONES ^ 'h80, ZERO, NO_BYTES, 'h7f, 0, ALL_ONES ^ 'h80);

        if (XLEN == 64) begin
            check_case("SW upper word", 4, 0, 1, 2, 0,
                       64'hdeadbeefaabbccdd, 64'h1122334455667788,
                       64'haabbccdd00000000, 'hf0, ZERO, 0, 64'haabbccdd55667788);
            check_case("LW upper word negative", 4, 1, 0, 2, 0,
                       ZERO, 64'h8000000076543210, ZERO, NO_BYTES,
                       64'hffffffff80000000, 0, 64'h8000000076543210);
            check_case("LWU upper word", 4, 1, 0, 2, 1,
                       ZERO, 64'h8000000076543210, ZERO, NO_BYTES,
                       64'h0000000080000000, 0, 64'h8000000076543210);
            check_case("LD preserves full width", 0, 1, 0, 3, 0,
                       ZERO, 64'hfedcba9876543210, ZERO, NO_BYTES,
                       64'hfedcba9876543210, 0, 64'hfedcba9876543210);
            check_case("SD writes all bytes", 0, 0, 1, 3, 0,
                       64'hfedcba9876543210, ALL_ONES,
                       64'hfedcba9876543210, ALL_BYTES, ZERO, 0, 64'hfedcba9876543210);
            check_case("misaligned LD", 4, 1, 0, 3, 0,
                       ALL_ONES, ALL_ONES, ZERO, NO_BYTES, ZERO, 1, ALL_ONES);
            check_case("misaligned SD", 4, 0, 1, 3, 0,
                       ALL_ONES, ALL_ONES, ZERO, NO_BYTES, ZERO, 1, ALL_ONES);
            check_case("full-width extension unchanged", 0, 1, 0, 3, 1,
                       ZERO, ALL_ONES, ZERO, NO_BYTES, ALL_ONES, 0, ALL_ONES);
        end

        edge_values[0] = ZERO;
        edge_values[1] = ALL_ONES;
        edge_values[2] = ONE << (XLEN-1);
        edge_values[3] = ~(ONE << (XLEN-1));
        edge_values[4] = {BYTE_LANES{8'ha5}};
        edge_values[5] = {BYTE_LANES{8'h5a}};
        edge_values[6] = LANE_PATTERN;
        edge_values[7] = 64'h7f8000ff7fff8000;

        //D2: every size/lane, all four request combinations, both extension flags and eight patterns.
        for (pattern_index = 0; pattern_index < 8; pattern_index = pattern_index + 1)
            for (size_index = 0; size_index < 4; size_index = size_index + 1)
                for (offset = 0; offset < BYTE_LANES; offset = offset + 1)
                    for (request_index = 0; request_index < 4; request_index = request_index + 1)
                        for (unsigned_index = 0; unsigned_index < 2; unsigned_index = unsigned_index + 1)
                            check_model("size lane control matrix", offset,
                                        request_index[0], request_index[1], size_index[1:0],
                                        unsigned_index[0], edge_values[pattern_index],
                                        edge_values[(pattern_index+3) % 8]);

        //D3: walk ones and zeros through every bit, including all RV64 upper data bits.
        for (bit_index = 0; bit_index < XLEN; bit_index = bit_index + 1)
            for (invert_index = 0; invert_index < 2; invert_index = invert_index + 1) begin
                walking = ONE << bit_index;
                if (invert_index != 0) walking = ~walking;
                for (size_index = 0; size_index < 4; size_index = size_index + 1)
                    for (offset = 0; offset < BYTE_LANES; offset = offset + 1) begin
                        check_model("walking signed load", offset, 1, 0, size_index[1:0], 0,
                                    ~walking, walking);
                        check_model("walking unsigned load", offset, 1, 0, size_index[1:0], 1,
                                    ~walking, walking);
                        check_model("walking store", offset, 0, 1, size_index[1:0], 0,
                                    walking, ~walking);
                    end
            end

        //D4: all 256 byte values at each lane, with neighbours carrying different data.
        for (byte_value = 0; byte_value < 256; byte_value = byte_value + 1)
            for (offset = 0; offset < BYTE_LANES; offset = offset + 1) begin
                memory_word = LANE_PATTERN;
                memory_word[8*offset +: 8] = byte_value[7:0];
                source_word = ALL_ONES;
                source_word[7:0] = byte_value[7:0];
                check_model("every signed byte", offset, 1, 0, 0, 0, ALL_ONES, memory_word);
                check_model("every unsigned byte", offset, 1, 0, 0, 1, ALL_ONES, memory_word);
                check_model("every stored byte", offset, 0, 1, 0, 0, source_word, LANE_PATTERN);
            end

        if (checks != EXPECTED_CHECKS) begin
            $display("FAIL incomplete coverage: expected=%0d actual=%0d", EXPECTED_CHECKS, checks);
            failures = failures + 1;
        end
        $display("LSU_RESULT XLEN=%0d CHECKS=%0d PASS=%0d FAIL=%0d",
                 XLEN, checks, checks-failures, failures);
        if (failures != 0)
            $finish_and_return(1);
        $finish;
    end
endmodule
