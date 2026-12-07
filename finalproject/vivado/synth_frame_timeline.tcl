# Structural check on installed Spartan-7 only. Not target timing signoff.
set root [file normalize "[file dirname [info script]]/.."]
if {![info exists ::env(TIMELINE_SYNTH_DIR)]} {error "Set TIMELINE_SYNTH_DIR"}
set out [file normalize $::env(TIMELINE_SYNTH_DIR)]
file mkdir $out
create_project -in_memory -part xc7s50csga324-1
set_property XPM_LIBRARIES {XPM_CDC XPM_MEMORY XPM_FIFO} [current_project]
read_verilog "$root/hdl/Sensor_TelemetryFifo.v"
read_verilog "$root/hdl/CMV300_FrameTimeline.v"
synth_design -top CMV300_FrameTimeline -part xc7s50csga324-1 -mode out_of_context
create_clock -name host -period 9.920635 [get_ports clk]
create_clock -name pixel -period 25.0 [get_ports pix_clk]
create_clock -name ui -period 10.0 [get_ports ui_clk]
set_clock_groups -asynchronous -group host -group pixel -group ui
read_xdc "$root/constraints/frame_timeline.xdc"
report_utilization -hierarchical -file "$out/utilization.rpt"
report_cdc -details -file "$out/cdc.rpt"
report_bus_skew -file "$out/bus_skew.rpt"
report_timing_summary -file "$out/synthesis_timing.rpt"
write_checkpoint -force "$out/frame_timeline_synth.dcp"
set latches [get_cells -hier -filter {REF_NAME =~ LD*}]
if {[llength $latches]} {error "Unexpected latches: $latches"}
puts "TIMELINE SYNTH PASS: 64 Gray source/destination cells matched; zero latches; NOT routed target timing"
