`timescale 1ns/1ps
`default_nettype none

// Cycle-exact reference model plus an independent serial receiver for the 8N1 transmitter.
module tb_uart_tx;
    parameter integer CLK_FREQ = 8;
    parameter integer BAUD = 1;
    localparam integer N = (CLK_FREQ + BAUD / 2) / BAUD;    // cycles per bit
    localparam integer FRAME = 10 * N;                     // start + 8 data + stop

    reg clk = 1'b0;
    reg rst = 1'b1;
    reg start = 1'b0;
    reg [7:0] data = 8'h00;
    wire busy, tx;
    always #5 clk = ~clk;

    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) dut (
        .clk(clk), .rst(rst), .start(start), .data(data), .busy(busy), .tx(tx)
    );

    // Reference model: updated at each rising edge from the inputs set after the previous edge.
    reg m_valid, m_active, m_reset_edge;
    reg [9:0] m_frame;
    integer m_cycle, cycle_no, last_end;
    reg [7:0] queue [0:4095];
    integer queued, received, accepted, aborted, ignored_starts, back_to_back;
    integer checks, failures, iteration, value, target, wait_cycles;
    reg [31:0] random_state;

    // Serial receiver: sees only the tx wire (and is told when the DUT was reset).
    reg r_active;
    integer r_j;
    reg [7:0] r_byte;

    initial begin
        m_valid = 0; m_active = 0; m_reset_edge = 0; m_frame = 10'h3ff; m_cycle = 0;
        cycle_no = 0; last_end = -10; queued = 0; received = 0; accepted = 0; aborted = 0;
        ignored_starts = 0; back_to_back = 0; checks = 0; failures = 0;
        r_active = 0; r_j = 0; r_byte = 0; random_state = 32'h1234_5678;
    end

    always @(posedge clk) begin
        cycle_no = cycle_no + 1;
        m_reset_edge = rst;
        if (rst) begin
            // A frame cut short before its byte was decoded is never received.
            if (m_active) begin
                aborted = aborted + 1;
                if (received < queued) queued = queued - 1;
            end
            m_active = 0;
            m_valid = 1;
        end else if (!m_active) begin
            if (start) begin
                if (cycle_no == last_end + 1) back_to_back = back_to_back + 1;
                m_active = 1;
                m_cycle = 0;
                m_frame = {1'b1, data, 1'b0};
                queue[queued] = data;
                queued = queued + 1;
                accepted = accepted + 1;
            end
        end else begin
            if (start) ignored_starts = ignored_starts + 1;
            m_cycle = m_cycle + 1;
            if (m_cycle == FRAME) begin
                m_active = 0;
                last_end = cycle_no;
            end
        end
    end

    task fail;
        input [8*80-1:0] message;
        begin
            if (failures < 10)
                $display("FAIL cycle=%0d %0s tx=%b busy=%b", cycle_no, message, tx, busy);
            failures = failures + 1;
        end
    endtask

    // Outputs settle after the rising edge; compare them and run the receiver on the falling edge.
    always @(negedge clk) begin
        if (m_valid) begin
            checks = checks + 1;
            if (busy !== m_active)
                fail("busy differs from model");
            if (tx !== (m_active ? m_frame[m_cycle / N] : 1'b1))
                fail("tx differs from model");
        end

        if (m_reset_edge || !m_valid) begin
            r_active = 0;
        end else if (!r_active) begin
            if (tx === 1'b0) begin
                r_active = 1;
                r_j = 0;
            end
        end else begin
            r_j = r_j + 1;
        end

        // Sample each bit in its middle, like a real receiver.
        if (r_active && ((r_j % N) == (N / 2))) begin
            if (r_j / N == 0) begin
                if (tx !== 1'b0) fail("start bit not low at its middle");
            end else if (r_j / N <= 8) begin
                r_byte[r_j / N - 1] = tx;
            end else begin
                if (tx !== 1'b1) fail("stop bit not high");
                if (received >= queued)
                    fail("byte received that was never accepted");
                else if (r_byte !== queue[received])
                    fail("received byte differs from accepted byte");
                received = received + 1;
                r_active = 0;
            end
        end
    end

    // Change inputs just after a rising edge; the DUT samples them at the next one.
    task step;
        input r, s;
        input [7:0] d;
        begin
            @(posedge clk);
            #1;
            rst = r;
            start = s;
            data = d;
        end
    endtask

    task idle_until_done;
        begin
            step(0, 0, 8'h00);
            while (m_active) step(0, 0, 8'h00);
            step(0, 0, 8'h00);
        end
    endtask

    task next_random;
        begin
            random_state = random_state ^ (random_state << 13);
            random_state = random_state ^ (random_state >> 17);
            random_state = random_state ^ (random_state << 5);
        end
    endtask

    initial begin
        if ((BAUD < 1) || (CLK_FREQ < BAUD)) begin
            $display("FAIL unsupported CLK_FREQ=%0d BAUD=%0d", CLK_FREQ, BAUD);
            $finish_and_return(1);
        end

        // Reset holds the line idle.
        step(1, 0, 8'h00);
        step(1, 1, 8'hA5);
        step(1, 0, 8'h00);
        if (accepted != 0) fail("start accepted during reset");

        // All byte values, each requested as soon as the previous one is accepted.
        // start stays high with the next byte while busy, so those requests must be ignored.
        for (value = 0; value < 256; value = value + 1) begin
            target = accepted + 1;
            while (accepted < target) step(0, 1, value[7:0]);
        end
        idle_until_done;

        // Reset in the middle of a data bit aborts the frame and idles the line.
        step(0, 1, 8'h5A);
        step(0, 0, 8'h00);
        for (wait_cycles = 0; wait_cycles < 3 * N + N / 2; wait_cycles = wait_cycles + 1)
            step(0, 0, 8'h00);
        step(1, 0, 8'h00);
        step(0, 0, 8'h00);
        if (busy !== 1'b0 || tx !== 1'b1) fail("reset did not idle the line");

        // The transmitter recovers and sends the next byte normally.
        step(0, 1, 8'hC3);
        idle_until_done;

        // Reset and start together: reset wins.
        target = accepted;
        step(1, 1, 8'hFF);
        step(0, 0, 8'h00);
        if (accepted != target) fail("start accepted together with reset");

        // Reset during the stop bit: the byte is already on the wire.
        step(0, 1, 8'h81);
        for (wait_cycles = 0; wait_cycles < 9 * N + N / 2 + 1; wait_cycles = wait_cycles + 1)
            step(0, 0, 8'h00);
        step(1, 0, 8'h00);
        step(0, 0, 8'h00);

        // Random starts, data and occasional resets.
        for (iteration = 0; iteration < 4000; iteration = iteration + 1) begin
            next_random;
            step(random_state[31:24] == 0, random_state[0], random_state[15:8]);
        end
        idle_until_done;

        if (received != queued)
            fail("accepted bytes were not all received");
        if ((ignored_starts == 0) || (aborted < 1) || (back_to_back < 255) || (received < 257))
            fail("incomplete scenario coverage");

        $display("UART_TX_RESULT CYCLES_PER_BIT=%0d CHECKS=%0d PASS=%0d FAIL=%0d BYTES=%0d ABORTED=%0d IGNORED=%0d BACK_TO_BACK=%0d",
                 N, checks, checks - failures, failures, received, aborted, ignored_starts, back_to_back);
        if (failures != 0)
            $finish_and_return(1);
        $finish;
    end

endmodule
