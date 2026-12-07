############################################################################
# sensor_board.xdc - ECE 437 Sensor Board pins that xem7310_v1.xdc leaves
# commented out, plus input pull-ups for the push buttons.
#
# xem7310_v1.xdc (unmodified OpalKelly/UIUC file) already maps:
#   I2C_SCL_0 H3, I2C_SDA_0 G3, ADT7420_A0 G4, ADT7420_A1 J4,
#   I2C_SDA_1 E2, I2C_SCL_1 D2, AD7156_OUT1 D1, AD7156_OUT2 E1,
#   CVM300_* (SPI, clocks, FRAME_REQ, D[9:0], Line/Data_valid),
#   button[3:0], s_LED[3:0], led[7:0], sys_clkp/n, okUH/okHU/okUHU/okAA.
# Ports listed in that file but absent from the design only produce benign
# "[Common 17-55] set_property expects at least one object" warnings.
############################################################################

# ---- I2C bus 0 side-band --------------------------------------------------
# MC2-39
set_property PACKAGE_PIN J2 [get_ports {LPS35_INT_DRDY}]
set_property IOSTANDARD LVCMOS33 [get_ports {LPS35_INT_DRDY}]
# MC2-41
set_property PACKAGE_PIN K1 [get_ports {LPS35_CS}]
set_property IOSTANDARD LVCMOS33 [get_ports {LPS35_CS}]
# MC2-43
set_property PACKAGE_PIN J1 [get_ports {LPS35_SDO}]
set_property IOSTANDARD LVCMOS33 [get_ports {LPS35_SDO}]
# MC2-53
set_property PACKAGE_PIN F3 [get_ports {HTS221_SPIenable}]
set_property IOSTANDARD LVCMOS33 [get_ports {HTS221_SPIenable}]
# MC2-57
set_property PACKAGE_PIN E3 [get_ports {HTS221_DRDY}]
set_property IOSTANDARD LVCMOS33 [get_ports {HTS221_DRDY}]
# MC2-59
set_property PACKAGE_PIN B1 [get_ports {ADT7420_CT}]
set_property IOSTANDARD LVCMOS33 [get_ports {ADT7420_CT}]
# MC2-61
set_property PACKAGE_PIN A1 [get_ports {ADT7420_INT}]
set_property IOSTANDARD LVCMOS33 [get_ports {ADT7420_INT}]

# ---- I2C bus 1 side-band --------------------------------------------------
# MC2-42
set_property PACKAGE_PIN J5 [get_ports {LSM303_DRDY}]
set_property IOSTANDARD LVCMOS33 [get_ports {LSM303_DRDY}]
# MC2-44
set_property PACKAGE_PIN H5 [get_ports {LSM303_INT1}]
set_property IOSTANDARD LVCMOS33 [get_ports {LSM303_INT1}]
# MC2-46
set_property PACKAGE_PIN H2 [get_ports {LSM303_INT2}]
set_property IOSTANDARD LVCMOS33 [get_ports {LSM303_INT2}]

# ---- CVM300 exposure trigger inputs --------------------------------------
# MC2-25
set_property PACKAGE_PIN L4 [get_ports {CVM300_T_EXP1}]
set_property IOSTANDARD LVCMOS33 [get_ports {CVM300_T_EXP1}]
# MC2-27
set_property PACKAGE_PIN M6 [get_ports {CVM300_T_EXP2}]
set_property IOSTANDARD LVCMOS33 [get_ports {CVM300_T_EXP2}]

# ---- Push buttons: weak pull-up so an unpressed button reads 1 ------------
set_property PULLUP true [get_ports {button[*]}]

# ---- The FSM clock is okClk (mmcm0_clk0 from the FrontPanel IP); it is
# already constrained by the IP. clk200 (sys_clk) is constrained in
# xem7310_v1.xdc and declared asynchronous to okClk there.

# Returned LVDS clock: 240 MHz at CLK_IN=40 MHz, DDR 480 Mbit/s.
# Board/camera timing is not yet measured. The nominal edge-aligned launch
# envelope below must be checked against the camera revision and eye scan.
create_clock -name cmv_serial -period 4.166667 [get_ports CVM300_Out_clk_P]
set lvds_data [get_ports {CVM300_Out1_P CVM300_Out2_P CVM300_Out3_P CVM300_Out4_P CVM300_Out_ctrl_P}]
set_input_delay -clock cmv_serial -max 0.600 $lvds_data
set_input_delay -clock cmv_serial -min -0.600 $lvds_data
set_input_delay -clock cmv_serial -clock_fall -add_delay -max 0.600 $lvds_data
set_input_delay -clock cmv_serial -clock_fall -add_delay -min -0.600 $lvds_data
set_clock_groups -asynchronous -group [get_clocks -include_generated_clocks sys_clk] \
    -group [get_clocks {mmcm0_clk0 okUH0}] \
    -group [get_clocks -include_generated_clocks cmv_serial]

# ---- Lab 8 Pmod DHB1, Pmod A, connector J1 -------------------------------
# Copied from the verified Lab 8 XEM7310 mapping: EN1, DIR1, EN2, DIR2.
set_property PACKAGE_PIN Y13 [get_ports {PMOD_A1}]
set_property IOSTANDARD LVCMOS33 [get_ports {PMOD_A1}]
set_property PACKAGE_PIN AA13 [get_ports {PMOD_A2}]
set_property IOSTANDARD LVCMOS33 [get_ports {PMOD_A2}]
set_property PACKAGE_PIN AA14 [get_ports {PMOD_A7}]
set_property IOSTANDARD LVCMOS33 [get_ports {PMOD_A7}]
set_property PACKAGE_PIN AB13 [get_ports {PMOD_A8}]
set_property IOSTANDARD LVCMOS33 [get_ports {PMOD_A8}]
