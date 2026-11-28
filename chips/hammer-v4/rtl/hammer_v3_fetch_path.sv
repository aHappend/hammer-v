module hammer_v3_fetch_path #(
    parameter bit ENABLE_C = 1'b0
) (
    input wire clk, rst_n,
    input wire req_valid,
    output wire req_ready,
    input wire [63:0] req_addr,
    input wire [1:0] req_cmd,
    output wire rsp_valid,
    input wire rsp_ready,
    output wire [63:0] rsp_rdata,
    output wire rsp_short,
    output wire [63:0] rsp_fault_addr,
    output wire rsp_error, rsp_page_fault,
    output wire tr_valid,
    input wire tr_ready,
    output wire [63:0] tr_va,
    input wire tr_rsp_valid,
    output wire tr_rsp_ready,
    input wire [55:0] tr_pa,
    input wire tr_page_fault, tr_access_fault,
    output wire cache_valid,
    input wire cache_ready,
    output wire [63:0] cache_addr,
    output wire [1:0] cache_cmd,
    input wire cache_rsp_valid,
    output wire cache_rsp_ready,
    input wire [63:0] cache_rdata,
    input wire cache_error
);
    localparam [2:0] IDLE=0, TRANSLATE=1, TWAIT=2, ISSUE=3, CWAIT=4, RESPONSE=5;
    reg [2:0] state;
    reg [63:0] va_q, cache_addr_q, read_q;
    reg [1:0] cmd_q;
    reg error_q, page_q, split_q, short_q;
    reg [15:0] first_parcel_q;
    wire [15:0] parcel = va_q[1] ? cache_rdata[31:16] : cache_rdata[15:0];
    assign req_ready = rst_n && state == IDLE;
    assign rsp_valid = rst_n && state == RESPONSE;
    assign rsp_rdata = rsp_valid && !error_q && !page_q ? read_q : 64'b0;
    assign rsp_short = rsp_valid && short_q;
    assign rsp_error = rsp_valid && error_q;
    assign rsp_page_fault = rsp_valid && page_q;
    assign rsp_fault_addr = rsp_error || rsp_page_fault ? va_q : 64'b0;
    assign tr_valid = rst_n && state == TRANSLATE;
    assign tr_va = tr_valid ? va_q : 64'b0;
    assign tr_rsp_ready = rst_n && state == TWAIT;
    assign cache_valid = rst_n && state == ISSUE;
    assign cache_addr = cache_valid ? cache_addr_q : 64'b0;
    assign cache_cmd = cache_valid ? cmd_q : 2'b0;
    assign cache_rsp_ready = rst_n && state == CWAIT;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            va_q <= 0;
            cache_addr_q <= 0;
            read_q <= 0;
            cmd_q <= 0;
            error_q <= 0;
            page_q <= 0;
            split_q <= 0;
            short_q <= 0;
            first_parcel_q <= 0;
        end else begin
            case (state)
                IDLE: if (req_valid) begin
                    va_q <= req_addr;
                    cmd_q <= req_cmd;
                    read_q <= 0;
                    error_q <= 0;
                    page_q <= 0;
                    split_q <= 0;
                    short_q <= 0;
                    if (req_cmd[1]) begin
                        cache_addr_q <= req_addr;
                        state <= ISSUE;
                    end else if (req_addr[0] || (!ENABLE_C && req_addr[1])) begin
                        error_q <= 1;
                        state <= RESPONSE;
                    end else state <= TRANSLATE;
                end
                TRANSLATE: if (tr_ready) state <= TWAIT;
                TWAIT: if (tr_rsp_valid) begin
                    cache_addr_q <= {8'b0,tr_pa[55:2],2'b0};
                    error_q <= tr_access_fault;
                    page_q <= tr_page_fault;
                    if (tr_access_fault || tr_page_fault) state <= RESPONSE;
                    else state <= ISSUE;
                end
                ISSUE: if (cache_ready) state <= CWAIT;
                CWAIT: if (cache_rsp_valid) begin
                    error_q <= cache_error;
                    state <= RESPONSE;
                    if (!cache_error) begin
                        if (!ENABLE_C || cmd_q[1]) read_q <= cache_rdata;
                        else if (split_q) read_q <= {32'b0,cache_rdata[15:0],first_parcel_q};
                        else if (parcel[1:0] != 2'b11) begin
                            read_q <= {48'b0,parcel};
                            short_q <= 1'b1;
                        end else if (va_q[1]) begin
                            // Translate the next parcel, not the next physical word.
                            first_parcel_q <= parcel;
                            split_q <= 1'b1;
                            va_q <= va_q + 64'd2;
                            state <= TRANSLATE;
                        end else read_q <= cache_rdata;
                    end
                end
                RESPONSE: if (rsp_ready) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
