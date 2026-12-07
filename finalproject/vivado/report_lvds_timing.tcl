# Diagnostic reports only: no timing exceptions, tap overrides or clock changes.
# Also usable after open_run impl_1 on a failed lab build:
#   source vivado/report_lvds_timing.tcl
#   report_cmv_lvds_timing <new-report-directory>
proc report_cmv_lvds_timing {directory} {
    file mkdir $directory
    report_clocks -file "$directory/lvds_clocks.rpt"
    report_clock_interaction -file "$directory/lvds_clock_interaction.rpt"
    report_exceptions -coverage -file "$directory/lvds_exception_coverage.rpt"
    report_exceptions -ignored -file "$directory/lvds_ignored_exceptions.rpt"
    set missing {}
    foreach name {CVM300_Out1_P CVM300_Out2_P CVM300_Out3_P CVM300_Out4_P CVM300_Out_ctrl_P} {
        set port [get_ports -quiet $name]
        if {[llength $port] != 1} {
            lappend missing "Missing LVDS input $name"
            continue
        }
        foreach delay_type {max min} {
            report_timing -from $port -delay_type $delay_type -max_paths 10 -nworst 10 \
                -path_type full_clock_expanded -input_pins \
                -file "$directory/${name}_${delay_type}.rpt"
            set paths [get_timing_paths -quiet -from $port -delay_type $delay_type -max_paths 1]
            if {[llength $paths] == 0} {
                lappend missing "No $delay_type timing path from $name"
            } else {
                set slack [get_property SLACK [lindex $paths 0]]
                puts "LVDS INPUT: $name $delay_type slack=$slack ns"
                if {![string is double -strict $slack] || [regexp -nocase {nan} $slack] ||
                    abs($slack) == Inf} {
                    lappend missing "Unconstrained $delay_type timing path from $name"
                }
            }
        }
    }
    if {[llength $missing]} { error [join $missing "; "] }
}
