`timescale 1ns / 1ps
module tb_lvds_capture;
    reg clk = 0; always #6.25 clk = ~clk;
    reg rst = 1, word_valid = 0, lanes_locked = 1, acq_enable = 0, abort_capture = 0;
    reg [47:0] lane_words = 0;
    reg [11:0] control_word = 12'h080;
    reg [15:0] frame_rows = 0;
    wire pix_valid, pix_eof, frame_start, frame_done, active, fault;
    wire [47:0] pix_data;
    wire [3:0] error_code;
    wire [31:0] frames_completed;
    wire [16:0] last_frame_groups;
    wire [15:0] last_frame_rows;
    integer checks = 0, payloads = 0, tokens = 0;
    CMV300_LvdsCapture dut(.*);

    task check(input bit condition, input string message);
        checks++;
        if (!condition) $fatal(1, "TB: FAIL %s (code=%0d)", message, error_code);
    endtask

    // Expected results come from the stimulus transaction, not DUT counters.
    task beat(input bit valid, input [11:0] ctrl, input [47:0] pixels,
              input bit expect_pixel, input bit expect_eof);
        @(negedge clk);
        word_valid = valid; control_word = ctrl; lane_words = pixels;
        @(posedge clk); #1;
        check(pix_valid === expect_pixel, "payload validity");
        check(pix_eof === expect_eof, "EOF validity");
        check(!(pix_valid && pix_eof), "EOF separate from payload");
        check(frame_done === pix_eof, "completion accompanies EOF");
        if (expect_pixel) begin
            check(pix_data === pixels, "all four full 12-bit lane words in order");
            payloads++;
        end
        if (expect_eof) tokens++;
    endtask

    function automatic [47:0] pixels_at(input integer pair_index, input integer column_index);
        reg [11:0] a, b, c, d;
        begin
            // Four different raster coordinates, including values above 1023.
            a = (2*pair_index*648 + column_index + 12'hA01) & 4095;
            b = (2*pair_index*648 + column_index + 324 + 12'hA01) & 4095;
            c = ((2*pair_index+1)*648 + column_index + 12'hA01) & 4095;
            d = ((2*pair_index+1)*648 + column_index + 324 + 12'hA01) & 4095;
            pixels_at = {d,c,b,a};
        end
    endfunction

    task reset_dut;
        @(negedge clk); rst = 1; word_valid = 0; acq_enable = 0;
        abort_capture = 0; lanes_locked = 1; frame_rows = 0;
        repeat (3) @(posedge clk);
        @(negedge clk); rst = 0;
        #1; check(!fault && !active, "reset state");
    endtask

    task arm(input integer rows);
        reset_dut(); frame_rows = rows; acq_enable = 1;
        beat(1, 12'h080, 48'h055055055055, 0, 0);
    endtask

    task line_data(input integer pair_index, input integer count, input bit emit_data);
        for (integer c = 0; c < count; c++)
            beat(1, 12'h087, pixels_at(pair_index, c), emit_data, 0);
    endtask

    task expect_fault(input [3:0] reason);
        check(fault && error_code == reason, "expected sticky fault reason");
        beat(1, 12'h080, 0, 0, 0);
        beat(1, 12'h087, 48'h123456789ABC, 0, 0);
        check(fault && !active, "fault inhibits later frames until reset");
    endtask

    initial begin
        integer before_payloads;
        arm(0); before_payloads = payloads;
        // Full 648x488 frame: first sample shares the first FVAL/LVAL edge.
        // DVAL gaps and idle clock cycles must not create or discard samples.
        for (integer r = 0; r < 244; r++) begin
            for (integer c = 0; c < 324; c++) begin
                beat(1, 12'h087, pixels_at(r,c), 1, 0);
                if (c == 20) beat(1, 12'h086, 48'hFFFFFFFFFFFF, 0, 0);
                if ((c % 29) == 0) beat(0, 12'h000, 48'hDEADBEEFCAFE, 0, 0);
            end
            if (r != 243) beat(1, 12'h084, 0, 0, 0);
        end
        beat(1, 12'h080, 0, 0, 1); // simultaneous LVAL/FVAL falling edges
        repeat (4) beat(1, 12'h080, 0, 0, 0);
        check(payloads-before_payloads == 79056, "79,056 full-frame groups");
        check(last_frame_groups == 79056 && last_frame_rows == 488, "full geometry");
        check(frames_completed == 1 && !fault, "one accepted full frame");

        // A later frame can use a new window; settings latch only at start.
        frame_rows = 4;
        beat(1, 12'h084, 0, 0, 0);
        check(frame_start, "start event even before first DVAL");
        frame_rows = 2;
        line_data(0,324,1); beat(1,12'h084,0,0,0);
        acq_enable = 0; // graceful stop must complete the accepted frame
        line_data(1,324,1); beat(1,12'h084,0,0,0);
        beat(1,12'h080,0,0,1);
        check(last_frame_rows == 4 && frames_completed == 2, "latched rows and graceful stop");
        line_data(0,5,0); beat(1,12'h080,0,0,0);

        // Enable after a frame already began; ignore its tail.
        reset_dut(); frame_rows = 2;
        beat(1,12'h087,0,0,0); acq_enable = 1;
        line_data(0,8,0); beat(1,12'h080,0,0,0);
        line_data(0,324,1); beat(1,12'h080,0,0,1);
        check(frames_completed == 1, "mid-frame enable waits for new frame");

        arm(2); line_data(0,323,1); beat(1,12'h080,0,0,0); expect_fault(4);
        arm(2); line_data(0,324,1); beat(1,12'h087,0,0,0); expect_fault(4);
        arm(4); line_data(0,324,1); beat(1,12'h080,0,0,0); expect_fault(4);
        arm(2); line_data(0,324,1); beat(1,12'h084,0,0,0);
        beat(1,12'h087,0,0,0); expect_fault(4);
        arm(2); beat(1,12'h084,0,0,0); beat(1,12'h080,0,0,0); expect_fault(4);

        arm(3); beat(1,12'h084,0,0,0); expect_fault(1);
        arm(490); beat(1,12'h084,0,0,0); expect_fault(1);
        arm(2); beat(1,12'h007,0,0,0); expect_fault(3); // missing constant bit 7
        arm(2); beat(1,12'h187,0,0,0); expect_fault(3); // reserved bit set
        arm(2); beat(1,12'h081,0,0,0); expect_fault(3); // DVAL outside line/frame
        arm(2); beat(1,12'h082,0,0,0); expect_fault(3); // LVAL outside frame

        arm(2); line_data(0,10,1); lanes_locked = 0;
        beat(0,12'h080,0,0,0); expect_fault(2);
        arm(2); line_data(0,10,1); abort_capture = 1;
        beat(1,12'h087,0,0,0); abort_capture = 0; expect_fault(5);
        arm(2); line_data(0,10,1);
        repeat (15) beat(0,12'h080,0,0,0);
        check(!fault, "watchdog tolerates gaps below limit");
        beat(0,12'h080,0,0,0); expect_fault(6);

        // Reset in a partial frame cannot re-admit its tail.
        arm(2); line_data(0,10,1); reset_dut(); acq_enable = 1; frame_rows = 2;
        line_data(0,10,0); beat(1,12'h080,0,0,0);
        line_data(0,324,1); beat(1,12'h080,0,0,1);
        check(!fault && frames_completed == 1, "reset recovery after clean idle");
        $display("RESULT: ALL PASS - LVDS capture, %0d checks, %0d payloads, %0d EOF tokens", checks, payloads, tokens);
        $finish;
    end
    initial begin #20000000; $fatal(1,"TB: FAIL simulation watchdog"); end
endmodule
