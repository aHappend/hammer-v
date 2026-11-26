module hammer_v1_imem #(
    parameter integer WORDS = 16384
) (
    input wire clk, rst_n,
    input wire i_req,
    input wire [63:0] i_addr,
    output wire [31:0] i_data,
    output wire i_error,
    input wire h_req, h_write,
    input wire [31:0] h_addr,
    input wire [63:0] h_wdata,
    input wire [7:0] h_wstrb,
    output wire [63:0] h_rdata
);
    localparam integer N = WORDS >= 1 && WORDS <= 16384 ? WORDS : 1;
    localparam integer IW = N <= 1 ? 1 : $clog2(N);
    localparam [63:0] LIMIT = N * 64'd4;
    reg [31:0] read_q;
    // Quartus 17.1 loses ramstyle on generate-scope declarations.
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte0 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte1 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte2 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte3 [0:N-1];
    reg [31:0] iq, hq;
    reg read_host_q;
    reg error_q, i_valid, h_valid;
    wire i_bad = i_addr[1:0] != 0 || i_addr >= LIMIT;
    wire [IW-1:0] ii = N == 1 ? {IW{1'b0}} : i_addr[IW+1:2];
    wire [IW-1:0] hi = N == 1 ? {IW{1'b0}} : h_addr[IW+1:2];
    wire read_enable = rst_n && (h_req || (i_req && !i_bad));
    wire [IW-1:0] read_index = h_req ? hi : ii;
    wire write_enable = rst_n && h_req && h_write;
    // Full-byte writes avoid partial-word RAM recognition in Quartus 17.1.
    always @(posedge clk) begin
        if (write_enable && h_wstrb[0])
            mem_byte0[hi] <= h_wdata[7:0];
        if (write_enable && h_wstrb[1])
            mem_byte1[hi] <= h_wdata[15:8];
        if (write_enable && h_wstrb[2])
            mem_byte2[hi] <= h_wdata[23:16];
        if (write_enable && h_wstrb[3])
            mem_byte3[hi] <= h_wdata[31:24];
        if (read_enable) begin
            read_q[7:0] <= mem_byte0[read_index];
            read_q[15:8] <= mem_byte1[read_index];
            read_q[23:16] <= mem_byte2[read_index];
            read_q[31:24] <= mem_byte3[read_index];
        end
    end
    // Save the previous owner's response before reusing the RAM read register.
    always @(posedge clk) begin
        if (read_enable) begin
            if (read_host_q) hq <= read_q;
            else iq <= read_q;
            read_host_q <= h_req;
        end
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            error_q <= 1'b0;
            i_valid <= 1'b0;
            h_valid <= 1'b0;
        end else begin
            if (i_req) begin
                error_q <= i_bad;
                i_valid <= 1'b1;
            end
            if (h_req) h_valid <= 1'b1;
        end
    end
    assign i_data = rst_n && i_valid && !error_q ?
                    (read_host_q ? iq : read_q) : 32'b0;
    assign i_error = rst_n && i_valid && error_q;
    assign h_rdata = rst_n && h_valid ?
                     {32'b0, (read_host_q ? read_q : hq)} : 64'b0;
endmodule
