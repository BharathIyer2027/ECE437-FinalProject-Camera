`timescale 1ns/1ps
// Three independent deadlines on one bus. See docs/PART2_INTERFACE.md.
// I2C results are sticky; explicitly observe busy before accepting done.
module Sensor_Sequencer #(
    parameter integer BASE_ID=0,
    parameter [31:0] PERIOD0=24192000, PERIOD1=8064000, PERIOD2=1344000
)(
    input wire clk,rst,
    input wire [63:0] ticks,
    input wire [2:0] enable,
    input wire grant,
    input wire cfg_write,
    input wire [1:0] cfg_index,
    input wire [31:0] cfg_period,
    output wire [31:0] selected_period,
    output wire active,
    output reg start,
    output reg [6:0] address,
    output reg [7:0] register_address,read_length,
    input wire busy,done,error_bit,
    input wire [3:0] acks,
    input wire [63:0] rx_data,
    output reg record_valid,
    input wire record_ready,
    output reg [255:0] record_data,
    output reg [31:0] missed,errors
);
    reg [31:0] period[0:2],deadline[0:2],pending_time[0:2];
    reg [31:0] next_seq[0:2],pending_seq[0:2];
    reg [2:0] enabled_d=0,pending=0;
    reg [2:0] state=0;
    reg [1:0] job=0,rr=0;
    reg [63:0] stamp=0;
    reg [31:0] job_seq=0,lateness=0,job_period=0;
    reg [7:0] status_byte=0;
    reg [3:0] saved_acks=0;
    wire [7:0] id=BASE_ID+job;
    wire [2:0] due,skip;
    wire [1:0] skipped_count={1'b0,skip[0]}+{1'b0,skip[1]}+{1'b0,skip[2]};
    genvar g;
    generate for(g=0;g<3;g=g+1) begin: g_deadline
        wire [31:0] age=ticks[31:0]-deadline[g];
        assign due[g]=enable[g]&&enabled_d[g]&&!age[31];
        assign skip[g]=due[g]&&(pending[g]||((state!=0)&&(job==g)));
    end endgenerate
    assign selected_period=(cfg_index<3)?period[cfg_index]:32'd0;
    assign active=(state!=0)||record_valid;
    reg found;
    reg [1:0] pick;
    always @* begin
        found=1;pick=rr;
        case(rr)
            0: if(pending[0]&&enable[0]) pick=0;
               else if(pending[1]&&enable[1]) pick=1;
               else if(pending[2]&&enable[2]) pick=2; else found=0;
            1: if(pending[1]&&enable[1]) pick=1;
               else if(pending[2]&&enable[2]) pick=2;
               else if(pending[0]&&enable[0]) pick=0; else found=0;
            default: if(pending[2]&&enable[2]) pick=2;
               else if(pending[0]&&enable[0]) pick=0;
               else if(pending[1]&&enable[1]) pick=1; else found=0;
        endcase
    end
    function [6:0] sensor_address(input [7:0] n);
        case(n) 0,3:sensor_address=7'h48;1:sensor_address=7'h5f;
            2:sensor_address=7'h5c;4:sensor_address=7'h1e;
            default:sensor_address=7'h19;endcase
    endfunction
    function [7:0] status_register(input [7:0] n);
        case(n) 0:status_register=8'h02;3:status_register=0;
            4:status_register=8'h09;default:status_register=8'h27;endcase
    endfunction
    function [7:0] data_register(input [7:0] n);
        case(n) 0:data_register=0;1,5:data_register=8'ha8;
            2:data_register=8'h28;3:data_register=8'h01;
            default:data_register=8'h03;endcase
    endfunction
    function [3:0] data_length(input [7:0] n);
        case(n) 0:data_length=2;1,3:data_length=4;
            2:data_length=3;default:data_length=6;endcase
    endfunction
    function fresh(input [7:0] n,input [7:0] s);
        case(n) 0:fresh=!s[7];1:fresh=s[1];2,4:fresh=s[0];
            3:fresh=(s[1:0]==0);default:fresh=s[3];endcase
    endfunction
    wire overrun=((id==2)&&status_byte[4])||((id==5)&&status_byte[7]);
    wire failed=error_bit||(|acks);
    wire [7:0] result_flags={2'b0,1'b0,(lateness>=job_period),overrun,
        (!failed&&fresh(id,status_byte)),(|acks),error_bit};
    integer i;
    initial begin
        start=0;address=0;register_address=0;read_length=0;record_valid=0;record_data=0;missed=0;errors=0;
        period[0]=PERIOD0;period[1]=PERIOD1;period[2]=PERIOD2;
        for(i=0;i<3;i=i+1) begin deadline[i]=0;pending_time[i]=0;next_seq[i]=0;pending_seq[i]=0;end
    end
    always @(posedge clk) begin
        start<=0;
        if(record_valid&&record_ready) record_valid<=0;
        enabled_d<=enable;
        if(rst) begin
            state<=0;pending<=0;enabled_d<=0;rr<=0;start<=0;
            record_valid<=0;record_data<=0;missed<=0;errors<=0;
            period[0]<=PERIOD0;period[1]<=PERIOD1;period[2]<=PERIOD2;
            for(i=0;i<3;i=i+1) begin deadline[i]<=0;pending_time[i]<=0;next_seq[i]<=0;pending_seq[i]<=0;end
        end else begin
            missed<=missed+{30'd0,skipped_count};
            for(i=0;i<3;i=i+1) begin
                if(!enable[i]||!enabled_d[i]) begin
                    deadline[i]<=ticks[31:0]+period[i];pending[i]<=0;
                end else if(due[i]) begin
                    deadline[i]<=deadline[i]+period[i];next_seq[i]<=next_seq[i]+1'b1;
                    if(!skip[i]) begin pending[i]<=1;pending_time[i]<=deadline[i];pending_seq[i]<=next_seq[i];end
                end
            end
            if(cfg_write&&cfg_index<3) begin
                if(cfg_period!=0) period[cfg_index]<=cfg_period;
                else case(cfg_index) 0:period[0]<=PERIOD0;1:period[1]<=PERIOD1;2:period[2]<=PERIOD2;endcase
            end
            case(state)
                0: if(grant&&!busy&&!record_valid&&found) begin
                    job<=pick;pending[pick]<=0;rr<=(pick==2)?0:pick+1'b1;
                    stamp<=ticks;job_seq<=pending_seq[pick];
                    lateness<=ticks[31:0]-pending_time[pick];job_period<=period[pick];
                    status_byte<=0;saved_acks<=0;state<=1;
                end
                1: begin
                    address<=sensor_address(id);register_address<=status_register(id);
                    read_length<=1;start<=1;state<=2;
                end
                2: if(busy) state<=3;
                3: if(done&&!busy) begin
                    status_byte<=rx_data[63:56];saved_acks<=acks;
                    if(failed) begin
                        record_data<={lateness,64'd0,stamp[63:32],stamp[31:0],job_seq,
                            id,4'd0,acks,8'd0,{2'b0,1'b1,(lateness>=job_period),2'b0,(|acks),error_bit},32'hec420100};
                        record_valid<=1;errors<=errors+1'b1;state<=0;
                    end else state<=4;
                end
                4: begin register_address<=data_register(id);read_length<={4'd0,data_length(id)};start<=1;state<=5;end
                5: if(busy) state<=6;
                6: if(done&&!busy) begin
                    record_data<={lateness,(failed?32'd0:rx_data[31:0]),(failed?32'd0:rx_data[63:32]),
                        stamp[63:32],stamp[31:0],job_seq,id,(failed?4'd0:data_length(id)),
                        (acks|saved_acks),status_byte,result_flags,32'hec420100};
                    record_valid<=1;state<=0;if(failed) errors<=errors+1'b1;
                end
                default: state<=0;
            endcase
        end
    end
endmodule
