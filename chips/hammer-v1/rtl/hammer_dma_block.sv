`default_nettype none

module hammer_dma_block (
    input wire clk, rst_n, cancel,
    input wire block_valid, block_write,
    output wire block_ready, transport_unavailable,
    input wire [63:0] block_addr,
    input wire [255:0] block_wdata,
    output reg block_done, block_error,
    output reg [255:0] block_rdata,
    output wire rx_block, tx_block,

    output wire dma_cmd_valid,
    output reg dma_cmd_write,
    input wire dma_cmd_ready,
    output reg [63:0] dma_cmd_addr,
    output wire [25:0] dma_cmd_bytes,
    input wire dma_cpl_valid, dma_cpl_error, dma_abort,
    output wire dma_cpl_ready,
    output wire dma_tx_valid, dma_tx_last,
    input wire dma_tx_ready,
    output wire [127:0] dma_tx_data,
    output wire [15:0] dma_tx_keep,
    input wire dma_rx_valid, dma_rx_last,
    output wire dma_rx_ready,
    input wire [127:0] dma_rx_data,
    input wire [15:0] dma_rx_keep
);
    typedef enum logic [1:0] {IDLE, COMMAND, TRANSFER} state_t;
    state_t state;
    reg [255:0] tx_payload;
    reg upper, frame_done, completion_seen, bad_frame, canceled;
    reg native_credit = 0;
    reg healthy_seen, abort_seen;
    wire active = rst_n && !dma_abort && state == TRANSFER;
    wire rx_take = dma_rx_ready && dma_rx_valid;
    wire tx_take = dma_tx_ready && dma_tx_valid;
    wire rx_bad = rx_take && (dma_rx_keep != 16'hffff || dma_rx_last != upper);
    wire rx_end = rx_take && dma_rx_last;
    wire tx_end = tx_take && dma_tx_last;
    wire cpl_ok = dma_cpl_valid && !dma_cpl_error;
    wire cpl_failed = dma_cpl_valid && dma_cpl_error;
    wire settled = (frame_done || rx_end || tx_end) && (completion_seen || cpl_ok);

    assign transport_unavailable = dma_abort || (state == IDLE && native_credit);
    assign block_ready = rst_n && !transport_unavailable && state == IDLE;
    assign dma_cmd_valid = rst_n && !dma_abort && !cancel && state == COMMAND;
    assign dma_cmd_bytes = 26'd32;
    // The CDC can deliver an error completion while abort is asserted.
    assign dma_cpl_ready = 1'b1;
    assign dma_tx_valid = active && dma_cmd_write && !frame_done;
    assign dma_tx_last = upper;
    assign dma_tx_keep = 16'hffff;
    assign dma_tx_data = upper ? tx_payload[255:128] : tx_payload[127:0];
    assign dma_rx_ready = active && !dma_cmd_write && !frame_done;

    // Count native-sized blocks, not individual 128-bit Role beats. A
    // successful TX completion is the scaffold's evidence of native consumption.
    assign rx_block = rx_end && !bad_frame && !rx_bad;
    assign tx_block = active && dma_cmd_write && settled && !cpl_failed;

    // Role reset flushes the scaffold but does not prove the native owner
    // retired. Keep an unretired command quarantined until a PCIe-only
    // recovery (an abort and release after this Role epoch was online).
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            healthy_seen <= 0;
            abort_seen <= 0;
        end else begin
            if (!dma_abort) healthy_seen <= 1;
            abort_seen <= healthy_seen && dma_abort;
        end
    end
    always @(posedge clk) begin
        if ((rst_n && abort_seen && !dma_abort) || (active && settled && !cpl_failed))
            native_credit <= 0;
        if (dma_cmd_valid && dma_cmd_ready) native_credit <= 1;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            dma_cmd_write <= 0;
            dma_cmd_addr <= 0;
            tx_payload <= 0;
            block_rdata <= 0;
            block_done <= 0;
            block_error <= 0;
            upper <= 0;
            frame_done <= 0;
            completion_seen <= 0;
            bad_frame <= 0;
            canceled <= 0;
        end else begin
            block_done <= 0;
            block_error <= 0;
            case (state)
                IDLE: if (block_valid && block_ready) begin
                    dma_cmd_write <= block_write;
                    dma_cmd_addr <= block_addr;
                    tx_payload <= block_wdata;
                    upper <= 0;
                    frame_done <= 0;
                    completion_seen <= 0;
                    bad_frame <= 0;
                    canceled <= 0;
                    state <= COMMAND;
                end
                COMMAND: begin
                    if (dma_abort || cancel) state <= IDLE;
                    else if (dma_cmd_ready) state <= TRANSFER;
                end
                TRANSFER: begin
                    // A DDR-only abort must discard results but finish any
                    // PCIe frame already owned by the scaffold.
                    if (cancel) canceled <= 1;
                    if (dma_abort) state <= IDLE;
                    else begin
                        if (rx_take) begin
                            if (upper) block_rdata[255:128] <= dma_rx_data;
                            else block_rdata[127:0] <= dma_rx_data;
                        end
                        if (rx_take || tx_take) upper <= 1;
                        if (rx_bad) bad_frame <= 1;
                        if (rx_end || tx_end) frame_done <= 1;
                        if (cpl_ok) completion_seen <= 1;
                        if (cpl_failed || settled) begin
                            state <= IDLE;
                            block_done <= !cancel && !canceled;
                            block_error <= cpl_failed || bad_frame || rx_bad;
                        end
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
