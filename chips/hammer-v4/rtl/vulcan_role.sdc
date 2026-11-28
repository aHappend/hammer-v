# Payloads are dual-clock RAMs; constrain only first-stage ownership synchronizers here.
proc hammer_role_bound_cdc {source destination period} {
    set scope {*hammer_bedrock_ddr:u_ddr}
    set launch [get_keepers -nowarn "$scope|$source"]
    set capture [get_keepers -nowarn "$scope|$destination"]
    if {[get_collection_size $launch] == 0 || [get_collection_size $capture] == 0} {
        error "Hammer DDR CDC endpoints missing: $source -> $destination"
    }
    set_false_path -from $launch -to $capture
    set_net_delay -max -from $launch -to $capture \
        -get_value_from_clock_period $period -value_multiplier 0.8
}

hammer_role_bound_cdc {request_level[*]} {request_sync0[*]} min_clock_period
hammer_role_bound_cdc {response_level[*]} {response_sync0[*]} min_clock_period

foreach {src dst} {src dst dst src} {
    set launch "hammer_bedrock_restart:u_${src}_session"
    set capture "hammer_bedrock_restart:u_${dst}_session"
    foreach {out in} {restart_q restart_sync restart_ack_q restart_ack_sync running_q running_sync} {
        hammer_role_bound_cdc "$launch|$out" [format {%s|%s[0]} $capture $in] min_clock_period
    }
}

rename hammer_role_bound_cdc {}
