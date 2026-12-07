`timescale 1ns / 1ps
// Focused Milestone 1 checks. Uses the supplied camera model unchanged.
module tb_spi_milestone1;
    reg clk = 0;
    always #4.960 clk = ~clk;
    reg clk25 = 0;
    always #20 clk25 = ~clk25;
    reg rst = 0, enable = 0, cam_reset = 0;
    reg frame_trigger = 0, exp_trigger = 0, locked = 1;
    wire clk_en, sys_res_n, ready, frame_req, t_exp1;
    wire [3:0] ctrl_state;
    CMV300_Ctrl ctrl(.clk(clk), .cam_enable(enable), .cam_reset(cam_reset),
        .clk_locked(locked), .frame_req_in(frame_trigger), .t_exp_in(exp_trigger),
        .clk_en(clk_en), .sys_res_n(sys_res_n), .sensor_ready(ready),
        .frame_req(frame_req), .t_exp1(t_exp1), .state(ctrl_state));

    reg go = 0, wr = 0;
    reg [6:0] addr = 0;
    reg [7:0] wr_data = 0;
    reg [1:0] burst = 0;
    wire busy, done, sclk, sen, mosi, miso;
    wire [31:0] rd_data;
    CMV300_Spi #(.HALF(5)) dut(.clk(clk), .rst(rst), .go(go), .wr(wr),
        .addr(addr), .wr_data(wr_data), .burst(burst), .busy(busy),
        .done(done), .rd_data(rd_data), .SPI_CLK(sclk), .SPI_EN(sen),
        .SPI_IN(mosi), .SPI_OUT(miso));
    wire [15:0] violations;
    cmv300_model camera(.clk_in(clk25 & clk_en), .sys_res_n(sys_res_n),
        .enable_lvds(1'b0), .frame_req(frame_req), .spi_clk(sclk),
        .spi_en(sen), .spi_in(mosi), .spi_out(miso), .clk_out(),
        .d(), .lval(), .dval(), .violations(violations));

    integer checks = 0, rises = 0, falls = 0, selects = 0, completions = 0;
    realtime selected_at, last_rise, last_edge;
    reg monitor_abort = 0, previous_done = 0;
    task check(input bit cond, input string name);
        begin
            if (!cond) $fatal(1, "FAIL: %s at %t", name, $time);
            checks = checks + 1;
        end
    endtask
    always @(posedge sen) begin
        rises = 0; falls = 0; selects = selects + 1;
        selected_at = $realtime; last_edge = $realtime;
    end
    always @(posedge sclk) begin
        check(sen, "clock edge only while selected");
        check(($realtime-last_edge) >= 59.51, "half-period >= six okClk cycles");
        if (rises == 0) check(($realtime-selected_at) >= 59.51, "select setup time");
        rises = rises + 1;
        last_rise = $realtime; last_edge = $realtime;
    end
    always @(negedge sclk) if (sen && !monitor_abort) begin
        check(($realtime-last_edge) >= 59.51, "high half-period");
        falls = falls + 1; last_edge = $realtime;
    end
    always @(negedge sen) if ($time > 0 && !monitor_abort) begin
        check(!sclk, "clock low before deselect");
        check(rises == falls, "last falling edge included");
        check(($realtime-last_rise) >= 119.03, "full-period select hold after last rise");
    end
    always @(negedge clk) begin
        check(!(done && previous_done), "done lasts at most one controller cycle");
        previous_done = done;
        if (done) completions = completions + 1;
    end

    task launch(input bit w, input [6:0] a, input [7:0] data, input [1:0] b);
        begin
            @(negedge clk); wr=w; addr=a; wr_data=data; burst=b; go=1;
            @(negedge clk); go=0;
            check(busy, "command accepted");
        end
    endtask
    task finish_job(input integer frames);
        integer timeout_cycles;
        begin
            timeout_cycles=0;
            while (!done && timeout_cycles < 3000) begin
                @(negedge clk); timeout_cycles=timeout_cycles+1;
            end
            check(done && !busy && !sen && !sclk, "completion and idle pins");
            check(rises == 16*frames && falls == 16*frames, "exact frame edge count");
            repeat (3) @(negedge clk);
            check(!done, "done clears");
        end
    endtask
    task transfer(input bit w, input [6:0] a, input [7:0] data, input [1:0] b);
        begin launch(w,a,data,b); finish_job(b+1); end
    endtask
    task read_check(input [6:0] a, input [1:0] b, input [31:0] expected);
        begin
            transfer(0,a,0,b);
            check(rd_data === expected, $sformatf("read %0d expected %h got %h",a,expected,rd_data));
        end
    endtask
    task abort_in(input [1:0] phase);
        integer old_completions;
        begin
            launch(0,78,0,0);
            while (dut.current_state != phase) @(negedge clk);
            @(negedge clk); monitor_abort=1; rst=1; old_completions=completions;
            @(negedge clk); rst=0;
            check(!busy && !done && !sen && !sclk && !mosi && rd_data==0, "reset abort restores idle");
            repeat(4) @(negedge clk);
            check(completions==old_completions, "abort has no done pulse");
            monitor_abort=0;
            read_check(1,0,232);
        end
    endtask

    integer n, before_selects, frame_high_cycles, exp_high_cycles;
    reg [31:0] expected;
    initial begin
        #100; enable=1;
        wait(ready); #100;
        check(ctrl_state==3 && sys_res_n && clk_en, "controller startup");
        read_check(1,0,232); read_check(2,0,1); read_check(42,0,232);
        read_check(61,0,85); read_check(83,0,155);
        read_check(1,1,488); read_check(78,1,32'h1464);
        transfer(1,1,100,0); read_check(1,0,100);
        @(negedge clk); cam_reset=1;
        @(negedge clk); cam_reset=0;
        check(!ready && !sys_res_n && clk_en, "camera reset with clock running");
        wait(ready); #100; read_check(1,0,232);

        // Burst lengths 1-4: same write byte, sequential addresses, low byte first.
        for (n=0; n<4; n=n+1) begin
            transfer(1,20,8'hA6,n);
            expected=32'hA6A6A6A6 >> (8*(3-n));
            read_check(20,n,expected);
        end
        transfer(1,20,8'h12,0); transfer(1,21,8'h34,0);
        transfer(1,22,8'h56,0); transfer(1,23,8'h78,0);
        read_check(20,3,32'h78563412);
        read_check(1,0,232); // unused bytes must clear after a four-byte result
        read_check(127,1,32'h000000FF); // 7-bit address wraps 127 -> 0

        before_selects=selects;
        launch(0,78,0,1);
        repeat(15) @(negedge clk);
        wr=1; addr=1; wr_data=9; burst=3; go=1;
        @(negedge clk); go=0;
        finish_job(2);
        check(rd_data==32'h1464, "command inputs frozen while busy");
        check(selects==before_selects+1, "busy go ignored; burst select continuous");
        read_check(1,0,232);
        abort_in(1); abort_in(2); abort_in(3);

        // Held triggers produce exactly one 32-cycle pulse on each channel.
        @(negedge clk); frame_trigger=1; exp_trigger=1;
        frame_high_cycles=0; exp_high_cycles=0;
        repeat(80) begin
            @(negedge clk);
            if (frame_req) frame_high_cycles=frame_high_cycles+1;
            if (t_exp1) exp_high_cycles=exp_high_cycles+1;
        end
        check(frame_high_cycles==32 && exp_high_cycles==32, "independent held-trigger pulse widths");
        frame_trigger=0; exp_trigger=0;
        repeat(2) @(negedge clk);
        exp_trigger=1;
        @(negedge clk);
        check(t_exp1 && !frame_req, "exposure trigger independent of frame trigger");
        cam_reset=1;
        @(negedge clk); cam_reset=0;
        check(!t_exp1 && !frame_req && !ready && clk_en, "reset cancels active pulse");
        wait(ready);
        repeat(40) begin
            @(negedge clk);
            check(!t_exp1, "held exposure input does not retrigger after reset");
        end
        exp_trigger=0;

        // Persistent disable must finish RES_LOW, not restart its timer.
        enable=0;
        @(negedge clk);
        check(!sys_res_n && clk_en && !ready, "disable asserts reset before stopping clock");
        repeat(2016) @(negedge clk);
        check(!clk_en && ctrl_state==0, "persistent disable completes shutdown");
        enable=1;
        wait(ctrl_state==1);
        @(negedge clk); locked=0;
        @(negedge clk);
        check(ctrl_state==4 && clk_en && !sys_res_n, "unlock interrupts startup");
        repeat(2016) @(negedge clk);
        check(ctrl_state==0 && !clk_en, "unlock completes shutdown");
        locked=1;
        wait(ctrl_state==2);
        @(negedge clk); cam_reset=1;
        @(negedge clk); cam_reset=0;
        check(ctrl_state==4 && !ready && clk_en, "reset interrupts post-release wait");
        wait(ready); #100;
        read_check(1,0,232);
        check(violations==0, "no camera startup violations");
        $display("RESULT: ALL PASS - Milestone 1 SPI/controller integration (%0d checks)",checks);
        $finish;
    end
    initial begin #2_000_000; $fatal(1,"global timeout"); end
endmodule
