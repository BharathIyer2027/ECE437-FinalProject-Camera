`timescale 1ns/1ps
module tb_frame_metadata;
    reg ui=0,clk=0;always #5 ui=~ui;always #4.96 clk=~clk;
    reg rst=1,start=0,read=0;reg [31:0] seq=0;
    wire [31:0] data,status;wire fault;
    CMV300_FrameMetadata dut(.ui_clk(ui),.ui_rst(rst),.clk(clk),.start(start),.seq(seq),
        .pixels(24'd316224),.blocks(16'd464),.read(read),.data(data),.status(status),.fault(fault));
    integer errors=0,checks=0,i,j;reg [31:0] expected;
    task dispatch(input [31:0] value);
        begin @(negedge ui);seq=value;start=1;@(negedge ui);start=0;repeat(6)@(negedge ui);end
    endtask
    initial begin
        #250;repeat(30)@(negedge ui);rst=0;repeat(100)@(negedge ui);
        for(i=0;i<300;i=i+1)dispatch(i+200);
        repeat(50)@(negedge clk);
        if(status[11:0]!==1200||fault!==0)errors=errors+1;
        for(i=0;i<300;i=i+1)for(j=0;j<4;j=j+1)begin
            @(negedge clk);read=1;@(posedge clk);#1;
            case(j)0:expected=32'hC3010001;1:expected=i+200;2:expected=316224;3:expected=464;endcase
            checks=checks+1;
            if(data!==expected)begin if(errors<5)$display("TB: FAIL record%0d word%0d got%h expected%h",i,j,data,expected);errors=errors+1;end
        end
        @(negedge clk);read=0;repeat(50)@(negedge ui);
        for(i=0;i<520;i=i+1)dispatch(1000+i);
        repeat(50)@(negedge clk);
        if(fault!==1||status[15]!==1)errors=errors+1;
        if(status[11:0]>2044||status[11:0]<2040)errors=errors+1;
        repeat(100)@(negedge clk);if(fault!==1)errors=errors+1;
        $display("RESULT: %s (%0d record-word checks; overflow latch tested)",errors==0?"ALL PASS":"FAIL",checks);$finish;
    end
    initial begin #1000000;$display("RESULT: FAIL timeout");$finish;end
endmodule
