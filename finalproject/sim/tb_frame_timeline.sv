`timescale 1ns/1ps
module tb_frame_timeline;
    reg clk=0,pix=0,ui=0;
    always #4.96 clk=~clk;always #12.5 pix=~pix;always #5.7 ui=~ui;
    reg [63:0] ticks=64'h00000000_ffffff00;
    always @(posedge clk) ticks<=ticks+1'b1;
    reg reset=1,eof=0,accepted=1,pop=0,read=0;
    wire [31:0] cid,data,status;
    wire [31:0] overflow_status,reset_status;
    reg enable=0,done=0,dropped=0,req=0,ack=0;
    wire slot,abort,flush,start;
    wire [31:0] seq,read_id;
    wire [23:0] pixels;
    wire [15:0] blocks;
    CMV300_FrameTimeline dut(.clk(clk),.ticks(ticks),.pix_clk(pix),.pix_reset(reset),
        .pix_eof(eof),.pix_accepted(accepted),.pix_overflow(1'b0),.ui_clk(ui),.ui_reset(reset),
        .eof_pop(pop),.consumed_id(cid),.dispatch(start),.dispatch_id(read_id),.dispatch_seq(seq),
        .dispatch_pixels(pixels),.dispatch_blocks(blocks),.read(read),.data(data),.status(status));
    CMV300_FrameRing #(.TIMEOUT(5000),.MS_CYCLES(10)) ring(.clk(ui),.rst(reset),
        .enable(enable),.free_run(1'b1),.stream(1'b0),.calib_done(1'b1),.min_period_ms(8'd0),
        .wr_slot_valid(slot),.wr_slot_base(),.wr_abort(abort),.wr_flush(flush),.wr_busy(1'b0),
        .wr_frame_done(done),.wr_frame_dropped(dropped),.wr_frame_blocks(16'd1),.wr_frame_pixels(24'd4),
        .wr_capture_id(cid),.read_capture_id(read_id),.frame_req(),.rd_start(start),.rd_base(),
        .rd_blocks(),.rd_busy(1'b0),.rd_done_in(1'b1),.read_req(req),.read_ack(ack),
        .read_done(),.frame_ready(),.frames_ready(),.read_slot(),.read_seq(seq),.read_blocks(blocks),
        .read_pixels(pixels),.frames_stored(),.frames_dropped(),.read_err(),.acq_active(),.dbg());
    integer errors=0,checks=0,i,j,boundaries=0,mappings=0;
    reg [31:0] words[0:7];reg [63:0] previous=0,ts;
    task check(input [400:0] label,input condition);
        begin checks=checks+1;if(!condition)begin errors=errors+1;$display("TB: FAIL %s",label);end end
    endtask
    task boundary;
        begin
            @(negedge pix);eof=1;@(negedge pix);eof=0;
            // Deliberately unrelated phase and delay before actual UI FIFO pop.
            repeat(7)@(negedge ui);pop=1;@(negedge ui);pop=0;
        end
    endtask
    task store_frame;
        begin
            wait(slot);boundary;
            repeat(6)@(negedge ui);done=1;@(negedge ui);done=0;
            repeat(8)@(negedge ui);
        end
    endtask
    task deliver(input [31:0] expected_seq,input [31:0] expected_id);
        begin
            @(negedge ui);req=1;@(negedge ui);req=0;
            repeat(3)@(negedge ui);
            check("ring sequence independent of boundary ID",seq==expected_seq&&read_id==expected_id);
            ack=1;@(negedge ui);ack=0;repeat(5)@(negedge ui);
        end
    endtask
    initial begin
        repeat(30)@(negedge pix);reset=0;repeat(40)@(negedge pix);
        boundary; // acquisition-off/drain boundary is still recorded, consumes ID0
        enable=1;repeat(20)@(negedge ui);
        store_frame;deliver(0,1);
        store_frame;deliver(1,2);
        // A no-EOF DMA timeout increments ring sequence, never boundary ID.
        @(negedge ui);dropped=1;@(negedge ui);dropped=0;
        store_frame;deliver(3,3);
        enable=0;repeat(20)@(negedge ui);
        boundary; // ID4 discarded while stopped/startup flush, still an event
        enable=1;repeat(20)@(negedge ui);
        store_frame;deliver(4,5);
        repeat(100)@(negedge clk);
        check("normal stop/start has no timeline fault",status[16]==0);
        check("six boundaries and four deliveries committed",status[15:0]==80);
        for(i=0;i<10;i=i+1)begin
            for(j=0;j<8;j=j+1)begin
                @(negedge clk);read=1;@(posedge clk);#1;words[j]=data;
            end
            @(negedge clk);read=0;
            if(words[0]==32'hEC420101)begin
                ts={words[4],words[3]};
                check("boundary flags/ID/timestamp/reserved",words[1]==1&&words[2]==boundaries&&ts>previous&&ts<ticks&&words[5]==0&&words[6]==0&&words[7]==0);
                previous=ts;boundaries=boundaries+1;
            end else begin
                check("delivery record geometry",words[0]==32'hEC420102&&words[1]==0&&words[3]==0&&words[4]==0&&words[6]==4&&words[7]==1);
                case(mappings)
                    0:check("map0",words[2]==1&&words[5]==0);
                    1:check("map1",words[2]==2&&words[5]==1);
                    2:check("map2 gap from timeout",words[2]==3&&words[5]==3);
                    3:check("map3 restart/drain",words[2]==5&&words[5]==4);
                endcase
                mappings=mappings+1;
            end
        end
        check("64-bit time crosses low-word rollover",previous>64'hffffffff);
        check("all records present",boundaries==6&&mappings==4);
        accepted=0;boundary;repeat(30)@(negedge clk);
        check("rejected EOF invalidates timeline",status[16]==1);
        accepted=1;repeat(30)@(negedge clk);check("fault is sticky",status[16]==1);
        check("other fault scenarios completed",overflow_status[16]&&reset_status[16]);
        $display("RESULT: %s (%0d checks; CDC rollover, explicit ring IDs, timeout gap, stop/restart, loss/reset/overflow)",errors==0?"ALL PASS":"FAIL",checks);$finish;
    end
    // Independent fault instances allow reset/overflow to be verified without
    // clearing sticky state artificially. Their camera flow is never blocked.
    reg flood=0,reset_eof=0,later_reset=1;
    CMV300_FrameTimeline ov(.clk(clk),.ticks(ticks),.pix_clk(pix),.pix_reset(reset),
        .pix_eof(flood),.pix_accepted(1'b1),.pix_overflow(1'b0),.ui_clk(ui),.ui_reset(reset),
        .eof_pop(1'b0),.consumed_id(),.dispatch(1'b0),.dispatch_id(32'd0),.dispatch_seq(32'd0),
        .dispatch_pixels(24'd0),.dispatch_blocks(16'd0),.read(1'b0),.data(),.status(overflow_status));
    CMV300_FrameTimeline rs(.clk(clk),.ticks(ticks),.pix_clk(pix),.pix_reset(later_reset),
        .pix_eof(reset_eof),.pix_accepted(1'b1),.pix_overflow(1'b0),.ui_clk(ui),.ui_reset(reset),
        .eof_pop(1'b0),.consumed_id(),.dispatch(1'b0),.dispatch_id(32'd0),.dispatch_seq(32'd0),
        .dispatch_pixels(24'd0),.dispatch_blocks(16'd0),.read(1'b0),.data(),.status(reset_status));
    initial begin
        wait(!reset);later_reset=0;repeat(40)@(negedge pix);
        reset_eof=1;@(negedge pix);reset_eof=0;repeat(20)@(negedge pix);later_reset=1;
    end
    initial begin
        wait(!reset);repeat(40)@(negedge pix);flood=1;repeat(300)@(negedge pix);flood=0;
    end
    initial begin #1000000;$display("RESULT: FAIL timeout");$finish;end
endmodule
