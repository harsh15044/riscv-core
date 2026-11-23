`default_nettype none

module tb_memories;
    parameter integer XLEN = 32;
    parameter integer IMEM_DEPTH = 5;
    parameter integer DMEM_DEPTH = 5;
    parameter [XLEN-1:0] IMEM_BASE = 'h100;
    parameter [XLEN-1:0] DMEM_BASE = 'h10000;
    parameter IMEM_INIT = "";
    parameter DMEM_INIT = "";
    localparam integer BYTE_LANES = XLEN / 8;
    localparam integer EXPECTED_CHECKS = 5 * IMEM_DEPTH + (3 + 4 * BYTE_LANES) * DMEM_DEPTH +
                                        10 * XLEN + 18 * BYTE_LANES * (1 << BYTE_LANES) +
                                        33 + BYTE_LANES;
    localparam [XLEN-1:0] ONE = {{(XLEN-1){1'b0}}, 1'b1};
    localparam [XLEN-1:0] ALL_ONES = {XLEN{1'b1}};
    localparam [BYTE_LANES-1:0] ALL_BYTES = {BYTE_LANES{1'b1}};
    localparam [XLEN:0] ADDRESS_LIMIT = {1'b1, {XLEN{1'b0}}};
    localparam [XLEN:0] IMEM_END = {1'b0, IMEM_BASE} + IMEM_DEPTH * 4;
    localparam [XLEN:0] DMEM_END = {1'b0, DMEM_BASE} + DMEM_DEPTH * BYTE_LANES;

    reg clk, we, empty_we;
    reg [XLEN-1:0] iaddr, daddr, wdata, empty_addr, empty_wdata;
    reg [BYTE_LANES-1:0] wmask;
    wire [31:0] instr;
    wire [XLEN-1:0] rdata, empty_rdata;
    reg [31:0] program_words [0:IMEM_DEPTH-1];
    reg [XLEN-1:0] expected_words [0:DMEM_DEPTH-1];
    integer checks, failures, index, lane, bit_index, mask_index, slot;
    integer selected_words [0:2];
    reg [XLEN-1:0] pattern;

    imem #(.XLEN(XLEN), .BASE_ADDR(IMEM_BASE), .DEPTH(IMEM_DEPTH), .INIT(IMEM_INIT)) instruction_mem (
        .addr(iaddr), .instr(instr), .clk(clk), .loader_we(1'b0),
        .loader_addr({XLEN{1'b0}}), .loader_data(8'd0)
    );
    dmem #(.XLEN(XLEN), .BASE_ADDR(DMEM_BASE), .DEPTH(DMEM_DEPTH), .INIT(DMEM_INIT)) data_mem (
        .clk(clk), .addr(daddr), .we(we), .wdata(wdata), .wmask(wmask), .rdata(rdata)
    );
    //An empty INIT is supported; initialize this one-word RAM through its public write port.
    dmem #(.XLEN(XLEN), .BASE_ADDR(DMEM_BASE), .DEPTH(1), .INIT("")) empty_mem (
        .clk(clk), .addr(empty_addr), .we(empty_we), .wdata(empty_wdata),
        .wmask(ALL_BYTES), .rdata(empty_rdata)
    );

    function [31:0] initial_instruction;
        input integer word_number;
        begin
            initial_instruction = 32'h12340003 + word_number * 4;
        end
    endfunction

    function [XLEN-1:0] initial_data;
        input integer word_number;
        reg [63:0] value;
        begin
            value = 64'h8070605040302010 ^ (64'h01010101 * word_number);
            if (word_number == 1) value = 0; //a stored zero is valid data.
            initial_data = value[XLEN-1:0];
        end
    endfunction

    //Use full-width end-address comparisons and division, independently of the RTL index slices.
    function [31:0] expected_instruction;
        input [XLEN-1:0] address;
        reg [XLEN:0] wide_address;
        integer word_number;
        begin
            wide_address = {1'b0, address};
            expected_instruction = 32'h00000013;
            if ((wide_address >= {1'b0, IMEM_BASE}) && (wide_address < IMEM_END) &&
                ((address % 4) == 0)) begin
                word_number = (address - IMEM_BASE) / 4;
                expected_instruction = program_words[word_number];
            end
        end
    endfunction

    function [XLEN-1:0] expected_data;
        input [XLEN-1:0] address;
        reg [XLEN:0] wide_address;
        integer word_number;
        begin
            wide_address = {1'b0, address};
            expected_data = 0;
            if ((wide_address >= {1'b0, DMEM_BASE}) && (wide_address < DMEM_END)) begin
                word_number = (address - DMEM_BASE) / BYTE_LANES;
                expected_data = expected_words[word_number];
            end
        end
    endfunction

    task check_instruction;
        input [XLEN-1:0] address;
        reg [31:0] answer;
        begin
            iaddr = address;
            #1;
            answer = expected_instruction(address);
            checks = checks + 1;
            if (instr !== answer) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL imem addr=%h actual=%h expected=%h", address, instr, answer);
            end
        end
    endtask

    task check_data;
        input [XLEN-1:0] address;
        reg [XLEN-1:0] answer;
        begin
            daddr = address;
            #1;
            answer = expected_data(address);
            checks = checks + 1;
            if (rdata !== answer) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL dmem addr=%h actual=%h expected=%h", address, rdata, answer);
            end
        end
    endtask

    //Reads must show old data before the edge, updated data after it and no falling-edge write.
    task transaction;
        input [XLEN-1:0] address;
        input write_enable;
        input [XLEN-1:0] data;
        input [BYTE_LANES-1:0] mask;
        integer byte_index, word_number;
        reg [XLEN:0] wide_address;
        begin
            clk = 0; we = write_enable; wdata = data; wmask = mask;
            check_data(address);
            #1; clk = 1;
            wide_address = {1'b0, address};
            if (write_enable && (wide_address >= {1'b0, DMEM_BASE}) &&
                (wide_address < DMEM_END)) begin
                word_number = (address - DMEM_BASE) / BYTE_LANES;
                for (byte_index = 0; byte_index < BYTE_LANES; byte_index = byte_index + 1)
                    if (mask[byte_index])
                        expected_words[word_number][8*byte_index +: 8] = data[8*byte_index +: 8];
            end
            check_data(address);
            //Changing write inputs before the falling edge must not change stored data.
            wdata = ~data;
            wmask = ALL_BYTES;
            #1; clk = 0;
            check_data(address);
            we = 0;
        end
    endtask

    task check_all_data;
        integer word_number, byte_index;
        begin
            for (word_number = 0; word_number < DMEM_DEPTH; word_number = word_number + 1)
                for (byte_index = 0; byte_index < BYTE_LANES; byte_index = byte_index + 1)
                    check_data(DMEM_BASE + word_number * BYTE_LANES + byte_index);
        end
    endtask

    task check_empty;
        input [XLEN-1:0] address, answer;
        begin
            empty_addr = address;
            #1;
            checks = checks + 1;
            if (empty_rdata !== answer) begin
                failures = failures + 1;
                if (failures <= 10)
                    $display("FAIL empty-init dmem addr=%h actual=%h expected=%h",
                             address, empty_rdata, answer);
            end
        end
    endtask

    initial begin
        checks = 0; failures = 0; clk = 0; we = 0; empty_we = 0;
        iaddr = IMEM_BASE; daddr = DMEM_BASE; wdata = 0; wmask = 0;
        empty_addr = DMEM_BASE; empty_wdata = 0;
        //Reject invalid test configurations before making a completion claim.
        if (((XLEN != 32) && (XLEN != 64)) || (IMEM_DEPTH < 1) || (DMEM_DEPTH < 1) ||
            ((IMEM_BASE % 4) != 0) || ((DMEM_BASE % BYTE_LANES) != 0) ||
            (IMEM_END > ADDRESS_LIMIT) || (DMEM_END > ADDRESS_LIMIT)) begin
            $display("FAIL invalid memory configuration");
            $finish_and_return(1);
        end
        for (index = 0; index < IMEM_DEPTH; index = index + 1)
            program_words[index] = initial_instruction(index);
        for (index = 0; index < DMEM_DEPTH; index = index + 1)
            expected_words[index] = initial_data(index);

        //D1: initialization and every byte address, including all misaligned instruction fetches.
        for (index = 0; index < IMEM_DEPTH; index = index + 1)
            for (lane = 0; lane < 4; lane = lane + 1)
                check_instruction(IMEM_BASE + index * 4 + lane);
        check_all_data;

        //D2: walk every address bit and probe both sides of the memory regions.
        for (bit_index = 0; bit_index < XLEN; bit_index = bit_index + 1) begin
            check_instruction(IMEM_BASE ^ (ONE << bit_index));
            check_instruction(IMEM_BASE + (ONE << bit_index));
            check_data(DMEM_BASE ^ (ONE << bit_index));
            check_data(DMEM_BASE + (ONE << bit_index));
        end
        check_instruction(IMEM_BASE - 1);
        check_instruction(IMEM_END[XLEN-1:0]);
        check_instruction(IMEM_END[XLEN-1:0] + 3);
        check_instruction(ALL_ONES);
        check_instruction(0);
        check_data(DMEM_BASE - 1);
        check_data(DMEM_END[XLEN-1:0]);
        check_data(DMEM_END[XLEN-1:0] + BYTE_LANES - 1);
        check_data(ALL_ONES);
        check_data(0);

        //D3: write each word and check every lane reads the same complete bus word.
        for (index = 0; index < DMEM_DEPTH; index = index + 1)
            transaction(DMEM_BASE + index * BYTE_LANES, 1, ~initial_data(index), ALL_BYTES);
        check_all_data;

        //D4: every byte mask at every lane of the first, middle and last word.
        selected_words[0] = 0; selected_words[1] = DMEM_DEPTH / 2; selected_words[2] = DMEM_DEPTH-1;
        for (slot = 0; slot < 3; slot = slot + 1)
            for (lane = 0; lane < BYTE_LANES; lane = lane + 1)
                for (mask_index = 0; mask_index < (1 << BYTE_LANES); mask_index = mask_index + 1) begin
                    pattern = {BYTE_LANES{8'ha5}} ^ mask_index;
                    transaction(DMEM_BASE + selected_words[slot] * BYTE_LANES + lane,
                                1, pattern, mask_index[BYTE_LANES-1:0]);
                    transaction(DMEM_BASE + selected_words[slot] * BYTE_LANES + lane,
                                0, ~pattern, mask_index[BYTE_LANES-1:0]);
                end
        check_all_data;

        //D5: every data bit, followed by out-of-range writes and a complete preservation sweep.
        for (bit_index = 0; bit_index < XLEN; bit_index = bit_index + 1) begin
            transaction(DMEM_BASE, 1, ONE << bit_index, ALL_BYTES);
            transaction(DMEM_BASE, 1, ~(ONE << bit_index), ALL_BYTES);
        end
        transaction(DMEM_BASE - 1, 1, ALL_ONES, ALL_BYTES);
        transaction(DMEM_END[XLEN-1:0], 1, ALL_ONES, ALL_BYTES);
        transaction(DMEM_END[XLEN-1:0] + BYTE_LANES, 1, ALL_ONES, ALL_BYTES);
        transaction(DMEM_BASE ^ (ONE << (XLEN-1)), 1, ALL_ONES, ALL_BYTES);
        check_all_data;

        //D6: INIT="" accepts normal writes and idle clock edges do not restore old data.
        we = 0; empty_we = 1; empty_wdata = {BYTE_LANES{8'h5a}};
        #1; clk = 1;
        check_empty(DMEM_BASE, empty_wdata);
        #1; clk = 0;
        check_empty(DMEM_BASE, empty_wdata);
        empty_we = 0;
        for (index = 0; index < 4; index = index + 1) begin
            empty_wdata = ~empty_wdata;
            #1; clk = 1;
            check_empty(DMEM_BASE, {BYTE_LANES{8'h5a}});
            #1; clk = 0;
            check_empty(DMEM_BASE, {BYTE_LANES{8'h5a}});
        end
        for (lane = 0; lane < BYTE_LANES; lane = lane + 1)
            check_empty(DMEM_BASE + lane, {BYTE_LANES{8'h5a}});
        check_empty(DMEM_BASE + BYTE_LANES, 0);

        //D7: data-memory writes must not change the separately stored instruction image.
        for (index = 0; index < IMEM_DEPTH; index = index + 1)
            check_instruction(IMEM_BASE + index * 4);

        if (checks != EXPECTED_CHECKS) begin
            $display("FAIL incomplete coverage: expected=%0d actual=%0d", EXPECTED_CHECKS, checks);
            failures = failures + 1;
        end
        $display("MEMORY_RESULT XLEN=%0d IDEPTH=%0d DDEPTH=%0d CHECKS=%0d PASS=%0d FAIL=%0d",
                 XLEN, IMEM_DEPTH, DMEM_DEPTH, checks, checks-failures, failures);
        if (failures != 0)
            $finish_and_return(1);
        $finish;
    end
endmodule
