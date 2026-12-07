`timescale 1ns/1ps
module tb_ring_sequence;
    reg clk=0;always #5 clk=~clk;
    reg rst=1,enable=0,done=0,dropped=0,read_req=0,read_ack=0,stream=0;
    wire slot_valid,start;wire [31:0] seq;wire [15:0] drop_count;
    integer errors=0,i;
    CMV300_FrameRing #(.TIMEOUT(100000),.MS_CYCLES(100)) dut(
        .clk(clk),.rst(rst),.enable(enable),.free_run(1'b1),.stream(stream),.calib_done(1'b1),.min_period_ms(8'd0),
        .wr_slot_valid(slot_valid),.wr_busy(1'b0),.wr_frame_done(done),.wr_frame_dropped(dropped),
        .wr_frame_blocks(16'd464),.wr_frame_pixels(24'd316224),
        .rd_start(start),.rd_busy(1'b0),.rd_done_in(1'b0),.read_req(read_req),.read_ack(read_ack),
        .read_seq(seq),.frames_dropped(drop_count));
    task store_frame;
        integer n;
        begin n=0;while(!slot_valid&&n<100)begin @(negedge clk);n=n+1;end
            if(!slot_valid)errors=errors+1;
            done=1;@(negedge clk);done=0;repeat(3)@(negedge clk);
        end
    endtask
    task get_frame(input [31:0] expected);
        begin
            repeat(4)@(negedge clk);read_req=1;@(negedge clk);read_req=0;
            if(!start || seq!==expected)begin $display("TB: FAIL read seq=%0d expected=%0d",seq,expected);errors=errors+1;end
            repeat(2)@(negedge clk);read_ack=1;@(negedge clk);read_ack=0;
        end
    endtask
    initial begin
        repeat(4)@(negedge clk);rst=0;enable=1;
        store_frame();store_frame();store_frame();
        // A gap >127 while old READY slots remain exposes the inherited
        // signed eight-bit oldest-slot bug, as well as sequence truncation.
        for(i=0;i<400;i=i+1)begin dropped=1;@(negedge clk);dropped=0;@(negedge clk);end
        if(drop_count!==400)errors=errors+1;
        get_frame(0);store_frame(); // new frame403 in recycled slot0
        get_frame(1);get_frame(2);get_frame(403);
        // Restart with unread old frames and stream enabled together. A
        // registered READY selection must not resurrect a flushed old slot.
        enable=0;rst=1;repeat(4)@(negedge clk);rst=0;enable=1;
        store_frame();store_frame();store_frame();
        enable=0;repeat(10)@(negedge clk);stream=1;enable=1;
        repeat(20)begin @(negedge clk);if(start)begin
            $display("TB: FAIL stale frame dispatched during acquisition restart");errors=errors+1;
        end end
        $display("RESULT: %s (400 drops, 32-bit ordering, restart flush)",errors==0?"ALL PASS":"FAIL");$finish;
    end
    initial begin #1000000;$display("RESULT: FAIL timeout");$finish;end
endmodule
