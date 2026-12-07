# Exercise the diagnostic on a routed Spartan-7 fixture, NOT the board target.
set here [file dirname [file normalize [info script]]]
set root [file normalize "$here/../.."]
open_checkpoint "$here/probe_routed.dcp"
source "$root/vivado/sweep_lvds_timing.tcl"
set before [get_property IDELAY_VALUE [get_cells lane/u_delay]]
sweep_cmv_lvds_timing "$here/full_tap_model_experiment" {p}
if {[get_property IDELAY_VALUE [get_cells lane/u_delay]] != $before} {
    error "Diagnostic did not restore original IDELAY_VALUE"
}
# Force a report failure after the first attribute change; verify restoration.
set_property IDELAY_VALUE 7 [get_cells lane/u_delay]
rename report_timing actual_report_timing
proc report_timing {args} { error "injected report failure" }
set code [catch {sweep_cmv_lvds_timing "$here/injected_failure" {p}} message]
rename report_timing {}
rename actual_report_timing report_timing
if {!$code || $message ne "injected report failure"} { error "Missing injected failure: $message" }
if {[get_property IDELAY_VALUE [get_cells lane/u_delay]] != 7} {
    error "Failed diagnostic did not restore original IDELAY_VALUE"
}
set_property IDELAY_VALUE $before [get_cells lane/u_delay]
puts "SWEEP TEST PASS: 32 modeled settings; normal/failure restoration; NO target timing signoff"
exit
