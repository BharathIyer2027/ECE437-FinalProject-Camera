`timescale 1ns/1ps
// Two record producers; round-robin acceptance, atomic eight-word commit.
// Read strobe -> data registered at that edge (standard PipeOut convention).
module Sensor_TelemetryFifo #(parameter integer ADDR_BITS=12)(
    input wire clk,rst,
    input wire valid0,valid1,
    input wire [255:0] record0,record1,
    output wire ready0,ready1,
    output wire writing,
    input wire read,
    output reg [31:0] data,
    output reg [ADDR_BITS:0] words,
    output reg [31:0] committed,underflows
);
    initial begin data=0;words=0;committed=0;underflows=0;end
    localparam integer DEPTH=1<<ADDR_BITS;
    (* ram_style="block" *) reg [31:0] mem[0:DEPTH-1];
    reg [ADDR_BITS-1:0] wp=0,rp=0;
    reg [255:0] shift=0;
    reg [3:0] left=0;
    reg rr=0;
    assign writing=(left!=0);
    wire room=(left==0)&&(words<=DEPTH-8);
    wire choose1=valid1&&(!valid0||rr);
    assign ready0=room&&!choose1;
    assign ready1=room&&choose1;
    wire pop=read&&(words!=0);
    wire commit=(left==1);
    always @(posedge clk) begin
        if(rst) begin wp<=0;rp<=0;words<=0;left<=0;rr<=0;data<=0;committed<=0;underflows<=0;end
        else begin
            if(pop) begin data<=mem[rp];rp<=rp+1'b1;end
            else if(read) begin data<=0;underflows<=underflows+1'b1;end
            case({commit,pop})
                2'b10:words<=words+8;
                2'b01:words<=words-1'b1;
                2'b11:words<=words+7;
            endcase
            if(left!=0) begin
                mem[wp]<=shift[31:0];wp<=wp+1'b1;shift<=shift>>32;left<=left-1'b1;
                if(commit) committed<=committed+1'b1;
            end else if(room&&(valid0||valid1)) begin
                shift<=choose1?record1:record0;left<=8;rr<=!choose1;
            end
        end
    end
endmodule
