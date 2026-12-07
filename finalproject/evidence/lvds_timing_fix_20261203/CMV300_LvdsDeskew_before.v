`timescale 1ns/1ps
// Modulo-12 offsets alone can leave lanes one WORD apart. Choose the nearest
// offset to control (assumes physical inter-lane skew strictly below 6 bits),
// then delay newer words until all five describe the same sensor interval.
module CMV300_LvdsDeskew(input wire clk,rst,
    input wire [4:0] locked, valid, input wire [19:0] offsets,
    input wire [59:0] words, output reg out_valid, output reg [59:0] out_words);
    reg [59:0] prev1,prev2; reg [1:0] warm;
    integer cls[0:4]; integer i,diff,oldest,delay_words;
    always @* begin
        oldest=0;
        for(i=0;i<5;i=i+1) begin
            diff = {1'b0,offsets[i*4+:4]} - {1'b0,offsets[16+:4]};
            cls[i]=(diff>6)?1:((diff< -6)?-1:0);
            if(cls[i]<oldest) oldest=cls[i];
        end
    end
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
                    case(cls[j]-oldest)
                        0: out_words[j*12+:12]<=words[j*12+:12];
                        1: out_words[j*12+:12]<=prev1[j*12+:12];
                        default: out_words[j*12+:12]<=prev2[j*12+:12];
                    endcase
                end
            end
        end
    end
endmodule
