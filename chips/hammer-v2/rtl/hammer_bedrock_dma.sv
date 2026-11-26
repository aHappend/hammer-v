`default_nettype none

module hammer_bedrock_dma (
    input wire clk, rst_n, clear_counts,
    input wire start, direction,
    input wire [63:0] host_address,
    input wire [30:5] ddr_address,
    input wire [25:5] length,
    output wire busy, complete, interface_error, frame_error,
    output reg [63:0] completed_bytes, pcie_payload_count,

    input wire ddr_online,
    output wire ddr_req_valid,
    input wire ddr_req_ready,
    output wire [1179:0] ddr_req_data,
    input wire ddr_rsp_valid,
    input wire [1023:0] ddr_rsp_data,

    output wire dma_cmd_valid, dma_cmd_write,
    input wire dma_cmd_ready,
    output wire [63:0] dma_cmd_addr,
    output wire [25:0] dma_cmd_bytes,
    input wire dma_cpl_valid, dma_cpl_error,
    output wire dma_cpl_ready,
    input wire dma_abort,
    output wire dma_tx_valid, dma_tx_last,
    input wire dma_tx_ready,
    output wire [127:0] dma_tx_data,
    output wire [15:0] dma_tx_keep,
    input wire dma_rx_valid, dma_rx_last,
    output wire dma_rx_ready,
    input wire [127:0] dma_rx_data,
    input wire [15:0] dma_rx_keep
);
    localparam [2:0] IDLE = 0, SETUP = 1, PCIE_CMD = 2,
        PCIE_FRAME = 3, DDR_CMD = 4, DDR_WAIT = 5, ADVANCE = 6;
    reg [2:0] state;
    reg to_host, cancelled;
    reg [63:5] host_q;
    reg [30:5] ddr_q;
    reg [25:5] remaining;
    reg [2:0] blocks_q;
    reg [3:0] lane_enable;
    reg two_beats;
    reg [1023:0] payload;
    reg [2:0] stream_index;
    reg [3:0] stream_left;
    reg cpl_seen, frame_seen;

    // At most eight 16-byte stream beats fit in the two DDR beats buffered here.
    wire [2:0] ddr_room = ddr_q[5] ? 3'd3 : 3'd4;
    wire [7:0] page_room = 8'd128 - {1'b0, host_q[11:5]};
    wire [2:0] ddr_page_room = page_room < {5'b0, ddr_room} ? page_room[2:0] : ddr_room;
    wire [2:0] blocks = remaining < {18'b0, ddr_page_room} ? remaining[7:5] : ddr_page_room;
    wire [2:0] end_lane = blocks + {2'b0, ddr_q[5]};

    assign busy = state != IDLE;
    assign dma_cmd_valid = state == PCIE_CMD && ddr_online && !dma_abort;
    assign dma_cmd_write = to_host;
    assign dma_cmd_addr = {host_q, 5'b0};
    assign dma_cmd_bytes = {18'b0, blocks_q, 5'b0};
    // The bridge may present the final error completion concurrently with abort.
    assign dma_cpl_ready = 1'b1;
    wire cpl_failed = state == PCIE_FRAME && dma_cpl_valid && dma_cpl_error;
    wire frame_active = state == PCIE_FRAME && !frame_seen && !dma_abort && !cpl_failed;
    assign dma_tx_valid = frame_active && to_host && stream_left != 0;
    assign dma_tx_last = stream_left == 1;
    assign dma_tx_data = payload[{stream_index, 7'b0} +: 128];
    assign dma_tx_keep = 16'hffff;
    assign dma_rx_ready = frame_active && !to_host;
    wire rx_take = dma_rx_ready && dma_rx_valid;
    wire tx_take = dma_tx_ready && dma_tx_valid;
    wire frame_bad = rx_take &&
        (dma_rx_keep != 16'hffff || stream_left == 0 || dma_rx_last != (stream_left == 1));
    wire pcie_done = (cpl_seen || (dma_cpl_valid && !dma_cpl_error)) &&
        (frame_seen || (rx_take && dma_rx_last) || (tx_take && dma_tx_last));

    wire link_failed = !ddr_online || dma_abort || cpl_failed;
    wire cancel_now = cancelled || link_failed || frame_bad;
    assign interface_error = busy && !cancelled && link_failed;
    assign frame_error = busy && !cancelled && !link_failed && frame_bad;
    assign complete = state == ADVANCE && !cancel_now && remaining == {18'b0, blocks_q};

    assign ddr_req_valid = state == DDR_CMD && !cancel_now;
    wire [1023:0] write_payload;
    wire [127:0] write_mask;
    genvar lane;
    generate for (lane = 0; lane < 4; lane = lane + 1) begin : g_lane
        assign write_mask[32*lane +: 32] = {32{lane_enable[lane]}};
        assign write_payload[256*lane +: 256] =
            lane_enable[lane] && !to_host ? payload[256*lane +: 256] : 256'b0;
    end endgenerate
    assign ddr_req_data = {!to_host, two_beats, 1'b0, ddr_q[30:6], write_payload,
        to_host ? {128{1'b1}} : write_mask};

    always @(posedge clk) begin
        if (state == DDR_WAIT && ddr_rsp_valid && to_host)
            payload <= ddr_rsp_data;
        else if (rx_take && !cancel_now)
            payload[{stream_index, 7'b0} +: 128] <= dma_rx_data;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            to_host <= 0;
            cancelled <= 0;
            host_q <= 0;
            ddr_q <= 0;
            remaining <= 0;
            blocks_q <= 0;
            lane_enable <= 0;
            two_beats <= 0;
            stream_index <= 0;
            stream_left <= 0;
            cpl_seen <= 0;
            frame_seen <= 0;
            completed_bytes <= 0;
            pcie_payload_count <= 0;
        end else begin
            if (clear_counts || dma_abort) pcie_payload_count <= 0;
            else if ((tx_take || (rx_take && !frame_bad)) && stream_index[0])
                pcie_payload_count <= pcie_payload_count + 1'b1;
            if (clear_counts) completed_bytes <= 0;
            if (interface_error || frame_error) begin
                cancelled <= 1;
                completed_bytes <= 0;
            end

            case (state)
                IDLE: if (start) begin
                    to_host <= direction;
                    host_q <= host_address[63:5];
                    ddr_q <= ddr_address;
                    remaining <= length;
                    completed_bytes <= 0;
                    cancelled <= 0;
                    state <= SETUP;
                end
                SETUP: begin
                    blocks_q <= blocks;
                    lane_enable <= {end_lane > 3, end_lane > 2, end_lane > 1, !ddr_q[5]};
                    two_beats <= end_lane > 2;
                    stream_index <= ddr_q[5] ? 3'd2 : 3'd0;
                    stream_left <= {blocks, 1'b0};
                    cpl_seen <= 0;
                    frame_seen <= 0;
                    state <= cancel_now ? IDLE : to_host ? DDR_CMD : PCIE_CMD;
                end
                PCIE_CMD: begin
                    if (cancel_now) state <= IDLE;
                    else if (dma_cmd_ready) state <= PCIE_FRAME;
                end
                PCIE_FRAME: begin
                    if (dma_cpl_valid && !dma_cpl_error) cpl_seen <= 1;
                    if (rx_take || tx_take) begin
                        stream_index <= stream_index + 1'b1;
                        if (stream_left != 0) stream_left <= stream_left - 1'b1;
                        if (rx_take ? dma_rx_last : dma_tx_last) frame_seen <= 1;
                    end
                    // DDR loss cannot cancel an accepted PCIe command. Finish
                    // the frame and retire its completion before releasing it.
                    if (dma_abort || cpl_failed) state <= IDLE;
                    else if (pcie_done)
                        state <= cancel_now ? IDLE : to_host ? ADVANCE : DDR_CMD;
                end
                DDR_CMD: begin
                    if (cancel_now) state <= IDLE;
                    else if (ddr_req_ready) state <= DDR_WAIT;
                end
                DDR_WAIT: if (!ddr_online || ddr_rsp_valid)
                    state <= cancel_now ? IDLE : to_host ? PCIE_CMD : ADVANCE;
                ADVANCE: begin
                    if (cancel_now) state <= IDLE;
                    else begin
                        completed_bytes <= completed_bytes + {56'b0, blocks_q, 5'b0};
                        remaining <= remaining - {18'b0, blocks_q};
                        host_q <= host_q + {56'b0, blocks_q};
                        ddr_q <= ddr_q + {23'b0, blocks_q};
                        state <= complete ? IDLE : SETUP;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
