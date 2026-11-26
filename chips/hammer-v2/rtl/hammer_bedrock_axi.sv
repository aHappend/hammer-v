`default_nettype none

module hammer_bedrock_axi #(
    parameter integer HAS_TRANSPORT_STATUS = 0
) (
    input wire clk, rst_n,
    input wire [63:0] aperture_base,
    input wire [31:0] awaddr,
    input wire awvalid,
    output wire awready,
    input wire [63:0] wdata,
    input wire [7:0] wstrb,
    input wire wvalid,
    output wire wready,
    output reg [1:0] bresp,
    output reg bvalid,
    input wire bready,
    input wire [31:0] araddr,
    input wire arvalid,
    output wire arready,
    output reg [63:0] rdata,
    output reg [1:0] rresp,
    output reg rvalid,
    input wire rready,
    output wire req_valid,
    input wire req_ready,
    output reg [602:0] req_data,
    input wire rsp_valid,
    input wire [511:0] rsp_data,
    input wire transport_available, transport_abort,
    output wire idle,
    output reg error_event
);
    localparam IDLE = 0, ISSUE = 1, WAIT_RESPONSE = 2, RESPONSE = 3;
    reg [1:0] state;
    reg aw_full, w_full, ar_full, write_q;
    reg [31:0] aw_q, ar_q;
    reg [63:0] aw_base_q, ar_base_q, w_q;
    reg [7:0] strb_q;
    reg [2:0] lane_q;
    wire select_write = aw_full && w_full;
    wire [31:0] selected_address = select_write ? aw_q : ar_q;
    wire [63:0] selected_base = select_write ? aw_base_q : ar_base_q;
    wire [31:0] physical_address = {1'b0, selected_base[30:0]} +
        {16'b0, selected_address[15:0]};
    wire address_ok = selected_address[31:16] == 16'h4000 &&
        selected_address[2:0] == 0 && selected_base[5:0] == 0 &&
        selected_base[63:31] == 0 && physical_address <= 32'h7fff_fff8;
    wire [511:0] lane_data = {448'b0, w_q} << {physical_address[5:3], 6'b0};
    wire [63:0] lane_mask = {56'b0, strb_q} << {physical_address[5:3], 3'b0};
    wire link_available = HAS_TRANSPORT_STATUS == 0 || transport_available;
    wire link_failed = HAS_TRANSPORT_STATUS != 0 && transport_abort;
    assign awready = rst_n && state == IDLE && !aw_full;
    assign wready = rst_n && state == IDLE && !w_full;
    assign arready = rst_n && state == IDLE && !ar_full;
    assign idle = state == IDLE && !aw_full && !w_full && !ar_full &&
        !awvalid && !wvalid && !arvalid;
    assign req_valid = rst_n && state == ISSUE && link_available;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            aw_full <= 0;
            w_full <= 0;
            ar_full <= 0;
            aw_q <= 0;
            ar_q <= 0;
            aw_base_q <= 0;
            ar_base_q <= 0;
            w_q <= 0;
            strb_q <= 0;
            lane_q <= 0;
            write_q <= 0;
            req_data <= 0;
            bresp <= 0;
            bvalid <= 0;
            rdata <= 0;
            rresp <= 0;
            rvalid <= 0;
            error_event <= 0;
        end else begin
            error_event <= 0;
            if (awvalid && awready) begin
                aw_full <= 1;
                aw_q <= awaddr;
                aw_base_q <= aperture_base;
            end
            if (wvalid && wready) begin
                w_full <= 1;
                w_q <= wdata;
                strb_q <= wstrb;
            end
            if (arvalid && arready) begin
                ar_full <= 1;
                ar_q <= araddr;
                ar_base_q <= aperture_base;
            end
            if (state == IDLE && (select_write || ar_full)) begin
                write_q <= select_write;
                lane_q <= physical_address[5:3];
                if (select_write) begin
                    aw_full <= 0;
                    w_full <= 0;
                end else ar_full <= 0;
                if (address_ok) begin
                    req_data <= {select_write, 1'b0, physical_address[30:6],
                        lane_data, select_write ? lane_mask : 64'hffff_ffff_ffff_ffff};
                    state <= ISSUE;
                end else begin
                    error_event <= 1;
                    if (select_write) begin
                        bvalid <= 1;
                        bresp <= 2'b10;
                    end else begin
                        rvalid <= 1;
                        rresp <= 2'b10;
                        rdata <= 0;
                    end
                    state <= RESPONSE;
                end
            end
            if (req_valid && req_ready) state <= WAIT_RESPONSE;
            if (state == WAIT_RESPONSE && rsp_valid) begin
                if (write_q) begin
                    bresp <= 0;
                    bvalid <= 1;
                end else begin
                    rdata <= rsp_data[{lane_q, 6'b0} +: 64];
                    rresp <= 0;
                    rvalid <= 1;
                end
                state <= RESPONSE;
            end
            if ((state == ISSUE && !link_available) ||
                (state == WAIT_RESPONSE && (link_failed || !link_available))) begin
                error_event <= 1;
                if (write_q) begin
                    bresp <= 2'b10;
                    bvalid <= 1;
                end else begin
                    rdata <= 0;
                    rresp <= 2'b10;
                    rvalid <= 1;
                end
                state <= RESPONSE;
            end
            if (bvalid && bready) begin
                bvalid <= 0;
                bresp <= 0;
                state <= IDLE;
            end
            if (rvalid && rready) begin
                rvalid <= 0;
                rresp <= 0;
                rdata <= 0;
                state <= IDLE;
            end
        end
    end
endmodule

`default_nettype wire
