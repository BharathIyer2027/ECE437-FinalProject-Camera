`timescale 1ns/1ps
// Host configuration is held stable while acquisition runs. Tap/snapshot
// commands use a toggle handshake; do not issue another until status[30]=0.
// Any acquisition fault requires FPGA reload (subsystem latches the fault).
module CMV300_Lvds #(parameter integer MEAS_WINDOW=100800)(input wire clk,rst,clk200,cam_on,acq,
    input wire lp,ln,input wire [3:0] dp,dn,input wire cp,cn,
    input wire [31:0] config_word,input wire [15:0] rows,
    input wire tap_go,realign,snapshot,
    output wire pix_clk,output wire fifo_rst,
    output wire pix_valid,pix_eof,output wire [47:0] pix_data,
    output wire fault,output wire [31:0] status,
    output reg [31:0] checked_snapshot,error_snapshot,
    output reg [15:0] frame_count,last_rows,
    output reg frame_done, output reg [31:0] clocks_per_ms,
    output reg [23:0] frame_period);
    initial begin checked_snapshot=0;error_snapshot=0;frame_count=0;last_rows=0;frame_done=0;clocks_per_ms=0;frame_period=0;end
    reg [6:0] reset_count=127;
    always @(posedge clk) begin
        if(rst||!cam_on||realign) reset_count<=127;
        else if(reset_count!=0) reset_count<=reset_count-1'b1;
    end
    wire phy_reset=(reset_count!=0);
    wire serial_clk, io_clk,rx_clk,delay_ready;
    IBUFDS #(.DIFF_TERM("TRUE"),.IOSTANDARD("LVDS_25")) u_clock(.I(lp),.IB(ln),.O(serial_clk));
    BUFIO u_io_clock(.I(serial_clk),.O(io_clk));
    BUFR #(.BUFR_DIVIDE("3"),.SIM_DEVICE("7SERIES")) u_div_clock(
        .I(serial_clk),.CE(1'b1),.CLR(phy_reset),.O(rx_clk));
    reg [5:0] ref_reset=63;
    always @(posedge clk200) begin
        if(rst) ref_reset<=63;else if(ref_reset!=0) ref_reset<=ref_reset-1'b1;
    end
    (* IODELAY_GROUP="CMV300_RX" *) IDELAYCTRL u_delay_ctrl(
        .REFCLK(clk200),.RST(ref_reset!=0),.RDY(delay_ready));
    (* ASYNC_REG="TRUE" *) reg [3:0] rx_reset=15;
    always @(posedge rx_clk or posedge phy_reset) begin
        if(phy_reset) rx_reset<=15;else rx_reset<={rx_reset[2:0],!delay_ready};
    end
    wire reset_rx=rx_reset[3];
    assign pix_clk=rx_clk;
    assign fifo_rst=phy_reset|reset_rx;
    // Stable command bus + request/acknowledge. The acknowledge is delayed
    // until after the bus snapshot has been latched in the receiver domain.
    wire [31:0] checks[0:4],errors[0:4];
    reg request=0,command_tap=0;reg [31:0] command=0;
    reg acknowledge=0;(* ASYNC_REG="TRUE" *) reg [2:0] ack_s=0,req_s=0;
    reg [31:0] checked_hold=0,error_hold=0;
    wire busy=(request!=ack_s[2]);
    always @(posedge clk) begin
        ack_s<={ack_s[1:0],acknowledge};
        if((tap_go||snapshot)&&!busy) begin
            command<=config_word;command_tap<=tap_go;request<=~request;
        end
        if(ack_s[2]!=ack_s[1]) begin checked_snapshot<=checked_hold;error_snapshot<=error_hold;end
    end
    (* ASYNC_REG="TRUE" *) reg [1:0] acq_s=0;
    reg [31:0] cfg0=0,cfg=0; reg [15:0] rows0=0,rows_rx=0;
    always @(posedge rx_clk) begin
        req_s<={req_s[1:0],request};acq_s<={acq_s[0],acq};
        cfg0<=config_word;cfg<=cfg0;rows0<=rows;rows_rx<=rows0;
        if(req_s[2]!=acknowledge) begin
            acknowledge<=req_s[2];
            if(command[7:5]<5) begin
                checked_hold<=checks[command[7:5]];error_hold<=errors[command[7:5]];
            end else begin checked_hold<=0;error_hold<=0;end
        end
    end
    wire [4:0] pins_p={cp,dp},pins_n={cn,dn}; wire [4:0] locks,valids;
    wire [59:0] words; wire [19:0] offsets;
    wire [4:0] taps[0:4];
    wire active,cap_fault,done_rx,start_rx,aligned_valid;wire [59:0] aligned_words;
    wire training=!acq_s[1]&&!active;
    genvar lane;
    generate for(lane=0;lane<5;lane=lane+1) begin:g_lane
        wire [5:0] chunk;
        CMV300_LvdsLane u_lane(.p(pins_p[lane]),.n(pins_n[lane]),.clk_io(io_clk),.clk_div(rx_clk),
            .rst(reset_rx),.load((req_s[2]!=acknowledge)&&command_tap&&(command[7:5]==lane)),
            .tap(command[4:0]),.reverse(cfg[8]),.chunk(chunk),.actual_tap(taps[lane]));
        CMV300_WordAlign u_align(.clk(rx_clk),.rst(reset_rx),.retrain(1'b0),
            .training(training),.hold_alignment(cfg[9]||acq_s[1]||active),
            .training_word(lane==4?12'h080:cfg[27:16]),.chunk_valid(1'b1),.chunk(chunk),
            .locked(locks[lane]),.bit_offset(offsets[lane*4+:4]),.word_valid(valids[lane]),
            .word_data(words[lane*12+:12]),.checked_words(checks[lane]),.error_words(errors[lane]));
    end endgenerate
    CMV300_LvdsDeskew u_deskew(.clk(rx_clk),.rst(reset_rx),.locked(locks),.valid(valids),
        .offsets(offsets),.words(words),.out_valid(aligned_valid),.out_words(aligned_words));
    wire [31:0] completed;wire [16:0] last_groups;wire [15:0] cap_rows;wire [3:0] error_code;
    CMV300_LvdsCapture u_capture(.clk(rx_clk),.rst(reset_rx),.word_valid(aligned_valid),
        .lanes_locked(&locks),.lane_words(aligned_words[47:0]),.control_word(aligned_words[59:48]),
        .acq_enable(acq_s[1]),.abort_capture(1'b0),.frame_rows(rows_rx),
        .pix_valid(pix_valid),.pix_eof(pix_eof),.pix_data(pix_data),.frame_start(start_rx),
        .frame_done(done_rx),.active(active),.fault(cap_fault),.error_code(error_code),
        .frames_completed(completed),.last_frame_groups(last_groups),.last_frame_rows(cap_rows));
    // Word-clock counter Gray crossing supports stopped-clock detection.
    reg [31:0] ticks=0;reg [31:0] gray=0;
    reg [23:0] period_count=0,period_hold=0;reg done_toggle=0;
    always @(posedge rx_clk) begin
        ticks<=ticks+1'b1;gray<=((ticks+1'b1)>>1)^(ticks+1'b1);
        if(aligned_valid) period_count<=period_count+1'b1;
        if(start_rx) begin period_hold<=period_count;period_count<=0;end
        if(done_rx) done_toggle<=~done_toggle;
    end
    (* ASYNC_REG="TRUE" *) reg [31:0] gray0=0,gray1=0;
    (* ASYNC_REG="TRUE" *) reg [2:0] done_s=0;
    reg [31:0] last_ticks=0;reg [16:0] ms_count=0;reg [31:0] binary_ticks;
    reg [31:0] status0=0,status1=0;integer k;
    always @* begin
        binary_ticks[31]=gray1[31];
        for(k=30;k>=0;k=k-1) binary_ticks[k]=binary_ticks[k+1]^gray1[k];
    end
    wire [2:0] selected=(cfg[7:5]<5)?cfg[7:5]:0;
    wire [31:0] rx_status={1'b1,1'b0,cfg[9],active,aligned_words[50:48],
        taps[selected],offsets[selected*4+:4],4'd0,error_code,cfg[8],1'b0,delay_ready,locks};
    always @(posedge clk) begin
        gray0<=gray;gray1<=gray0;done_s<={done_s[1:0],done_toggle};
        status0<=rx_status;status1<=status0;
        frame_done<=done_s[2]^done_s[1];
        if(done_s[2]^done_s[1]) begin
            frame_count<=frame_count+1'b1;last_rows<=cap_rows;frame_period<=period_hold;
        end
        if(ms_count==MEAS_WINDOW-1) begin
            clocks_per_ms<=(binary_ticks-last_ticks)>>1;last_ticks<=binary_ticks;ms_count<=0;
        end else ms_count<=ms_count+1'b1;
    end
    (* ASYNC_REG="TRUE" *) reg [1:0] fault_s=0;
    always @(posedge clk) fault_s<={fault_s[0],cap_fault};
    assign fault=fault_s[1]||(acq && clocks_per_ms==0 && !phy_reset);
    // Build identity must be readable even before the camera clock is enabled.
    assign status=32'h80000000 | (status1 & 32'hBFFFFFBF) | (busy||phy_reset?32'h40000000:0) |
        (clocks_per_ms!=0?32'h40:0);
endmodule
