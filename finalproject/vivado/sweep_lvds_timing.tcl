# Diagnostic STA sensitivity experiment, NOT hardware calibration or signoff.
# Called only by the explicit --tap-sweep option of inspect_lvds_run.tcl.
# VAR_LOAD starts at zero irrespective of IDELAY_VALUE. Editing that attribute
# here changes the STA model only; runtime LD/CNTVALUEIN must establish real taps.
# No constraints, clocks, bitstreams or checkpoints are written. Restore all
# attributes even after a report failure. Never use this experiment to export.
proc sweep_cmv_lvds_timing {directory {names {CVM300_Out1_P CVM300_Out2_P CVM300_Out3_P CVM300_Out4_P CVM300_Out_ctrl_P}}} {
    file mkdir $directory
    set originals {}
    set mappings {}
    # Discover the IDELAY driving each timed input endpoint, not a guessed lane
    # hierarchy. Every listed port must have exactly one such delay primitive.
    foreach name $names {
        set port [get_ports -quiet $name]
        if {[llength $port] != 1} { error "Missing input $name" }
        set paths [get_timing_paths -quiet -from $port -delay_type min -max_paths 1]
        if {![llength $paths]} { error "No timed input path from $name" }
        set endpoint [get_pins [get_property ENDPOINT_PIN [lindex $paths 0]]]
        set net [get_nets -of_objects $endpoint]
        set drivers [get_pins -leaf -of_objects $net -filter {DIRECTION == OUT}]
        set delay [get_cells -of_objects $drivers -filter {REF_NAME == IDELAYE2}]
        if {[llength $delay] != 1} { error "$name does not terminate through one IDELAYE2" }
        if {[get_property IDELAY_TYPE $delay] ne "VAR_LOAD"} { error "$name is not VAR_LOAD" }
        lappend originals [list $delay [get_property IDELAY_VALUE $delay]]
        lappend mappings [list $name $delay]
    }
    set csv [open "$directory/tap_model_sweep.csv" w]
    puts $csv "port,modeled_tap,setup_slack_ns,hold_slack_ns"
    set code [catch {
        foreach mapping $mappings {
            lassign $mapping name delay
            for {set tap 0} {$tap < 32} {incr tap} {
                set_property IDELAY_VALUE $tap $delay
                update_timing
                set slacks {}
                foreach kind {max min} {
                    set path [get_timing_paths -quiet -from [get_ports $name] -delay_type $kind -max_paths 1]
                    if {![llength $path]} { error "No $kind path for $name modeled tap $tap" }
                    set slack [get_property SLACK [lindex $path 0]]
                    if {![string is double -strict $slack] || [regexp -nocase {nan} $slack] || abs($slack) == Inf} {
                        error "Non-finite $kind slack for $name modeled tap $tap"
                    }
                    lappend slacks $slack
                    # Include all DDR data/clock edge combinations for review.
                    report_timing -from [get_ports $name] -delay_type $kind -max_paths 10 -nworst 10 \
                        -path_type full_clock_expanded -input_pins \
                        -file "$directory/${name}_tap${tap}_${kind}.rpt"
                }
                puts $csv "$name,$tap,[join $slacks ,]"
            }
        }
    } message options]
    set close_code [catch {close $csv} close_message close_options]
    foreach original $originals {
        lassign $original delay value
        set_property IDELAY_VALUE $value $delay
    }
    update_timing
    if {$code} { return -options $options $message }
    if {$close_code} { return -options $close_options $close_message }
    puts "TAP MODEL EXPERIMENT COMPLETE: $directory; original attributes restored; NO hardware validation"
}
