`timescale 1ns / 1ps
// Small adversarial frames: tests boundaries and CDC without long exposures.
module tb_cmv300_counters;
    reg clk=0, clk_cmv=0;
    reg run_host=1, run_sensor=1;
    // Deliberately make the host slower than the sensor and phase unrelated.
    always #7 if (run_host) clk=~clk;
    always #5 if (run_sensor) clk_cmv=~clk_cmv;
    reg rst=0, clear=0, lval=0, dval=0;
    reg [9:0] d=0;
    wire [31:0] total;
    wire [15:0] pixels, rows;
    wire [9:0] om, am;
    CMV300_Counters #(.GAP(4)) dut(.clk_cmv(clk_cmv), .d(d),
        .lval(lval), .dval(dval), .clk(clk), .rst(rst), .clear(clear),
        .lval_edges(total), .last_row_pixels(pixels), .last_frame_rows(rows),
        .or_mask(om), .and_mask(am));
    integer checks=0;
    task check(input bit cond, input string name);
        begin
            if (!cond) $fatal(1,"FAIL %s at %t: total=%0d pixels=%0d rows=%0d OR=%h AND=%h",
                              name,$time,total,pixels,rows,om,am);
            checks=checks+1;
        end
    endtask
    task sample(input bit lv, input bit dv, input [9:0] value);
        begin
            @(posedge clk_cmv); lval=lv; dval=dv; d=value;
            @(negedge clk_cmv); #1;
        end
    endtask
    task gap(input integer cycles);
        begin repeat(cycles) sample(0,0,10'h3ff); end
    endtask
    task settle;
        begin repeat(30) @(negedge clk); end
    endtask
    task command(input bit reset_it);
        begin
            @(negedge clk);
            if (reset_it) rst=1; else clear=1;
            @(negedge clk); rst=0; clear=0;
        end
    endtask
    task expect_frame(input [31:0] t, input [15:0] p, input [15:0] r,
                      input [9:0] o, input [9:0] a, input string name);
        begin
            settle;
            check(total==t && pixels==p && rows==r && om==o && am==a,name);
        end
    endtask

    integer i;
    initial begin
        command(1); settle;
        expect_frame(0,0,0,0,0,"reset values");
        // DVAL can be high on the first LVAL sample and the final one.
        sample(1,1,1); sample(1,1,2);
        sample(1,0,10'h3ff); // invalid slot must not count or alter masks
        sample(1,1,4);
        gap(3); // GAP-1 does not end a frame
        check(rows==0,"no early frame publication");
        sample(1,1,10'h3ff); sample(1,1,10'h155);
        gap(4);
        expect_frame(2,2,2,10'h3ff,0,"two rows; invalid slot; first/last samples");
        settle;
        expect_frame(2,2,2,10'h3ff,0,"idle gap cannot repeatedly count a frame");
        sample(1,1,10'h155); sample(1,1,10'h155); gap(4);
        expect_frame(3,2,1,10'h155,10'h155,"new-frame mask initialization");

        command(0); settle;
        expect_frame(0,2,1,10'h155,10'h155,"clear preserves completed frame metrics");
        sample(1,1,1);
        fork
            command(0);
            begin repeat(25) sample(1,0,10'h3ff); end
        join
        sample(1,1,2); gap(4);
        expect_frame(0,2,1,3,0,"mid-row clear does not disturb pixels or masks");

        // Host commands must survive complete absence of sensor clock edges.
        @(negedge clk_cmv); #1; run_sensor=0;
        command(1); command(0); command(0);
        settle;
        check(total==0 && pixels==0 && rows==0 && om==0 && am==0,"host reset immediate with stopped sensor");
        run_sensor=1; settle;
        expect_frame(0,0,0,0,0,"pending reset/clear delivered after clock resumes");
        sample(1,0,10'h3ff); sample(1,1,10'h2aa); gap(4);
        expect_frame(1,1,1,10'h2aa,10'h2aa,"restart after stopped-clock commands");

        // Stall the host. The mailbox must stay stable until acknowledged;
        // subsequent completions may coalesce into the latest measurements.
        @(negedge clk); #1; run_host=0;
        sample(1,1,1); gap(5);
        for(i=0;i<3;i=i+1) begin sample(1,1,10'h123); gap(5); end
        run_host=1;
        expect_frame(5,1,1,10'h123,10'h123,"latest snapshot survives slow/stopped host");

        // Invalidate a just-finished snapshot before host delivery.
        sample(1,1,10'h3ff); gap(4);
        command(0);
        expect_frame(0,1,1,10'h3ff,10'h3ff,"stale snapshot cannot undo clear");
        command(1); settle;
        expect_frame(0,0,0,0,0,"reset clears all completed measurements");
        $display("RESULT: ALL PASS - focused counters/CDC (%0d checks)",checks);
        $finish;
    end
    initial begin #100000; $fatal(1,"global timeout"); end
endmodule
