`timescale 1ns / 1ps
// Focused checks of the public INTERFACE.md contract, including boundaries
// that the system test's ordinary, complete rows do not exercise.
module tb_cmv300_packer;
    reg clk = 1'b0;
    always #20 clk = ~clk;
    reg [9:0] pixel = 10'd0;
    reg pixel_valid = 0, line_valid = 0, stream_en = 0, frame_end = 0;
    wire pix_valid, pix_eof;
    wire [47:0] pix_data;
    integer checks = 0, entries = 0;

    CMV300_Capture dut (
        .clk(clk), .pixel(pixel), .pixel_valid(pixel_valid),
        .line_valid(line_valid), .stream_en(stream_en), .frame_end(frame_end),
        .pix_valid(pix_valid), .pix_data(pix_data), .pix_eof(pix_eof)
    );

    // Set inputs away from the active edge; inspect registered outputs
    // after nonblocking assignments have taken effect.
    task cycle(
        input lv, pv, en, fe,
        input [9:0] px,
        input want_valid, want_eof,
        input [47:0] want_data
    );
        begin
            @(negedge clk);
            line_valid = lv; pixel_valid = pv; stream_en = en;
            frame_end = fe; pixel = px;
            @(posedge clk); #1;
            checks = checks + 1;
            if (pix_valid !== want_valid || pix_eof !== want_eof ||
                (want_valid && pix_data !== want_data)) begin
                $display("FAIL cycle %0d: valid/eof/data %b/%b/%012h expected %b/%b/%012h",
                         checks, pix_valid, pix_eof, pix_data,
                         want_valid, want_eof, want_data);
                $fatal(1, "RESULT: FAIL - packer contract");
            end
            if (pix_valid) entries = entries + 1;
        end
    endtask

    // Distinct values expose lane reversal and failure to zero-extend.
    task fresh_group;
        begin
            cycle(1, 1, 1, 0, 10'h001, 0, 0, 0);
            cycle(1, 1, 1, 0, 10'h123, 0, 0, 0);
            cycle(1, 1, 1, 0, 10'h2ab, 0, 0, 0);
            cycle(1, 1, 1, 0, 10'h3ff, 1, 0, 48'h3ff_2ab_123_001);
        end
    endtask

    integer partial, i, row, col, start_entries;
    reg [9:0] sample;
    reg [11:0] p0, p1, p2, p3;
    initial begin
        #1;
        if ({pix_valid, pix_eof, pix_data} !== 50'd0)
            $fatal(1, "RESULT: FAIL - initial outputs");

        cycle(0, 0, 1, 0, 0, 0, 0, 0);
        fresh_group();                 // LVAL and first valid pixel rise together
        fresh_group();                 // groups can be back-to-back

        // Invalid slots must preserve partial data, at every position.
        cycle(1, 0, 1, 0, 999, 0, 0, 0);
        cycle(1, 1, 1, 0, 11, 0, 0, 0);
        cycle(1, 0, 1, 0, 999, 0, 0, 0);
        cycle(1, 1, 1, 0, 22, 0, 0, 0);
        cycle(1, 0, 1, 0, 999, 0, 0, 0);
        cycle(1, 1, 1, 0, 33, 0, 0, 0);
        cycle(1, 0, 1, 0, 999, 0, 0, 0);
        cycle(1, 1, 1, 0, 44, 1, 0, {12'd44, 12'd33, 12'd22, 12'd11});

        for (partial = 1; partial <= 3; partial = partial + 1) begin
            for (i = 0; i < partial; i = i + 1)
                cycle(1, 1, 1, 0, 800+i, 0, 0, 0);
            cycle(0, 0, 1, 0, 0, 0, 0, 0);    // discard at row boundary
            fresh_group();

            for (i = 0; i < partial; i = i + 1)
                cycle(1, 1, 1, 0, 900+i, 0, 0, 0);
            cycle(1, 1, 0, 0, 999, 0, 0, 0);  // discard when disabled
            fresh_group();
        end

        cycle(0, 0, 1, 1, 0, 0, 1, 0);        // EOF during blanking
        cycle(0, 0, 1, 0, 0, 0, 0, 0);        // pulse lasts one cycle
        cycle(0, 0, 0, 1, 0, 0, 0, 0);        // disabled EOF suppressed
        cycle(0, 0, 1, 0, 0, 0, 0, 0);        // no delayed EOF on re-enable

        // One full 648 x 488 frame, with deterministic invalid slots.
        // Expected entries come from image coordinates, not DUT state.
        start_entries = entries;
        for (row = 0; row < 488; row = row + 1) begin
            cycle(0, 0, 1, 0, 0, 0, 0, 0);
            for (col = 0; col < 648; col = col + 1) begin
                if ((row + col) % 17 == 0)
                    cycle(1, 0, 1, 0, 999, 0, 0, 0);
                sample = (row * 648 + col) % 1024;
                if (col % 4 == 3) begin
                    p0 = (row * 648 + col - 3) % 1024;
                    p1 = (row * 648 + col - 2) % 1024;
                    p2 = (row * 648 + col - 1) % 1024;
                    p3 = sample;
                    cycle(1, 1, 1, 0, sample, 1, 0, {p3, p2, p1, p0});
                end else cycle(1, 1, 1, 0, sample, 0, 0, 0);
            end
        end
        cycle(0, 0, 1, 1, 0, 0, 1, 0);
        cycle(0, 0, 1, 0, 0, 0, 0, 0);
        if (entries - start_entries != 79056)
            $fatal(1, "RESULT: FAIL - full-frame entry count");
        $display("RESULT: ALL PASS - packer contract, %0d cycles checked, 79056 full-frame entries", checks);
        $finish;
    end

    initial begin
        #20000000;
        $fatal(1, "RESULT: FAIL - packer timeout");
    end
endmodule
