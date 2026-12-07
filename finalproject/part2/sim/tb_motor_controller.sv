`timescale 1ns/1ps
module tb_motor_controller;
    reg clk=0; always #4.96 clk=~clk;
    reg rst=1,mapped=1,arm=0,command=0,dir=0,continuous=0,ready=1,clear_fault=0;
    reg [31:0] capture_id=0,duration=0,motor_config=32'h00020001;
    reg [9:0] duty=0; reg [63:0] ticks=0;
    wire pwm,dir_out,en2,dir2,active,fault,event_valid;
    wire [255:0] event_record;
    wire [31:0] seq,applied_duration; wire [9:0] applied_duty;
    wire [63:0] applied_ticks; wire [1:0] state;
    always @(posedge clk) ticks<=ticks+1'b1;

    Motor_Controller #(.UNIT_0P1MS(10),.DEADTIME_CYCLES(16),.MAX_BURST_TICKS(10000)) dut(
        .clk(clk),.rst(rst),.ticks(ticks),.mapped(mapped),.arm(arm),.command(command),
        .requested_dir(dir),.continuous_mode(continuous),.clear_fault(clear_fault),
        .capture_id(capture_id),.motor_config(motor_config),.requested_duty(duty),
        .requested_duration(duration),.motor_pwm(pwm),.motor_dir(dir_out),
        .motor_en2(en2),.motor_dir2(dir2),.active(active),.fault(fault),
        .event_valid(event_valid),.event_ready(ready),.event_record(event_record),
        .event_sequence(seq),.applied_duty(applied_duty),
        .applied_duration(applied_duration),.applied_ticks(applied_ticks),.state(state));

    integer checks=0,errors=0; reg [255:0] saved;
    task ck(input [300:0] name,input cond); begin
        checks=checks+1; if(!cond) begin errors=errors+1; $display("FAIL %s",name); end
    end endtask
    task issue(input bit run_dir,input [9:0] permille,input bit cont,
               input [31:0] ticks_duration,input [31:0] cid); begin
        @(negedge clk); dir=run_dir; duty=permille; continuous=cont;
        arm=(permille!=0); duration=ticks_duration; capture_id=cid; command=1;
        @(negedge clk); command=0;
    end endtask
    task wait_event(output [255:0] record); begin
        wait(event_valid); record=event_record; @(posedge clk); #1;
    end endtask

    initial begin
        repeat(4) @(negedge clk); rst=0;
        issue(0,500,1,0,32'h12345678);
        ck("EN remains low during direction settling",!pwm&&!en2);
        wait_event(saved);
        ck("continuous event carries schema, capture ID and PWM duty",
           saved[31:0]==32'hEC420105 && saved[34:32]==3'b101 &&
           saved[95:64]==1 && saved[127:96]==128 && saved[159:128]==0 &&
           saved[255:224]==32'h12345678);
        wait(active); repeat(30) @(posedge clk);
        ck("both mirrored EN pins are same PWM and DUTY is nonconstant",
           pwm==en2 && dir_out==dir2 && seq==1 && applied_duty>=500 &&
           applied_duty<=503 && dut.u_pwm.pwm_phase!=0);

        issue(1,500,1,0,32'h22334455);
        ck("direction reversal immediately blanks EN",!pwm&&!en2);
        wait_event(saved);
        ck("reversal event has new direction and source frame ID",
           saved[34:32]==3'b111 && saved[255:224]==32'h22334455 && seq==2);
        wait(active);
        ck("direction output changes only after deadtime",dir_out&&dir2);

        // Idle with no frame refreshes: watchdog must stop the continuous drive.
        wait(fault);
        #1; // allow combinational safety gating to settle after the status edge
        ck("watchdog expires and gates motor outputs",!active&&!pwm&&!en2&&fault);
        @(negedge clk); arm=1; duty=0; duration=0; clear_fault=1;
        @(negedge clk); clear_fault=0; arm=0;
        repeat(3) @(negedge clk);
        ck("explicit stopped clear removes watchdog fault",!fault);

        issue(0,300,0,100,32'habcdef01);
        wait_event(saved);
        ck("one-shot PWM event records rounded-up 0.1ms duration",
           saved[34:32]==3'b001 && saved[159:128]==10 &&
           saved[255:224]==32'habcdef01);
        wait(!active); #1;
        ck("bounded burst returns motor outputs to off",!pwm&&!en2&&!fault);

        mapped=0; issue(0,500,1,0,32'h77777777); repeat(3) @(negedge clk);
        ck("unmapped physical interface gates outputs",!active&&!pwm&&!en2);
        $display("RESULT: %s (%0d checks)",errors==0?"ALL PASS":"FAIL",checks);
        $finish;
    end
    initial begin #1000000; $display("RESULT: FAIL timeout"); $finish; end
endmodule
