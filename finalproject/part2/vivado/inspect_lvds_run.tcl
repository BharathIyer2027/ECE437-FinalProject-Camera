# Read an existing routed LVDS project; export diagnostics, NEVER a bitstream.
# vivado -mode batch -source vivado/inspect_lvds_run.tcl -tclargs project.xpr new_report_dir
if {$argc < 2 || $argc > 3 || ($argc == 3 && [lindex $argv 2] ne "--tap-sweep")} {
    error "Expected: <LVDS project.xpr> <new report directory> \[--tap-sweep\]"
}
set project_file [file normalize [lindex $argv 0]]
set output_dir [file normalize [lindex $argv 1]]
if {![file isfile $project_file]} { error "Missing project: $project_file" }
if {[file exists $output_dir]} { error "Use a new report directory: $output_dir" }
open_project $project_file
set route_status [get_property STATUS [get_runs impl_1]]
if {![string match "*route_design Complete*" $route_status] &&
    ![string match "*write_bitstream Complete*" $route_status]} {
    error "Expected a completed routed implementation; impl_1 is $route_status"
}
open_run impl_1
file mkdir $output_dir
report_timing_summary -report_unconstrained -max_paths 10 \
    -path_type full_clock_expanded -input_pins -file "$output_dir/post_route_timing.rpt"
report_drc -file "$output_dir/post_route_drc.rpt"
report_cdc -file "$output_dir/post_route_cdc.rpt"
check_timing -verbose -file "$output_dir/check_timing.rpt"
source "[file dirname [file normalize [info script]]]/report_lvds_timing.tcl"
report_cmv_lvds_timing $output_dir
if {$argc == 3} {
    source "[file dirname [file normalize [info script]]]/sweep_lvds_timing.tcl"
    sweep_cmv_lvds_timing "$output_dir/tap_model_experiment"
}
close_project
puts "LVDS DIAGNOSTICS COMPLETE: $output_dir (no bitstream written)"
