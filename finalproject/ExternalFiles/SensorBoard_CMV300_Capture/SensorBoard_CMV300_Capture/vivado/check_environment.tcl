# Read-only Vivado check, also sourced before the build creates/removes a project.
set check_root [file normalize "[file dirname [info script]]/.."]
set check_part "xc7a75tfgg484-1"
set check_ip "$check_root/opalkelly/ip_repos/FrontPanel-Vivado-IP-Dist-v1.0.6/FrontPanel-Subsystem-v1.0.6"
if {![file exists "$check_ip/component.xml"]} {
    # The course Git repository already carries this vendor IP with Lab 9.
    set check_ip "$check_root/../lab_9/opalkelly/ip_repos/FrontPanel-Vivado-IP-Dist-v1.0.6/FrontPanel-Subsystem-v1.0.6"
}
if {[info exists ::env(FRONTPANEL_IP_REPO)]} {
    set check_ip [file normalize $::env(FRONTPANEL_IP_REPO)]
}
set check_ok 1
puts "Vivado: [version -short]"
if {[llength [get_parts -quiet $check_part]] == 0} {
    puts "CHECK FAIL: $check_part is unavailable. Add Artix-7 device support or use a lab installation containing this part."
    set check_ok 0
} else { puts "CHECK PASS: target $check_part is installed" }
if {![file exists "$check_ip/component.xml"]} {
    puts "CHECK FAIL: FrontPanel IP missing: $check_ip"
    set check_ok 0
} else { puts "CHECK PASS: FrontPanel IP: $check_ip" }
if {!$check_ok} { error "Build prerequisites are incomplete; no project was changed." }
puts "CHECK PASS: build prerequisites found"
