`timescale 1ns/1ps
// Exactly four 32-bit words per read dispatch, ordered like image Pipe A1:
// magic C3010001, full sequence, pixel count, {reserved16, padded blocks16}.
// Pipe A2 is standard-read, and WO30 gives available words. Never over-read.
module CMV300_FrameMetadata(input wire ui_clk,ui_rst,clk,
    input wire start,input wire [31:0] seq,input wire [23:0] pixels,
    input wire [15:0] blocks,input wire read,
    output wire [31:0] data,status,output reg fault);
    initial fault=0;
    reg [127:0] pending=0;reg [2:0] left=0;
    wire full,wr_busy,rd_busy,empty;wire [11:0] count;
    wire write=(left!=0)&&!wr_busy;
    always @(posedge ui_clk) begin
        if(ui_rst) begin left<=0;pending<=0;fault<=0;end
        else begin
            if(write) begin left<=left-1'b1;pending<=pending>>32;end
            if(start) begin
                if(left!=0||full||wr_busy) fault<=1;
                else begin
                    pending<={16'd0,blocks,8'd0,pixels,seq,32'hC3010001};left<=4;
                end
            end
        end
    end
    xpm_fifo_async #(.CDC_SYNC_STAGES(2),.DOUT_RESET_VALUE("0"),.ECC_MODE("no_ecc"),
        .FIFO_MEMORY_TYPE("block"),.FIFO_READ_LATENCY(1),.FIFO_WRITE_DEPTH(2048),
        .FULL_RESET_VALUE(0),.PROG_EMPTY_THRESH(10),.PROG_FULL_THRESH(2040),
        .RD_DATA_COUNT_WIDTH(12),.READ_DATA_WIDTH(32),.READ_MODE("std"),
        .RELATED_CLOCKS(0),.SIM_ASSERT_CHK(0),.USE_ADV_FEATURES("0707"),
        .WAKEUP_TIME(0),.WRITE_DATA_WIDTH(32),.WR_DATA_COUNT_WIDTH(12)) u_fifo(
        .sleep(1'b0),.rst(ui_rst),.wr_clk(ui_clk),.wr_en(write),.din(pending[31:0]),
        .full(),.prog_full(full),.wr_data_count(),.overflow(),.wr_rst_busy(wr_busy),
        .almost_full(),.wr_ack(),.rd_clk(clk),.rd_en(read&&!empty&&!rd_busy),.dout(data),
        .empty(empty),.prog_empty(),.rd_data_count(count),.underflow(),.rd_rst_busy(rd_busy),
        .almost_empty(),.data_valid(),.injectsbiterr(1'b0),.injectdbiterr(1'b0),.sbiterr(),.dbiterr());
    (* ASYNC_REG="TRUE" *) reg [1:0] fs=0;
    always @(posedge clk) fs<={fs[0],fault};
    assign status={1'b1,15'd0,fs[1],3'd0,count};
endmodule
