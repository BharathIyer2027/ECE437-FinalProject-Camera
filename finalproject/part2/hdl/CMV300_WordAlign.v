`timescale 1ns / 1ps
// Digital lane aligner; no FPGA I/O primitives or clock-domain crossings here.
// chunk[0] is the EARLIEST received bit, chunk[5] the latest. Two accepted
// chunks make one raw 12-bit group. The PHY must establish this ordering.
// All five lanes must share chunk_valid and reset/pair phase. Per-lane word
// lock alone does NOT prove that the lanes refer to the same sensor word.
// See FINAL_PROJECT_LEARNING_NOTES.md, implementation record for Nov 24.
module CMV300_WordAlign #(
    parameter integer LOCK_WORDS = 16,
    parameter integer LOSS_WORDS = 4
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        retrain,
    input  wire        training,
    input  wire        hold_alignment,
    input  wire [11:0] training_word,
    input  wire        chunk_valid,
    input  wire [5:0]  chunk,
    output reg         locked,
    output reg  [3:0]  bit_offset,
    output reg         word_valid,
    output reg [11:0]  word_data,
    output reg [31:0]  checked_words,
    output reg [31:0]  error_words
);
    reg half;
    reg [5:0] first_half;
    reg [11:0] previous_group;
    reg history_valid;
    reg [3:0] candidate;
    reg [31:0] match_run, bad_run;
    wire [11:0] current_group = {chunk, first_half};
    wire [23:0] window_bits = {current_group, previous_group};
    wire [11:0] aligned = window_bits >> bit_offset;
    reg [3:0] found_offset;
    integer match_count, j;

    // Refuse ambiguous patterns: all-zero/all-one or periodic patterns can
    // match several rotations, so selecting the first match would be unsafe.
    always @* begin
        match_count = 0;
        found_offset = 0;
        for (j = 0; j < 12; j = j + 1) begin
            if (window_bits[j +: 12] == training_word) begin
                match_count = match_count + 1;
                found_offset = j;
            end
        end
    end

    always @(posedge clk) begin
        word_valid <= 1'b0;
        if (rst || retrain) begin
            half <= 0; first_half <= 0; previous_group <= 0;
            history_valid <= 0; candidate <= 0; match_run <= 0; bad_run <= 0;
            locked <= 0; bit_offset <= 0; word_data <= 0;
            checked_words <= 0; error_words <= 0;
        end else if (chunk_valid) begin
            half <= ~half;
            if (!half) first_half <= chunk;
            else begin
                previous_group <= current_group;
                history_valid <= 1;
                if (history_valid) begin
                    if (locked) begin
                        word_data <= aligned;
                        word_valid <= 1;
                        if (training) begin
                            if (checked_words != 32'hFFFFFFFF)
                                checked_words <= checked_words + 1'b1;
                            if (aligned == training_word) bad_run <= 0;
                            else begin
                                if (error_words != 32'hFFFFFFFF)
                                    error_words <= error_words + 1'b1;
                                if (!hold_alignment) begin
                                    if (bad_run >= LOSS_WORDS - 1) begin
                                        locked <= 0; word_valid <= 0;
                                        bad_run <= 0; match_run <= 0;
                                    end else bad_run <= bad_run + 1'b1;
                                end
                            end
                        end else bad_run <= 0; // image pixels are not training failures
                    end else if (training && !hold_alignment) begin
                        if (match_count != 1) match_run <= 0;
                        else begin
                            candidate <= found_offset;
                            if ((match_run != 0) && (candidate == found_offset)) begin
                                if (match_run >= LOCK_WORDS - 1) begin
                                    bit_offset <= found_offset; locked <= 1;
                                    match_run <= 0; bad_run <= 0;
                                end else match_run <= match_run + 1'b1;
                            end else if (LOCK_WORDS == 1) begin
                                bit_offset <= found_offset; locked <= 1;
                                match_run <= 0; bad_run <= 0;
                            end else match_run <= 1;
                        end
                    end else match_run <= 0;
                end
            end
        end
    end
endmodule
