`default_nettype none

module hammer_ddr_endpoint (
    input wire clk, rst_n, cancel,
    output wire quiescent,
    input wire request_valid,
    output wire request_ready,
    input wire [601:0] request_data,
    output reg response_valid,
    output reg [511:0] response_data,
    output reg read_toggle = 0, write_toggle = 0,
    input wire ready,
    output wire read, write,
    output wire [25:0] address,
    output wire [511:0] writedata,
    output wire [63:0] byteenable,
    output wire [6:0] burstcount,
    input wire [511:0] readdata,
    input wire readdatavalid
);
    typedef enum logic [1:0] {IDLE, ISSUE, READ_PENDING} state_t;
    state_t state;
    reg write_q;
    reg [24:0] address_q;
    reg [511:0] data_q;
    reg [63:0] be_q;
    reg discard_read;

    assign quiescent = state == IDLE && !response_valid;
    assign request_ready = rst_n && !cancel && quiescent;
    wire issuing = rst_n && !cancel && state == ISSUE;
    assign read = issuing && !write_q;
    assign write = issuing && write_q;
    assign address = issuing ? {1'b0, address_q} : 26'd0;
    assign writedata = issuing ? data_q : 512'd0;
    assign byteenable = issuing ? be_q : 64'd0;
    assign burstcount = issuing ? 7'd1 : 7'd0;

    // Neither control nor DDR reset changes the retained event phase.
    always @(posedge clk) begin
        if (read && ready) read_toggle <= !read_toggle;
        if (write && ready) write_toggle <= !write_toggle;
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            write_q <= 0;
            address_q <= 0;
            data_q <= 0;
            be_q <= 0;
            discard_read <= 0;
            response_valid <= 0;
            response_data <= 0;
        end else begin
            response_valid <= 0;
            case (state)
                IDLE: if (request_valid && request_ready) begin
                    {write_q, address_q, data_q, be_q} <= request_data;
                    state <= ISSUE;
                end
                ISSUE: if (cancel) state <= IDLE;
                       else if (ready) begin
                           if (write_q || readdatavalid) begin
                               response_valid <= 1;
                               response_data <= write_q ? 512'd0 : readdata;
                               state <= IDLE;
                           end else begin
                               discard_read <= 0;
                               state <= READ_PENDING;
                           end
                       end
                // Control reset or DMA cancellation does not reset the EMIF.
                // An accepted read still owns the endpoint until data returns.
                READ_PENDING: begin
                    if (cancel) discard_read <= 1;
                    if (readdatavalid) begin
                        response_valid <= !cancel && !discard_read;
                        response_data <= readdata;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
