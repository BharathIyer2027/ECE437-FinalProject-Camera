`timescale 1ns / 1ps
// Legacy FrontPanel adapter: preserve 1..4-byte reads and first byte [31:24].
// The shared I2C_Master supports 1..8 bytes for the future sensor scheduler.
module I2C_Transmit #(parameter integer TICK_DIVIDE=252)(
    input wire clk, rst, start,
    input wire [7:0] tx_byte,
    input wire [31:0] param2, param3,
    output wire scl_low, sda_low,
    input wire scl_in, sda_in,
    output wire [3:0] ACK_frames,
    output wire [31:0] rx_data,
    output wire busy, done, error_bit,
    output wire [7:0] State
);
    wire [63:0] received;
    wire [7:0] count=(param3[7:0]>4)?8'd4:param3[7:0];
    I2C_Master #(.TICK_DIVIDE(TICK_DIVIDE)) u_master(
        .clk(clk),.rst(rst),.start(start),.address(tx_byte[7:1]),
        .register_address(param2[7:0]),.write_data(param2[15:8]),
        .write_enable(param2[16]),.read_length(count),
        .scl_in(scl_in),.sda_in(sda_in),.scl_low(scl_low),.sda_low(sda_low),
        .ACK_frames(ACK_frames),.rx_data(received),.busy(busy),.done(done),
        .error_bit(error_bit),.State(State));
    assign rx_data=received[63:32];
endmodule
