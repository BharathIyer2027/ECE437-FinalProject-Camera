`timescale 1ns/1ps
// Exactly one physical master per bus. The scheduler and manual host interface
// arbitrate requests, never mux a live serial waveform between controllers.
module Sensor_Hub #(
    parameter integer TICK_DIVIDE=66,TIMEOUT_CYCLES=1008000,FIFO_ADDR_BITS=12,
    parameter [31:0] P0=24192000,P1=8064000,P2=1344000,
    parameter [31:0] P3=2016000,P4=458182,P5=252000
)(
    input wire clk,rst,
    input wire [31:0] control,cfg_select,cfg_value,
    input wire cfg_apply,
    input wire manual_start,manual_bus,
    input wire [6:0] manual_address,
    input wire [7:0] manual_register,manual_write_data,manual_length,
    input wire manual_write,
    output wire manual_busy,
    output reg manual_done,manual_error,
    output reg [3:0] manual_acks,
    output reg [31:0] manual_result,
    output wire [7:0] manual_state,
    input wire [1:0] scl_in,sda_in,
    output wire [1:0] scl_low,sda_low,
    input wire telemetry_read,
    output wire [31:0] telemetry_data,status,missed,errors,underflows,period_readback,records,
    output reg [63:0] ticks
);
    initial begin manual_done=0;manual_error=0;manual_acks=0;manual_result=0;ticks=0;end
    wire [5:0] en=control[0]?control[13:8]:6'd0;
    wire [1:0] seq_active,core_busy,core_done,core_error,seq_start;
    wire [3:0] core_ack[0:1];
    wire [63:0] core_data[0:1];
    wire [7:0] core_state[0:1],seq_reg[0:1],seq_len[0:1];
    wire [6:0] seq_addr[0:1];
    reg [1:0] manual_phase=0,manual_go=0;
    reg selected_bus=0;
    reg [6:0] req_address=0;
    reg [7:0] req_register=0,req_data=0,req_length=0;
    reg req_write=0;
    assign manual_busy=(manual_phase!=0);
    assign manual_state=manual_busy?core_state[selected_bus]:8'd0;
    wire [1:0] manual_owner={manual_busy&&selected_bus,manual_busy&&!selected_bus};
    wire [1:0] auto_owner={seq_active[1]||(|en[5:3]),seq_active[0]||(|en[2:0])};
    reg cfg_fault=0;
    wire cfg_ok=(en==0)&&(seq_active==0)&&!manual_busy&&(core_busy==0)&&
        !manual_start&&(cfg_select[2:0]<6)&&
        ((cfg_value==0)||(!cfg_value[31]&&cfg_value>=16));
    wire [1:0] cfg_slot=(cfg_select[2:0]<3)?cfg_select[1:0]:cfg_select[2:0]-3'd3;
    wire [31:0] per[0:1],miss[0:1],err[0:1];
    wire [1:0] rv,rr;
    wire [255:0] rd[0:1];
    wire [FIFO_ADDR_BITS:0] available;
    wire fifo_writing;
    assign missed=miss[0]+miss[1];
    assign errors=err[0]+err[1];
    assign period_readback=(cfg_select[2:0]>=6)?0:((cfg_select[2:0]<3)?per[0]:per[1]);
    wire fault=cfg_fault||(|miss[0])||(|miss[1])||(|err[0])||(|err[1])||(|underflows);
    wire [15:0] available16=available;
    assign status={8'h21,((|seq_active)||fifo_writing),en,fault,available16};
    always @(posedge clk) begin
        ticks<=ticks+1'b1;manual_go<=0;
        if(rst) begin
            manual_phase<=0;manual_go<=0;selected_bus<=0;
            manual_done<=0;manual_error<=0;manual_acks<=0;manual_result<=0;cfg_fault<=0;
        end else begin
            if(cfg_apply&&!cfg_ok) cfg_fault<=1;
            if(manual_phase==0) begin
                if(manual_start) begin
                    manual_done<=0;manual_error<=0;manual_acks<=0;manual_result<=0;
                    selected_bus<=manual_bus;
                    if(auto_owner[manual_bus]||core_busy[manual_bus]) begin
                        manual_done<=1;manual_error<=1;
                    end else begin
                        req_address<=manual_address;req_register<=manual_register;
                        req_data<=manual_write_data;req_write<=manual_write;
                        req_length<=(manual_length==0)?1:((manual_length>4)?4:manual_length);
                        manual_go[manual_bus]<=1;manual_phase<=1;
                    end
                end
            end else if(manual_phase==1) begin
                if(core_busy[selected_bus]) manual_phase<=2;
            end else if(core_done[selected_bus]&&!core_busy[selected_bus]) begin
                manual_phase<=0;manual_done<=1;manual_error<=core_error[selected_bus];
                manual_acks<=core_ack[selected_bus];manual_result<=core_data[selected_bus][63:32];
            end
        end
    end
    genvar b;
    generate for(b=0;b<2;b=b+1) begin:g_bus
        Sensor_Sequencer #(.BASE_ID(b*3),.PERIOD0(b?P3:P0),.PERIOD1(b?P4:P1),.PERIOD2(b?P5:P2)) u_seq(
            .clk(clk),.rst(rst),.ticks(ticks),.enable(en[b*3+:3]),
            .grant(!manual_owner[b]&&!manual_start),
            .cfg_write(cfg_apply&&cfg_ok&&((cfg_select[2:0]>=3)==(b==1))),
            .cfg_index(cfg_slot),.cfg_period(cfg_value),.selected_period(per[b]),.active(seq_active[b]),
            .start(seq_start[b]),.address(seq_addr[b]),.register_address(seq_reg[b]),.read_length(seq_len[b]),
            .busy(core_busy[b]),.done(core_done[b]),.error_bit(core_error[b]),.acks(core_ack[b]),.rx_data(core_data[b]),
            .record_valid(rv[b]),.record_ready(rr[b]),.record_data(rd[b]),.missed(miss[b]),.errors(err[b]));
        I2C_Master #(.TICK_DIVIDE(TICK_DIVIDE),.TIMEOUT_CYCLES(TIMEOUT_CYCLES)) u_master(
            .clk(clk),.rst(rst),.start(manual_go[b]||seq_start[b]),
            .address(manual_owner[b]?req_address:seq_addr[b]),
            .register_address(manual_owner[b]?req_register:seq_reg[b]),
            .write_data(req_data),.write_enable(manual_owner[b]&&req_write),
            .read_length(manual_owner[b]?req_length:seq_len[b]),
            .scl_in(scl_in[b]),.sda_in(sda_in[b]),.scl_low(scl_low[b]),.sda_low(sda_low[b]),
            .ACK_frames(core_ack[b]),.rx_data(core_data[b]),.busy(core_busy[b]),.done(core_done[b]),
            .error_bit(core_error[b]),.State(core_state[b]));
    end endgenerate
    Sensor_TelemetryFifo #(.ADDR_BITS(FIFO_ADDR_BITS)) u_telemetry(
        .clk(clk),.rst(rst),.valid0(rv[0]),.valid1(rv[1]),.record0(rd[0]),.record1(rd[1]),
        .ready0(rr[0]),.ready1(rr[1]),.read(telemetry_read),.data(telemetry_data),
        .writing(fifo_writing),
        .words(available),.committed(records),.underflows(underflows));
endmodule
