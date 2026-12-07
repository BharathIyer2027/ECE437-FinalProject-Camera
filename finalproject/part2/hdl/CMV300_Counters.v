`timescale 1ns / 1ps
//============================================================================
// CMV300_Counters.v - THIS IS A FILE YOU WRITE (3 of 3). Everything that
// watches the pixel bus: how many rows a frame has, how many valid pixels a
// row carries, and the running bitwise OR and AND of every pixel of a frame
// (a stuck data line shows up there immediately).
//
// WHAT IT MUST DO (CMV300.pdf section 4.2.1, Figures 26-27):
//   * Sample D[9:0], LVAL and DVAL on the FALLING edge of CLK_OUT - the
//     datasheet says the outputs change on the rising edge.
//   * lval_edges: cumulative count of LVAL rising edges (cleared by `clear`).
//   * last_row_pixels: the number of CLK_OUT cycles with DVAL high during the
//     last completed LVAL-high period. Count what DVAL actually says - study
//     Figure 26 closely before assuming anything about the shape of a row.
//   * last_frame_rows: LVAL rising edges of the last completed frame. A frame
//     has ended when LVAL stays low for GAP CLK_OUT cycles (between rows it
//     is low for a single clock; between frames for thousands).
//   * or_mask / and_mask: bitwise OR / AND of every valid pixel of the last
//     completed frame (initialise to 0 / 0x3FF at the frame start).
//   * The okClk-side outputs must be handed across the clock domains so the
//     host never reads a torn value (hand them over at a frame end with a
//     toggle synchroniser; `clear` comes from okClk - synchronise it too).
//
// The PORT LIST IS FROZEN (INTERFACE.md). Results cross as a stable mailbox
// with a synchronized request/acknowledgment toggle, never as live counters.
//============================================================================
module CMV300_Counters #(
    parameter integer GAP = 64                // LVAL-low CLK_OUT cycles that end a frame
)(
    // sensor (CLK_OUT domain)
    input  wire        clk_cmv,
    input  wire [9:0]  d,
    input  wire        lval,
    input  wire        dval,
    // host (okClk domain)
    input  wire        clk,
    input  wire        rst,
    input  wire        clear,                 // pulse: lval_edges to 0
    output reg  [31:0] lval_edges,
    output reg  [15:0] last_row_pixels,
    output reg  [15:0] last_frame_rows,
    output reg  [9:0]  or_mask,
    output reg  [9:0]  and_mask
);
    // Host -> sensor command mailbox. Requests persist when CLK_OUT stops.
    // Pending commands coalesce; reset is stronger than clear. Epoch tags
    // prevent an old result from undoing a new host clear/reset.
    reg command_req = 1'b0;
    reg command_reset = 1'b0;
    reg [31:0] command_epoch = 32'd0;
    reg [31:0] wanted_epoch = 32'd0;
    reg pending_clear = 1'b0, pending_reset = 1'b0;
    reg rst_prev = 1'b0;
    reg command_ack = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] command_ack_sync = 2'b00;
    (* ASYNC_REG = "TRUE" *) reg [1:0] command_req_sync = 2'b00;
    (* ASYNC_REG = "TRUE" *) reg [1:0] reset_level_sync = 2'b00;
    wire command_arrived = command_req_sync[1] != command_ack;

    // Sensor-domain working counters and the latest completed measurements.
    reg lval_prev = 1'b0;
    reg in_frame = 1'b0;
    reg [31:0] total_rows = 32'd0;
    reg [15:0] row_pixels = 16'd0, frame_rows = 16'd0;
    reg [15:0] completed_row = 16'd0, completed_rows = 16'd0;
    reg [9:0] running_or = 10'd0, running_and = 10'h3FF;
    reg [9:0] completed_or = 10'd0, completed_and = 10'd0;
    reg [31:0] gap_count = 32'd0;
    reg [31:0] applied_epoch = 32'd0;
    wire line_rise = lval && !lval_prev;

    // Sensor -> host snapshot mailbox. Payload is held until acknowledgment.
    // Layout: epoch, cumulative rows, last row pixels, frame rows, OR, AND.
    reg [115:0] snapshot = 116'd0;
    reg snapshot_req = 1'b0, snapshot_ack = 1'b0;
    reg snapshot_dirty = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] snapshot_req_sync = 2'b00;
    (* ASYNC_REG = "TRUE" *) reg [1:0] snapshot_ack_sync = 2'b00;

    initial begin
        lval_edges = 32'd0; last_row_pixels = 16'd0; last_frame_rows = 16'd0;
        or_mask = 10'd0; and_mask = 10'd0;
    end

    always @(negedge clk_cmv) begin
        command_req_sync <= {command_req_sync[0], command_req};
        reset_level_sync <= {reset_level_sync[0], rst};
        snapshot_ack_sync <= {snapshot_ack_sync[0], snapshot_ack};

        // Publish only into a free mailbox. A new completion/command below
        // sets dirty again if it coincides with publication of older values.
        if (snapshot_dirty && snapshot_req == snapshot_ack_sync[1]) begin
            snapshot <= {applied_epoch, total_rows, completed_row,
                         completed_rows, completed_or, completed_and};
            snapshot_req <= ~snapshot_req;
            snapshot_dirty <= 1'b0;
        end

        if (command_arrived) begin
            applied_epoch <= command_epoch;
            command_ack <= command_req_sync[1];
            snapshot_dirty <= 1'b1;
        end

        if (reset_level_sync[1] || (command_arrived && command_reset)) begin
            lval_prev <= lval;
            in_frame <= 1'b0;
            total_rows <= 32'd0;
            row_pixels <= 16'd0;
            frame_rows <= 16'd0;
            completed_row <= 16'd0;
            completed_rows <= 16'd0;
            running_or <= 10'd0;
            running_and <= 10'h3FF;
            completed_or <= 10'd0;
            completed_and <= 10'd0;
            gap_count <= 32'd0;
        end else begin
            lval_prev <= lval;

            if (line_rise) begin
                total_rows <= total_rows + 1'b1;
                // Include a valid pixel on the very first cycle of a row.
                row_pixels <= dval ? 16'd1 : 16'd0;
                if (!in_frame) begin
                    in_frame <= 1'b1;
                    frame_rows <= 16'd1;
                end else begin
                    frame_rows <= frame_rows + 1'b1;
                end
            end else if (in_frame && lval && dval) begin
                row_pixels <= row_pixels + 1'b1;
            end

            // Initialize identities at frame start, including its first pixel
            // if valid. DVAL-low gaps neither count nor reset an accumulator.
            if (line_rise && !in_frame) begin
                running_or <= dval ? d : 10'd0;
                running_and <= dval ? d : 10'h3FF;
            end else if (in_frame && lval && dval) begin
                running_or <= running_or | d;
                running_and <= running_and & d;
            end

            if (lval) begin
                gap_count <= 32'd0;
            end else begin
                if (lval_prev && in_frame)
                    completed_row <= row_pixels;
                if (in_frame) begin
                    if (gap_count == GAP - 1) begin
                        completed_rows <= frame_rows;
                        completed_or <= running_or;
                        completed_and <= running_and;
                        in_frame <= 1'b0;
                        gap_count <= 32'd0;
                        snapshot_dirty <= 1'b1;
                    end else begin
                        gap_count <= gap_count + 1'b1;
                    end
                end
            end

            // Clear affects only the cumulative row count. Counting pixels
            // and finishing the current frame continue without interruption.
            // A row beginning on the acceptance edge counts as the first row
            // after clear, rather than being lost.
            if (command_arrived && !command_reset)
                total_rows <= line_rise ? 32'd1 : 32'd0;
        end
    end

    always @(posedge clk) begin
        command_ack_sync <= {command_ack_sync[0], command_ack};
        snapshot_req_sync <= {snapshot_req_sync[0], snapshot_req};
        rst_prev <= rst;

        // Always acknowledge a snapshot, even if its epoch is obsolete.
        if (snapshot_req_sync[1] != snapshot_ack) begin
            snapshot_ack <= snapshot_req_sync[1];
            if (snapshot[115:84] == wanted_epoch && !rst && !clear) begin
                {lval_edges, last_row_pixels, last_frame_rows, or_mask, and_mask}
                    <= snapshot[83:0];
            end
        end

        // Command fields stay unchanged until the sensor acknowledges them.
        if (command_req == command_ack_sync[1] && (pending_clear || pending_reset)) begin
            command_reset <= pending_reset;
            command_epoch <= wanted_epoch;
            command_req <= ~command_req;
            pending_clear <= 1'b0;
            pending_reset <= 1'b0;
        end

        // A reset level is held locally; its rising edge also creates a
        // persistent command so a short pulse is not lost to a stopped clock.
        if (clear || (rst && !rst_prev)) begin
            wanted_epoch <= wanted_epoch + 1'b1;
            if (rst) pending_reset <= 1'b1;
            else pending_clear <= 1'b1;
        end

        if (rst) begin
            lval_edges <= 32'd0;
            last_row_pixels <= 16'd0;
            last_frame_rows <= 16'd0;
            or_mask <= 10'd0;
            and_mask <= 10'd0;
        end else if (clear) begin
            lval_edges <= 32'd0;
        end
    end
endmodule
