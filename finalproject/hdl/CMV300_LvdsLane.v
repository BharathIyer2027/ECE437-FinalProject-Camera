`timescale 1ns/1ps
// One 7-series input lane. Q6 is earliest, Q1 latest in a six-bit DDR group.
module CMV300_LvdsLane(input wire p,n,clk_io,clk_div,rst,
    input wire load, input wire [4:0] tap, input wire reverse,
    output wire [5:0] chunk, output wire [4:0] actual_tap);
    wire serial, delayed; wire [5:0] q;
    IBUFDS #(.DIFF_TERM("TRUE"),.IOSTANDARD("LVDS_25")) u_ibuf(.I(p),.IB(n),.O(serial));
    (* IODELAY_GROUP = "CMV300_RX" *)
    IDELAYE2 #(.DELAY_SRC("IDATAIN"),.IDELAY_TYPE("VAR_LOAD"),
        .IDELAY_VALUE(0),.REFCLK_FREQUENCY(200.0),.SIGNAL_PATTERN("DATA"),
        .HIGH_PERFORMANCE_MODE("TRUE")) u_delay(
        .C(clk_div),.CE(1'b0),.INC(1'b0),.LD(load),.LDPIPEEN(1'b0),
        .REGRST(rst),.CNTVALUEIN(tap),.CNTVALUEOUT(actual_tap),
        .IDATAIN(serial),.DATAIN(1'b0),.CINVCTRL(1'b0),.DATAOUT(delayed));
    ISERDESE2 #(.DATA_RATE("DDR"),.DATA_WIDTH(6),.INTERFACE_TYPE("NETWORKING"),
        .IOBDELAY("IFD"),.NUM_CE(2),.SERDES_MODE("MASTER")) u_serdes(
        .D(1'b0),.DDLY(delayed),.CLK(clk_io),.CLKB(~clk_io),.CLKDIV(clk_div),
        .CLKDIVP(1'b0),.OCLK(1'b0),.OCLKB(1'b0),.CE1(1'b1),.CE2(1'b1),
        .BITSLIP(1'b0),.RST(rst),.DYNCLKDIVSEL(1'b0),.DYNCLKSEL(1'b0),
        .SHIFTIN1(1'b0),.SHIFTIN2(1'b0),.Q1(q[5]),.Q2(q[4]),.Q3(q[3]),
        .Q4(q[2]),.Q5(q[1]),.Q6(q[0]),.Q7(),.Q8(),.O(),.SHIFTOUT1(),.SHIFTOUT2());
    assign chunk = reverse ? {q[0],q[1],q[2],q[3],q[4],q[5]} : q;
endmodule
