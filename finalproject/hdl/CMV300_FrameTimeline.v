`timescale 1ns/1ps
// See docs/PART2_INTERFACE.md. Ordinal association is valid ONLY until fault.
// Every generated EOF gets an event; only actual pixel FIFO EOF pops advance
// the UI ordinal. No FIFO/reset loss can be recovered by guessing a new offset.
module CMV300_FrameTimeline(
    input wire clk, input wire [63:0] ticks,
    input wire pix_clk,pix_reset,pix_eof,pix_accepted,pix_overflow,
    input wire ui_clk,ui_reset,eof_pop,
    output reg [31:0] consumed_id=0,
    input wire dispatch,input wire [31:0] dispatch_id,dispatch_seq,
    input wire [23:0] dispatch_pixels,input wire [15:0] dispatch_blocks,
    input wire read,output wire [31:0] data,status
);
    // The source counter must never reset/jump. The Gray register changes at
    // most one bit per source edge. frame_timeline.xdc bounds routed skew.
    reg [63:0] time_gray=0;
    (* ASYNC_REG="TRUE" *) reg [63:0] time_gray_s0=0,time_gray_s1=0;
    reg [63:0] pix_ticks=0;
    integer k;
    reg [63:0] decoded;
    always @(posedge clk) time_gray <= ticks ^ (ticks >> 1);
    always @* begin
        decoded[63]=time_gray_s1[63];
        for(k=62;k>=0;k=k-1) decoded[k]=decoded[k+1]^time_gray_s1[k];
    end
    always @(posedge pix_clk) begin
        time_gray_s0<=time_gray;time_gray_s1<=time_gray_s0;pix_ticks<=decoded;
    end
    reg [31:0] capture_id=0,next_consumed_id=0;
    reg seen=0,source_fault=0,ui_fault=0,ui_seen=0;
    always @(posedge pix_clk) begin
        if(pix_eof) begin capture_id<=capture_id+1'b1;seen<=1;end
        if((pix_eof&&!pix_accepted)||pix_overflow||(pix_reset&&seen)) source_fault<=1;
    end
    always @(posedge ui_clk) begin
        if(eof_pop) begin consumed_id<=next_consumed_id;next_consumed_id<=next_consumed_id+1'b1;ui_seen<=1;end
        if(ui_reset&&ui_seen) ui_fault<=1;
    end
    wire [255:0] boundary={96'd0,pix_ticks,capture_id,31'd0,pix_accepted,32'hEC420101};
    wire [255:0] delivery={16'd0,dispatch_blocks,8'd0,dispatch_pixels,dispatch_seq,64'd0,dispatch_id,32'd0,32'hEC420102};
    wire [255:0] bdata,mdata;
    wire bv,mv,br,mr,bfault,mfault;
    CMV300_TimelineQueue u_boundary(.wr_clk(pix_clk),.rst(pix_reset),
        .write(pix_eof),.din(boundary),.fault(bfault),.clk(clk),.ready(br),.valid(bv),.dout(bdata));
    CMV300_TimelineQueue u_mapping(.wr_clk(ui_clk),.rst(ui_reset),
        .write(dispatch),.din(delivery),.fault(mfault),.clk(clk),.ready(mr),.valid(mv),.dout(mdata));
    wire [12:0] words;
    wire [31:0] underflows,committed;
    Sensor_TelemetryFifo u_output(.clk(clk),.rst(1'b0),.valid0(bv),.valid1(mv),
        .record0(bdata),.record1(mdata),.ready0(br),.ready1(mr),.writing(),
        .read(read),.data(data),.words(words),.committed(committed),.underflows(underflows));
    (* ASYNC_REG="TRUE" *) reg [5:0] faults_s0=0,faults_s1=0;
    reg fault=0;
    // Source domains first latch reset, overflow and loss locally. Only these
    // sticky bits cross into clk through the two-stage synchronizer.
    always @(posedge clk) begin
        faults_s0<={source_fault,ui_fault,bfault,mfault};
        faults_s1<=faults_s0;
        if((|faults_s1)||(|underflows)) fault<=1;
    end
    assign status={8'h22,7'd0,fault,3'd0,words};
endmodule

// Whole-record asynchronous queue. Backpressure never reaches the camera.
// Reset after any accepted event invalidates this queue, permanently.
module CMV300_TimelineQueue(input wire wr_clk,rst,write,input wire [255:0] din,
    output reg fault=0,input wire clk,ready,output wire valid,output wire [255:0] dout);
    wire full,empty,wb,rb;
    reg seen=0;
    always @(posedge wr_clk) begin
        if(write) seen<=1;
        if((write&&(full||wb||rst))||(rst&&seen)) fault<=1;
    end
    assign valid=!empty&&!rb;
    xpm_fifo_async #(.CDC_SYNC_STAGES(2),.DOUT_RESET_VALUE("0"),.ECC_MODE("no_ecc"),
        .FIFO_MEMORY_TYPE("block"),.FIFO_READ_LATENCY(0),.FIFO_WRITE_DEPTH(64),
        .FULL_RESET_VALUE(0),.PROG_EMPTY_THRESH(10),.PROG_FULL_THRESH(54),
        .RD_DATA_COUNT_WIDTH(7),.READ_DATA_WIDTH(256),.READ_MODE("fwft"),
        .RELATED_CLOCKS(0),.SIM_ASSERT_CHK(0),.USE_ADV_FEATURES("0707"),
        .WAKEUP_TIME(0),.WRITE_DATA_WIDTH(256),.WR_DATA_COUNT_WIDTH(7)) u_fifo(
        .sleep(1'b0),.rst(rst),.wr_clk(wr_clk),.wr_en(write&&!wb&&!rst&&!full),.din(din),
        .full(full),.prog_full(),.wr_data_count(),.overflow(),.wr_rst_busy(wb),
        .almost_full(),.wr_ack(),.rd_clk(clk),.rd_en(valid&&ready),.dout(dout),
        .empty(empty),.prog_empty(),.rd_data_count(),.underflow(),.rd_rst_busy(rb),
        .almost_empty(),.data_valid(),.injectsbiterr(1'b0),.injectdbiterr(1'b0),.sbiterr(),.dbiterr());
endmodule
