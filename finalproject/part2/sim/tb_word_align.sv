`timescale 1ns / 1ps
module tb_word_align;
    reg clk=0; always #6.25 clk=~clk;
    reg rst=1, retrain=0, training=1, hold_alignment=0, chunk_valid=0;
    reg [11:0] training_word=12'h055, source_pattern=12'h055;
    reg [5:0] chunk=0;
    wire locked, word_valid;
    wire [3:0] bit_offset;
    wire [11:0] word_data;
    wire [31:0] checked_words, error_words;
    integer checks=0, decoded=0;
    // Exercise the production defaults: 16 matches to lock, four misses to lose.
    CMV300_WordAlign dut(.*);

    task check(input bit condition,input string message);
        checks++;
        if (!condition) $fatal(1,"TB: FAIL %s offset=%0d data=%h",message,bit_offset,word_data);
    endtask
    function automatic [11:0] source_word(input integer index);
        if(index<64) source_word=source_pattern;
        else source_word=(index*37+31)&4095;
    endfunction
    function automatic [5:0] serial_chunk(input integer first_bit);
        reg [11:0] w;
        begin
            for(integer b=0;b<6;b++) begin
                w=source_word((first_bit+b)/12);
                serial_chunk[b]=w[(first_bit+b)%12];
            end
        end
    endfunction
    task reset_dut;
        @(negedge clk); rst=1; chunk_valid=0; training=1; hold_alignment=0;
        repeat(3) @(posedge clk);
        @(negedge clk); rst=0;
    endtask
    task put(input [5:0] value,input bit valid);
        @(negedge clk); chunk=value; chunk_valid=valid;
        @(posedge clk); #1;
    endtask
    task rotation_case(input integer phase,input [11:0] pattern);
        integer offset_expected, first_window_bit, expected_index, starting_decoded;
        training_word=pattern; source_pattern=pattern;
        reset_dut(); offset_expected=(12-phase)%12; starting_decoded=decoded;
        for(integer n=0;n<220;n++) begin
            // Switch out of training before the source starts image words.
            training=(n<96);
            put(serial_chunk(phase+n*6),1);
            if(n<33) check(!locked,"16 consecutive matches required after history fill");
            if(n>40) check(locked,"reliable unique pattern locks");
            if(word_valid) begin
                check((n%2)==1,"one output per two accepted chunks");
                check(bit_offset==offset_expected,"correct bit boundary");
                first_window_bit=phase+(n-3)*6;
                expected_index=(first_window_bit+offset_expected)/12;
                check(word_data===source_word(expected_index),"independent serial-bit scoreboard");
                decoded++;
            end
            if((n%7)==0) begin
                put(6'h3F,0);
                check(!word_valid,"invalid chunk does not advance the stream");
            end
        end
        check(decoded-starting_decoded>90,"many consecutive post-lock words checked");
        check(error_words==0,"image words do not count as training errors");
    endtask
    initial begin
        for(integer p=0;p<12;p++) begin
            rotation_case(p,12'h055);
            rotation_case(p,12'h080);
        end
        // Ambiguous patterns must never produce a lock, even when matching.
        for(integer kind=0;kind<3;kind++) begin
            training_word=(kind==0)?12'h000:((kind==1)?12'hFFF:12'h555);
            source_pattern=training_word; reset_dut();
            for(integer n=0;n<80;n++) begin
                put(serial_chunk(n*6),1); check(!locked,"reject rotationally ambiguous pattern");
            end
        end
        training_word=12'h055; source_pattern=12'h055; reset_dut();
        repeat(20) begin put(6'h15,1); put(6'h01,1); end
        check(locked,"lock before error injection");
        hold_alignment=1;
        repeat(12) put(6'h00,1);
        check(locked && error_words>=4 && checked_words>=error_words,"frozen eye scan counts errors");
        hold_alignment=0;
        repeat(8) put(6'h00,1);
        check(!locked,"consecutive bad training words lose lock");
        repeat(20) begin put(6'h15,1); put(6'h01,1); end
        check(locked,"reacquire after bad training");
        @(negedge clk); retrain=1;
        @(posedge clk); #1;
        check(!locked && !word_valid && checked_words==0 && error_words==0,"explicit retrain clears state");
        @(negedge clk); retrain=0; training=0;
        repeat(30) put(6'h15,1);
        check(!locked,"cannot search arbitrary image data");
        $display("RESULT: ALL PASS - word alignment, all 12 offsets on data/control patterns, %0d checks, %0d decoded words",checks,decoded);
        $finish;
    end
    initial begin #2000000; $fatal(1,"TB: FAIL simulation watchdog"); end
endmodule
