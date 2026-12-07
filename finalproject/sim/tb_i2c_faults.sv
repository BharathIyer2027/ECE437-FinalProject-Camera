`timescale 1ns/1ps
// Independent pin-level target: checks bytes/ACKs/START/STOP, not DUT states.
module tb_i2c_faults;
    localparam TICK=8, TIMEOUT=300;
    reg clk=0; always #5 clk=~clk;
    reg rst=1,start=0,write_enable=0;
    reg [6:0] address=7'h48;
    reg [7:0] register_address=8'h2a,write_data=8'ha5,read_length=1;
    wire scl_low,sda_low,busy,done,error_bit;
    wire [3:0] acks; wire [63:0] data; wire [7:0] state;
    tri1 scl,sda;
    reg target_scl=0,target_sda=0;
    assign scl=(scl_low||target_scl)?1'b0:1'bz;
    assign sda=(sda_low||target_sda)?1'b0:1'bz;
    I2C_Master #(.TICK_DIVIDE(TICK),.TIMEOUT_CYCLES(TIMEOUT)) dut(
        .clk(clk),.rst(rst),.start(start),.address(address),
        .register_address(register_address),.write_data(write_data),
        .write_enable(write_enable),.read_length(read_length),
        .scl_in(scl),.sda_in(sda),.scl_low(scl_low),.sda_low(sda_low),
        .ACK_frames(acks),.rx_data(data),.busy(busy),.done(done),.error_bit(error_bit),.State(state));
    integer checks=0,failures=0,starts=0,stops=0;
    reg timing_check=0; realtime last_rise=0,last_fall=0;
    always @(negedge sda) if(scl===1'b1) starts=starts+1;
    always @(posedge sda) if(scl===1'b1) stops=stops+1;
    task automatic check(input string label,input logic pass);
        begin
            checks++;
            if(pass!==1'b1) begin failures++;$display("TB: FAIL %s at %t",label,$time);end
        end
    endtask
    always @(posedge scl) begin
        if(timing_check && last_fall>0) check("two low phases",$realtime-last_fall>=2*TICK*10-1);
        last_rise=$realtime;
    end
    always @(negedge scl) begin
        if(timing_check && last_rise>0) check("two high phases",$realtime-last_rise>=2*TICK*10-1);
        last_fall=$realtime;
    end
    task automatic see_start;
        begin
            @(negedge sda);
            while(scl!==1'b1) @(negedge sda);
        end
    endtask
    task automatic see_stop;
        begin
            @(posedge sda);
            while(scl!==1'b1) @(posedge sda);
        end
    endtask
    task automatic receive_byte(input [7:0] expected,input bit ack,input integer stretch);
        reg [7:0] value;integer bitno;
        begin
            for(bitno=7;bitno>=0;bitno--) begin @(posedge scl);value[bitno]=sda;end
            check($sformatf("target received %02x expected %02x",value,expected),value===expected);
            @(negedge scl);target_sda=ack;
            if(stretch>0) begin
                target_scl=1;repeat(stretch) @(negedge clk);target_scl=0;
            end
            @(posedge scl);@(negedge scl);target_sda=0;
        end
    endtask
    task automatic send_byte(input [7:0] value,input bit last);
        integer bitno;
        begin
            for(bitno=7;bitno>=0;bitno--) begin
                target_sda=~value[bitno];@(posedge scl);@(negedge scl);
            end
            target_sda=0;@(posedge scl);
            check("master ACK intermediate / NACK final byte",sda===last);
            @(negedge scl);
        end
    endtask
    task automatic issue(input integer length,input bit wr);
        begin
            @(negedge clk);address=7'h48;register_address=8'h2a;
            write_data=8'ha5;read_length=length;write_enable=wr;start=1;
            @(negedge clk);start=0;check("request accepted",busy && !done);
        end
    endtask
    task automatic finish_request;
        integer cycles;
        begin
            cycles=0;
            while(!done && cycles<20000) begin @(negedge clk);cycles++;end
            check("bounded completion",done && !busy && state==0);
            check("outputs released on completion",!scl_low && !sda_low);
            repeat(5) @(negedge clk);
            check("done retained",done && !busy);
        end
    endtask
    task automatic run_read(input integer length,input integer nack_frame,input integer stretch,input bit disrupt);
        integer n,k,s0,p0;reg [63:0] payload,mask;
        begin
            n=(length==0)?1:((length>8)?8:length);
            payload=64'h00ff_a55a_1234_807e;
            mask=64'hffff_ffff_ffff_ffff << ((8-n)*8);
            s0=starts;p0=stops;timing_check=1;
            fork
                begin issue(length,0);finish_request;end
                begin
                    see_start;
                    receive_byte(8'h90,nack_frame!=0,stretch);
                    if(nack_frame!=0) begin
                        receive_byte(8'h2a,nack_frame!=1,0);
                        if(nack_frame!=1) begin
                            see_start;receive_byte(8'h91,nack_frame!=2,0);
                            if(nack_frame!=2)
                                for(k=0;k<n;k++) send_byte(payload[63-k*8 -:8],k==n-1);
                        end
                    end
                    see_stop;
                end
                begin
                    if(disrupt) begin
                        wait(busy);repeat(25) @(negedge clk);
                        address=0;register_address=0;write_data=0;read_length=1;
                        write_enable=1;start=1;@(negedge clk);start=0;
                    end
                end
            join
            check("read error flag",!error_bit);
            check("read ACK report",acks===((nack_frame<0)?0:(1<<nack_frame)));
            check("read byte ordering / zero padding",data===((nack_frame<0)?(payload&mask):64'd0));
            check("START / repeated START count",starts-s0==((nack_frame==0||nack_frame==1)?1:2));
            check("one STOP",stops-p0==1);
            timing_check=0;
        end
    endtask
    task automatic run_write(input bit nack_data);
        integer p0;
        begin
            p0=stops;timing_check=1;
            fork
                begin issue(1,1);finish_request;end
                begin
                    see_start;receive_byte(8'h90,1,0);receive_byte(8'h2a,1,0);
                    receive_byte(8'ha5,!nack_data,0);see_stop;
                end
            join
            check("write ACK status",acks== (nack_data?4:0) && !error_bit && data==0);
            check("write STOP",stops-p0==1);timing_check=0;
        end
    endtask
    initial begin
        repeat(5) @(negedge clk);rst=0;repeat(5) @(negedge clk);
        run_read(0,-1,0,0);run_read(1,-1,0,0);run_read(2,-1,0,1);
        run_read(4,-1,0,0);run_read(6,-1,70,0);run_read(8,-1,0,0);
        run_read(9,-1,0,0);run_read(255,-1,0,0);
        run_read(2,0,0,0);run_read(2,1,0,0);run_read(2,2,0,0);
        run_write(0);run_write(1);
        // Stuck-low inputs before START, followed by a clean retry.
        target_scl=1;issue(1,0);finish_request;
        check("stuck SCL timeout",error_bit && data==0);target_scl=0;
        repeat(5) @(negedge clk);
        target_sda=1;issue(1,0);finish_request;
        check("stuck SDA timeout",error_bit && data==0);target_sda=0;
        repeat(5) @(negedge clk);run_read(2,-1,0,0);
        // Stretch indefinitely after three wire-level data clocks.
        fork
            begin issue(1,0);finish_request;end
            begin see_start;repeat(3) @(posedge scl);@(negedge scl);target_scl=1;end
        join
        check("mid-transfer stretch timeout",error_bit && data==0);target_scl=0;
        repeat(5) @(negedge clk);
        // Reset interrupts a transaction and clears sticky completion/error.
        issue(8,0);@(posedge scl);@(negedge clk);rst=1;
        repeat(2) @(negedge clk);rst=0;
        check("reset releases and clears",!busy && !done && !error_bit && !scl_low && !sda_low && data==0);
        repeat(5) @(negedge clk);run_read(6,-1,0,0);
        // Contention when the controller transmits address bit 7 = one.
        fork
            begin issue(1,0);finish_request;end
            begin see_start;@(negedge scl);target_sda=1;end
        join
        check("transmitted-one contention",error_bit && data==0);target_sda=0;
        repeat(5) @(negedge clk);run_read(1,-1,0,0);
        $display("RESULT: %s; %0d pin/protocol/state checks, %0d failures",failures?"FAIL":"ALL PASS",checks,failures);
        $finish;
    end
    initial begin #2000000;$fatal(1,"testbench deadlock");end
endmodule
