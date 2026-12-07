# Isolated structural comparison ONLY. This installed Spartan-7 part is NOT
# the XEM7310 target; do not use these results as board timing evidence.
set evidence [file dirname [file normalize [info script]]]
set root [file normalize "$evidence/../.."]
puts [help report_timing]
puts [help report_timing_summary]
puts [help report_exceptions]
foreach variant {before after} {
    create_project -in_memory -part xc7s50csga324-1
    if {$variant eq "before"} {
        read_verilog "$evidence/CMV300_LvdsDeskew_before.v"
    } else {
        read_verilog "$root/hdl/CMV300_LvdsDeskew.v"
    }
    synth_design -top CMV300_LvdsDeskew -mode out_of_context -part xc7s50csga324-1
    report_utilization -file "$evidence/deskew_${variant}_utilization.rpt"
    puts "STRUCTURE_ONLY_${variant}: CARRY4=[llength [get_cells -hier -filter {REF_NAME == CARRY4}]] LUT=[llength [get_cells -hier -filter {REF_NAME =~ LUT*}]] FF=[llength [get_cells -hier -filter {REF_NAME =~ FD*}]]"
    close_project
}
exit
