`timescale 1ns / 1ps
// Four-lane, 12-bit CMV300 DIGITAL capture boundary. All inputs are synchronous
// to clk. word_valid identifies a simultaneous, already aligned word on all
// five lanes. This module does not deserialize pins or deskew lanes.
//
// One LVAL burst = 324 groups = two 648-pixel rows. Each group is
// {Out4, Out3, Out2, Out1}. EOF is a separate cycle after a complete frame.
// acq_enable is sampled at frame start: a normal stop FINISHES that frame.
// abort_capture stops immediately and latches a fault if a frame is active.
// A fault suppresses EOF and all later data until reset. Before resuming, the
// eventual subsystem MUST also discard/reset the partial downstream frame.
// It is unsafe to reset this block alone while keeping the old FIFO/DMA data.
module CMV300_LvdsCapture #(
    parameter integer MAX_WORD_GAP = 16
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        word_valid,
    input  wire        lanes_locked,
    input  wire [47:0] lane_words,
    input  wire [11:0] control_word,
    input  wire        acq_enable,
    input  wire        abort_capture,
    input  wire [15:0] frame_rows, // 0 -> 488; otherwise even, 2..488
    output reg         pix_valid,
    output reg  [47:0] pix_data,
    output reg         pix_eof,
    output reg         frame_start,
    output reg         frame_done,
    output reg         active,
    output reg         fault,
    output reg  [3:0]  error_code,
    output reg [31:0]  frames_completed,
    output reg [16:0]  last_frame_groups,
    output reg [15:0]  last_frame_rows
);
    // Error codes: 1 configuration, 2 lock loss, 3 invalid control,
    // 4 geometry, 5 explicit abort, 6 missing-word watchdog.
    wire dval = control_word[0];
    wire lval = control_word[1];
    wire fval = control_word[2];
    wire control_bad = ((control_word & 12'hFC0) != 12'h080)
                     || (dval && !lval) || (lval && !fval);
    wire [15:0] rows_config = (frame_rows == 0) ? 16'd488 : frame_rows;
    reg armed, line_open;
    reg [15:0] rows_expected, rows_finished;
    reg [9:0] line_groups;
    reg [16:0] total_groups;
    reg [31:0] word_gap;
    wire [31:0] expected_groups = rows_expected * 32'd162;
    wire [16:0] ending_rows = {1'b0, rows_finished} + (line_open ? 17'd2 : 17'd0);

    task fail_frame;
        input [3:0] reason;
        begin
            fault <= 1; error_code <= reason; active <= 0; armed <= 0;
            pix_valid <= 0; pix_eof <= 0; frame_start <= 0; frame_done <= 0;
        end
    endtask

    always @(posedge clk) begin
        pix_valid <= 0; pix_eof <= 0; pix_data <= 0;
        frame_start <= 0; frame_done <= 0;
        if (rst) begin
            active <= 0; armed <= 0; line_open <= 0;
            fault <= 0; error_code <= 0; frames_completed <= 0;
            rows_expected <= 0; rows_finished <= 0; line_groups <= 0;
            total_groups <= 0; word_gap <= 0;
            last_frame_groups <= 0; last_frame_rows <= 0;
        end else if (!fault) begin
            if (word_valid || !active) word_gap <= 0;
            else if (word_gap < MAX_WORD_GAP) word_gap <= word_gap + 1'b1;

            if (abort_capture) begin
                armed <= 0;
                if (active) fail_frame(4'd5);
            end else if (!lanes_locked) begin
                armed <= 0;
                if (active) fail_frame(4'd2);
            end else if (active && !word_valid && (word_gap >= MAX_WORD_GAP - 1)) begin
                fail_frame(4'd6);
            end else if (word_valid) begin
                if (control_bad) begin
                    armed <= 0;
                    if (active || acq_enable) fail_frame(4'd3);
                end else if (!active) begin
                    // Must first see valid idle: enabling midway through a
                    // frame never admits its tail as a new complete frame.
                    if (!fval) armed <= 1;
                    else begin
                        armed <= 0;
                        if (armed && acq_enable) begin
                            if (rows_config[0] || rows_config < 2 || rows_config > 488)
                                fail_frame(4'd1);
                            else begin
                                active <= 1; frame_start <= 1;
                                rows_expected <= rows_config; rows_finished <= 0;
                                line_open <= lval;
                                line_groups <= dval ? 10'd1 : 10'd0;
                                total_groups <= dval ? 17'd1 : 17'd0;
                                if (dval) begin pix_valid <= 1; pix_data <= lane_words; end
                            end
                        end
                    end
                end else if (!fval) begin
                    // LVAL and FVAL may fall together after the final sample.
                    if ((line_open && line_groups != 324) ||
                        ending_rows != rows_expected || total_groups != expected_groups)
                        fail_frame(4'd4);
                    else begin
                        active <= 0; armed <= 1; line_open <= 0;
                        pix_eof <= 1; frame_done <= 1;
                        frames_completed <= frames_completed + 1'b1;
                        last_frame_groups <= total_groups; last_frame_rows <= rows_expected;
                    end
                end else if (line_open && !lval) begin
                    if (line_groups != 324) fail_frame(4'd4);
                    else begin
                        line_open <= 0; line_groups <= 0;
                        rows_finished <= rows_finished + 16'd2;
                    end
                end else if (!line_open && lval) begin
                    if (rows_finished >= rows_expected) fail_frame(4'd4);
                    else begin
                        line_open <= 1; line_groups <= dval ? 10'd1 : 10'd0;
                        if (dval) begin
                            total_groups <= total_groups + 1'b1;
                            pix_valid <= 1; pix_data <= lane_words;
                        end
                    end
                end else if (lval && dval) begin
                    if (line_groups >= 324) fail_frame(4'd4);
                    else begin
                        line_groups <= line_groups + 1'b1;
                        total_groups <= total_groups + 1'b1;
                        pix_valid <= 1; pix_data <= lane_words;
                    end
                end
            end
        end
    end
endmodule
