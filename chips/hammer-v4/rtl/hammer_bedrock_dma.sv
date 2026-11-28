`default_nettype none

module hammer_bedrock_dma (
    input wire clk, rst_n, clear_counts,
    input wire start, direction,
    input wire [63:0] host_address,
    input wire [30:5] ddr_address,
    input wire [25:5] length,
    output wire busy, complete, interface_error, frame_error,
    output reg draining,
    output reg [63:0] completed_bytes, pcie_payload_count,

    input wire ddr_online,
    output wire mem_req_valid, mem_req_write,
    input wire mem_req_ready,
    output wire [63:0] mem_req_addr,
    output wire [4:0] mem_req_words,
    output wire [1023:0] mem_req_wdata,
    input wire mem_rsp_valid, mem_rsp_error,
    input wire [1023:0] mem_rsp_rdata,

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
        PCIE_FRAME = 3, MEM_CMD = 4, MEM_WAIT = 5, ADVANCE = 6;
    reg [2:0] state;
    reg to_host, cancelled;
    reg [63:5] host_q;
    reg [30:5] ddr_q;
    reg [25:5] remaining;
    reg [2:0] blocks_q;
    reg [1023:0] payload;
    reg [2:0] stream_index;
    reg [3:0] stream_left;
    reg cpl_seen, frame_seen;

    wire [7:0] host_page_room = 8'd128 - {1'b0, host_q[11:5]};
    wire [7:0] ddr_page_room = 8'd128 - {1'b0, ddr_q[11:5]};
    wire [7:0] page_room = host_page_room < ddr_page_room ? host_page_room : ddr_page_room;
    wire [2:0] chunk_room = page_room < 4 ? page_room[2:0] : 3'd4;
    wire [2:0] blocks = remaining < {18'b0, chunk_room} ? remaining[7:5] : chunk_room;

    assign busy = state != IDLE;
    assign dma_cmd_valid = state == PCIE_CMD && !dma_abort;
    assign dma_cmd_write = to_host;
    assign dma_cmd_addr = {host_q, 5'b0};
    assign dma_cmd_bytes = {18'b0, blocks_q, 5'b0};
    // Error completions can coincide with abort and must still release shell credit.
    assign dma_cpl_ready = 1'b1;
    wire cpl_failed = state == PCIE_FRAME && dma_cpl_valid && dma_cpl_error;
    wire frame_active = state == PCIE_FRAME && !frame_seen && !dma_abort && !cpl_failed;
    assign dma_tx_valid = frame_active && to_host;
    assign dma_tx_last = stream_left == 1;
    assign dma_tx_data = payload[{stream_index, 7'b0} +: 128];
    assign dma_tx_keep = 16'hffff;
    assign dma_rx_ready = !to_host && (frame_active || (draining && !dma_abort));
    wire rx_take = frame_active && !to_host && dma_rx_valid;
    wire tx_take = dma_tx_ready && dma_tx_valid;
    wire frame_bad = rx_take && (stream_left == 0 || dma_rx_keep != 16'hffff ||
        dma_rx_last != (stream_left == 1));
    wire frame_end = (rx_take && dma_rx_last) || (tx_take && dma_tx_last);
    wire pcie_done = (cpl_seen || (dma_cpl_valid && !dma_cpl_error)) && (frame_seen || frame_end);
    wire mem_failed = state == MEM_WAIT && mem_rsp_valid && mem_rsp_error;
    wire link_failed = !ddr_online || dma_abort || cpl_failed || mem_failed;
    wire cancel_now = cancelled || link_failed || frame_bad;
    assign interface_error = busy && !cancelled && link_failed;
    assign frame_error = busy && !cancelled && !link_failed && frame_bad;
    assign complete = state == ADVANCE && !cancel_now && remaining == {18'b0, blocks_q};

    // One coherent burst per chunk, rather than one stop/flush/resume per word.
    assign mem_req_valid = state == MEM_CMD && !cancel_now;
    assign mem_req_write = !to_host;
    assign mem_req_addr = {32'b0, 1'b1, ddr_q, 5'b0};
    assign mem_req_words = {blocks_q, 2'b0};
    assign mem_req_wdata = payload;

    always @(posedge clk) begin
        if (state == MEM_WAIT && mem_rsp_valid && to_host && !cancel_now)
            payload <= mem_rsp_rdata;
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
            stream_index <= 0;
            stream_left <= 0;
            cpl_seen <= 0;
            frame_seen <= 0;
            draining <= 0;
            completed_bytes <= 0;
            pcie_payload_count <= 0;
        end else begin
            // After abort/error, shell readiness proves the old command credit (and
            // for a read, its RX-frame credit) was retired or cleared by shell reset.
            if (draining && !dma_abort && dma_cmd_ready && !dma_cpl_valid &&
                (to_host || !dma_rx_valid)) draining <= 0;
            if (clear_counts || dma_abort) pcie_payload_count <= 0;
            else if ((tx_take || rx_take) && !cancel_now && stream_index[0])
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
                    stream_index <= 0;
                    stream_left <= {blocks, 1'b0};
                    cpl_seen <= 0;
                    frame_seen <= 0;
                    state <= cancel_now ? IDLE : to_host ? MEM_CMD : PCIE_CMD;
                end
                PCIE_CMD: begin
                    if (dma_abort) state <= IDLE;
                    else if (dma_cmd_ready) state <= PCIE_FRAME;
                end
                PCIE_FRAME: begin
                    if (dma_cpl_valid && !dma_cpl_error) cpl_seen <= 1;
                    if ((rx_take || tx_take) && stream_left != 0) begin
                        stream_index <= stream_index + 1'b1;
                        stream_left <= stream_left - 1'b1;
                    end
                    if (frame_end) frame_seen <= 1;
                    if (dma_abort || cpl_failed) begin
                        draining <= 1;
                        state <= IDLE;
                    end
                    else if (pcie_done)
                        state <= cancel_now ? IDLE : to_host ? ADVANCE : MEM_CMD;
                end
                MEM_CMD: begin
                    if (cancel_now) state <= IDLE;
                    else if (mem_req_ready) state <= MEM_WAIT;
                end
                MEM_WAIT: if (mem_rsp_valid)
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
