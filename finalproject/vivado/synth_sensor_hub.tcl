# Structural check only, on the locally installed Spartan-7. No target-board
# implementation, I/O timing, routing or bitstream claim follows from this run.
set root [file normalize "[file dirname [info script]]/.."]
if {![info exists ::env(SENSOR_SYNTH_DIR)]} {error "Set SENSOR_SYNTH_DIR to a fresh evidence directory"}
set out [file normalize $::env(SENSOR_SYNTH_DIR)]
file mkdir $out
create_project -in_memory -part xc7s50csga324-1
foreach name {I2C_Master Sensor_Sequencer Sensor_TelemetryFifo Sensor_Hub} {
    read_verilog "$root/hdl/$name.v"
}
synth_design -top Sensor_Hub -part xc7s50csga324-1 -mode out_of_context
create_clock -name sensor_clk -period 9.920635 [get_ports clk]
report_utilization -hierarchical -file "$out/utilization.rpt"
report_timing_summary -file "$out/synthesis_timing.rpt"
write_checkpoint -force "$out/sensor_hub_synth.dcp"
set latches [get_cells -hier -filter {REF_NAME =~ LD*}]
if {[llength $latches]} {error "Unexpected inferred latches: $latches"}
set brams [get_cells -hier -filter {REF_NAME =~ RAMB*}]
if {![llength $brams]} {error "Telemetry storage did not infer block RAM"}
puts "SENSOR SYNTH PASS: [llength $brams] block RAM primitives, zero latches; not target timing signoff"
