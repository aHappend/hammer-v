module hammer_v3_rvc_decode (
    input wire [15:0] parcel,
    output reg [31:0] insn
);
    localparam [31:0] NOP = 32'h00000013;
    wire [4:0] rd = parcel[11:7];
    wire [4:0] rs2 = parcel[6:2];
    wire [4:0] compact_rs1 = {2'b01,parcel[9:7]};
    wire [4:0] compact_rs2 = {2'b01,parcel[4:2]};
    wire [5:0] shamt = {parcel[12],parcel[6:2]};
    wire [11:0] imm = {{6{parcel[12]}},shamt};
    wire [11:0] addi4spn = {2'b0,parcel[10:7],parcel[12:11],parcel[5],parcel[6],2'b0};
    wire [11:0] addi16sp = {{3{parcel[12]}},parcel[4:3],parcel[5],parcel[2],parcel[6],4'b0};
    wire [11:0] word_off = {5'b0,parcel[5],parcel[12:10],parcel[6],2'b0};
    wire [11:0] double_off = {4'b0,parcel[6:5],parcel[12:10],3'b0};
    wire [11:0] lwsp_off = {4'b0,parcel[3:2],parcel[12],parcel[6:4],2'b0};
    wire [11:0] ldsp_off = {3'b0,parcel[4:2],parcel[12],parcel[6:5],3'b0};
    wire [11:0] swsp_off = {4'b0,parcel[8:7],parcel[12:9],2'b0};
    wire [11:0] sdsp_off = {3'b0,parcel[9:7],parcel[12:10],3'b0};
    wire [12:0] bimm = {{5{parcel[12]}},parcel[6:5],parcel[2],
        parcel[11:10],parcel[4:3],1'b0};
    wire [20:0] jimm = {{10{parcel[12]}},parcel[8],parcel[10:9],
        parcel[6],parcel[7],parcel[2],parcel[11],parcel[5:3],1'b0};

    function automatic [31:0] i_type (
        input [6:0] opcode, input [2:0] funct3,
        input [4:0] dest, src, input [11:0] offset
    );
        i_type = {offset,src,funct3,dest,opcode};
    endfunction

    function automatic [31:0] s_type (
        input [2:0] funct3, input [4:0] base, src, input [11:0] offset
    );
        s_type = {offset[11:5],src,base,funct3,offset[4:0],7'h23};
    endfunction

    always @* begin
        // Reserved and unsupported encodings expand to an illegal base opcode.
        insn = 32'b0;
        case ({parcel[1:0],parcel[15:13]})
            5'b00_000: if (addi4spn != 0)
                insn = i_type(7'h13,3'd0,compact_rs2,5'd2,addi4spn);
            5'b00_010: insn = i_type(7'h03,3'd2,compact_rs2,compact_rs1,word_off);
            5'b00_011: insn = i_type(7'h03,3'd3,compact_rs2,compact_rs1,double_off);
            5'b00_110: insn = s_type(3'd2,compact_rs1,compact_rs2,word_off);
            5'b00_111: insn = s_type(3'd3,compact_rs1,compact_rs2,double_off);

            5'b01_000: insn = rd == 0 || imm == 0 ? NOP : i_type(7'h13,3'd0,rd,rd,imm);
            5'b01_001: if (rd != 0) insn = i_type(7'h1b,3'd0,rd,rd,imm);
            5'b01_010: insn = rd == 0 ? NOP : i_type(7'h13,3'd0,rd,5'd0,imm);
            5'b01_011: if (rd == 2) begin
                if (addi16sp != 0) insn = i_type(7'h13,3'd0,5'd2,5'd2,addi16sp);
            end else if (imm != 0)
                insn = rd == 0 ? NOP : {{14{parcel[12]}},shamt,rd,7'h37};
            5'b01_100: begin
                case (parcel[11:10])
                    2'b00,2'b01: insn = shamt == 0 ? NOP :
                        i_type(7'h13,3'd5,compact_rs1,compact_rs1,
                               {1'b0,parcel[10],4'b0,shamt});
                    2'b10: insn = i_type(7'h13,3'd7,compact_rs1,compact_rs1,imm);
                    2'b11: case ({parcel[12],parcel[6:5]})
                        3'b000: insn = {7'h20,compact_rs2,compact_rs1,3'd0,compact_rs1,7'h33};
                        3'b001: insn = {7'h00,compact_rs2,compact_rs1,3'd4,compact_rs1,7'h33};
                        3'b010: insn = {7'h00,compact_rs2,compact_rs1,3'd6,compact_rs1,7'h33};
                        3'b011: insn = {7'h00,compact_rs2,compact_rs1,3'd7,compact_rs1,7'h33};
                        3'b100: insn = {7'h20,compact_rs2,compact_rs1,3'd0,compact_rs1,7'h3b};
                        3'b101: insn = {7'h00,compact_rs2,compact_rs1,3'd0,compact_rs1,7'h3b};
                        default: begin end
                    endcase
                    default: begin end
                endcase
            end
            5'b01_101: insn = {jimm[20],jimm[10:1],jimm[11],jimm[19:12],5'd0,7'h6f};
            5'b01_110,5'b01_111: insn = {bimm[12],bimm[10:5],5'd0,compact_rs1,
                2'b0,parcel[13],bimm[4:1],bimm[11],7'h63};

            5'b10_000: insn = rd == 0 || shamt == 0 ? NOP :
                i_type(7'h13,3'd1,rd,rd,{6'b0,shamt});
            5'b10_010: if (rd != 0) insn = i_type(7'h03,3'd2,rd,5'd2,lwsp_off);
            5'b10_011: if (rd != 0) insn = i_type(7'h03,3'd3,rd,5'd2,ldsp_off);
            5'b10_100: if (rs2 != 0)
                insn = rd == 0 ? NOP :
                    {7'b0,rs2,(parcel[12] ? rd : 5'd0),3'd0,rd,7'h33};
            else if (rd != 0)
                insn = i_type(7'h67,3'd0,{4'b0,parcel[12]},rd,12'b0);
            else if (parcel[12])
                insn = 32'h00100073;
            5'b10_110: insn = s_type(3'd2,5'd2,rs2,swsp_off);
            5'b10_111: insn = s_type(3'd3,5'd2,rs2,sdsp_off);
            default: begin end
        endcase
    end
endmodule
