# Read-only preflight. A missing target device must stop before project creation.
set check_root [file normalize "[file dirname [info script]]/.."]
set check_part "xc7a75tfgg484-1"
set check_ip "$check_root/ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300/opalkelly/ip_repos/FrontPanel-Vivado-IP-Dist-v1.0.6/FrontPanel-Subsystem-v1.0.6"
if {[info exists ::env(FRONTPANEL_IP_REPO)]} {
    set check_ip [file normalize $::env(FRONTPANEL_IP_REPO)]
}
set check_ok 1
puts "Vivado: [version -short]"
if {[llength [get_parts -quiet $check_part]] == 0} {
    puts "CHECK FAIL: $check_part is unavailable. Add Artix-7 device support to build for this board."
    set check_ok 0
} else { puts "CHECK PASS: target $check_part is installed" }
foreach input [list "$check_ip/component.xml" "$check_root/vivado/mig_xem7310_a75.prj" \
                   "$check_root/constraints/xem7310_parallel.xdc" "$check_root/constraints/sensor_board.xdc" \
                   "$check_root/constraints/xem7310_lvds.xdc" "$check_root/constraints/sensor_board_lvds.xdc"] {
    if {![file exists $input]} { puts "CHECK FAIL: missing $input"; set check_ok 0 }
}
if {!$check_ok} { error "Build prerequisites incomplete; no project was created or deleted." }
puts "CHECK PASS: build prerequisites found"
