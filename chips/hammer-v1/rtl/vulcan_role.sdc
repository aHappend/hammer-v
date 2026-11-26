# Platform SDCs supply the real clocks. Limit CDC exceptions to this Role's
# first-stage synchronizers and asynchronous reset assertion pins.
proc hammer_role_require {nodes selector} {
    if {[get_collection_size $nodes] == 0} {
        error "Missing Hammer Role timing endpoints: $selector"
    }
    return $nodes
}

set hammer_role {*vulcan_role:role|}
set hammer_ddr "${hammer_role}*u_ddr_mailbox|"

# Mailbox payloads cross inside dual-clock M20K blocks; no fabric bundle paths.
foreach first {request_meta cancel_meta acknowledge_meta source_online_meta destination_online_meta down_meta} {
    set selector "${hammer_ddr}${first}"
    set_false_path -to [hammer_role_require [get_registers -nowarn $selector] $selector]
}
foreach counter {u_ddr_reads u_ddr_writes} {
    set selector "${hammer_role}*${counter}|event_meta"
    set_false_path -to [hammer_role_require [get_registers -nowarn $selector] $selector]
}
foreach synchronizer {u_control_reset u_core_reset u_ddr_reset u_ddr_request_release} {
    set selector "${hammer_role}*${synchronizer}|release_q*|clrn"
    set_false_path -to [hammer_role_require [get_pins -compatibility_mode -nowarn $selector] $selector]
}
