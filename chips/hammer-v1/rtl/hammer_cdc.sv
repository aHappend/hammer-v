`default_nettype none

module hammer_reset_sync (
    input wire clk, arst,
    output wire rst_n
);
    (* async_reg = "true", altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] release_q = '0;
    always @(posedge clk or posedge arst) begin
        if (arst) release_q <= 2'b00;
        else release_q <= {release_q[0], 1'b1};
    end
    assign rst_n = release_q[1];
endmodule

// The handshake prevents mixed-port collisions and qualifies the registered read.
module hammer_mailbox_data #(
    parameter integer WIDTH = 1
) (
    input wire wr_clk, wr_en, wr_slot,
    input wire [WIDTH-1:0] wr_data,
    input wire rd_clk, rd_en, rd_slot,
    output reg [WIDTH-1:0] rd_data
);
    (* ramstyle = "M20K, no_rw_check" *) reg [WIDTH-1:0] payload [0:1];
    reg [WIDTH-1:0] read_q;
    always @(posedge wr_clk) begin
        if (wr_en) payload[wr_slot] <= wr_data;
    end
    always @(posedge rd_clk) begin
        if (rd_en) read_q <= payload[rd_slot];
        rd_data <= read_q;
    end
endmodule

// Local resets rendezvous through down/up acknowledgement before slot reuse.
module hammer_mailbox #(
    parameter integer REQUEST_W = 1,
    parameter integer RESPONSE_W = 1
) (
    input wire s_clk, s_rst_n,
    input wire s_cancel,
    output wire s_link_ready,
    input wire s_valid,
    output wire s_ready,
    input wire [REQUEST_W-1:0] s_data,
    output wire s_response_valid,
    output wire [RESPONSE_W-1:0] s_response_data,
    input wire d_clk, d_rst_n,
    input wire d_enable_n,
    output wire d_cancel,
    input wire d_quiescent,
    output wire d_valid,
    input wire d_ready,
    output wire [REQUEST_W-1:0] d_data,
    input wire d_response_valid,
    input wire [RESPONSE_W-1:0] d_response_data
);
    reg request_level, acknowledge_level, cancel_level, source_busy;
    reg response_pending, response_valid_q;
    reg source_online, destination_online, down_acknowledge;
    // Both sides advance after acknowledging a slot, including cancellation.
    // Link-down rendezvous reestablishes slot zero without crossing an address.
    reg s_slot, d_slot;
    (* async_reg = "true", altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
    reg request_meta, request_sync, acknowledge_meta, acknowledge_sync, cancel_meta, cancel_sync;
    (* async_reg = "true", altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
    reg source_online_meta, source_online_sync;
    (* async_reg = "true", altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
    reg destination_online_meta, destination_online_sync, down_meta, down_sync;
    localparam [1:0] S_DOWN = 0, S_UP = 1, S_RUN = 2;
    localparam [1:0] LINK_DOWN = 0, LINK_UP = 1, LINK_RUN = 2;
    reg [1:0] s_state, link_state;
    reg [2:0] destination_sample_valid;
    localparam [1:0] D_IDLE = 0, D_FETCH = 1, D_REQUEST = 2, D_RESPONSE = 3;
    reg [1:0] d_state;

    assign s_link_ready = s_rst_n && s_state == S_RUN &&
        destination_online_sync && !down_sync;
    assign s_ready = s_link_ready && !s_cancel && !source_busy &&
        !acknowledge_sync;
    assign s_response_valid = s_link_ready && !s_cancel && response_valid_q;
    wire cancel_request = cancel_sync && request_sync && !acknowledge_level;
    assign d_cancel = !d_rst_n || !d_enable_n ||
        link_state != LINK_RUN || !source_online_sync || cancel_request;
    assign d_valid = !d_cancel && d_state == D_REQUEST;
    wire request_push = s_valid && s_ready;
    wire request_fetch = !d_cancel && d_state == D_IDLE &&
        request_sync && !acknowledge_level;
    wire response_push = !d_cancel && d_state == D_RESPONSE && d_response_valid;
    wire response_fetch = s_link_ready && source_busy && request_level &&
        acknowledge_sync && !s_cancel && !cancel_level;
    hammer_mailbox_data #(.WIDTH(REQUEST_W)) u_request (
        .wr_clk(s_clk), .wr_en(request_push), .wr_slot(s_slot), .wr_data(s_data),
        .rd_clk(d_clk), .rd_en(request_fetch), .rd_slot(d_slot), .rd_data(d_data)
    );
    hammer_mailbox_data #(.WIDTH(RESPONSE_W)) u_response (
        .wr_clk(d_clk), .wr_en(response_push), .wr_slot(d_slot), .wr_data(d_response_data),
        .rd_clk(s_clk), .rd_en(response_fetch), .rd_slot(s_slot), .rd_data(s_response_data)
    );
    always @(posedge s_clk or negedge s_rst_n) begin
        if (!s_rst_n) begin
            acknowledge_meta <= 0;
            acknowledge_sync <= 0;
            destination_online_meta <= 0;
            destination_online_sync <= 0;
            down_meta <= 0;
            down_sync <= 0;
        end else begin
            acknowledge_meta <= acknowledge_level;
            acknowledge_sync <= acknowledge_meta;
            destination_online_meta <= destination_online;
            destination_online_sync <= destination_online_meta;
            down_meta <= down_acknowledge;
            down_sync <= down_meta;
        end
    end
    always @(posedge d_clk or negedge d_rst_n) begin
        if (!d_rst_n) begin
            request_meta <= 0;
            request_sync <= 0;
            cancel_meta <= 0;
            cancel_sync <= 0;
            source_online_meta <= 0;
            source_online_sync <= 0;
            destination_sample_valid <= 0;
        end else begin
            request_meta <= request_level;
            request_sync <= request_meta;
            cancel_meta <= cancel_level;
            cancel_sync <= cancel_meta;
            source_online_meta <= source_online;
            source_online_sync <= source_online_meta;
            destination_sample_valid <= {destination_sample_valid[1:0], 1'b1};
        end
    end
    always @(posedge s_clk or negedge s_rst_n) begin
        if (!s_rst_n) begin
            request_level <= 0;
            cancel_level <= 0;
            source_online <= 0;
            s_state <= S_DOWN;
            source_busy <= 0;
            s_slot <= 0;
            response_pending <= 0;
            response_valid_q <= 0;
        end else begin
            response_pending <= response_fetch;
            response_valid_q <= response_pending && s_link_ready && !s_cancel;
            case (s_state)
                S_DOWN: begin
                    s_slot <= 0;
                    if (down_sync && !destination_online_sync) begin
                        source_online <= 1;
                        s_state <= S_UP;
                    end
                end
                S_UP: begin
                    if (!down_sync && !destination_online_sync) begin
                        source_online <= 0;
                        s_state <= S_DOWN;
                    end else if (destination_online_sync && !down_sync)
                        s_state <= S_RUN;
                end
                S_RUN: begin
                    if (!s_link_ready) begin
                        source_online <= 0;
                        request_level <= 0;
                        cancel_level <= 0;
                        source_busy <= 0;
                        s_state <= S_DOWN;
                    end else begin
                        if (request_push) begin
                            request_level <= 1;
                            source_busy <= 1;
                        end
                        if (source_busy && request_level && s_cancel) cancel_level <= 1;
                        if (source_busy && request_level && acknowledge_sync) begin
                            request_level <= 0;
                            cancel_level <= 0;
                            s_slot <= !s_slot;
                        end
                        if (source_busy && !request_level && !acknowledge_sync)
                            source_busy <= 0;
                    end
                end
                default: begin
                    source_online <= 0;
                    request_level <= 0;
                    cancel_level <= 0;
                    source_busy <= 0;
                    s_state <= S_DOWN;
                end
            endcase
        end
    end
    always @(posedge d_clk or negedge d_rst_n) begin
        if (!d_rst_n) begin
            destination_online <= 0;
            down_acknowledge <= 0;
            link_state <= LINK_DOWN;
            acknowledge_level <= 0;
            d_state <= D_IDLE;
            d_slot <= 0;
        end else begin
            case (link_state)
                LINK_DOWN: begin
                    d_slot <= 0;
                    if (destination_sample_valid[2] &&
                        !source_online_sync && !request_sync && d_quiescent) begin
                        down_acknowledge <= 1;
                        link_state <= LINK_UP;
                    end
                end
                LINK_UP: if (d_enable_n && source_online_sync) begin
                    down_acknowledge <= 0;
                    destination_online <= 1;
                    link_state <= LINK_RUN;
                end
                LINK_RUN: begin
                    if (!d_enable_n || !source_online_sync) begin
                        destination_online <= 0;
                        down_acknowledge <= 0;
                        acknowledge_level <= 0;
                        d_state <= D_IDLE;
                        link_state <= LINK_DOWN;
                    end else if (cancel_request) begin
                        // Keep the link up so unrelated CPU traffic can wait
                        // for the canceled slot instead of failing.
                        if (d_quiescent) begin
                            acknowledge_level <= 1;
                            d_state <= D_IDLE;
                        end
                    end else begin
                        case (d_state)
                            D_IDLE: begin
                                if (!request_sync) begin
                                    if (acknowledge_level) d_slot <= !d_slot;
                                    acknowledge_level <= 0;
                                end else if (request_fetch) d_state <= D_FETCH;
                            end
                            // The RAM output register loads on this edge.
                            D_FETCH: d_state <= D_REQUEST;
                            D_REQUEST: if (d_ready) d_state <= D_RESPONSE;
                            D_RESPONSE: if (response_push) begin
                                acknowledge_level <= 1;
                                d_state <= D_IDLE;
                            end
                            default: d_state <= D_IDLE;
                        endcase
                    end
                end
                default: begin
                    destination_online <= 0;
                    down_acknowledge <= 0;
                    acknowledge_level <= 0;
                    d_state <= D_IDLE;
                    link_state <= LINK_DOWN;
                end
            endcase
        end
    end
endmodule

// Successive events are separated by a complete mailbox round trip.
// Establish the retained remote phase before counting in a new control epoch.
module hammer_event_counter (
    input wire clk, rst_n, event_toggle,
    output reg [63:0] count
);
    (* async_reg = "true", altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
    reg event_meta, event_sync;
    reg [2:0] baseline_valid;
    reg seen;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            event_meta <= 0;
            event_sync <= 0;
            baseline_valid <= 0;
            seen <= 0;
            count <= 0;
        end else begin
            event_meta <= event_toggle;
            event_sync <= event_meta;
            baseline_valid <= {baseline_valid[1:0], 1'b1};
            seen <= event_sync;
            if (baseline_valid[2] && event_sync != seen)
                count <= count + 1'b1;
        end
    end
endmodule

`default_nettype wire
