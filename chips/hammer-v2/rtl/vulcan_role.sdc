# Request and response bundles are held through a two-stage synchronizer and
# the capture edge. Bound their routes independently of asynchronous phase.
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

hammer_role_bound_cdc request_level {request_sync[0]} min_clock_period
hammer_role_bound_cdc response_level {response_sync[0]} min_clock_period
hammer_role_bound_cdc {request_q[*]} {native_request[*]} dst_clock_period
hammer_role_bound_cdc {response_q[*]} {rsp_data[*]} dst_clock_period

foreach {src dst} {src dst dst src} {
    set launch "hammer_bedrock_restart:u_${src}_session"
    set capture "hammer_bedrock_restart:u_${dst}_session"
    foreach {out in} {restart_q restart_sync restart_ack_q restart_ack_sync running_q running_sync} {
        hammer_role_bound_cdc "$launch|$out" [format {%s|%s[0]} $capture $in] min_clock_period
    }
}

# Each Gray transition must arrive before the following native count can change.
hammer_role_bound_cdc {read_gray[*]} {read_sync0[*]} min_clock_period
hammer_role_bound_cdc {write_gray[*]} {write_sync0[*]} min_clock_period
rename hammer_role_bound_cdc {}
