`timescale 1ns/1ps
module tb_lvds_deskew;
    reg clk=0;always #5 clk=~clk;
    reg rst=1,training=1;reg [29:0] chunks=0;
    wire [4:0] locks,valids;wire [19:0] offsets;wire [59:0] words,out_words;wire valid;
    genvar g;
    generate for(g=0;g<5;g=g+1) begin:lane
        CMV300_WordAlign u(.clk(clk),.rst(rst),.retrain(1'b0),.training(training),.hold_alignment(!training),
            .training_word(g==4?12'h080:12'h055),.chunk_valid(1'b1),.chunk(chunks[g*6+:6]),
            .locked(locks[g]),.bit_offset(offsets[g*4+:4]),.word_valid(valids[g]),.word_data(words[g*12+:12]),
            .checked_words(),.error_words());
    end endgenerate
    CMV300_LvdsDeskew dut(.clk(clk),.rst(rst),.locked(locks),.valid(valids),.offsets(offsets),
        .words(words),.out_valid(valid),.out_words(out_words));
    wire arithmetic_done;
    wire [31:0] arithmetic_checks,offset_vectors;
    tb_deskew_arithmetic arithmetic(.clk(clk),.done(arithmetic_done),
        .checks(arithmetic_checks),.vectors(offset_vectors));
    integer phase,c,l,b,pos,idx,bitno,checks=0,errors=0;reg [11:0] value;
    integer skew[0:4];
    initial begin
        // Cover every raw capture phase with data both earlier and later than
        // control, so modulo wrap forces BOTH whole-word compensation cases.
        skew[0]=-2;skew[1]=-1;skew[2]=1;skew[3]=2;skew[4]=0;
        for(phase=0;phase<12;phase=phase+1) begin
            rst=1;training=1;repeat(4) @(negedge clk);rst=0;
            for(c=0;c<350;c=c+1) begin
                if(c==100) training=0;
                for(l=0;l<5;l=l+1) for(b=0;b<6;b=b+1) begin
                    pos=c*6+b+phase+skew[l]+24;idx=pos/12;bitno=pos%12;
                    value=idx<60?(l==4?12'h080:12'h055):(12'h400+idx);
                    chunks[l*6+b]=value[bitno];
                end
                @(posedge clk);#1;
                if(c>130 && valid) begin
                    for(l=0;l<4;l=l+1) begin
                        checks=checks+1;
                        if(out_words[l*12+:12]!==out_words[48+:12]) begin
                            if(errors<5)$display("TB: FAIL phase%0d lane%0d got%h ctrl%h offsets%h",phase,l,out_words[l*12+:12],out_words[48+:12],offsets);
                            errors=errors+1;
                        end
                    end
                end
                @(negedge clk);
            end
            if(locks!==31) errors=errors+1;
        end
        if(checks<5000)errors=errors+1;
        wait(arithmetic_done);
        $display("RESULT: %s (%0d lane comparisons, %0d errors; %0d arithmetic/state checks, %0d offset vectors)",
            errors==0?"ALL PASS":"FAIL",checks,errors,arithmetic_checks,offset_vectors);$finish;
    end
    initial begin #20000000; $fatal(1,"TB: FAIL deskew watchdog"); end
endmodule

// Independent mathematical scoreboard. Intentionally keep integer arithmetic
// here: it is the readable specification, never a synthesized datapath.
// Compare output data even on invalid cycles to verify hold/reset behavior.
module tb_deskew_arithmetic(input wire clk, output reg done=0,
    output reg [31:0] checks=0, vectors=0);
    reg rst=1;
    reg [4:0] locked=0,valid=0;
    reg [19:0] offsets=0;
    reg [59:0] words=0;
    wire out_valid;
    wire [59:0] out_words;
    CMV300_LvdsDeskew dut(.clk(clk),.rst(rst),.locked(locked),.valid(valid),
        .offsets(offsets),.words(words),.out_valid(out_valid),.out_words(out_words));
    reg [59:0] previous1=0,previous2=0,expected_words=0;
    reg expected_valid=0;
    integer warm=0,cycle_count=0;
    integer classes[0:4];
    integer control_offset,lane_offset,oldest,delay_words;
    integer observed_selection[0:2];
    integer control,combination,mask,lost_lane,position,k;

    task step(input bit reset_value, input [4:0] locks_value,
              input [4:0] valid_value, input [19:0] offsets_value);
        integer lane;
        begin
            @(negedge clk);
            rst=reset_value;locked=locks_value;valid=valid_value;offsets=offsets_value;
            cycle_count=cycle_count+1;
            for(lane=0;lane<5;lane=lane+1)
                words[lane*12+:12]=(cycle_count*7+lane*97)&4095;
            @(posedge clk);
            expected_valid=0;
            if(rst || locked!=5'b11111) begin
                warm=0;previous1=0;previous2=0;expected_words=0;
            end else if(valid==5'b11111) begin
                control_offset=offsets[19:16];
                oldest=0;
                for(lane=0;lane<5;lane=lane+1) begin
                    lane_offset=offsets[lane*4+:4];
                    if(lane_offset-control_offset>6) classes[lane]=1;
                    else if(lane_offset-control_offset< -6) classes[lane]=-1;
                    else classes[lane]=0;
                    if(classes[lane]<oldest) oldest=classes[lane];
                end
                if(warm<3) warm=warm+1;
                else begin
                    expected_valid=1;
                    for(lane=0;lane<5;lane=lane+1) begin
                        delay_words=classes[lane]-oldest;
                        observed_selection[delay_words]=observed_selection[delay_words]+1;
                        case(delay_words)
                            0: expected_words[lane*12+:12]=words[lane*12+:12];
                            1: expected_words[lane*12+:12]=previous1[lane*12+:12];
                            2: expected_words[lane*12+:12]=previous2[lane*12+:12];
                            default: $fatal(1,"TB: FAIL invalid reference delay");
                        endcase
                    end
                end
                previous2=previous1;previous1=words;
            end
            #1;
            checks=checks+1;
            if(out_valid!==expected_valid || out_words!==expected_words)
                $fatal(1,"TB: FAIL deskew cycle=%0d offsets=%h locks=%b valid=%b got=%h/%b expected=%h/%b",
                    cycle_count,offsets,locked,valid,out_words,out_valid,expected_words,expected_valid);
        end
    endtask

    initial begin
        for(k=0;k<3;k=k+1) observed_selection[k]=0;
        step(1,0,0,0);
        repeat(4) step(0,31,31,0);
        // All 12^5 valid modulo-12 vectors are included, as are 12..15
        // to prove no accidental four-bit signed cast/truncation regression.
        // Simultaneous -1/+1 classes (and prev2) require those out-of-range
        // offsets; no such simultaneous classes exist for offsets 0..11.
        for(control=0;control<16;control=control+1)
            for(combination=0;combination<65536;combination=combination+1) begin
                step(0,31,31,{control[3:0],combination[15:0]});
                vectors=vectors+1;
            end
        // Every valid-mask combination, including partial-lane valid gaps.
        for(mask=0;mask<32;mask=mask+1) begin
            step(0,31,mask[4:0],20'h701ef);
            step(0,31,31,20'h701ef);
        end
        // Lose each individual lock at every warm-up position and after output.
        // Gaps during warm-up must not advance either history or warm count.
        for(lost_lane=0;lost_lane<5;lost_lane=lost_lane+1)
            for(position=0;position<5;position=position+1) begin
                step(1,31,31,20'hb0123);
                for(k=0;k<position;k=k+1) begin
                    step(0,31,31,20'hb0123);
                    step(0,31,0,20'hb0123);
                end
                step(0,5'b11111^(5'b00001<<lost_lane),31,20'hb0123);
                repeat(6) begin
                    step(0,31,0,20'h123ab);
                    step(0,31,31,20'h123ab);
                end
            end
        step(1,31,0,0);
        repeat(6) step(0,31,31,0);
        for(k=0;k<3;k=k+1)
            if(observed_selection[k]==0) $fatal(1,"TB: FAIL missing history selection %0d",k);
        done=1;
    end
endmodule
