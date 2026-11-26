`timescale 1ns/1ps

module core_tb_impl #(
    parameter int IW=16384, DW=8192, LINES=64, BTB=16, PRED=1
);
    logic clk=0, rst_n=0, start=0, halt_req=0;
    always #5 clk=~clk;
    logic host_valid=0, host_write=0, host_imem=0;
    logic [31:0] host_addr=0;
    logic [63:0] host_wdata=0;
    logic [7:0] host_wstrb=0;
    wire halted, host_ready, host_rsp_valid, host_rsp_error;
    wire [63:0] host_rdata;
    wire retire_valid, retire_rd_we, trap_valid, trap_interrupt;
    wire [63:0] retire_pc, retire_next_pc, retire_rd_data, trap_pc, trap_cause, trap_tval;
    wire [31:0] retire_insn;
    wire [4:0] retire_rd;
    wire [1:0] retire_priv, trap_target_priv;
    wire stall_load_use, stall_mem, stall_muldiv;

    wire [31:0] awaddr, araddr;
    wire [63:0] wdata;
    wire [7:0] wstrb;
    wire awvalid, wvalid, bready, arvalid, rready;
    logic bvalid=0, rvalid=0;
    logic [63:0] rdata=0;
    int cycle=0, reads_due=0, writes_due=0;
    bit aw_saved=0, w_saved=0, aw_held=0, w_held=0, ar_held=0;
    logic [31:0] saved_aw, held_aw, held_ar;
    logic [71:0] saved_w, held_w;
    logic [63:0] dram[8192];
    wire awready = cycle % 5 == 0 && !aw_saved && !bvalid && writes_due==0;
    wire wready = cycle % 5 == 2 && !w_saved && !bvalid && writes_due==0;
    wire arready = cycle % 4 == 1 && !rvalid && reads_due==0;

    hammer_v2_top #(.IMEM_WORDS(IW), .DMEM_WORDS(DW), .ICACHE_LINES(LINES),
                    .DCACHE_LINES(LINES), .BTB_ENTRIES(BTB), .PRED_MODE(PRED)) dut (
        .clk, .rst_n, .start, .halt_req, .irq_meip(1'b0), .irq_seip(1'b0),
        .host_valid, .host_write, .host_imem, .host_addr, .host_wdata, .host_wstrb,
        .dbg_raddr(5'd31), .dbg_rdata(), .halted, .host_ready,
        .host_rsp_valid, .host_rsp_error, .host_rdata,
        .retire_valid, .retire_pc, .retire_next_pc, .retire_insn,
        .retire_priv, .retire_rd_we, .retire_rd, .retire_rd_data,
        .retire_mem_valid(), .retire_mem_write(), .retire_mem_addr(),
        .retire_mem_wmask(), .retire_mem_wdata(), .retire_mem_rdata(),
        .trap_valid, .trap_pc, .trap_cause, .trap_tval, .trap_target_priv, .trap_interrupt,
        .stall_load_use, .stall_mem, .stall_muldiv,
        .redirect_valid(), .redirect_pc(), .ex_valid(), .ex_pc(),
        .ex_rs1_sel(), .ex_rs2_sel(), .ex_store_sel(),
        .m_axi_awaddr(awaddr), .m_axi_awprot(), .m_axi_awvalid(awvalid), .m_axi_awready(awready),
        .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wvalid(wvalid), .m_axi_wready(wready),
        .m_axi_bready(bready), .m_axi_bvalid(bvalid), .m_axi_bresp(2'b00),
        .m_axi_araddr(araddr), .m_axi_arprot(), .m_axi_arvalid(arvalid), .m_axi_arready(arready),
        .m_axi_rready(rready), .m_axi_rvalid(rvalid), .m_axi_rdata(rdata), .m_axi_rresp(2'b00)
    );

    always @(posedge clk) begin : axi
        int slot;
        if (rst_n) begin
            cycle <= cycle+1;
            if (aw_held && (!awvalid || awaddr!==held_aw) ||
                w_held && (!wvalid || {wstrb,wdata}!==held_w) ||
                ar_held && (!arvalid || araddr!==held_ar))
                $fatal(1,"AXI payload changed before acceptance");
            aw_held <= awvalid && !awready;
            w_held <= wvalid && !wready;
            ar_held <= arvalid && !arready;
            held_aw <= awaddr; held_w <= {wstrb,wdata}; held_ar <= araddr;
            if (awvalid && awready) begin aw_saved<=1; saved_aw<=awaddr; end
            if (wvalid && wready) begin w_saved<=1; saved_w<={wstrb,wdata}; end
            if (aw_saved && w_saved) begin
                if (saved_aw < 32'h40000000 || saved_aw >= 32'h40010000 || saved_aw[2:0]!=0)
                    $fatal(1,"unexpected AXI AW %h",saved_aw);
                slot=int'(saved_aw[15:3]);
                for (int i=0; i<8; i++)
                    if (saved_w[64+i]) dram[slot][i*8+:8]<=saved_w[i*8+:8];
                $display("AXI 1 %h %h %h",saved_aw,saved_w[71:64],saved_w[63:0]);
                aw_saved<=0; w_saved<=0; writes_due<=4;
            end else if (writes_due!=0) begin
                writes_due<=writes_due-1;
                if (writes_due==1) bvalid<=1;
            end
            if (bvalid && bready) bvalid<=0;
            if (arvalid && arready) begin
                if (araddr < 32'h40000000 || araddr >= 32'h40010000 || araddr[2:0]!=0)
                    $fatal(1,"unexpected AXI AR %h",araddr);
                rdata<=dram[araddr[15:3]];
                $display("AXI 0 %h 00 %h",araddr,dram[araddr[15:3]]);
                reads_due<=7;
            end else if (reads_due!=0) begin
                reads_due<=reads_due-1;
                if (reads_due==1) rvalid<=1;
            end
            if (rvalid && rready) rvalid<=0;
        end
    end

    task automatic host(input bit wr, im, input logic [31:0] addr,
                        input logic [63:0] data, input logic [7:0] mask,
                        input bit error_expected, output logic [63:0] observed);
        @(negedge clk);
        if (!halted || !host_ready) $fatal(1,"halted host port not ready");
        host_addr=addr; host_wdata=data; host_wstrb=mask; host_write=wr; host_imem=im; host_valid=1;
        @(negedge clk);
        host_valid=0;
        for (int count=0; !host_rsp_valid; count++) begin
            if (count>=12) $fatal(1,"host response missing for %h",addr);
            @(negedge clk);
        end
        if (host_rsp_error!==error_expected) $fatal(1,"host response error=%b for %h",host_rsp_error,addr);
        observed=host_rdata;
        @(negedge clk);
        if (host_rsp_valid) $fatal(1,"duplicate halted host response");
    endtask

    int stalls_l=0, stalls_m=0, stalls_md=0;
    bit completed=0, singleton=0, logging=0, trap_seen=0, parked=0;
    int elapsed=0;
    always @(negedge clk) if (logging) begin
        if (trap_valid) begin
            $display("TRAP %h %h %h %h %h",trap_pc,trap_cause,trap_tval,trap_target_priv,trap_interrupt);
            trap_seen=1;
        end
        if (retire_valid && !completed) begin
            $display("RET %h %h %h %h %h %h",retire_pc,retire_next_pc,retire_insn,
                     retire_priv,retire_rd_we ? retire_rd : 5'b0,retire_rd_data);
            if (retire_rd_we && retire_rd==31 && retire_rd_data==93) completed=1;
            if (retire_rd_we && retire_rd==31 && retire_rd_data==94) parked=1;
        end
        stalls_l+=int'(stall_load_use); stalls_m+=int'(stall_mem); stalls_md+=int'(stall_muldiv);
    end

    task automatic drain(input int budget);
        @(posedge clk);
        #1 halt_req=1;
        for (int n=0; !halted; n++) begin
            if (n>=budget) $fatal(1,"halt/drain did not complete");
            @(posedge clk);
            #1;
        end
        @(negedge clk);
        halt_req=0;
    endtask

    initial begin : test_sequence
        string vector_path;
        int fd, instructions, initial_words, probes, mode, budget, begin_cycle, park_pc;
        logic [31:0] instruction, offset;
        logic [63:0] input_word, observed;
        repeat(5) @(negedge clk);
        rst_n=1;
        if ($test$plusargs("SMOKE")) begin
            repeat(5) @(negedge clk);
            if (!halted || !host_ready) $fatal(1,"core reset state");
            $display("CORE_SMOKE");
            $finish(0);
            disable test_sequence;
        end
        if (!$value$plusargs("VECTOR=%s",vector_path)) $fatal(1,"no stimulus");
        fd=$fopen(vector_path,"r");
        if (!fd || $fscanf(fd,"%d %d %d %d %d",instructions,initial_words,probes,mode,budget)!=5)
            $fatal(1,"invalid stimulus header");
        if (instructions<1 || instructions>IW || initial_words<0 || probes<1 || budget<1)
            $fatal(1,"invalid stimulus geometry");
        singleton=(mode==1);
        host(0,1,IW*4,0,0,1,observed);
        host(0,0,DW*8,0,0,1,observed);
        host(0,0,1,0,0,1,observed);
        host(1,0,(DW-1)*8,64'haabbccddeeff1234,8'hff,0,observed);
        host(1,0,(DW-1)*8,64'h1122334455667788,8'h81,0,observed);
        host(0,0,(DW-1)*8,0,0,0,observed);
        if (observed!==64'h11bbccddeeff1288) $fatal(1,"last-word host mask/coherency: %h",observed);
        for (int i=0; i<instructions; i++) begin
            if ($fscanf(fd,"%h",instruction)!=1) $fatal(1,"short instruction stream");
            host(1,1,i*4,{32'b0,instruction},8'h0f,0,observed);
        end
        for (int i=0; i<initial_words; i++) begin
            if ($fscanf(fd,"%h %h",offset,input_word)!=2) $fatal(1,"short initial data");
            host(1,0,offset,input_word,8'hff,0,observed);
        end
        @(negedge clk);
        logging=1; start=1; begin_cycle=cycle;
        @(negedge clk);
        start=0;
        if (halted) $fatal(1,"start was not accepted");
        host_addr=(DW-1)*8; host_wdata=64'hca11; host_write=1; host_imem=0; host_wstrb='1; host_valid=1;
        if (host_ready) $fatal(1,"host port ready while running");
        @(negedge clk);
        host_valid=0;
        if (host_rsp_valid) $fatal(1,"running host write retired");
        if (mode==3) begin
            for (int n=0; !parked; n++) begin
                if (n>=budget) $fatal(1,"intermediate park did not complete");
                @(posedge clk);
                #1;
            end
            drain(budget);
            host(0,0,136,0,0,0,observed);
            $display("PARKED_DATA %h",observed);
            if ($fscanf(fd,"%d",park_pc)!=1) $fatal(1,"missing park PC");
            host(1,1,park_pc,64'h13,8'h0f,0,observed);
            @(negedge clk);
            start=1;
            @(negedge clk);
            start=0;
            if (halted) $fatal(1,"resume was not accepted");
        end
        for (int n=0; !completed || (singleton && !trap_seen); n++) begin
            if (n>=budget) $fatal(1,"workload completion not reached");
            if (host_ready) $fatal(1,"accepted a host transfer while running");
            @(posedge clk);
            #1;
        end
        elapsed=cycle-begin_cycle;
        drain(budget);
        logging=0;
        for (int i=0; i<probes; i++) begin
            if ($fscanf(fd,"%h",offset)!=1) $fatal(1,"short readback list");
            host(0,0,offset,0,0,0,observed);
            $display("DATA %h %h",offset,observed);
        end
        $fclose(fd);
        $display("CORE_DONE %0d %0d %0d %0d",elapsed,stalls_l,stalls_m,stalls_md);
        $finish;
    end
endmodule

module core_tb;
    core_tb_impl tb();
endmodule
module core_partial_tb;
    core_tb_impl #(.IW(251), .DW(53), .LINES(4), .BTB(4), .PRED(0)) tb();
endmodule
module core_singleton_tb;
    core_tb_impl #(.IW(1), .DW(1), .LINES(1), .BTB(1)) tb();
endmodule
