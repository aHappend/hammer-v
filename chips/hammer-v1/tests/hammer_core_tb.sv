`timescale 1ns/1ps

module hammer_core_agent #(
    parameter int IMEM_WORDS = 16384, DMEM_WORDS = 8192,
    parameter int PRED_MODE = 1, BTB_ENTRIES = 16,
    parameter string SELECTOR = "default"
) (output bit finished);
    bit clk = 0;
    always #5 clk = !clk;
    bit rst_n, start, host_valid, host_write, host_imem;
    bit [31:0] host_addr;
    bit [63:0] host_wdata;
    bit [7:0] host_wstrb;
    bit [4:0] dbg_raddr;
    wire halted, host_ready, host_rsp_valid, host_rsp_error, trap_valid, retire_valid;
    wire [63:0] host_rdata, dbg_rdata, trap_pc, trap_cause;
    wire [63:0] retire_pc, retire_next_pc, retire_rd_data, retire_mem_addr;
    wire [63:0] retire_mem_wdata, retire_mem_rdata, redirect_pc;
    wire [31:0] retire_insn;
    wire [4:0] retire_rd;
    wire [7:0] retire_mem_wmask;
    wire retire_rd_we, retire_mem_valid, retire_mem_write, stall_load_use, stall_muldiv;
    wire redirect_valid, m_axi_awvalid, m_axi_wvalid, m_axi_arvalid;
    hammer_v1_top #(.IMEM_WORDS(IMEM_WORDS), .DMEM_WORDS(DMEM_WORDS),
                    .PRED_MODE(PRED_MODE), .BTB_ENTRIES(BTB_ENTRIES)) dut (
        .clk, .rst_n, .start, .host_valid, .host_write, .host_imem, .host_addr,
        .host_wdata, .host_wstrb, .dbg_raddr, .halted, .host_ready, .host_rsp_valid,
        .host_rsp_error, .host_rdata, .dbg_rdata, .trap_valid, .trap_pc, .trap_cause,
        .retire_valid, .retire_pc, .retire_next_pc, .retire_insn, .retire_rd_we,
        .retire_rd, .retire_rd_data, .retire_mem_valid, .retire_mem_write,
        .retire_mem_addr, .retire_mem_wmask, .retire_mem_wdata, .retire_mem_rdata,
        .stall_load_use, .stall_muldiv, .redirect_valid, .redirect_pc,
        .m_axi_awvalid, .m_axi_wvalid, .m_axi_arvalid,
        .m_axi_awready(1'b1), .m_axi_wready(1'b1), .m_axi_bresp(2'b00), .m_axi_bvalid(1'b0),
        .m_axi_arready(1'b1), .m_axi_rdata(64'b0), .m_axi_rresp(2'b00), .m_axi_rvalid(1'b0)
    );

    task automatic fail(input string field, input int id, index);
        $display("HAMMER_MISMATCH %s %s case=%0d index=%0d", field, SELECTOR, id, index);
        $fatal(1, "architectural comparison");
    endtask

    task automatic host_access(input bit imem, wr, input bit [31:0] address,
                               input bit [63:0] data, input bit [7:0] strobes,
                               input bit bad, input bit [63:0] expected);
        @(negedge clk);
        if (!host_ready) fail("host_ready", -1, int'(address));
        host_imem = imem;
        host_write = wr;
        host_addr = address;
        host_wdata = data;
        host_wstrb = strobes;
        host_valid = 1;
        @(posedge clk); #1;
        if (host_rsp_valid) fail("host_response_early", -1, int'(address));
        @(negedge clk);
        host_valid = 0;
        @(posedge clk); #1;
        if (!host_rsp_valid || host_rsp_error !== bad || host_rdata !== expected)
            fail("host_response", -1, int'(address));
        @(negedge clk);
        @(posedge clk); #1;
        if (host_rsp_valid) fail("host_response_duplicate", -1, int'(address));
    endtask

    task automatic reset_core;
        @(negedge clk); rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
    endtask

    int fd, cases, id, nins, ninit, nret, nmem, lat, hazards, mcycles, redirects;
    int cycle, fetch_at, age, stalls, m_stalls, redirs, seen, addr;
    logic [31:0] word32;
    logic [63:0] exp_trap_pc, exp_cause, data, exp_reg;
    logic [63:0] e_pc, e_next, e_rd_data, e_addr, e_wdata, e_rdata;
    logic [31:0] e_insn;
    logic [7:0] e_mask;
    logic [4:0] e_rd;
    bit e_we, e_mem, e_write;
    string vector_file;
    initial begin
        if (!$value$plusargs({SELECTOR, "=%s"}, vector_file))
            $fatal(1, "missing behavior vector file");
        fd = $fopen(vector_file, "r");
        if (!fd || $fscanf(fd, "%d", cases) != 1 || cases <= 0)
            $fatal(1, "bad behavior vector header");
        reset_core();
        host_access(1, 1, IMEM_WORDS*4-4, 64'h89abcdef, 8'h0f, 0, 0);
        host_access(0, 1, DMEM_WORDS*8-8, 64'h0123456789abcdef, 8'hff, 0, 0);
        host_access(0, 1, DMEM_WORDS*8-8, 64'hfedcba9876543210, 8'h81, 0, 0);
        host_access(1, 1, IMEM_WORDS*4, 1, 8'h0f, 1, 0);
        host_access(1, 1, 2, 1, 8'h0f, 1, 0);
        host_access(1, 1, 0, 64'h100000000, 8'h0f, 1, 0);
        host_access(0, 1, DMEM_WORDS*8, 1, 8'hff, 1, 0);
        host_access(0, 1, DMEM_WORDS*8-4, 1, 8'hff, 1, 0);
        reset_core();
        host_access(1, 0, IMEM_WORDS*4-4, 0, 0, 0, 64'h89abcdef);
        host_access(0, 0, DMEM_WORDS*8-8, 0, 0, 0, 64'hfe23456789abcd10);
        for (int c = 0; c < cases; ++c) begin
            if ($fscanf(fd, "%d %d %d %d %d %h %h %d %d %d %d", id, nins, ninit,
                        nret, nmem, exp_trap_pc, exp_cause, lat, hazards, mcycles, redirects) != 11)
                $fatal(1, "bad behavior case header");
            reset_core();
            for (int k = 0; k < nins; ++k) begin
                if ($fscanf(fd, "%h", word32) != 1) $fatal(1, "bad instruction row");
                host_access(1, 1, k*4, {32'b0, word32}, 8'h0f, 0, 0);
            end
            for (int k = 0; k < ninit; ++k) begin
                if ($fscanf(fd, "%h %h", addr, data) != 2) $fatal(1, "bad initial memory row");
                host_access(0, 1, addr, data, 8'hff, 0, 0);
            end
            @(negedge clk); start = 1;
            @(negedge clk); start = 0;
            if (halted) fail("start", id, 0);
            // Adversarial host request must not be accepted while the core owns RAM.
            host_valid = 1;
            host_imem = 0;
            host_write = 1;
            host_addr = 0;
            host_wdata = 64'hdeadbeef;
            host_wstrb = '1;
            cycle = 0; fetch_at = -1; age = -1; stalls = 0; m_stalls = 0;
            seen = 0; redirs = 0;
            while (!halted && cycle < 2000000) begin
                @(posedge clk);
                if (host_ready) fail("running_host_accept", id, seen);
                if (m_axi_awvalid || m_axi_wvalid || m_axi_arvalid) fail("unexpected_AXI", id, seen);
                if (dut.i_req && dut.i_addr == 0 && fetch_at < 0) fetch_at = cycle;
                stalls += int'(stall_load_use);
                m_stalls += int'(stall_muldiv);
                redirs += int'(redirect_valid);
                #1;
                if (host_rsp_valid) fail("running_host_response", id, seen);
                if (retire_valid) begin
                    if (seen >= nret) fail("extra_retirement", id, seen);
                    if ($fscanf(fd, "%h %h %h %d %d %h %d %d %h %h %h %h", e_pc,
                                e_next, e_insn, e_we, e_rd, e_rd_data, e_mem, e_write,
                                e_addr, e_mask, e_wdata, e_rdata) != 12)
                        $fatal(1, "bad retirement row");
                    if (retire_pc !== e_pc || retire_next_pc !== e_next || retire_insn !== e_insn) begin
                        $display("expected pc/next/insn=%h/%h/%h, got %h/%h/%h",
                            e_pc, e_next, e_insn, retire_pc, retire_next_pc, retire_insn);
                        fail("retire_flow", id, seen);
                    end
                    if ({retire_rd_we, retire_rd, retire_rd_data} !== {e_we, e_rd, e_rd_data}) begin
                        $display("pc=%h x%0d expected=%h got=%h", e_pc, e_rd, e_rd_data, retire_rd_data);
                        fail("retire_register", id, seen);
                    end
                    if ({retire_mem_valid, retire_mem_write, retire_mem_addr, retire_mem_wmask,
                         retire_mem_wdata, retire_mem_rdata} !==
                        {e_mem, e_write, e_addr, e_mask, e_wdata, e_rdata})
                        fail("retire_memory", id, seen);
                    if (seen == 0) age = cycle - fetch_at;
                    ++seen;
                end
                ++cycle;
                if (cycle == 1) begin
                    @(negedge clk); host_valid = 0;
                end
            end
            if (!halted) $fatal(1, "case %0d timed out at retirement %0d", id, seen);
            if (!trap_valid || trap_pc !== exp_trap_pc || trap_cause !== exp_cause || seen != nret)
                fail("precise_trap", id, seen);
            if ((lat >= 0 && (fetch_at < 0 || age != lat)) || (hazards >= 0 && stalls != hazards) ||
                (mcycles >= 0 && m_stalls != mcycles) || (redirects >= 0 && redirs < redirects)) begin
                $display("latency=%0d load_stall=%0d M_stall=%0d redirects=%0d", age, stalls, m_stalls, redirs);
                fail("cycle_contract", id, seen);
            end
            @(negedge clk); start = 1;
            repeat (8) begin
                @(posedge clk); #1;
                if (!halted || !trap_valid || trap_pc !== exp_trap_pc || retire_valid)
                    fail("restart_without_reset", id, seen);
            end
            @(negedge clk); start = 0;
            for (int k = 0; k < 32; ++k) begin
                if ($fscanf(fd, "%h", exp_reg) != 1) $fatal(1, "bad register row");
                dbg_raddr = 5'(k);
                #1;
                if (dbg_rdata !== exp_reg) fail("debug_register", id, k);
            end
            for (int k = 0; k < nmem; ++k) begin
                if ($fscanf(fd, "%h %h", addr, data) != 2) $fatal(1, "bad final memory row");
                host_access(0, 0, addr, 0, 0, 0, data);
            end
            $display("HAMMER_CORE %s %0d %0d %0d %0d %0d %0d", SELECTOR, id, seen,
                     age, stalls, m_stalls, redirs);
        end
        $fclose(fd);
        finished = 1;
    end
endmodule

module hammer_axi_agent(output bit finished);
    bit clk;
    always #5 clk = !clk;
    bit rst_n, a_valid, a_write, a_rsp_ready;
    wire a_ready, a_rsp_valid, a_error;
    bit [31:0] a_addr;
    bit [63:0] a_wdata;
    bit [7:0] a_wstrb;
    wire [63:0] a_rdata;
    wire [31:0] m_axi_awaddr, m_axi_araddr;
    wire [63:0] m_axi_wdata;
    wire [7:0] m_axi_wstrb;
    wire m_axi_awvalid, m_axi_wvalid, m_axi_arvalid, m_axi_bready, m_axi_rready;
    bit m_axi_awready, m_axi_wready, m_axi_arready, m_axi_bvalid, m_axi_rvalid;
    bit [1:0] m_axi_bresp, m_axi_rresp;
    bit [63:0] m_axi_rdata;
    hammer_v1_axi_lite dut (.m_axi_awprot(), .m_axi_arprot(), .*);
    localparam bit [31:0] ADDRESS = 32'h4000fff8;
    localparam bit [63:0] DATA = 64'hfeab98127364cd05;

    task automatic cmp(input bit predicate, input string field);
        if (!predicate) begin
            $display("HAMMER_MISMATCH axi_%s independently-driven channels", field);
            $fatal(1, "AXI transaction comparison");
        end
    endtask

    task automatic launch(input bit write_cmd);
        @(negedge clk);
        cmp(a_ready && !a_rsp_valid, "credit");
        a_addr = ADDRESS;
        a_wdata = DATA;
        a_wstrb = 8'h82;
        a_valid = 1;
        a_write = write_cmd;
        @(negedge clk);
        a_valid = 0;
        a_addr = 0;
        a_wdata = 0;
        a_wstrb = 0;
    endtask

    task automatic consume(input bit is_error, input bit [63:0] value);
        repeat (4) begin
            cmp(a_rsp_valid && !a_ready && a_error === is_error && a_rdata === value, "response_hold");
            @(negedge clk);
        end
        a_rsp_ready = 1;
        @(negedge clk);
        a_rsp_ready = 0;
        cmp(!a_rsp_valid && a_ready, "settled");
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        for (int first_aw = 0; first_aw <= 1; ++first_aw) begin
            launch(1);
            repeat (3) begin
                cmp(m_axi_awvalid && m_axi_wvalid && m_axi_awaddr === ADDRESS &&
                    m_axi_wdata === DATA && m_axi_wstrb === 8'h82 && !m_axi_bready, "both_stalled");
                @(negedge clk);
            end
            m_axi_awready = first_aw == 1;
            m_axi_wready = first_aw == 0;
            @(negedge clk);
            m_axi_awready = 0;
            m_axi_wready = 0;
            repeat (5) begin
                cmp(m_axi_awvalid === (first_aw == 0) && m_axi_wvalid === (first_aw == 1) &&
                    m_axi_awaddr === ADDRESS && m_axi_wdata === DATA && m_axi_wstrb === 8'h82 &&
                    !m_axi_bready && !a_rsp_valid, "split_aw_w");
                @(negedge clk);
            end
            m_axi_awready = first_aw == 0;
            m_axi_wready = first_aw == 1;
            @(negedge clk);
            m_axi_awready = 0;
            m_axi_wready = 0;
            cmp(!m_axi_awvalid && !m_axi_wvalid && m_axi_bready, "b_after_both");
            repeat (5) @(negedge clk);
            cmp(!a_rsp_valid && m_axi_bready, "b_delay");
            m_axi_bresp = first_aw == 1 ? 2'b10 : 2'b00;
            m_axi_bvalid = 1;
            @(negedge clk);
            m_axi_bvalid = 0;
            consume(first_aw == 1, 0);
        end
        launch(0);
        repeat (4) begin
            cmp(m_axi_arvalid && m_axi_araddr === ADDRESS && !m_axi_rready, "ar_stalled");
            @(negedge clk);
        end
        m_axi_arready = 1;
        @(negedge clk); m_axi_arready = 0;
        repeat (4) begin
            cmp(!m_axi_arvalid && m_axi_rready && !a_rsp_valid, "r_delay");
            @(negedge clk);
        end
        m_axi_rvalid = 1; m_axi_rdata = DATA;
        @(negedge clk); m_axi_rvalid = 0; m_axi_rdata = 0;
        consume(0, DATA);
        $display("HAMMER_AXI both_address_data_orders and stalled_responses");
        finished = 1;
    end
endmodule

module hammer_core_tb;
    wire full_done, small_done, axi_done;
    hammer_core_agent full_core (.finished(full_done));
    hammer_core_agent #(.IMEM_WORDS(128), .DMEM_WORDS(64), .PRED_MODE(0),
                        .BTB_ENTRIES(1), .SELECTOR("small")) small_core (.finished(small_done));
    hammer_axi_agent split_bus (.finished(axi_done));
    initial begin
        wait (full_done && small_done && axi_done);
        $display("HAMMER_PASS behavior");
        $finish;
    end
endmodule
