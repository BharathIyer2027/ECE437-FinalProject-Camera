`timescale 1ns/1ps
// Pin-level register-file target for three addresses on one bus. Synthetic
// values only; does not model real sensor conversion timing or calibration.
module sensor_i2c_target #(parameter integer BUS=0)(
    input wire scl,input wire rst,input wire [5:0] nack,stale,overrun,
    inout wire sda
);
    reg [7:0] mem[0:5][0:255];
    reg low=0,started=0,selected=0,tx=0,rw=0,address_phase=1,pointer_phase=0,ack=0;
    reg [7:0] shift=0,outbyte=0,ptr=0;
    integer bitno=0,sid=0,i,j;
    assign sda=low?1'b0:1'bz;
    initial for(i=0;i<6;i++) for(j=0;j<256;j++) mem[i][j]=(i*32)^j;
    function integer decode(input [6:0] a);
        if(BUS==0) case(a) 'h48:decode=0;'h5f:decode=1;'h5c:decode=2;default:decode=-1;endcase
        else case(a) 'h48:decode=3;'h1e:decode=4;'h19:decode=5;default:decode=-1;endcase
    endfunction
    function [7:0] value(input integer n,input [7:0] p);
        begin
            value=mem[n][p];
            case(n)
                0:if(p==2) value=stale[n]?8'h80:0;
                1:if(p=='h27) value=stale[n]?0:8'h03;
                2:if(p=='h27) value=(stale[n]?0:1)|(overrun[n]?'h10:0);
                3:if(p==0) value=stale[n]?3:0;
                4:if(p==9) value=stale[n]?0:1;
                5:if(p=='h27) value=(stale[n]?0:8)|(overrun[n]?'h80:0);
            endcase
        end
    endfunction
    always @(posedge rst) begin low<=0;started<=0;selected<=0;tx<=0;bitno<=0;end
    always @(negedge sda) if(scl===1'b1&&!rst) begin
        started<=1;selected<=0;tx<=0;bitno<=0;low<=0;address_phase<=1;
    end
    always @(posedge sda) if(scl===1'b1&&started) begin started<=0;selected<=0;tx<=0;low<=0;end
    always @(posedge scl) if(started&&!rst) begin
        if(bitno<8) begin if(!tx) shift<={shift[6:0],sda};bitno<=bitno+1;end
        else if(bitno==8) begin if(tx) ack<=(sda===0);bitno<=9;end
    end
    integer match_id;
    always @(negedge scl) if(started&&!rst) begin
        if(bitno==8) begin
            if(tx) low<=0;
            else if(address_phase) begin
                match_id=decode(shift[7:1]);address_phase<=0;
                if(match_id>=0&&!nack[match_id]) begin
                    selected<=1;sid<=match_id;rw<=shift[0];pointer_phase<=!shift[0];low<=1;
                end else begin selected<=0;low<=0;end
            end else if(selected&&pointer_phase) begin
                ptr<=((sid==1)||(sid==2)||(sid==5))?(shift&8'h7f):shift;
                pointer_phase<=0;low<=1;
            end else if(selected) begin mem[sid][ptr]<=shift;ptr<=ptr+1'b1;low<=1;end
            else low<=0;
        end else if(bitno==9) begin
            bitno<=0;
            if(tx) begin
                if(ack) begin ptr<=ptr+1'b1;outbyte<=value(sid,ptr+1'b1);low<=!((value(sid,ptr+1'b1)>>7)&1);end
                else begin tx<=0;selected<=0;low<=0;end
            end else begin
                low<=0;
                if(selected&&rw) begin tx<=1;outbyte<=value(sid,ptr);low<=!((value(sid,ptr)>>7)&1);end
            end
        end else if(tx&&bitno>=1&&bitno<=7) low<=~outbyte[7-bitno];
    end
endmodule
