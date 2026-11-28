`timescale 1ns/1ps
module softshell_tb;
    logic clk=0, ddr_clk=0, pcie_clk=0;
    always #5 clk=~clk;
    always #7 ddr_clk=~ddr_clk;
    always #11 pcie_clk=~pcie_clk;
    logic reset=1, ddr_reset=1, pcie_reset=1;
    logic reg_read=0, reg_write=0;
    logic [17:0] reg_addr=0;
    logic [63:0] reg_wdata=0;
    wire [63:0] reg_rdata;
    wire reg_rvalid;
    wire [31:0] role_id, role_version, role_status;
    wire amm_read, amm_write;
    wire [25:0] amm_address;
    wire [511:0] amm_writedata;
    wire [63:0] amm_byteenable;
    wire [6:0] amm_burstcount;
    logic [511:0] amm_readdata=0;
    logic amm_readdatavalid=0;
    int ddr_cycle=0;
    wire amm_ready = !ddr_reset && ddr_cycle%5>=3;
    wire rdreq, wrreq, rd_afull;
    wire [63:0] rdaddr, wraddr;
    wire [25:0] rdbytes, wrbytes;
    wire [255:0] wrdata;
    logic rdack=0, wrack=0, rd_wren=0, wr_rden=0, wrdone=0;
    logic [255:0] rddata=0;

    SoftShell dut (
        .pcie_refclk(pcie_clk), .pcie_pinrst_n(!pcie_reset), .nic_refclk(1'b0), .tor_refclk(1'b0),
        .clk_100(clk), .rst_100(reset), .role_id_out(role_id), .role_version_out(role_version),
        .role_status_out(role_status),
        .aslregA_read_in(reg_read), .aslregA_write_in(reg_write), .aslregA_addr_in(reg_addr),
        .aslregA_wrdata_in(reg_wdata), .aslregA_rddata_out(reg_rdata), .aslregA_rdvalid_out(reg_rvalid),
        .aslregB_read_in(1'b0), .aslregB_write_in(1'b0), .aslregB_addr_in('0), .aslregB_wrdata_in('0),
        .shellreg_rddata_in('0), .shellreg_rdvalid_in(1'b0), .asl_network_active_in(1'b0),
        .nic_clk(1'b0), .nic_rst(1'b1), .tor_clk(1'b0), .tor_rst(1'b1), .nic_rx_in('0), .tor_rx_in('0),
        .nic_rx_valid_in(1'b0), .nic_rx_error_in(1'b0), .nic_rx_fcs_error_in(1'b0),
        .nic_rx_fcs_valid_in(1'b0), .tor_rx_valid_in(1'b0), .tor_rx_error_in(1'b0),
        .tor_rx_fcs_error_in(1'b0), .tor_rx_fcs_valid_in(1'b0), .nic_tx_ready_in(1'b0), .tor_tx_ready_in(1'b0),
        .ammA_clk(ddr_clk), .ammA_rst(ddr_reset), .ammA_ready_in(amm_ready),
        .ammA_read_out(amm_read), .ammA_write_out(amm_write), .ammA_address_out(amm_address),
        .ammA_writedata_out(amm_writedata), .ammA_burstcount_out(amm_burstcount),
        .ammA_byteenable_out(amm_byteenable), .ammA_readdata_in(amm_readdata),
        .ammA_readdatavalid_in(amm_readdatavalid),
        .ammB_clk(1'b0), .ammB_rst(1'b1), .ammB_ready_in(1'b0),
        .ammB_readdata_in('0), .ammB_readdatavalid_in(1'b0),
        .pcieA_clk(pcie_clk), .pcieA_rst(pcie_reset), .pcieB_clk(1'b0), .pcieB_rst(1'b1),
        .pcieA_intack_in(1'b0), .pcieB_intack_in(1'b0), .pcieA_intmax_in('0), .pcieB_intmax_in('0),
        .pcieA_intaux_read_in(1'b0), .pcieB_intaux_read_in(1'b0),
        .pcieA_rdreq_out(rdreq), .pcieA_rdack_in(rdack), .pcieA_rdaddr_out(rdaddr),
        .pcieA_rdbytes_out(rdbytes), .pcieA_rddata_in(rddata), .pcieA_rddata_wren_in(rd_wren),
        .pcieA_rddata_afull_out(rd_afull),
        .pcieA_wrreq_out(wrreq), .pcieA_wrack_in(wrack), .pcieA_wraddr_out(wraddr),
        .pcieA_wrbytes_out(wrbytes), .pcieA_wrdata_out(wrdata), .pcieA_wrdata_rden_in(wr_rden),
        .pcieA_wrdone_in(wrdone), .pcieB_wrack_in(1'b0), .pcieB_wrdata_rden_in(1'b0),
        .pcieB_wrdone_in(1'b0), .pcieB_rdack_in(1'b0), .pcieB_rddata_in('0), .pcieB_rddata_wren_in(1'b0)
    );

    function automatic byte unsigned data_byte(input int n);
        return 8'((n*17) ^ (n/3) ^ (n/32));
    endfunction
    function automatic logic [255:0] host_payload(input int offset);
        for (int i=0; i<32; i++) host_payload[i*8+:8]=data_byte(offset+i);
    endfunction
    logic [511:0] dram[64];
    int pending=0, read_at=0, read_delay=0, write_index=0;
    int held_cycles=0, read_cmds=0, write_beats=0;
    int pcie_rd_count=0, pcie_wr_count=0;
    bit held=0, pause_response=0;
    logic [610:0] prior_request;
    wire [610:0] avalon_request = {amm_read,amm_write,amm_address,amm_burstcount,amm_byteenable,amm_writedata};
    always @(posedge ddr_clk) begin : ddr_model
        int slot;
        if (ddr_reset) begin
            held<=0; pending<=0; write_index<=0; amm_readdatavalid<=0;
        end else begin
            ddr_cycle<=ddr_cycle+1;
            amm_readdatavalid<=0;
            if (held && avalon_request!==prior_request) $fatal(1,"Avalon request changed under stall");
            held<=(amm_read || amm_write) && !amm_ready;
            prior_request<=avalon_request;
            if ((amm_read || amm_write) && !amm_ready) held_cycles<=held_cycles+1;
            if (amm_read && amm_write) $fatal(1,"simultaneous Avalon read/write");
            if ((amm_read || amm_write) && amm_ready) begin
                if (!(amm_burstcount inside {1,2}) || int'(amm_address)+int'(amm_burstcount)>64)
                    $fatal(1,"unexpected Avalon geometry");
                if (amm_write) begin
                    slot=int'(amm_address)+write_index;
                    if (amm_byteenable==0 || pending!=0) $fatal(1,"invalid Avalon write");
                    for (int i=0; i<64; i++)
                        if (amm_byteenable[i]) dram[slot][8*i+:8]<=amm_writedata[8*i+:8];
                    $display("DDR_W %h %h %h",slot,amm_byteenable,amm_writedata);
                    write_beats<=write_beats+1;
                    write_index<=write_index+1 == int'(amm_burstcount) ? 0 : write_index+1;
                end else begin
                    if (pending!=0 || write_index!=0 || amm_byteenable!=='1)
                        $fatal(1,"invalid Avalon read");
                    $display("DDR_R %h %h",amm_address,amm_burstcount);
                    read_cmds<=read_cmds+1;
                    read_at<=int'(amm_address); pending<=int'(amm_burstcount); read_delay<=7;
                end
            end
            if (pending!=0 && !pause_response) begin
                if (read_delay!=0) read_delay<=read_delay-1;
                else begin
                    amm_readdata<=dram[read_at]; amm_readdatavalid<=1;
                    read_at<=read_at+1; pending<=pending-1; read_delay<=2;
                end
            end
        end
    end

    task automatic write_reg(input logic [17:0] a,input logic [63:0] v);
        @(negedge clk); reg_addr=a; reg_wdata=v; reg_write=1;
        @(negedge clk); reg_write=0;
        if (reg_rvalid) $fatal(1,"spurious response during write");
    endtask
    task automatic read_reg(input logic [17:0] a, output logic [63:0] v);
        @(negedge clk); reg_addr=a; reg_read=1;
        if (reg_rvalid) $fatal(1,"read not registered");
        @(negedge clk); reg_read=0;
        if (!reg_rvalid) $fatal(1,"no registered SoftReg response for %h",a);
        v=reg_rdata;
        @(negedge clk);
        if (reg_rvalid) $fatal(1,"duplicate SoftReg response");
    endtask
    task automatic expect_reg(input logic [17:0] a, input logic [63:0] want);
        logic [63:0] actual;
        read_reg(a,actual);
        if (actual!==want) $fatal(1,"SoftReg[%h]: expected %h got %h",a,want,actual);
    endtask
    task automatic identity;
        expect_reg(0,64'h48414d4d45525632);
        expect_reg(1,64'h0002000000024857);
        if ({role_version,role_id}!==64'h0002000000024857) $fatal(1,"role identification pins");
        expect_reg(18'h10000,0);
        expect_reg(18'h3ffff,0);
        expect_reg(18'h20001,65536);
    endtask
    task automatic command_done(input logic [63:0] seq, input bit halt_check);
        logic [63:0] status, actual;
        for (int i=0; i<5000; i++) begin
            read_reg(3,status);
            if (status[4]) $fatal(1,"role error %h",status);
            if (!status[1] && (!halt_check || status[0])) begin
                read_reg(25,actual);
                if (actual===seq+1) return;
                if (actual!==seq) $fatal(1,"unexpected sequence %h -> %h",seq,actual);
            end
        end
        $fatal(1,"SoftReg command did not complete");
    endtask
    task automatic control(input logic [63:0] value);
        logic [63:0] seq;
        read_reg(25,seq); write_reg(2,value); command_done(seq,value==2 || value==4);
    endtask
    task automatic host_access(input logic [63:0] offset,data,descriptor, output logic [63:0] value);
        logic [63:0] seq;
        write_reg(4,offset); write_reg(5,data); write_reg(6,descriptor);
        read_reg(25,seq); write_reg(7,1); command_done(seq,1);
        if (!descriptor[1]) read_reg(8,value);
    endtask
    task automatic dma_start(input bit to_host, input logic [63:0] host_addr, ddr_addr, length);
        write_reg(17,host_addr); write_reg(18,ddr_addr); write_reg(19,length);
        write_reg(20,{63'd0,to_host});
    endtask
    task automatic dma_done(input logic [63:0] seq, length, input bit failed);
        logic [63:0] actual;
        for (int i=0; i<5000; i++) begin
            read_reg(3,actual);
            if (!actual[2] && actual[4]==failed && (failed || actual[3])) begin
                expect_reg(25,seq+(failed ? 0 : 1));
                expect_reg(21,failed ? 0 : length);
                return;
            end
            if (actual[4] && !failed) $fatal(1,"DMA status error %h",actual);
        end
        $fatal(1,"DMA retirement not observed (expected failure=%b)",failed);
    endtask
    task automatic wait_request(input bit to_host, input logic [63:0] addr, input int length);
        for (int i=0; i<2000; i++) begin
            @(negedge pcie_clk);
            if (to_host ? wrreq : rdreq) begin
                if ((to_host ? wraddr : rdaddr)!==addr || (to_host ? wrbytes : rdbytes)!==26'(length))
                    $fatal(1,"PCIe %s request mismatch: %h/%d vs %h/%d",
                           to_host ? "write" : "read",to_host ? wraddr : rdaddr,
                           to_host ? wrbytes : rdbytes,addr,length);
                repeat(3) begin
                    @(negedge pcie_clk);
                    if (!(to_host ? wrreq : rdreq) || (to_host ? wraddr : rdaddr)!==addr ||
                        (to_host ? wrbytes : rdbytes)!==26'(length))
                        $fatal(1,"PCIe request changed before acknowledgment");
                end
                if (to_host) pcie_wr_count++; else pcie_rd_count++;
                $display("PCIE %d %d %d",to_host,addr,length);
                return;
            end
        end
        $fatal(1,"PCIe request not reached");
    endtask
    task automatic send_word(input int offset);
        for (int i=0; rd_afull; i++) begin
            if (i==200) $fatal(1,"PCIe RX backpressure did not release");
            @(negedge pcie_clk);
        end
        rddata=host_payload(offset); rd_wren=1;
        @(negedge pcie_clk); rd_wren=0;
    endtask
    task automatic serve_read(input logic [63:0] addr, input int length, offset);
        wait_request(0,addr,length);
        rdack=1; @(negedge pcie_clk); rdack=0;
        for (int j=0; j<length; j+=32) begin
            repeat(2) @(negedge pcie_clk);
            send_word(offset+j);
        end
    endtask
    task automatic serve_write(input logic [63:0] addr, input int length, offset, input bit same_edge);
        wait_request(1,addr,length);
        wrack=1; @(negedge pcie_clk); wrack=0;
        for (int j=0; j<length; j+=32) begin
            repeat(3) @(negedge pcie_clk);
            if (wrdata!==host_payload(offset+j))
                $fatal(1,"SEMANTIC_DMA_PAYLOAD at offset %0d: expected %h got %h",offset+j,host_payload(offset+j),wrdata);
            wr_rden=1; wrdone=same_edge && j+32==length;
            @(negedge pcie_clk); wr_rden=0; wrdone=0;
        end
        if (!same_edge) begin
            repeat(8) @(negedge pcie_clk);
            wrdone=1; @(negedge pcie_clk); wrdone=0;
        end
    endtask
    task automatic run_dma;
        logic [63:0] seq, observed;
        int before_read;
        read_reg(25,seq);
        dma_start(0,64'hfe0,32,0); dma_done(seq,0,1); expect_reg(3,64'h511);
        control(8); read_reg(25,seq);
        dma_start(0,64'hfe0,64'h7fff_ffe0,64); dma_done(seq,0,1); expect_reg(3,64'h511);
        control(8); read_reg(25,seq);
        dma_start(0,64'hffff_ffff_ffff_ffe0,32,64); dma_done(seq,0,1); expect_reg(3,64'h511);
        if (read_cmds!=0 || write_beats!=0 || pcie_rd_count!=0 || pcie_wr_count!=0)
            $fatal(1,"invalid descriptor had side effects");

        control(8); read_reg(25,seq);
        dma_start(0,64'hfe0,32,224);
        serve_read(64'hfe0,32,0); serve_read(64'h1000,128,32); serve_read(64'h1080,64,160);
        dma_done(seq,224,0);
        for (int i=0; i<320; i++)
            if (dram[i/64][8*(i%64)+:8] !== ((i>=32 && i<256) ? data_byte(i-32) : 8'hd7))
                $fatal(1,"SEMANTIC_DMA_LANE at byte %0d: got %02x",i,dram[i/64][8*(i%64)+:8]);
        expect_reg(23,4); expect_reg(24,7);
        if (write_beats!=4 || held_cycles==0) $fatal(1,"DMA write/stall coverage missing");
        $display("INBOUND_OBSERVED");

        control(8); read_reg(25,seq);
        dma_start(1,64'h1fe0,32,224);
        serve_write(64'h1fe0,32,0,1); serve_write(64'h2000,128,32,0);
        serve_write(64'h2080,64,160,1);
        dma_done(seq,224,0); expect_reg(22,3); expect_reg(24,14);
        if (read_cmds!=3) $fatal(1,"DMA delayed read coverage missing");
        $display("OUTBOUND_OBSERVED");

        control(8); read_reg(25,seq);
        dma_start(1,64'h3000,32,32); wait_request(1,64'h3000,32);
        wrack=1; @(negedge pcie_clk); wrack=0;
        wrdone=1; @(negedge pcie_clk); wrdone=0;  // completion before any data is a native fault
        dma_done(seq,0,1); expect_reg(3,64'h711);
        pcie_reset=1;
        control(8);
        identity(); host_access(0,64'h1234,64'hff02,observed);
        host_access(0,0,0,observed);
        if (observed!==64'h1234) $fatal(1,"local host inaccessible during PCIe reset");
        repeat(24) @(negedge pcie_clk); pcie_reset=0;
        repeat(40) @(negedge pcie_clk);
        $display("EARLY_COMPLETION_RETIRED");

        control(8); read_reg(25,seq);
        dma_start(0,64'h4000,512,64); wait_request(0,64'h4000,64);
        rdack=1; @(negedge pcie_clk); rdack=0;
        send_word(0);
        pcie_reset=1;
        dma_done(seq,0,1); expect_reg(23,4);
        repeat(24) @(negedge pcie_clk); pcie_reset=0;
        repeat(40) @(negedge pcie_clk);
        $display("PCIE_RESET_RETIRED");

        control(8); read_reg(25,seq);
        before_read=read_cmds;
        pause_response=1;
        dma_start(1,64'h5000,32,32);
        for (int i=0; read_cmds==before_read; i++) begin
            @(negedge ddr_clk);
            if (i==500) $fatal(1,"outstanding DDR read was not reached");
        end
        ddr_reset=1;
        dma_done(seq,0,1);
        control(8);
        identity(); host_access(0,0,0,observed);
        if (observed!==64'h1234) $fatal(1,"local host inaccessible during DDR reset");
        repeat(16) @(negedge ddr_clk); ddr_reset=0; pause_response=0;
        repeat(40) @(negedge ddr_clk);
        if (wrreq || rdreq || read_cmds!=before_read+1 || write_beats!=4)
            $fatal(1,"request replay after unilateral reset");
        control(8); read_reg(25,seq);
        dma_start(1,64'h6000,32,32); serve_write(64'h6000,32,0,0);
        dma_done(seq,32,0);
        $display("DDR_RESET_RECOVERED");
        $display("SHELL_TRANSPORT_DONE %d %d %d %d %d",held_cycles,read_cmds,write_beats,pcie_rd_count,pcie_wr_count);
    endtask
    task automatic run_program(input string vector_path);
        int fd, instructions, budget;
        bit stream;
        logic [31:0] insn;
        logic [63:0] v, lo, hi, active, seq;
        fd=$fopen(vector_path,"r");
        if (!fd || $fscanf(fd,"%d %d",instructions,budget)!=2 || instructions<1 || budget<1)
            $fatal(1,"invalid shell program");
        control(4);
        stream=$test$plusargs("STREAM_AND_DMA");
        if (stream) begin
            write_reg(16,33);
            expect_reg(3,64'h419);
            control(8);
            write_reg(16,1024);
            expect_reg(16,1024);
        end
        for (int i=0; i<instructions; i++) begin
            if ($fscanf(fd,"%h",insn)!=1) $fatal(1,"short shell program");
            host_access(64'(i)*4,64'(insn),64'hf03,v);
        end
        $fclose(fd);
        write_reg(9,31);
        control(1);
        if (stream) begin
            for (int i=0; write_beats==0; i++) begin
                if (i>=budget) $fatal(1,"CPU stream did not reach Avalon");
                @(negedge clk);
            end
            read_reg(25,seq);
            dma_start(0,64'h8000,2048,256);
            serve_read(64'h8000,128,0); serve_read(64'h8080,128,128);
            dma_done(seq,256,0);
            for (int i=0; i<256; i++)
                if (dram[32+i/64][8*(i%64)+:8]!==data_byte(i))
                    $fatal(1,"concurrent DMA byte %0d corrupted",i);
        end
        for (int i=0; ; i++) begin
            read_reg(10,v);
            if (v==93) break;
            if (i>=budget || role_status[4]) $fatal(1,"shell program did not complete");
        end
        control(2);
        expect_reg(11,0); expect_reg(12,0); expect_reg(13,0);
        host_access(0,0,0,lo); host_access(8,0,0,hi); host_access(16,0,0,active);
        if (active==0) $fatal(1,"no observed core cycle count");
        $display("SHELL_WORDS %h %h %h",lo,hi,active);
    endtask

    initial begin
        string vector_path;
        for (int n=0; n<64; n++) dram[n]={64{8'hd7}};
        repeat(8) @(negedge ddr_clk);
        ddr_reset=0;
        @(negedge pcie_clk); pcie_reset=0;
        @(negedge clk); reset=0;
        repeat(40) @(negedge pcie_clk);
        identity();
        if ($test$plusargs("SMOKE")) $display("SHELL_SMOKE");
        else if ($test$plusargs("TRANSPORT")) run_dma();
        else if ($value$plusargs("VECTOR=%s",vector_path)) run_program(vector_path);
        else $fatal(1,"no shell scenario");
        $finish;
    end
endmodule
