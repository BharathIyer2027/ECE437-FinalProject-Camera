`timescale 1ns/1ps
// Modulo-12 offsets alone can leave lanes one WORD apart. Choose the nearest
// offset to control (assumes physical inter-lane skew strictly below 6 bits),
// then delay newer words until all five describe the same sensor interval.
module CMV300_LvdsDeskew(input wire clk,rst,
    input wire [4:0] locked, valid, input wire [19:0] offsets,
    input wire [59:0] words, output reg out_valid, output reg [59:0] out_words);
    reg [59:0] prev1,prev2; reg [1:0] warm;
    wire [4:0] earlier,later;
    // Extend BEFORE casting: a four-bit unsigned offset can be 8..15.
    // Five signed bits represent the complete difference range -15..15.
    // Two flags encode class -1 (earlier), 0 (neither), +1 (later).
    genvar lane;
    generate for(lane=0;lane<5;lane=lane+1) begin:g_class
        wire signed [4:0] diff = $signed({1'b0,offsets[lane*4+:4]})
                              - $signed({1'b0,offsets[16+:4]});
        assign earlier[lane] = (diff < -5'sd6);
        assign later[lane]   = (diff >  5'sd6);
    end endgenerate
    // The old minimum started at zero, so it could only be -1 or 0.
    wire any_earlier = |earlier;
    integer j;
    always @(posedge clk) begin
        out_valid<=0;
        if(rst || !(&locked)) begin warm<=0;prev1<=0;prev2<=0;out_words<=0;end
        else if(&valid) begin
            prev2<=prev1;prev1<=words;
            if(warm<3) warm<=warm+1'b1;
            else begin
                out_valid<=1;
                for(j=0;j<5;j=j+1) begin
                    // oldest=-1: classes -1/0/+1 select current/prev1/prev2.
                    // oldest= 0: classes    0/+1 select current/prev1.
                    if(any_earlier) begin
                        if(earlier[j]) out_words[j*12+:12]<=words[j*12+:12];
                        else if(later[j]) out_words[j*12+:12]<=prev2[j*12+:12];
                        else out_words[j*12+:12]<=prev1[j*12+:12];
                    end else begin
                        if(later[j]) out_words[j*12+:12]<=prev1[j*12+:12];
                        else out_words[j*12+:12]<=words[j*12+:12];
                    end
                end
            end
        end
    end
endmodule
