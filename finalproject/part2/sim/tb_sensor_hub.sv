`timescale 1ns/1ps
module tb_sensor_hub;
    reg clk=0;always #5 clk=~clk;
    reg rst=1,manual_start=0,manual_bus=0,manual_write=0,read=0;
    reg [31:0] control=0,select_reg=0,value_reg=0;
    reg cfg_apply=0;
    reg [6:0] addr='h48;
    reg [7:0] regaddr='h55,wdata='hba,len=1;
    wire busy,done,error;wire [3:0] acks;wire [7:0] state;wire [31:0] result;
    wire [1:0] sl,dl;tri1 [1:0] scl,sda;
    reg [1:0] stuck=0;
    assign scl[0]=(sl[0]||stuck[0])?0:1'bz;assign scl[1]=(sl[1]||stuck[1])?0:1'bz;
    assign sda[0]=dl[0]?0:1'bz;assign sda[1]=dl[1]?0:1'bz;
    wire [31:0] data,status,missed,errors,underflows,period_readback,records;
    wire [63:0] ticks;
    reg [5:0] nack=0,stale=0,overrun=0;
    Sensor_Hub #(.TICK_DIVIDE(4),.TIMEOUT_CYCLES(1000),.FIFO_ADDR_BITS(6),
        .P0(20000),.P1(23000),.P2(27000),.P3(21000),.P4(25000),.P5(17000)) dut(
        .clk(clk),.rst(rst),.control(control),.cfg_select(select_reg),.cfg_value(value_reg),.cfg_apply(cfg_apply),
        .manual_start(manual_start),.manual_bus(manual_bus),.manual_address(addr),
        .manual_register(regaddr),.manual_write_data(wdata),.manual_length(len),.manual_write(manual_write),
        .manual_busy(busy),.manual_done(done),.manual_error(error),.manual_acks(acks),.manual_result(result),.manual_state(state),
        .scl_in(scl),.sda_in(sda),.scl_low(sl),.sda_low(dl),.telemetry_read(read),.telemetry_data(data),
        .status(status),.missed(missed),.errors(errors),.underflows(underflows),.period_readback(period_readback),.records(records),.ticks(ticks));
    sensor_i2c_target #(.BUS(0)) t0(.scl(scl[0]),.sda(sda[0]),.rst(rst),.nack(nack),.stale(stale),.overrun(overrun));
    sensor_i2c_target #(.BUS(1)) t1(.scl(scl[1]),.sda(sda[1]),.rst(rst),.nack(nack),.stale(stale),.overrun(overrun));
    integer checks=0,failures=0,counts[0:5],periods[0:5];
    reg [31:0] last_seq[0:5],last_deadline[0:5];
    reg [63:0] last_stamp[0:5];
    reg [5:0] seen=0;
    reg concurrent=0,auto_drain=0,score_deadlines=1;
    reg [31:0] rec[0:7];
    integer words_left=0,word_index=0,received=0;
    task check(input string name,input logic pass);
        begin checks++;if(pass!==1) begin failures++;$display("TB: FAIL %s time=%t",name,$time);end end
    endtask
    function integer payload_len(input integer n);
        case(n) 0:payload_len=2;1,3:payload_len=4;2:payload_len=3;default:payload_len=6;endcase
    endfunction
    function integer payload_base(input integer n);
        case(n) 0:payload_base=0;1,2,5:payload_base='h28;3:payload_base=1;default:payload_base=3;endcase
    endfunction
    task inspect_record;
        integer n,k;reg [63:0] ts,payload;reg [31:0] deadline;
        begin
            n=rec[1][31:24];check("magic/version",rec[0]==32'hec420100);check("id",n<6);
            if(n<6) begin
                counts[n]++;received++;ts={rec[4],rec[3]};deadline=rec[3]-rec[7];
                check("timestamp precedes receipt",ts<ticks);
                if(seen[n]&&score_deadlines) begin
                    check("sequence increases",rec[2]>last_seq[n]);
                    check("deadlines advance without completion drift",deadline-last_deadline[n]==periods[n]*(rec[2]-last_seq[n]));
                    check("timestamps monotonic",ts>last_stamp[n]);
                end
                seen[n]=1;last_seq[n]=rec[2];last_deadline[n]=deadline;last_stamp[n]=ts;
                if(rec[1][1:0]==0) begin
                    check("payload length",rec[1][23:20]==payload_len(n));
                    payload={rec[5],rec[6]};
                    for(k=0;k<8;k++) check("payload ordering/padding",
                        payload[63-k*8-:8]===((k<payload_len(n))?(((n*32)^(payload_base(n)+k))&255):0));
                    check("freshness flag",rec[1][2]==!stale[n]);
                    check("overrun flag",rec[1][3]==(overrun[n]&&((n==2)||(n==5))));
                end else begin
                    check("error length zero",rec[1][23:20]==0);
                    check("failed payload suppressed",rec[5]==0&&rec[6]==0);
                    check("failed freshness suppressed",!rec[1][2]);
                end
            end
        end
    endtask
    // Sample standard-read output after the active edge, change controls at negedge.
    always @(posedge clk) begin
        if(dut.core_busy==2'b11) concurrent<=1;
        if(read) begin #1;rec[word_index]=data;word_index++;
            if(word_index==8) begin inspect_record;word_index=0;end
        end
    end
    always @(negedge clk) if(auto_drain) begin
        if(words_left==0) words_left=(status[15:0]/8)*8;
        read=(words_left!=0);
        if(words_left!=0) words_left--;
    end else read=0;
    reg [63:0] before_reset;
    task reset_all;
        integer i;
        begin
            @(negedge clk);before_reset=ticks;control=0;rst=1;manual_start=0;auto_drain=0;
            nack=0;stale=0;overrun=0;stuck=0;select_reg=0;value_reg=0;
            repeat(6) @(negedge clk);rst=0;repeat(5) @(negedge clk);
            check("common timestamp survives sensor reset",ticks>before_reset);
            seen=0;received=0;word_index=0;words_left=0;concurrent=0;
            for(i=0;i<6;i++) counts[i]=0;
        end
    endtask
    task manual(input bit bus,input bit wr,input [6:0] a);
        integer wait_cycles;
        begin
            @(negedge clk);manual_bus=bus;manual_write=wr;addr=a;manual_start=1;
            @(negedge clk);manual_start=0;wait_cycles=0;
            while(!done&&wait_cycles<12000) begin @(negedge clk);wait_cycles++;end
            check("manual bounded completion",done&&!busy);
        end
    endtask
    task set_period(input integer n,input [31:0] p);
        begin @(negedge clk);select_reg={29'd0,n[2:0]};value_reg=p;
            @(negedge clk);cfg_apply=1;@(negedge clk);cfg_apply=0;repeat(4) @(negedge clk);end
    endtask
    task stop_and_drain;
        integer cycles;
        begin
            @(negedge clk);control=0;cycles=0;
            while((status[23]||status[15:0]!=0)&&cycles<20000) begin @(negedge clk);cycles++;end
            repeat(12) @(negedge clk);check("stop finishes and drains",!status[23]&&status[15:0]==0);
        end
    endtask
    integer i,n0;
    initial begin
        periods[0]=20000;periods[1]=23000;periods[2]=27000;periods[3]=21000;periods[4]=25000;periods[5]=17000;
        reset_all;
        manual(0,1,'h48);check("manual write",!error&&acks==0);
        manual(0,0,'h48);check("legacy MSB result",result==32'hba000000&&!error);
        manual(1,1,'h48);manual(1,0,'h48);check("same address different bus",result==32'hba000000&&!error);
        manual(0,0,'h7f);check("manual NACK",acks[0]);
        set_period(0,30000);check("period write/readback",period_readback==30000);
        set_period(0,0);check("period restore default",period_readback==20000);
        set_period(6,5000);check("invalid cfg sticky fault",status[16]);
        reset_all;
        // Crossing the low timestamp word rollover must not perturb deadlines.
        dut.ticks=64'h00000000_ffff0000;
        control=32'h00003f01;auto_drain=1;
        repeat(300000) @(negedge clk);
        check("six functions serviced",seen==6'h3f);
        for(i=0;i<6;i++) check("multiple independent periods",counts[i]>=8);
        check("two buses concurrent",concurrent);
        check("healthy run counters",missed==0&&errors==0&&underflows==0&&!status[16]);
        manual(0,0,'h48);check("manual rejected during ownership",error&&acks==0);
        set_period(0,12345);check("running config rejected",period_readback==20000&&status[16]);
        stop_and_drain;manual(1,0,'h48);check("manual after stop",!error&&acks==0);
        reset_all;
        stale=6'h3f;overrun=6'h24;control=32'h3f01;auto_drain=1;
        repeat(70000) @(negedge clk);stop_and_drain;
        check("stale status is not bus error",errors==0&&received>=12);
        reset_all;
        nack=6'b001001;control=32'h3f01;auto_drain=1;
        repeat(70000) @(negedge clk);stop_and_drain;
        check("NACK error records/counter",errors>=4&&seen==6'h3f);
        reset_all;
        control=32'h3f01; // deliberately stop USB consumption
        repeat(160000) @(negedge clk);
        check("FIFO bounded",status[15:0]<=64);
        check("backpressure misses visible",missed>0&&status[16]);
        auto_drain=1;repeat(100000) @(negedge clk);stop_and_drain;
        check("whole records after backpressure",word_index==0&&received>8);
        reset_all;
        stuck[1]=1;control=32'h0801;auto_drain=1;
        repeat(50000) @(negedge clk);stop_and_drain;
        check("stuck bus bounded error",errors>=1&&received>=1);
        stuck=0;manual(1,0,'h48);check("manual recovery after stuck bus",!error&&acks==0);
        reset_all;
        control=32'h3f01;repeat(24000) @(negedge clk);reset_all;
        check("reset clears counters/FIFO/releases pads",records==0&&missed==0&&errors==0&&status[15:0]==0&&sl==0&&dl==0);
        $display("RESULT: %s; %0d sensor/ownership/record checks, %0d failures",failures?"FAIL":"ALL PASS",checks,failures);$finish;
    end
    initial begin #20000000;$fatal(1,"sensor hub timeout");end
endmodule
