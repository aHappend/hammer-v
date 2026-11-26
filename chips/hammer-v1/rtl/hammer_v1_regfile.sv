module hammer_v1_regfile (
    input wire clk, rst_n,
    input wire [4:0] rs1, rs2,
    output wire [63:0] rdata1, rdata2,
    input wire we,
    input wire [4:0] rd,
    input wire [63:0] wdata,
    input wire [4:0] dbg_raddr,
    output wire [63:0] dbg_rdata
);
    wire [63:0] regs [0:31];
    assign regs[0] = 64'b0;

    genvar entry;
    generate
        for (entry = 1; entry < 32; entry = entry + 1) begin : g_reg
            reg [63:0] value;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) value <= 64'b0;
                else if (we && rd == entry[4:0]) value <= wdata;
            end
            assign regs[entry] = value;
        end
    endgenerate
    assign rdata1 = !rst_n || rs1 == 0 ? 64'b0 :
                    we && rd == rs1 && rd != 0 ? wdata : regs[rs1];
    assign rdata2 = !rst_n || rs2 == 0 ? 64'b0 :
                    we && rd == rs2 && rd != 0 ? wdata : regs[rs2];
    assign dbg_rdata = !rst_n || dbg_raddr == 0 ? 64'b0 : regs[dbg_raddr];
endmodule
