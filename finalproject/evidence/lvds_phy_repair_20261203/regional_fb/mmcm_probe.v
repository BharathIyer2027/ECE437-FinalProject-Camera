`timescale 1ns/1ps
// Feasibility fixture only; never a board bitstream.
module mmcm_probe(input p,n,cp,cn,refclk,rst,load,
    input [4:0] tap, output [5:0] chunk, output [4:0] actual, output locked);
    wire serial_clk,io_clk,rx_clk,ref_global,fb_raw,fb,io_raw,rx_raw;
    IBUFDS #(.IOSTANDARD("LVDS_25"),.DIFF_TERM("TRUE")) clock_input(.I(cp),.IB(cn),.O(serial_clk));
    MMCME2_BASE #(.CLKIN1_PERIOD(4.166667),.CLKFBOUT_MULT_F(4.0),.DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(4.0),.CLKOUT0_PHASE(135.0),
        .CLKOUT1_DIVIDE(4),.CLKOUT1_PHASE(0.0),.STARTUP_WAIT("FALSE")) clock_manager(
        .CLKIN1(serial_clk),.CLKFBIN(fb),.CLKFBOUT(fb_raw),.CLKFBOUTB(),
        .CLKOUT0(io_raw),.CLKOUT0B(),.CLKOUT1(rx_raw),.CLKOUT1B(),
        .CLKOUT2(),.CLKOUT2B(),.CLKOUT3(),.CLKOUT3B(),.CLKOUT4(),.CLKOUT5(),.CLKOUT6(),
        .RST(rst),.PWRDWN(1'b0),.LOCKED(locked));
    BUFR #(.BUFR_DIVIDE("BYPASS"),.SIM_DEVICE("7SERIES")) feedback(.I(rx_raw),.CE(1'b1),.CLR(1'b0),.O(fb));
    BUFIO io_buffer(.I(io_raw),.O(io_clk));
    BUFR #(.BUFR_DIVIDE("3"),.SIM_DEVICE("7SERIES")) divider_buffer(.I(io_raw),.CE(1'b1),.CLR(rst),.O(rx_clk));
    BUFG ref_buffer(.I(refclk),.O(ref_global));
    (* IODELAY_GROUP="CMV300_RX" *) IDELAYCTRL calibration(.REFCLK(ref_global),.RST(rst),.RDY());
    CMV300_LvdsLane lane(.p(p),.n(n),.clk_io(io_clk),.clk_div(rx_clk),.rst(rst|!locked),
        .load(load),.tap(tap),.reverse(1'b0),.chunk(chunk),.actual_tap(actual));
endmodule
