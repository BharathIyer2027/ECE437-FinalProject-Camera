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
        $display("RESULT: %s (%0d comparisons, %0d errors)",errors==0?"ALL PASS":"FAIL",checks,errors);$finish;
    end
endmodule
