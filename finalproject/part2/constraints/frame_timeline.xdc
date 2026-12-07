# Registered 64-bit Gray time crosses okClk -> camera pixel clock. Clock groups
# already remove ordinary inter-clock setup checks; bus skew remains active.
# Less than one 100.8 MHz source cycle prevents overlapping Gray transitions.
set timeline_src [get_cells -hier -regexp {(^|.*u_timeline/)time_gray_reg\[[0-9]+\]}]
set timeline_dst [get_cells -hier -regexp {(^|.*u_timeline/)time_gray_s0_reg\[[0-9]+\]}]
if {[llength $timeline_src] != 64 || [llength $timeline_dst] != 64} {
    error "Frame timeline Gray crossing must contain exactly 64 source and destination registers"
}
set_bus_skew 9.0 -from $timeline_src -to $timeline_dst
