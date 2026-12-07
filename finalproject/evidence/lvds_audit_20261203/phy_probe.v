// Diagnostic fixture only. NOT the XEM7310 design or a deployable receiver.
module phy_probe(input p,n,cp,cn,refclk,rst,load,
    input [4:0] tap, output [5:0] chunk, output [4:0] actual);
    wire serial_clk,io_clk,rx_clk,ref_global;
    IBUFDS #(.IOSTANDARD("LVDS_25"),.DIFF_TERM("TRUE")) clock_input(.I(cp),.IB(cn),.O(serial_clk));
    BUFIO io_buffer(.I(serial_clk),.O(io_clk));
    BUFR #(.BUFR_DIVIDE("3"),.SIM_DEVICE("7SERIES")) divider(.I(serial_clk),.CE(1'b1),.CLR(rst),.O(rx_clk));
    BUFG ref_buffer(.I(refclk),.O(ref_global));
    (* IODELAY_GROUP="CMV300_RX" *) IDELAYCTRL calibration(.REFCLK(ref_global),.RST(rst),.RDY());
    CMV300_LvdsLane lane(.p(p),.n(n),.clk_io(io_clk),.clk_div(rx_clk),.rst(rst),
        .load(load),.tap(tap),.reverse(1'b0),.chunk(chunk),.actual_tap(actual));
endmodule
