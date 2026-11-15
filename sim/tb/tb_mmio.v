`timescale 1ns/1ps
`default_nettype none

// Reference-model checks for the MMIO block: permissions, read words, LEDs, switch
// synchroniser, UART start/busy behaviour and the bytes that appear on the serial line.
module tb_mmio;
    parameter integer XLEN = 32;
    parameter integer CLK_FREQ = 4;
    parameter integer BAUD = 1;
    localparam integer B = XLEN / 8;
    localparam integer N = (CLK_FREQ + BAUD / 2) / BAUD;
    localparam integer FRAME = 10 * N;

    reg clk = 1'b0;
    reg rst = 1'b1;
    reg valid = 1'b0;
    reg write = 1'b0;
    reg [5:0] offset = 6'd0;
    reg [1:0] size = 2'd0;
    reg [XLEN-1:0] wdata = {XLEN{1'b0}};
    reg [3:0] switches_in = 4'd0;
    wire access_ok, uart_tx, uart_busy;
    wire [XLEN-1:0] rdata;
    wire [3:0] leds;
    always #5 clk = ~clk;

    mmio #(.XLEN(XLEN), .CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) dut (
        .clk(clk), .rst(rst), .valid(valid), .write(write), .offset(offset), .size(size),
        .wdata(wdata), .access_ok(access_ok), .rdata(rdata), .switches_in(switches_in),
        .leds(leds), .uart_tx(uart_tx), .uart_busy(uart_busy)
    );

    // Model state, updated at each rising edge from the inputs set after the previous edge.
    reg m_valid, m_busy, m_reset_edge;
    reg [3:0] m_leds, m_meta, m_switches;
    integer m_cycle, cycle_no;
    reg [7:0] queue [0:4095];
    integer queued, received, checks, failures, iteration, o, s, w;
    integer uart_accepts, busy_refusals, led_writes, refused_writes, refused_reads, slot_reads;
    integer tohost_writes, resets;
    reg [31:0] random_state;
    reg r_active;
    integer r_j;
    reg [7:0] r_byte;

    initial begin
        m_valid = 0; m_busy = 0; m_reset_edge = 0; m_leds = 0; m_meta = 0; m_switches = 0;
        m_cycle = 0; cycle_no = 0; queued = 0; received = 0; checks = 0; failures = 0;
        uart_accepts = 0; busy_refusals = 0; led_writes = 0; refused_writes = 0;
        refused_reads = 0; slot_reads = 0; tohost_writes = 0; resets = 0;
        r_active = 0; r_j = 0; r_byte = 0; random_state = 32'h0bad_cafe;
    end

    // Supported accesses, written from the memory-map table rather than from the RTL.
    function expected_ok;
        input [5:0] off;
        input [1:0] sz;
        input wr, busy;
        begin
            expected_ok = 0;
            if (sz == 2 && !wr)
                expected_ok = (off == 6'h00) || (off == 6'h04) || (off == 6'h08) ||
                              (off == 6'h0c) || (off == 6'h10);
            else if (sz == 2 && wr)
                expected_ok = ((off == 6'h00) && !busy) || (off == 6'h08) || (off == 6'h10);
            else if (sz == 0 && wr)
                expected_ok = (off == 6'h00) && !busy;
        end
    endfunction

    function [31:0] slot_value;
        input [5:0] slot;
        begin
            case (slot)
                6'h04: slot_value = {31'd0, m_busy};
                6'h08: slot_value = {28'd0, m_leds};
                6'h0c: slot_value = {28'd0, m_switches};
                default: slot_value = 32'd0;
            endcase
        end
    endfunction

    function [XLEN-1:0] expected_rdata;
        input [5:0] off;
        reg [63:0] word;
        begin
            if (XLEN == 64)
                word = {slot_value({off[5:3], 3'b100}), slot_value({off[5:3], 3'b000})};
            else
                word = {32'd0, slot_value({off[5:2], 2'b00})};
            expected_rdata = word[XLEN-1:0];
        end
    endfunction

    always @(posedge clk) begin : model
        reg ok;
        cycle_no = cycle_no + 1;
        m_reset_edge = rst;
        ok = expected_ok(offset, size, write, m_busy);
        if (rst) begin
            // A byte cut short by reset is never received.
            if (m_busy && received < queued) queued = queued - 1;
            m_busy = 0; m_leds = 0; m_meta = 0; m_switches = 0;
            m_valid = 1;
            resets = resets + 1;
        end else begin
            m_switches = m_meta;
            m_meta = switches_in;
            if (m_busy) begin
                m_cycle = m_cycle + 1;
                if (m_cycle == FRAME) m_busy = 0;
            end
            if (valid && write && ok && offset == 6'h08) begin
                m_leds = wdata[3:0];
                led_writes = led_writes + 1;
            end
            if (valid && write && ok && offset == 6'h10)
                tohost_writes = tohost_writes + 1;
            if (valid && write && ok && offset == 6'h00) begin
                // ok already requires the line to be idle before this edge.
                m_busy = 1;
                m_cycle = 0;
                queue[queued] = wdata[7:0];
                queued = queued + 1;
                uart_accepts = uart_accepts + 1;
            end
            if (valid && write && !ok) begin
                refused_writes = refused_writes + 1;
                if (offset == 6'h00 && m_busy) busy_refusals = busy_refusals + 1;
            end
            if (valid && !write && !ok) refused_reads = refused_reads + 1;
            if (valid && !write && ok) slot_reads = slot_reads + 1;
        end
    end

    task fail;
        input [8*80-1:0] message;
        begin
            if (failures < 10)
                $display("FAIL cycle=%0d %0s off=%h size=%0d write=%b ok=%b rdata=%h leds=%b busy=%b",
                         cycle_no, message, offset, size, write, access_ok, rdata, leds, uart_busy);
            failures = failures + 1;
        end
    endtask

    // Outputs settle after the rising edge and after input changes; compare on the falling edge.
    always @(negedge clk) begin
        if (m_valid) begin
            checks = checks + 1;
            if (access_ok !== expected_ok(offset, size, write, m_busy)) fail("access_ok");
            if (rdata !== expected_rdata(offset)) fail("rdata");
            if (leds !== m_leds) fail("leds");
            if (uart_busy !== m_busy) fail("uart_busy");
            if (!m_busy && uart_tx !== 1'b1) fail("uart_tx not idle");
        end

        // Serial receiver on the uart_tx line only.
        if (m_reset_edge || !m_valid) begin
            r_active = 0;
        end else if (!r_active) begin
            if (uart_tx === 1'b0) begin
                r_active = 1;
                r_j = 0;
            end
        end else begin
            r_j = r_j + 1;
        end
        if (r_active && ((r_j % N) == (N / 2))) begin
            if (r_j / N == 0) begin
                if (uart_tx !== 1'b0) fail("start bit");
            end else if (r_j / N <= 8) begin
                r_byte[r_j / N - 1] = uart_tx;
            end else begin
                if (uart_tx !== 1'b1) fail("stop bit");
                if (received >= queued || r_byte !== queue[received]) fail("serial byte");
                received = received + 1;
                r_active = 0;
            end
        end
    end

    task next_random;
        begin
            random_state = random_state ^ (random_state << 13);
            random_state = random_state ^ (random_state >> 17);
            random_state = random_state ^ (random_state << 5);
        end
    endtask

    // Random full-width data so unused upper bits must not matter.
    task random_wdata;
        begin
            next_random; wdata = {XLEN{1'b0}} | random_state;
            if (XLEN == 64) begin
                next_random;
                wdata = (wdata << 32) | random_state;
            end
        end
    endtask

    // Change inputs just after a rising edge; the DUT samples them at the next one.
    task access;
        input v, r, wr;
        input [5:0] off;
        input [1:0] sz;
        begin
            @(posedge clk);
            #1;
            rst = r; valid = v; write = wr; offset = off; size = sz;
            random_wdata;
        end
    endtask

    task wait_idle;
        begin
            access(0, 0, 0, 6'h00, 2'd0);
            while (m_busy) access(0, 0, 0, 6'h00, 2'd0);
        end
    endtask

    initial begin
        if ((XLEN != 32 && XLEN != 64) || BAUD < 1 || CLK_FREQ < BAUD) begin
            $display("FAIL unsupported XLEN=%0d CLK_FREQ=%0d BAUD=%0d", XLEN, CLK_FREQ, BAUD);
            $finish_and_return(1);
        end
        access(0, 1, 0, 6'h00, 2'd0);
        access(1, 1, 1, 6'h08, 2'd2);       // a write during reset has no effect
        access(0, 0, 0, 6'h00, 2'd0);

        // Every offset, size and direction while idle and while busy, first without valid
        // (permission and read word only) and then with valid (real effects).
        for (o = 0; o < 64; o = o + 1)
            for (s = 0; s < 4; s = s + 1)
                for (w = 0; w < 2; w = w + 1) begin
                    wait_idle;
                    access(0, 0, w[0], o[5:0], s[1:0]);
                    access(1, 0, 1, 6'h00, 2'd0);       // send a byte: UART now busy
                    access(0, 0, w[0], o[5:0], s[1:0]);
                    access(1, 0, w[0], o[5:0], s[1:0]);
                end
        for (o = 0; o < 64; o = o + 1)
            for (s = 0; s < 4; s = s + 1)
                for (w = 0; w < 2; w = w + 1) begin
                    wait_idle;
                    access(1, 0, w[0], o[5:0], s[1:0]);
                end

        // Switch changes pass through two flip-flops before they can be read.
        for (iteration = 0; iteration < 16; iteration = iteration + 1) begin
            switches_in = iteration[3:0] ^ 4'b0101;
            access(1, 0, 0, 6'h0c, 2'd2);
            access(1, 0, 0, 6'h0c, 2'd2);
            access(1, 0, 0, 6'h0c, 2'd2);
        end

        // Random traffic, mostly word accesses near the defined slots, with occasional resets.
        for (iteration = 0; iteration < 20000; iteration = iteration + 1) begin
            next_random;
            if (random_state[7:4] == 0) switches_in = random_state[11:8];
            access(random_state[1:0] != 0, random_state[31:22] == 0, random_state[2],
                   random_state[3] ? {1'b0, random_state[16:14], random_state[13:12] & {2{random_state[17]}}}
                                   : random_state[21:16],
                   (random_state[19:18] == 0) ? random_state[21:20] : 2'd2);
        end
        wait_idle;
        access(0, 0, 0, 6'h00, 2'd0);
        access(0, 0, 0, 6'h00, 2'd0);

        if (received != queued) fail("accepted UART bytes were not all received");
        if (uart_accepts < 300 || busy_refusals < 20 || led_writes < 50 || refused_writes < 500 ||
            refused_reads < 500 || slot_reads < 500 || tohost_writes < 50 || resets < 5)
            fail("incomplete scenario coverage");

        $display("MMIO_RESULT XLEN=%0d CYCLES_PER_BIT=%0d CHECKS=%0d PASS=%0d FAIL=%0d BYTES=%0d",
                 XLEN, N, checks, checks - failures, failures, received);
        $display("MMIO_COVERAGE UART=%0d BUSY_REFUSED=%0d LEDS=%0d TOHOST=%0d REFUSED_WRITES=%0d REFUSED_READS=%0d READS=%0d RESETS=%0d",
                 uart_accepts, busy_refusals, led_writes, tohost_writes, refused_writes,
                 refused_reads, slot_reads, resets);
        if (failures != 0)
            $finish_and_return(1);
        $finish;
    end

endmodule
