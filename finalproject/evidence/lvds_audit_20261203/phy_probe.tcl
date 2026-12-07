# Compare Vivado 2022.2 timing-model responses on an INSTALLED Spartan-7.
# This is not target-board closure and never writes a bitstream.
set here [file dirname [file normalize [info script]]]
set root [file normalize "$here/../.."]
create_project -in_memory -part xc7s50csga324-1
read_verilog [list "$root/hdl/CMV300_LvdsLane.v" "$here/phy_probe.v"]
synth_design -top phy_probe -part xc7s50csga324-1
create_clock -name serial -period 4.166667 [get_ports cp]
create_clock -name ref200 -period 5.0 [get_ports refclk]
set_property IOSTANDARD LVCMOS25 [get_ports {refclk rst load tap[*] chunk[*] actual[*]}]
# Reuse the EXISTING PROVISIONAL envelope solely for a comparative experiment.
set_input_delay -clock serial -max 0.600 [get_ports p]
set_input_delay -clock serial -min -0.600 [get_ports p]
set_input_delay -clock serial -clock_fall -add_delay -max 0.600 [get_ports p]
set_input_delay -clock serial -clock_fall -add_delay -min -0.600 [get_ports p]
opt_design
place_design
route_design
report_clocks -file "$here/probe_clocks.rpt"
report_drc -file "$here/probe_drc.rpt"
write_checkpoint -force "$here/probe_routed.dcp"
set delay [get_cells -hier -filter {REF_NAME == IDELAYE2}]
puts "PROBE DELAY CELLS: $delay"
foreach value {0 16 31} {
    if {[catch {set_property IDELAY_VALUE $value $delay} why]} {
        puts "PROBE PROPERTY REFUSED: $why"
        continue
    }
    update_timing
    foreach kind {min max} {
        report_timing -from [get_ports p] -delay_type $kind -max_paths 4 -nworst 4 \
            -path_type full_clock_expanded -input_pins -file "$here/var_load_value_${value}_${kind}.rpt"
    }
}
puts "PROBE COMPLETE: static timing experiment only; no bitstream generated"
exit
