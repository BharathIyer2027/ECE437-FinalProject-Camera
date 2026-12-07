# Compare an actual compensated-clock architecture on an installed Spartan-7.
# This is NOT Artix-7 signoff. Existing external assumptions are unchanged.
set here [file dirname [file normalize [info script]]]
set root [file normalize "$here/../../.."]
create_project -in_memory -part xc7s50csga324-1
read_verilog [list "$root/hdl/CMV300_LvdsLane.v" "$here/mmcm_probe.v"]
synth_design -top mmcm_probe -part xc7s50csga324-1
create_clock -name serial -period 4.166667 [get_ports cp]
create_clock -name ref200 -period 5.0 [get_ports refclk]
set_property IOSTANDARD LVCMOS25 [get_ports {refclk rst load tap[*] chunk[*] actual[*] locked}]
set_input_delay -clock serial -max 0.600 [get_ports p]
set_input_delay -clock serial -min -0.600 [get_ports p]
set_input_delay -clock serial -clock_fall -add_delay -max 0.600 [get_ports p]
set_input_delay -clock serial -clock_fall -add_delay -min -0.600 [get_ports p]
opt_design
place_design
route_design
report_drc -file "$here/probe_drc.rpt"
write_checkpoint -force "$here/mmcm_routed.dcp"
set mmcm [get_cells -hier -filter {REF_NAME == MMCME2_ADV}]
if {[llength $mmcm] != 1} {error "Expected one synthesized MMCM: $mmcm"}
puts "COMPENSATION: [get_property COMPENSATION $mmcm]"
set csv [open "$here/phase_model_sweep.csv" w]
puts $csv "serial_phase_deg,divided_phase_deg,setup_slack_ns,hold_slack_ns"
for {set step 0} {$step < 32} {incr step} {
    set phase [expr {$step * 11.25}]
    set_property CLKOUT0_PHASE $phase $mmcm
    set_property CLKOUT1_PHASE [expr {$phase/3.0}] $mmcm
    update_timing
    set values {}
    foreach kind {max min} {
        set path [get_timing_paths -from [get_ports p] -delay_type $kind -max_paths 1]
        if {![llength $path]} {error "No timed input path"}
        lappend values [get_property SLACK $path]
        report_timing -from [get_ports p] -delay_type $kind -max_paths 10 -nworst 10 \
            -path_type full_clock_expanded -input_pins -file "$here/phase${step}_${kind}.rpt"
    }
    report_clocks -file "$here/phase${step}_clocks.rpt"
    puts $csv "$phase,[expr {$phase/3.0}],[join $values ,]"
}
close $csv
puts "MMCM PROBE COMPLETE: phase sensitivity only, no bitstream exported"
exit
