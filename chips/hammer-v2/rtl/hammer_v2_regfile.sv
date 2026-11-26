module hammer_v2_regfile (
    input wire clk, rst_n,
    input wire [4:0] rs1, rs2,
    output wire [63:0] rdata1, rdata2,
    input wire we,
    input wire [4:0] rd,
    input wire [63:0] wdata,
    input wire [4:0] dbg_raddr,
    output wire [63:0] dbg_rdata
);
    reg [63:0] regs [1:31];
    genvar entry;
    generate
        for (entry = 1; entry < 32; entry = entry + 1) begin : g_reg
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) regs[entry] <= 64'b0;
                else if (we && rd == 5'(entry)) regs[entry] <= wdata;
            end
        end
    endgenerate
    assign rdata1 = !rst_n || rs1 == 0 ? 64'b0 :
        we && rd == rs1 && rd != 0 ? wdata : regs[rs1];
    assign rdata2 = !rst_n || rs2 == 0 ? 64'b0 :
        we && rd == rs2 && rd != 0 ? wdata : regs[rs2];
    assign dbg_rdata = !rst_n || dbg_raddr == 0 ? 64'b0 : regs[dbg_raddr];
endmodule
