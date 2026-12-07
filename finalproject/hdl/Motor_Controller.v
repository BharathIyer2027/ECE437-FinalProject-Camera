`timescale 1ns/1ps
// Part 2b adapter for the DHB1's brushed-DC-motor PWM interface.
// The PWM/watchdog/deadtime state machine is Motor_Pwm.v, adapted from the
// supplied working project. This wrapper preserves Part 2's WI0B..WI0E,
// WO38..WO3B and A5 event-stream interfaces.
module Motor_Controller #(
    parameter integer UNIT_0P1MS=10080,
    parameter integer DEADTIME_CYCLES=200,
    parameter [31:0] MAX_BURST_TICKS=100800000
)(
    input wire clk,rst,
    input wire [63:0] ticks,
    input wire mapped,arm,command,requested_dir,continuous_mode,clear_fault,
    input wire [31:0] capture_id,requested_duration,motor_config,
    input wire [9:0] requested_duty, // 0..1000 permille -> 8-bit PWM
    output wire motor_pwm,motor_dir,motor_en2,motor_dir2,
    output wire active,fault,
    output wire event_valid,input wire event_ready,output wire [255:0] event_record,
    output reg [31:0] event_sequence,
    output reg [9:0] applied_duty,
    output reg [31:0] applied_duration,
    output reg [63:0] applied_ticks,
    output wire [1:0] state
);
    localparam [31:0] MAGIC=32'hEC420105;
    reg request_fault=0,event_overflow=0,event_pending=0;
    reg [31:0] event_capture_id=0;
    reg [255:0] event_record_reg=0;

    function [15:0] duration_to_0p1ms;
        input [31:0] duration_ticks;
        reg [31:0] units;
        begin
            units=(duration_ticks+UNIT_0P1MS-1)/UNIT_0P1MS;
            duration_to_0p1ms=(units>32'd65535)?16'hffff:units[15:0];
        end
    endfunction

    wire [31:0] duty_product={22'd0,requested_duty}*32'd255;
    wire [7:0] pwm_duty=(requested_duty==0)?8'd0:
        ((duty_product+32'd500)/32'd1000);
    wire [15:0] burst_units=duration_to_0p1ms(requested_duration);
    wire bad_request=(requested_duty>10'd1000 ||
        requested_duration>MAX_BURST_TICKS ||
        (continuous_mode && requested_duration!=0) ||
        (!continuous_mode && ((requested_duty==0)!=(requested_duration==0))));

    reg [31:0] motor_control;
    always @* begin
        motor_control={burst_units,pwm_duty,4'd0,continuous_mode,1'b0,
                       requested_dir,arm&&mapped&&!request_fault&&!event_overflow&&!bad_request};
        if(clear_fault) motor_control=32'd1; // enabled idle command clears watchdog latch
    end

    wire [31:0] core_status;
    wire core_en,core_dir,core_cmd_pulse;
    wire [7:0] core_cmd_sequence;
    wire [63:0] core_cmd_payload;
    wire core_stop=!mapped||!arm||(command&&bad_request)||
        ((request_fault||event_overflow)&&!clear_fault);

    Motor_Pwm #(.UNIT_0P1MS(UNIT_0P1MS),.DEADTIME_CYCLES(DEADTIME_CYCLES)) u_pwm(
        .clk(clk),.rst(rst),.wi0c(motor_control),.wi0d(motor_config),
        .trig_go(command||clear_fault),.trig_stop(core_stop),
        .en_out(core_en),.dir_out(core_dir),.wo31(core_status),
        .cmd_pulse(core_cmd_pulse),.cmd_seq(core_cmd_sequence),.cmd_payload(core_cmd_payload));

    wire safe_enable=core_en&&mapped&&!rst&&!fault;
    assign motor_pwm=safe_enable;
    assign motor_dir=core_dir&&mapped&&!rst;
    // The supplied Pmod wiring drives one motor channel and mirrors the same
    // EN/DIR logic to the second input pair on the DHB1 connector.
    assign motor_en2=safe_enable;
    assign motor_dir2=motor_dir;
    assign active=core_status[0]&&mapped&&!fault;
    assign fault=core_status[3]||request_fault||event_overflow;
    assign state=fault?2'd3:(core_status[0]?(core_status[2]?2'd2:2'd1):2'd0);
    assign event_valid=event_pending;
    assign event_record=event_record_reg;

    always @(posedge clk) begin
        if(rst) begin
            request_fault<=0;event_overflow<=0;event_pending<=0;
            event_capture_id<=0;event_record_reg<=0;event_sequence<=0;
            applied_duty<=0;applied_duration<=0;applied_ticks<=0;
        end else begin
            if(clear_fault) begin
                request_fault<=0;
                event_overflow<=0;
            end
            if(command) begin
                if(bad_request) request_fault<=1;
                else event_capture_id<=capture_id;
            end

            // One-entry skid buffer between the PWM core's one-clock event
            // pulse and the atomic A5 telemetry FIFO. A simultaneous drain
            // and new pulse replaces the consumed record without a gap.
            if(core_cmd_pulse) begin
                if(!event_pending||event_ready) begin
                    event_pending<=1;
                    event_sequence<=event_sequence+1'b1;
                    applied_duty<=({24'd0,core_cmd_payload[55:48]}*32'd1000+32'd127)/32'd255;
                    applied_duration<=({16'd0,core_cmd_payload[47:32]}*UNIT_0P1MS);
                    applied_ticks<=ticks;
                    event_record_reg<={event_capture_id,ticks[63:32],ticks[31:0],
                        16'd0,core_cmd_payload[47:32],
                        24'd0,core_cmd_payload[55:48],event_sequence+1'b1,
                        29'd0,core_cmd_payload[63],core_cmd_payload[62],
                        (core_cmd_payload[55:48]!=0),MAGIC};
                end else event_overflow<=1;
            end else if(event_pending&&event_ready) event_pending<=0;
        end
    end
endmodule
