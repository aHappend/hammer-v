`default_nettype none

module hammer_bedrock_ddr (
    input wire clk, rst_n, clear_counts,
    output wire online,
    input wire req_valid,
    output wire req_ready,
    input wire [1179:0] req_data,
    output reg rsp_valid,
    output reg [1023:0] rsp_data /* synthesis preserve dont_replicate */,
    output reg [63:0] read_count, write_count,

    input wire ddr_clk, ddr_reset, amm_ready,
    output wire amm_read, amm_write,
    output wire [25:0] amm_address,
    output wire [511:0] amm_writedata,
    output wire [63:0] amm_byteenable,
    output wire [6:0] amm_burstcount,
    input wire [511:0] amm_readdata,
    input wire amm_readdatavalid
);
    localparam [1:0] IDLE = 0, ISSUE = 1, READ_DATA = 2;
    localparam [1:0] SRC_IDLE = 0, SRC_WAIT = 1, SRC_RELEASE = 2;
    wire native_rst_n;
    hammer_bedrock_reset u_native_release (.clk(ddr_clk), .arst(ddr_reset), .rst_n(native_rst_n));

    reg [1:0] state;
    reg [1:0] src_state;
    reg request_level /* synthesis preserve dont_replicate */;
    reg response_level /* synthesis preserve dont_replicate */;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] request_sync /* synthesis preserve dont_replicate */;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] response_sync /* synthesis preserve dont_replicate */;
    reg [1179:0] request_q /* synthesis preserve dont_replicate */;
    reg [1179:0] native_request /* synthesis preserve dont_replicate */;
    reg [1023:0] response_q /* synthesis preserve dont_replicate */;
    wire native_write, native_burst;
    wire [25:0] native_addr;
    wire [1023:0] native_data;
    wire [127:0] native_mask;
    assign {native_write, native_burst, native_addr, native_data, native_mask} = native_request;
    reg second;

    wire src_restart, src_ack, src_running;
    wire dst_restart, dst_ack, dst_running, native_online;
    hammer_bedrock_restart u_src_session (
        .clk(clk), .rst_n(rst_n), .online(online),
        .quiescent(src_state == SRC_IDLE && !request_level && !response_sync[1]),
        .restart_q(src_restart), .restart_ack_q(src_ack), .running_q(src_running),
        .peer_restart(dst_restart), .peer_restart_ack(dst_ack), .peer_running(dst_running)
    );
    hammer_bedrock_restart u_dst_session (
        .clk(ddr_clk), .rst_n(native_rst_n), .online(native_online),
        .quiescent(state == IDLE && !response_level && !request_sync[1]),
        .restart_q(dst_restart), .restart_ack_q(dst_ack), .running_q(dst_running),
        .peer_restart(src_restart), .peer_restart_ack(src_ack), .peer_running(src_running)
    );
    assign req_ready = online && src_state == SRC_IDLE;
    wire src_start = req_valid && req_ready;
    wire src_finish = online && src_state == SRC_WAIT && response_sync[1];
    wire native_start = native_online && state == IDLE && request_sync[1] && !response_level;
    wire native_read_taken = amm_read && amm_ready;
    wire native_write_taken = amm_write && amm_ready;
    wire native_read_data = amm_readdatavalid && (native_read_taken || state == READ_DATA);
    wire final_beat = !native_burst || second;
    wire native_finish = final_beat && (native_write_taken || native_read_data);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            request_level <= 0;
            response_sync <= 0;
            src_state <= SRC_IDLE;
            rsp_valid <= 0;
        end else begin
            response_sync <= {response_sync[0], response_level};
            rsp_valid <= src_finish;
            if (!online) begin
                request_level <= 0;
                src_state <= SRC_IDLE;
            end else if (src_start) begin
                request_level <= 1;
                src_state <= SRC_WAIT;
            end else if (src_finish) begin
                request_level <= 0;
                src_state <= SRC_RELEASE;
            end else if (src_state == SRC_RELEASE && !response_sync[1]) src_state <= SRC_IDLE;
        end
    end
    // The request and response bundles remain stable through their respective
    // two-stage control synchronizers and the receiver's capture edge.
    always @(posedge clk) begin
        if (src_start) request_q <= req_data;
        if (src_finish) rsp_data <= response_q;
    end

    // A role reset cancels credit, not an already latched Avalon operation.
    always @(posedge ddr_clk or negedge native_rst_n) begin
        if (!native_rst_n) begin
            request_sync <= 0;
            response_level <= 0;
        end else begin
            request_sync <= {request_sync[0], request_level};
            if (!native_online || !request_sync[1]) response_level <= 0;
            else if (native_finish) response_level <= 1;
        end
    end

    assign amm_read = native_rst_n && state == ISSUE && !native_write;
    assign amm_write = native_rst_n && state == ISSUE && native_write;
    assign amm_address = (amm_read || amm_write) ? native_addr : 26'b0;
    assign amm_writedata = !amm_write ? 512'b0 :
        second ? native_data[1023:512] : native_data[511:0];
    assign amm_byteenable = !(amm_read || amm_write) ? 64'b0 :
        second ? native_mask[127:64] : native_mask[63:0];
    assign amm_burstcount = (amm_read || amm_write) ?
        (native_burst ? 7'd2 : 7'd1) : 7'd0;

    always @(posedge ddr_clk) begin
        if (native_start) native_request <= request_q;
        if (native_read_data && !second) response_q[511:0] <= amm_readdata;
        if (native_read_data && second) response_q[1023:512] <= amm_readdata;
    end
    always @(posedge ddr_clk or negedge native_rst_n) begin
        if (!native_rst_n) begin
            state <= IDLE;
            second <= 0;
        end else case (state)
            IDLE: if (native_start) begin
                state <= ISSUE;
                second <= 0;
            end
            ISSUE: begin
                if (native_finish) state <= IDLE;
                else if (native_read_taken) state <= READ_DATA;
                if (native_write_taken || native_read_data) second <= 1;
            end
            READ_DATA: if (native_read_data) begin
                second <= 1;
                if (native_finish) state <= IDLE;
            end
            default: state <= IDLE;
        endcase
    end

    // A stopped role clock can leave at most one two-beat request in flight.
    // Modulo deltas count consecutive native handshakes without slowing them.
    reg [3:0] read_bin, write_bin;
    reg [3:0] read_gray /* synthesis preserve dont_replicate */;
    reg [3:0] write_gray /* synthesis preserve dont_replicate */;
    wire [3:0] read_next = read_bin + {3'b0, native_read_taken};
    wire [3:0] write_next = write_bin + {3'b0, native_write_taken};
    always @(posedge ddr_clk or negedge native_rst_n) begin
        if (!native_rst_n) begin
            read_bin <= 0;
            write_bin <= 0;
            read_gray <= 0;
            write_gray <= 0;
        end else begin
            read_bin <= native_online ? read_next : 4'b0;
            write_bin <= native_online ? write_next : 4'b0;
            read_gray <= native_online ? read_next ^ (read_next >> 1) : 4'b0;
            write_gray <= native_online ? write_next ^ (write_next >> 1) : 4'b0;
        end
    end

    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [3:0] read_sync0 /* synthesis preserve dont_replicate */;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [3:0] write_sync0 /* synthesis preserve dont_replicate */;
    reg [3:0] read_sync1, read_sync2, write_sync1, write_sync2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_sync0 <= 0;
            read_sync1 <= 0;
            read_sync2 <= 0;
            write_sync0 <= 0;
            write_sync1 <= 0;
            write_sync2 <= 0;
        end else begin
            read_sync0 <= read_gray;
            read_sync1 <= read_sync0;
            read_sync2 <= read_sync1;
            write_sync0 <= write_gray;
            write_sync1 <= write_sync0;
            write_sync2 <= write_sync1;
        end
    end

    function automatic [3:0] from_gray(input [3:0] gray);
        from_gray = {gray[3], ^gray[3:2], ^gray[3:1], ^gray};
    endfunction

    reg [3:0] last_read, last_write;
    wire [3:0] read_delta = from_gray(read_sync2) - last_read;
    wire [3:0] write_delta = from_gray(write_sync2) - last_write;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            last_read <= 0;
            last_write <= 0;
            read_count <= 0;
            write_count <= 0;
        end else begin
            // Sample accounting a cycle behind restart observation.
            last_read <= from_gray(read_sync2);
            last_write <= from_gray(write_sync2);
            if (!online || clear_counts) begin
                read_count <= 0;
                write_count <= 0;
            end else begin
                read_count <= read_count + {60'b0, read_delta};
                write_count <= write_count + {60'b0, write_delta};
            end
        end
    end
endmodule

`default_nettype wire
