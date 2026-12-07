`timescale 1ns / 1ps
//============================================================================
// CMV300_Spi.v - THIS IS A FILE YOU WRITE (2 of 3). SPI master for the CMV300
// register interface.
//
// WHAT IT MUST DO (CMV300.pdf section 3.9 Figures 7-9):
//   * One frame = 16 bits, MSB first: control bit (1 = write, 0 = read),
//     7 address bits, 8 data bits.
//   * The SENSOR samples SPI_IN on the RISING edge of SPI_CLK and launches
//     SPI_OUT on the FALLING edge - so YOUR master changes SPI_IN on falling
//     edges and samples SPI_OUT on rising edges.
//   * SPI_EN high frames the transfer: raise it (with the control bit already
//     on SPI_IN) half a period before the first rising edge, keep it high one
//     period after the last one. SPI_CLK idles low.
//   * Lab limit: SPI_CLK <= 10 MHz. Clamp the half-period to >= 6 okClk
//     cycles (8.4 MHz at 100.8 MHz), including when the wrapper passes 5.
//   * burst = 1..3: that many EXTRA frames back to back with SPI_EN held high
//     and addresses addr, addr+1, ... (Figure 8; the temperature registers
//     78/79 are read this way). Read byte i of the burst lands in
//     rd_data[8i+7:8i]. A burst write repeats the same data byte.
//   * done = one-clock pulse when the transfer completes; busy while it runs.
//
// The PORT LIST IS FROZEN (INTERFACE.md). Reads/writes, 1-4 frame bursts,
// synchronous abort, and one-cycle completion are implemented below.
//============================================================================
module CMV300_Spi #(
    parameter integer HALF = 5          // requested half-period; minimum 6 below
)(
    input  wire        clk,             // okClk 100.8 MHz
    input  wire        rst,
    input  wire        go,              // one-clock pulse (ignore while busy)
    input  wire        wr,              // 1 = write, 0 = read
    input  wire [6:0]  addr,
    input  wire [7:0]  wr_data,
    input  wire [1:0]  burst,           // number of frames - 1
    output reg         busy,
    output reg         done,            // one-clock pulse at the end of a transfer
    output reg  [31:0] rd_data,         // byte i of a read burst in [8i+7:8i]
    output reg         SPI_CLK,
    output reg         SPI_EN,
    output reg         SPI_IN,          // MOSI
    input  wire        SPI_OUT          // MISO
);
    localparam [1:0]
        IDLE     = 2'd0,
        SETUP    = 2'd1,
        TRANSFER = 2'd2,
        FINISH   = 2'd3;

    reg [1:0] current_state = IDLE;
    // The supplied wrapper passes 5 (10.08 MHz), slightly above the lab's
    // 10 MHz limit. Preserve its interface while enforcing a safe minimum.
    localparam integer SPI_HALF = (HALF < 6) ? 6 : HALF;

    // Freeze the host command when accepted. Later burst frames will use
    // these saved fields rather than the potentially changing input ports.
    reg       wr_latched = 1'b0;
    reg [6:0] addr_latched = 7'd0;
    reg [7:0] data_latched = 8'd0;
    reg [1:0] burst_latched = 2'd0;
    reg [15:0] tx_word = 16'd0;
    reg [31:0] half_count = 32'd0;
    // Position of the bit currently presented on SPI_IN (MSB first).
    reg [3:0] bit_index = 4'd15;
    reg [1:0] frame_index = 2'd0;
    reg [31:0] rx_data = 32'd0;
    wire [6:0] next_addr = addr_latched + 7'd1;

    initial begin
        busy    = 1'b0;
        done    = 1'b0;
        rd_data = 32'd0;
        SPI_CLK = 1'b0;
        SPI_EN  = 1'b0;
        SPI_IN  = 1'b0;
    end

    always @(posedge clk) begin
        // Completion will override this for one cycle in the FINISH phase.
        done <= 1'b0;

        if (rst) begin
            current_state <= IDLE;
            busy          <= 1'b0;
            rd_data       <= 32'd0;
            SPI_CLK       <= 1'b0;
            SPI_EN        <= 1'b0;
            SPI_IN        <= 1'b0;
            wr_latched    <= 1'b0;
            addr_latched  <= 7'd0;
            data_latched  <= 8'd0;
            burst_latched <= 2'd0;
            tx_word       <= 16'd0;
            half_count    <= 32'd0;
            bit_index     <= 4'd15;
            frame_index   <= 2'd0;
            rx_data       <= 32'd0;
        end else begin
            case (current_state)
                IDLE: begin
                    busy    <= 1'b0;
                    SPI_CLK <= 1'b0;
                    SPI_EN  <= 1'b0;
                    SPI_IN  <= 1'b0;

                    if (go) begin
                        wr_latched    <= wr;
                        addr_latched  <= addr;
                        data_latched  <= wr_data;
                        burst_latched <= burst;
                        // Use input fields here: the saved fields update
                        // on this same edge and still contain the old job.
                        tx_word       <= {wr, addr, wr_data};
                        rd_data       <= 32'd0;
                        busy          <= 1'b1;
                        // Select the camera and present bit 15 before its
                        // sampling edge. wr is the new command's first bit.
                        SPI_EN        <= 1'b1;
                        SPI_IN        <= wr;
                        half_count    <= 32'd0;
                        bit_index     <= 4'd15;
                        frame_index   <= 2'd0;
                        rx_data       <= 32'd0;
                        current_state <= SETUP;
                    end
                end

                SETUP: begin
                    // SPI_EN and the control bit have been stable since
                    // acceptance. Wait SPI_HALF complete okClk periods.
                    if (half_count == SPI_HALF - 1) begin
                        half_count    <= 32'd0;
                        SPI_CLK       <= 1'b1;
                        current_state <= TRANSFER;
                    end else begin
                        half_count <= half_count + 1'b1;
                    end
                end

                TRANSFER: begin
                    if (half_count == SPI_HALF - 1) begin
                        half_count <= 32'd0;
                        if (SPI_CLK) begin
                            // High -> low: the current bit was sampled on
                            // the preceding rising edge; prepare the next.
                            SPI_CLK <= 1'b0;
                            if (bit_index == 0) begin
                                // Include the last falling edge: the camera
                                // commits a write here. Do not send bit -1.
                                if (frame_index < burst_latched) begin
                                    // Start another complete header without
                                    // dropping select or inserting a gap.
                                    frame_index  <= frame_index + 1'b1;
                                    addr_latched <= next_addr;
                                    tx_word      <= {wr_latched, next_addr, data_latched};
                                    SPI_IN       <= wr_latched;
                                    bit_index    <= 4'd15;
                                end else begin
                                    current_state <= FINISH;
                                end
                            end else begin
                                bit_index <= bit_index - 1'b1;
                                SPI_IN    <= tx_word[bit_index - 1'b1];
                            end
                        end else begin
                            // Low -> high: keep MOSI stable as the camera
                            // samples it. The camera launched MISO on the
                            // previous falling edge; capture only data bits.
                            SPI_CLK <= 1'b1;
                            if (!wr_latched && bit_index <= 4'd7)
                                rx_data[{frame_index, bit_index[2:0]}] <= SPI_OUT;
                        end
                    end else begin
                        half_count <= half_count + 1'b1;
                    end
                end

                FINISH: begin
                    // Half a period elapsed from the last rising edge to
                    // the final falling edge. Hold select for another half
                    // period: one full period after the last sample in total.
                    if (half_count == SPI_HALF - 1) begin
                        half_count    <= 32'd0;
                        SPI_EN        <= 1'b0;
                        SPI_IN        <= 1'b0;
                        busy          <= 1'b0;
                        done          <= 1'b1;
                        rd_data       <= rx_data;
                        current_state <= IDLE;
                    end else begin
                        half_count <= half_count + 1'b1;
                    end
                end

                default: begin
                    current_state <= IDLE;
                    busy          <= 1'b0;
                    SPI_CLK       <= 1'b0;
                    SPI_EN        <= 1'b0;
                    SPI_IN        <= 1'b0;
                end
            endcase
        end
    end
endmodule
