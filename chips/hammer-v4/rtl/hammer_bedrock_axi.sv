`default_nettype none

// The bound V3 memory master issues only aligned single-beat, 64-bit AXI4 transfers.
module hammer_bedrock_axi (
    input wire clk, rst_n,
    input wire [63:0] awaddr, wdata, araddr,
    input wire [7:0] wstrb,
    input wire awvalid, wvalid, wlast, bready, arvalid, rready,
    output wire awready, wready, bvalid, arready, rvalid,
    output wire [1:0] bresp, rresp,
    output reg [63:0] rdata,
    output wire idle, transport_error,

    input wire online, req_ready, rsp_valid,
    input wire [1023:0] rsp_data,
    output wire req_valid, req_write, req_burst,
    output wire [25:0] req_address,
    output reg [511:0] req_writedata,
    output reg [63:0] req_byteenable
);
    localparam [2:0] COLLECT = 0, CHECK = 1, SEND = 2, WAIT_DDR = 3,
        READ_WORD = 4, RESPOND = 5;
    reg [2:0] state;
    reg aw_seen, w_seen, last_q, write_q;
    reg [63:0] addr_q, data_q;
    reg [7:0] strb_q;
    reg [1:0] response_q;
    reg cached;
    reg [24:0] read_tag;
    wire [2:0] lane = addr_q[5:3];
    wire address_ok = addr_q[63:31] == 33'd1 && addr_q[2:0] == 0;
    wire read_hit = cached && read_tag == addr_q[31:7];
    wire idle_without_inputs = state == COLLECT && !aw_seen && !w_seen;

    assign idle = idle_without_inputs && !awvalid && !wvalid && !arvalid;
    assign awready = rst_n && state == COLLECT && !aw_seen;
    assign wready = rst_n && state == COLLECT && !w_seen;
    assign arready = rst_n && idle_without_inputs && !awvalid && !wvalid;
    assign bvalid = rst_n && state == RESPOND && write_q;
    assign rvalid = rst_n && state == RESPOND && !write_q;
    assign bresp = response_q;
    assign rresp = response_q;
    assign transport_error = state == RESPOND && response_q != 0;
    assign req_valid = state == SEND && online;
    assign req_write = write_q;
    // Both beats of an aligned 128-byte pair are always inside external RAM.
    // The mailbox's read output serves sequential AXI words until replaced.
    assign req_burst = !write_q;
    assign req_address = {1'b0, addr_q[30:7], write_q && addr_q[6]};
    always @* begin
        req_writedata = 0;
        req_writedata[{lane, 6'b0} +: 64] = data_q;
        req_byteenable = '1;
        if (write_q) begin
            req_byteenable = 0;
            req_byteenable[{lane, 3'b0} +: 8] = strb_q;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= COLLECT;
            aw_seen <= 0;
            w_seen <= 0;
            last_q <= 0;
            write_q <= 0;
            addr_q <= 0;
            data_q <= 0;
            strb_q <= 0;
            response_q <= 0;
            rdata <= 0;
            cached <= 0;
            read_tag <= 0;
        end else begin
            if (!online) cached <= 0;
            case (state)
                COLLECT: begin
                    if (awvalid && awready) begin
                        addr_q <= awaddr;
                        aw_seen <= 1;
                    end
                    if (wvalid && wready) begin
                        data_q <= wdata;
                        strb_q <= wstrb;
                        last_q <= wlast;
                        w_seen <= 1;
                    end
                    if (aw_seen && w_seen) begin
                        aw_seen <= 0;
                        w_seen <= 0;
                        write_q <= 1;
                        state <= CHECK;
                    end else if (arvalid && arready) begin
                        addr_q <= araddr;
                        write_q <= 0;
                        state <= CHECK;
                    end
                end
                CHECK: begin
                    response_q <= 0;
                    rdata <= 0;
                    if (!address_ok) begin
                        response_q <= 2'b11;
                        state <= RESPOND;
                    end else if (!online || (write_q && !last_q)) begin
                        response_q <= 2'b10;
                        state <= RESPOND;
                    end else if (!write_q && read_hit) state <= READ_WORD;
                    else if (write_q && strb_q == 0) state <= RESPOND;
                    else begin
                        cached <= 0;
                        state <= SEND;
                    end
                end
                SEND: if (!online) begin
                    response_q <= 2'b10;
                    state <= RESPOND;
                end else if (req_ready) state <= WAIT_DDR;
                WAIT_DDR: if (!online) begin
                    response_q <= 2'b10;
                    state <= RESPOND;
                end else if (rsp_valid) begin
                    if (write_q) state <= RESPOND;
                    else begin
                        read_tag <= addr_q[31:7];
                        cached <= 1;
                        state <= READ_WORD;
                    end
                end
                READ_WORD: begin
                    if (online) rdata <= rsp_data[{addr_q[6:3], 6'b0} +: 64];
                    else response_q <= 2'b10;
                    state <= RESPOND;
                end
                RESPOND: if ((bvalid && bready) || (rvalid && rready)) state <= COLLECT;
                default: state <= COLLECT;
            endcase
        end
    end
endmodule

module hammer_bedrock_axil_decerr (
    input wire clk, rst_n,
    input wire awvalid, wvalid, bready, arvalid, rready,
    output wire awready, wready, bvalid, arready, rvalid
);
    reg got_aw, got_w, got_ar;
    assign awready = rst_n && !got_aw;
    assign wready = rst_n && !got_w;
    assign bvalid = rst_n && got_aw && got_w;
    assign arready = rst_n && !got_ar;
    assign rvalid = rst_n && got_ar;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            got_aw <= 0;
            got_w <= 0;
            got_ar <= 0;
        end else begin
            if (awready && awvalid) got_aw <= 1;
            if (wready && wvalid) got_w <= 1;
            if (bvalid && bready) begin
                got_aw <= 0;
                got_w <= 0;
            end
            if (arready && arvalid) got_ar <= 1;
            if (rvalid && rready) got_ar <= 0;
        end
    end
endmodule

`default_nettype wire
