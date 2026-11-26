module hammer_v1_dmem #(
    parameter integer WORDS = 8192
) (
    input wire clk, rst_n,
    input wire d_req, d_write,
    input wire [63:0] d_addr, d_wdata,
    input wire [7:0] d_wstrb,
    output wire [63:0] d_rdata,
    input wire h_req, h_write,
    input wire [31:0] h_addr,
    input wire [63:0] h_wdata,
    input wire [7:0] h_wstrb,
    output wire [63:0] h_rdata
);
    localparam integer N = WORDS >= 1 && WORDS <= 8192 ? WORDS : 1;
    localparam integer IW = N <= 1 ? 1 : $clog2(N);
    reg [63:0] read_q;
    // Quartus 17.1 loses ramstyle on generate-scope declarations.
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte0 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte1 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte2 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte3 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte4 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte5 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte6 [0:N-1];
    (* ramstyle = "M20K", nomem2reg *) reg [7:0] mem_byte7 [0:N-1];
    reg [63:0] dq, hq;
    reg read_host_q;
    reg d_valid, h_valid;
    wire [IW-1:0] di = N == 1 ? {IW{1'b0}} : d_addr[IW+2:3];
    wire [IW-1:0] hi = N == 1 ? {IW{1'b0}} : h_addr[IW+2:3];
    wire [IW-1:0] write_index = h_req ? hi : di;
    wire [63:0] write_data = h_req ? h_wdata : d_wdata;
    wire [7:0] write_strobe = h_req ? h_wstrb : d_wstrb;
    wire write_enable = rst_n && (h_req ? h_write : (d_req && d_write));
    wire read_enable = rst_n && (h_req || d_req);
    // Each byte bank has one full-width writer and one registered read port.
    always @(posedge clk) begin
        if (write_enable && write_strobe[0])
            mem_byte0[write_index] <= write_data[7:0];
        if (write_enable && write_strobe[1])
            mem_byte1[write_index] <= write_data[15:8];
        if (write_enable && write_strobe[2])
            mem_byte2[write_index] <= write_data[23:16];
        if (write_enable && write_strobe[3])
            mem_byte3[write_index] <= write_data[31:24];
        if (write_enable && write_strobe[4])
            mem_byte4[write_index] <= write_data[39:32];
        if (write_enable && write_strobe[5])
            mem_byte5[write_index] <= write_data[47:40];
        if (write_enable && write_strobe[6])
            mem_byte6[write_index] <= write_data[55:48];
        if (write_enable && write_strobe[7])
            mem_byte7[write_index] <= write_data[63:56];
        if (read_enable) begin
            read_q[7:0] <= mem_byte0[write_index];
            read_q[15:8] <= mem_byte1[write_index];
            read_q[23:16] <= mem_byte2[write_index];
            read_q[31:24] <= mem_byte3[write_index];
            read_q[39:32] <= mem_byte4[write_index];
            read_q[47:40] <= mem_byte5[write_index];
            read_q[55:48] <= mem_byte6[write_index];
            read_q[63:56] <= mem_byte7[write_index];
        end
    end
    // Save the previous owner's response before reusing the RAM read register.
    always @(posedge clk) begin
        if (read_enable) begin
            if (read_host_q) hq <= read_q;
            else dq <= read_q;
            read_host_q <= h_req;
        end
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_valid <= 1'b0;
            h_valid <= 1'b0;
        end else begin
            if (d_req) d_valid <= 1'b1;
            if (h_req) h_valid <= 1'b1;
        end
    end
    assign d_rdata = rst_n && d_valid ?
                     (read_host_q ? dq : read_q) : 64'b0;
    assign h_rdata = rst_n && h_valid ?
                     (read_host_q ? read_q : hq) : 64'b0;
endmodule
