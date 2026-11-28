`default_nettype none

module hammer_bedrock_ddr (
    input wire clk, rst_n, clear_counts,
    output wire online,
    input wire req_valid, req_write, req_burst,
    output wire req_ready,
    input wire [25:0] req_address,
    input wire [511:0] req_writedata,
    input wire [63:0] req_byteenable,
    output reg rsp_valid,
    output reg [1023:0] rsp_data,
    output reg [63:0] read_count, write_count, stall_count, read_beats, burst_count,

    input wire ddr_clk, ddr_reset, amm_ready,
    output wire amm_read, amm_write,
    output wire [25:0] amm_address,
    output wire [511:0] amm_writedata,
    output wire [63:0] amm_byteenable,
    output wire [6:0] amm_burstcount,
    input wire [511:0] amm_readdata,
    input wire amm_readdatavalid
);
    localparam [2:0] D_IDLE = 0, D_LOAD = 1, D_ISSUE = 2, D_READ = 3, D_RELEASE = 4;
    localparam [1:0] S_IDLE = 0, S_WAIT = 1, S_RELEASE = 2;
    wire native_rst_n, native_online;
    hammer_bedrock_reset u_native_release (.clk(ddr_clk), .arst(ddr_reset), .rst_n(native_rst_n));

    reg [2:0] dst_state;
    reg [1:0] src_state;
    reg [1:0] request_level /* synthesis preserve dont_replicate */;
    reg [1:0] response_level /* synthesis preserve dont_replicate */;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] request_sync0 /* synthesis preserve dont_replicate */;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] response_sync0 /* synthesis preserve dont_replicate */;
    reg [1:0] request_sync1, response_sync1;

    wire src_restart, src_ack, src_running, dst_restart, dst_ack, dst_running;
    hammer_bedrock_restart u_src_session (
        .clk(clk), .rst_n(rst_n), .online(online),
        .quiescent(src_state == S_IDLE && request_level == 0 && response_sync1 == 0),
        .restart_q(src_restart), .restart_ack_q(src_ack), .running_q(src_running),
        .peer_restart(dst_restart), .peer_restart_ack(dst_ack), .peer_running(dst_running)
    );
    hammer_bedrock_restart u_dst_session (
        .clk(ddr_clk), .rst_n(native_rst_n), .online(native_online),
        .quiescent(dst_state == D_IDLE && response_level == 0 && request_sync1 == 0),
        .restart_q(dst_restart), .restart_ack_q(dst_ack), .running_q(dst_running),
        .peer_restart(src_restart), .peer_restart_ack(src_ack), .peer_running(src_running)
    );

    reg src_slot, next_slot, src_write, src_burst, dst_slot, second;
    assign req_ready = rst_n && online && src_state == S_IDLE;
    wire launch = req_valid && req_ready;
    wire collect = online && src_state == S_WAIT && response_sync1[src_slot];
    wire load = native_online && dst_state == D_IDLE && |request_sync1;

    // The one-hot request owns its RAM slot until the returned bit has dropped.
    // Session restart also waits for the old Avalon operation to drain.
    (* ramstyle = "M20K, no_rw_check" *) reg [603:0] commands [0:1];
    (* ramstyle = "M20K, no_rw_check" *) reg [511:0] first_data [0:1];
    (* ramstyle = "M20K, no_rw_check" *) reg [511:0] second_data [0:1];
    (* ramstyle = "M20K, no_rw_check" *) reg [31:0] stalls [0:1];
    reg [603:0] native_request;
    reg [1:0] native_mode /* synthesis preserve */;
    reg [31:0] native_stalls, rsp_stalls;
    wire [1:0] loaded_mode;
    wire native_write, native_burst;
    assign {loaded_mode, amm_address, amm_writedata, amm_byteenable} = native_request;
    assign {native_write, native_burst} = native_mode;
    assign amm_read = native_rst_n && dst_state == D_ISSUE && !native_write;
    assign amm_write = native_rst_n && dst_state == D_ISSUE && native_write;
    assign amm_burstcount = native_burst ? 7'd2 : 7'd1;
    wire read_taken = amm_read && amm_ready;
    wire read_data = amm_readdatavalid && (read_taken || dst_state == D_READ);
    wire finished = (amm_write && amm_ready) || (read_data && (!native_burst || second));

    always @(posedge clk) begin
        if (launch)
            commands[next_slot] <= {req_write, req_burst, req_address, req_writedata, req_byteenable};
        if (collect) begin
            rsp_data[511:0] <= first_data[src_slot];
            rsp_data[1023:512] <= second_data[src_slot];
            rsp_stalls <= stalls[src_slot];
        end
    end
    always @(posedge ddr_clk) begin
        if (load) native_request <= commands[request_sync1[1]];
        // D_LOAD stages the mode before it can drive response RAM write enables.
        if (dst_state == D_LOAD) native_mode <= loaded_mode;
        if (read_data && !second) first_data[dst_slot] <= amm_readdata;
        if (read_data && second) second_data[dst_slot] <= amm_readdata;
        if (finished) stalls[dst_slot] <= native_stalls;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            response_sync0 <= 0;
            response_sync1 <= 0;
            request_level <= 0;
            src_state <= S_IDLE;
            src_slot <= 0;
            next_slot <= 0;
            src_write <= 0;
            src_burst <= 0;
            rsp_valid <= 0;
        end else begin
            response_sync0 <= response_level;
            response_sync1 <= response_sync0;
            rsp_valid <= collect;
            if (!online) begin
                src_state <= S_IDLE;
                request_level <= 0;
            end else case (src_state)
                S_IDLE: if (launch) begin
                    src_state <= S_WAIT;
                    request_level <= next_slot ? 2'b10 : 2'b01;
                    src_slot <= next_slot;
                    next_slot <= !next_slot;
                    src_write <= req_write;
                    src_burst <= req_burst;
                end
                S_WAIT: if (collect) begin
                    request_level <= 0;
                    src_state <= S_RELEASE;
                end
                S_RELEASE: if (response_sync1 == 0) src_state <= S_IDLE;
                default: src_state <= S_IDLE;
            endcase
        end
    end

    always @(posedge ddr_clk or negedge native_rst_n) begin
        if (!native_rst_n) begin
            request_sync0 <= 0;
            request_sync1 <= 0;
            response_level <= 0;
            dst_state <= D_IDLE;
            dst_slot <= 0;
            second <= 0;
            native_stalls <= 0;
        end else begin
            request_sync0 <= request_level;
            request_sync1 <= request_sync0;
            case (dst_state)
                D_IDLE: if (load) begin
                    dst_state <= D_LOAD;
                    dst_slot <= request_sync1[1];
                    second <= 0;
                    native_stalls <= 0;
                end
                D_LOAD: dst_state <= native_online && request_sync1[dst_slot] ? D_ISSUE : D_RELEASE;
                D_ISSUE, D_READ: begin
                    if (dst_state == D_ISSUE && !amm_ready && !(&native_stalls))
                        native_stalls <= native_stalls + 1'b1;
                    if (read_data) second <= 1;
                    if (finished) begin
                        dst_state <= D_RELEASE;
                        if (native_online && request_sync1[dst_slot])
                            response_level <= dst_slot ? 2'b10 : 2'b01;
                    end else if (read_taken) dst_state <= D_READ;
                end
                D_RELEASE: if (request_sync1 == 0) begin
                    response_level <= 0;
                    dst_state <= D_IDLE;
                end
                default: dst_state <= D_IDLE;
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_count <= 0;
            write_count <= 0;
            stall_count <= 0;
            read_beats <= 0;
            burst_count <= 0;
        end else if (clear_counts) begin
            read_count <= 0;
            write_count <= 0;
            stall_count <= 0;
            read_beats <= 0;
            burst_count <= 0;
        end else if (rsp_valid) begin
            stall_count <= stall_count + {32'b0, rsp_stalls};
            if (src_write) write_count <= write_count + 1'b1;
            else begin
                read_count <= read_count + 1'b1;
                read_beats <= read_beats + (src_burst ? 64'd2 : 64'd1);
                if (src_burst) burst_count <= burst_count + 1'b1;
            end
        end
    end
endmodule

`default_nettype wire
