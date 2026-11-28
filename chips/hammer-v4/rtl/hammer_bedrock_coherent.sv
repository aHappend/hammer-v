`default_nettype none

module hammer_bedrock_coherent (
    input wire clk, rst_n,
    input wire req_valid, req_write,
    output wire req_ready,
    input wire [63:0] req_addr,
    input wire [4:0] req_words,
    input wire [1023:0] req_wdata,
    output wire rsp_valid, rsp_error,
    output reg [1023:0] rsp_rdata,

    output wire [63:0] axi_addr,
    output wire [7:0] axi_len,
    output wire axi_awvalid, axi_wvalid, axi_wlast, axi_bready, axi_arvalid, axi_rready,
    output wire [63:0] axi_wdata,
    input wire axi_awready, axi_wready, axi_bvalid, axi_arready, axi_rvalid, axi_rlast,
    input wire [1:0] axi_bresp, axi_rresp,
    input wire [63:0] axi_rdata
);
    localparam [2:0] IDLE = 0, AW = 1, W = 2, B = 3, AR = 4, R = 5, DONE = 6;
    reg [2:0] state;
    reg [63:0] addr_q;
    reg [3:0] last_word, word_index;
    reg [1023:0] write_q;
    reg error_q;
    wire final_word = word_index == last_word;

    assign req_ready = rst_n && state == IDLE;
    assign rsp_valid = rst_n && state == DONE;
    assign rsp_error = error_q;
    assign axi_addr = addr_q;
    assign axi_len = {4'b0, last_word};
    assign axi_awvalid = state == AW;
    assign axi_arvalid = state == AR;
    assign axi_wvalid = state == W;
    assign axi_wlast = final_word;
    assign axi_wdata = write_q[{word_index, 6'b0} +: 64];
    assign axi_bready = state == B;
    assign axi_rready = state == R;

    always @(posedge clk) begin
        if (req_ready && req_valid && req_write) write_q <= req_wdata;
        if (axi_rvalid && axi_rready) rsp_rdata[{word_index, 6'b0} +: 64] <= axi_rdata;
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            addr_q <= 0;
            last_word <= 0;
            word_index <= 0;
            error_q <= 0;
        end else case (state)
            IDLE: if (req_valid) begin
                addr_q <= req_addr;
                last_word <= req_words[3:0] - 1'b1;
                word_index <= 0;
                error_q <= 0;
                state <= req_write ? AW : AR;
            end
            AW: if (axi_awready) state <= W;
            W: if (axi_wready) begin
                if (final_word) state <= B;
                else word_index <= word_index + 1'b1;
            end
            B: if (axi_bvalid) begin
                error_q <= axi_bresp != 0;
                state <= DONE;
            end
            AR: if (axi_arready) state <= R;
            R: if (axi_rvalid) begin
                error_q <= error_q || axi_rresp != 0 || axi_rlast != final_word;
                if (axi_rlast) state <= DONE;
                else if (!final_word) word_index <= word_index + 1'b1;
            end
            DONE: state <= IDLE;
            default: state <= IDLE;
        endcase
    end
endmodule

`default_nettype wire
