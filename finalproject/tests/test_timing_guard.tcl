# Exercise the ACTUAL build export guard with injected timing/DRC results.
# No design is opened and write_bitstream is a recording stub in a child Tcl
# interpreter. This verifies refusal behavior, not FPGA timing or DRC closure.
set root [file normalize "[file dirname [info script]]/.."]
set source_file [open "$root/vivado/build.tcl" r]
set source_text [read $source_file]
close $source_file
set first [string first {set timing_failures {}} $source_text]
set last [string first {close_design} $source_text $first]
if {$first < 0 || $last < 0} { error "Cannot locate bitstream export guard" }
set guard [string range $source_text $first [expr {$last-1}]]
set count 0
foreach {label max_slack min_slack severe should_export} {
    pass          0.1     0.2     {}      1
    zero_margin   0.0     0.0     {}      1
    setup_fail   -4.807   0.2     {}      0
    hold_fail     0.1    -2.347   {}      0
    both_fail    -4.807  -2.347   {}      0
    missing_max   missing 0.2    {}      0
    missing_min   0.1     missing {}     0
    unconstrained Inf    0.2     {}      0
    not_a_number  NaN    0.2     {}      0
    unknown       UNKNOWN 0.2    {}      0
    drc_error     0.1     0.2     {DRC}   0
} {
    interp create gate
    gate eval {
        set queried {}; set exports 0; set bit_dir unused; set bit_name unused
        proc puts {args} {}
        proc get_timing_paths {args} {
            set type [lindex $args [expr {[lsearch -exact $args -delay_type]+1}]]
            lappend ::queried $type
            if {[set ::${type}_slack] eq "missing"} { return {} }
            return [list $type]
        }
        proc get_property {property path} { return [set ::${path}_slack] }
        proc get_drc_violations {args} { return $::severe }
        proc write_bitstream {args} { incr ::exports }
    }
    gate eval [list set max_slack $max_slack]
    gate eval [list set min_slack $min_slack]
    gate eval [list set severe $severe]
    set failed [catch {gate eval $guard} message]
    set exports [gate eval {set exports}]
    set queried [gate eval {set queried}]
    interp delete gate
    if {$exports != $should_export || $failed != !$should_export || $queried ne {max min}} {
        error "FAIL $label: exports=$exports failed=$failed queried=$queried message=$message"
    }
    puts "PASS $label: exports=$exports"
    incr count
}
puts "RESULT: ALL PASS - $count bitstream export guard scenarios (mocked timing/DRC)"
