`timescale 1ns/1ps

module hammer_softshell_tb;
    bit clk, ddr_clk, pcie_clk;
    always #5 clk = !clk;
    always #11 ddr_clk = !ddr_clk;
    always #7 pcie_clk = !pcie_clk;
    bit rst = 1, ddr_rst = 1, pcie_rst = 1;
    bit peer_start;
    wire peer_done;
    hammer_dma_peer dma_peer(.clk, .enable(peer_start), .finished(peer_done));
    bit sr_read, sr_write, sr_b_read;
    bit [17:0] sr_addr;
    bit [63:0] sr_wdata;
    wire [63:0] sr_rdata, sr_b_data;
    wire sr_valid, sr_b_valid;
    wire [31:0] role_id, role_version, role_status, asl_id, asl_version, asl_status;
    wire ddr_read, ddr_write;
    wire [25:0] ddr_addr;
    wire [6:0] ddr_burst;
    wire [63:0] ddr_be;
    wire [511:0] ddr_wdata;
    bit [511:0] ddr_rdata;
    bit ddr_rvalid;
    wire ddr_ready;
    wire rd_req, wr_req, rd_afull;
    wire [63:0] rd_addr, wr_addr;
    wire [25:0] rd_bytes, wr_bytes;
    wire [255:0] wr_data;
    bit rd_ack, wr_ack, rd_push, wr_pop, wr_done;
    bit [255:0] rd_data;
    wire ddr_b_read, ddr_b_write, pcie_b_rd, pcie_b_wr, pcie_b_afull;
    wire shell_read, shell_write, network, nic_valid, tor_valid, irq_a, irq_b;
    SoftShell dut (
        .pcie_refclk(pcie_clk), .pcie_pinrst_n(!pcie_rst), .nic_refclk(1'b0), .tor_refclk(1'b0),
        .clk_100(clk), .rst_100(rst),
        .asl_id_out(asl_id), .asl_version_out(asl_version), .asl_status_out(asl_status),
        .role_id_out(role_id), .role_version_out(role_version), .role_status_out(role_status),
        .aslregA_read_in(sr_read), .aslregA_write_in(sr_write),
        .aslregA_addr_in(sr_addr), .aslregA_wrdata_in(sr_wdata),
        .aslregA_rddata_out(sr_rdata), .aslregA_rdvalid_out(sr_valid),
        .aslregB_read_in(sr_b_read), .aslregB_write_in(1'b1),
        .aslregB_addr_in(18'h0), .aslregB_wrdata_in(64'hdeadbeef),
        .aslregB_rddata_out(sr_b_data), .aslregB_rdvalid_out(sr_b_valid),
        .shellreg_read_out(shell_read), .shellreg_write_out(shell_write),
        .shellreg_rddata_in('0), .shellreg_rdvalid_in(1'b0),
        .use_asl_network_out(network), .asl_network_active_in(1'b0),
        .nic_clk(1'b0), .nic_rst(1'b1), .tor_clk(1'b0), .tor_rst(1'b1),
        .nic_rx_in('0), .tor_rx_in('0),
        .nic_rx_valid_in(1'b0), .nic_rx_error_in(1'b0), .nic_rx_fcs_error_in(1'b0), .nic_rx_fcs_valid_in(1'b0),
        .tor_rx_valid_in(1'b0), .tor_rx_error_in(1'b0), .tor_rx_fcs_error_in(1'b0), .tor_rx_fcs_valid_in(1'b0),
        .nic_tx_valid_out(nic_valid), .tor_tx_valid_out(tor_valid),
        .nic_tx_ready_in(1'b1), .tor_tx_ready_in(1'b1),
        .ammA_clk(ddr_clk), .ammA_rst(ddr_rst), .ammA_ready_in(ddr_ready),
        .ammA_read_out(ddr_read), .ammA_write_out(ddr_write), .ammA_address_out(ddr_addr),
        .ammA_readdata_in(ddr_rdata), .ammA_writedata_out(ddr_wdata), .ammA_burstcount_out(ddr_burst),
        .ammA_byteenable_out(ddr_be), .ammA_readdatavalid_in(ddr_rvalid),
        .ammB_clk(ddr_clk), .ammB_rst(ddr_rst), .ammB_ready_in(1'b1), .ammB_readdata_in('0),
        .ammB_readdatavalid_in(1'b0), .ammB_read_out(ddr_b_read), .ammB_write_out(ddr_b_write),
        .pcieA_clk(pcie_clk), .pcieA_rst(pcie_rst), .pcieB_clk(pcie_clk), .pcieB_rst(pcie_rst),
        .pcieA_intreq_out(irq_a), .pcieB_intreq_out(irq_b),
        .pcieA_intack_in(1'b0), .pcieB_intack_in(1'b0), .pcieA_intmax_in('0), .pcieB_intmax_in('0),
        .pcieA_intaux_read_in(1'b0), .pcieB_intaux_read_in(1'b0),
        .pcieA_wrreq_out(wr_req), .pcieA_wrack_in(wr_ack), .pcieA_wrbytes_out(wr_bytes),
        .pcieA_wraddr_out(wr_addr), .pcieA_wrdata_out(wr_data),
        .pcieA_wrdata_rden_in(wr_pop), .pcieA_wrdone_in(wr_done),
        .pcieA_rdreq_out(rd_req), .pcieA_rdack_in(rd_ack), .pcieA_rdbytes_out(rd_bytes),
        .pcieA_rdaddr_out(rd_addr), .pcieA_rddata_in(rd_data), .pcieA_rddata_wren_in(rd_push),
        .pcieA_rddata_afull_out(rd_afull),
        .pcieB_rdreq_out(pcie_b_rd), .pcieB_wrreq_out(pcie_b_wr), .pcieB_rddata_afull_out(pcie_b_afull),
        .pcieB_wrack_in(1'b0), .pcieB_rdack_in(1'b0), .pcieB_wrdata_rden_in(1'b0), .pcieB_wrdone_in(1'b0),
        .pcieB_rddata_in('0), .pcieB_rddata_wren_in(1'b0)
    );

    string scenario = "reset";
    task automatic fail(input string field, detail);
        $display("HAMMER_MISMATCH %s %s %s", field, scenario, detail);
        $fatal(1, "SoftShell comparison");
    endtask

    typedef struct packed {
        bit wr;
        bit [25:0] address;
        bit [63:0] mask;
        bit [511:0] payload;
    } ddr_transaction;
    ddr_transaction queue[$];
    bit [511:0] ddr_memory[int unsigned];
    bit hold_ready, hold_reply, pending, stalled;
    int rd_delay, ddr_ticks, ddr_reads, ddr_writes, ready_stalls, delayed_reads;
    bit [511:0] pending_data;
    bit [610:0] stalled_payload;
    wire [610:0] ddr_payload = {ddr_read, ddr_write, ddr_addr, ddr_burst, ddr_be, ddr_wdata};
    assign ddr_ready = !ddr_rst && !hold_ready && ddr_ticks % 7 >= 2;
    always @(posedge ddr_clk) begin : emif
        ddr_transaction exp;
        int unsigned key;
        ddr_rvalid <= 0;
        if (ddr_rst) begin
            pending = 0;
            stalled = 0;
        end else begin
            ++ddr_ticks;
            if (stalled && !rst && ddr_payload !== stalled_payload)
                fail("ddr_stability", "changed request before ready");
            stalled = (ddr_read || ddr_write) && !ddr_ready;
            if (stalled) begin
                ++ready_stalls;
                stalled_payload = ddr_payload;
            end
            if (pending && !hold_reply) begin
                --rd_delay;
                if (rd_delay == 0) begin
                    pending = 0;
                    ddr_rvalid <= 1;
                    ddr_rdata <= pending_data;
                    ++delayed_reads;
                end
            end
            if ((ddr_read || ddr_write) && ddr_ready) begin
                if (pending || ddr_rvalid || queue.size() == 0)
                    fail("ddr_unexpected", $sformatf("read=%0b write=%0b addr=%h pending=%0b",
                         ddr_read, ddr_write, ddr_addr, pending));
                exp = queue.pop_front();
                if ({ddr_write, ddr_read, ddr_addr, ddr_be, ddr_burst} !==
                    {exp.wr, !exp.wr, exp.address, exp.mask, 7'd1})
                    fail("ddr_geometry", $sformatf("expected wr=%0b addr=%h BE=%h; got wr=%0b addr=%h BE=%h",
                         exp.wr, exp.address, exp.mask, ddr_write, ddr_addr, ddr_be));
                key = {6'b0, ddr_addr};
                if (ddr_write) begin
                    for (int n = 0; n < 64; ++n) if (ddr_be[n]) begin
                        if (ddr_wdata[n*8+:8] !== exp.payload[n*8+:8])
                            fail("ddr_payload", $sformatf("beat=%h lane=%0d expected=%h got=%h",
                                 ddr_addr, n, exp.payload[n*8+:8], ddr_wdata[n*8+:8]));
                        ddr_memory[key][n*8+:8] = ddr_wdata[n*8+:8];
                    end
                    ++ddr_writes;
                end else begin
                    pending = 1;
                    rd_delay = 4 + ddr_ticks % 5;
                    pending_data = ddr_memory[key];
                    ++ddr_reads;
                end
            end
        end
    end

    bit allow_rd, allow_wr, validating_tx;
    int n_rd, n_wr, n_cpl_errors, n_rx_beats, n_tx_beats, rx_half, tx_half;
    bit [255:0] expected_tx;
    always @(posedge pcie_clk) if (!pcie_rst && !rst) begin
        if ((rd_req && !allow_rd) || (wr_req && !allow_wr))
            fail("dma_unexpected", "unplanned native request");
        if (rd_req && rd_ack) ++n_rd;
        if (wr_req && wr_ack) ++n_wr;
    end
    always @(posedge clk) begin
        if (rst || dut.role_abort) begin
            rx_half = 0;
            tx_half = 0;
        end
        if (!rst) begin
            if ({ddr_b_read, ddr_b_write, pcie_b_rd, pcie_b_wr, shell_read, shell_write,
                 network, nic_valid, tor_valid, irq_a, irq_b} !== 11'b0 || !pcie_b_afull)
                fail("inactive_interfaces", "unused shell ports active");
            if (dut.role_abort && !dut.cpl_ready) fail("dma_abort_ready", "completion blocked by abort");
            if (dut.cpl_valid && dut.cpl_ready && dut.cpl_error) ++n_cpl_errors;
            if (dut.rx_valid && dut.rx_ready) begin
                if (dut.rx_keep !== 16'hffff || dut.rx_last !== (rx_half == 1) ||
                    dut.rx_data !== rd_data[128*rx_half+:128])
                    fail("dma_rx_payload", "RX framing or low-byte-first data");
                rx_half = 1-rx_half;
                ++n_rx_beats;
            end
            if (dut.tx_valid && dut.tx_ready) begin
                if (!validating_tx || dut.tx_keep !== 16'hffff || dut.tx_last !== (tx_half == 1) ||
                    dut.tx_data !== expected_tx[128*tx_half+:128])
                    fail("dma_tx_payload", $sformatf("half=%0d expected=%h got=%h",
                        tx_half, expected_tx[128*tx_half+:128], dut.tx_data));
                tx_half = 1-tx_half;
                ++n_tx_beats;
            end
        end
    end

    task automatic wr(input logic [17:0] index, input logic [63:0] data);
        @(negedge clk); sr_addr = index; sr_wdata = data; sr_write = 1;
        @(negedge clk); sr_write = 0;
    endtask

    task automatic rd(input logic [17:0] index, output logic [63:0] data);
        @(negedge clk); sr_addr = index; sr_read = 1;
        @(posedge clk); #1;
        if (!sr_valid) fail("softreg_latency", $sformatf("addr=%h", index));
        data = sr_rdata;
        @(negedge clk); sr_read = 0;
    endtask

    task automatic reg_eq(input logic [17:0] index, input logic [63:0] expected);
        logic [63:0] data;
        rd(index, data);
        if (data !== expected)
            fail("softreg_value", $sformatf("reg=%h expected=%h got=%h", index, expected, data));
    endtask

    task automatic poll(input logic [17:0] index, input logic [63:0] mask, expected);
        logic [63:0] data;
        for (int n = 0; n < 100000; ++n) begin
            rd(index, data);
            if ((data & mask) === expected) return;
        end
        $fatal(1, "poll timeout: %s reg=%h mask=%h expected=%h got=%h", scenario, index, mask, expected, data);
    endtask

    task automatic load_word(input bit imem, input int addr, input logic [63:0] data);
        wr(5, 64'(addr)); wr(6, data); wr(7, imem ? 64'h0f03 : 64'hff01); wr(4, 4);
        poll(3, 'h1c, 8);
    endtask

    task automatic read_word(input bit imem, input int addr, input logic [63:0] expected);
        wr(5, 64'(addr)); wr(6, 0); wr(7, imem ? 2 : 0); wr(4, 4);
        poll(3, 'h1c, 8);
        reg_eq(8, expected);
    endtask

    task automatic core_reset;
        wr(4, 9);
        repeat (8) @(negedge clk);
        reg_eq(3, 1);
    endtask

    task automatic descriptor(input logic [63:0] host, device_addr, length, command);
        wr(16, host); wr(17, device_addr); wr(18, length); wr(19, command);
    endtask

    task automatic dma_ok(input logic [63:0] bytes);
        poll(20, 7, 2);
        reg_eq(21, bytes);
    endtask

    task automatic dma_bad(input logic [63:0] credited);
        poll(20, 3, 0);
        reg_eq(21, credited);
        reg_eq(15, 8);
    endtask

    task automatic wait_native(input bit writing, input logic [63:0] host);
        for (int n = 0; n < 1000; ++n) begin
            @(negedge pcie_clk);
            if (writing ? wr_req : rd_req) begin
                if ((writing ? wr_addr : rd_addr) !== host || (writing ? wr_bytes : rd_bytes) !== 26'd32)
                    fail("dma_descriptor", $sformatf("write=%b wanted host=%h got=%h", writing,
                        host, writing ? wr_addr : rd_addr));
                return;
            end
        end
        $fatal(1, "native request timeout: %s", scenario);
    endtask

    task automatic native_input(input logic [63:0] host, input bit [255:0] data,
                                input int hold_cycles = 5);
        wait_native(0, host);
        repeat (hold_cycles) begin
            @(negedge pcie_clk);
            if ({rd_req, rd_addr, rd_bytes} !== {1'b1, host, 26'd32})
                fail("dma_rd_stability", "native read request changed under stall");
        end
        rd_ack = 1;
        @(negedge pcie_clk); rd_ack = 0;
        repeat (5) @(negedge pcie_clk);
        if (rd_afull) fail("dma_rx_credit", "no credit when serving one 32-byte block");
        rd_data = data; rd_push = 1;
        @(negedge pcie_clk); rd_push = 0;
    endtask

    task automatic native_output(input logic [63:0] host, input bit [255:0] data,
                                 input logic [63:0] already_credited);
        wait_native(1, host);
        repeat (6) begin
            @(negedge pcie_clk);
            if ({wr_req, wr_addr, wr_bytes, wr_data} !== {1'b1, host, 26'd32, data})
                fail("dma_wr_stability", "wrong native payload or changed stalled request");
        end
        wr_ack = 1;
        @(negedge pcie_clk); wr_ack = 0;
        repeat (4) @(negedge pcie_clk);
        if (wr_data !== data) fail("dma_native_payload", "wrong D2H byte order");
        wr_pop = 1;
        @(negedge pcie_clk); wr_pop = 0;
        reg_eq(20, 1);
        reg_eq(21, already_credited);
        @(negedge pcie_clk); wr_done = 1;
        @(negedge pcie_clk); wr_done = 0;
    endtask

    task automatic queue_ddr(input bit write_cmd, input bit [25:0] address,
                             input bit [63:0] enables, input bit [511:0] payload);
        ddr_transaction request;
        request = {write_cmd, address, enables, payload};
        queue.push_back(request);
    endtask

    localparam logic [63:0] MAGIC = 64'h48414d4d45525631;
    localparam bit [255:0] A = 256'h9988776655443322_8102030405060708_90a0b0c0d0e0f001_1122334455667788;
    localparam bit [255:0] B = 256'hffeeddccbbaa9900_0123456789abcdef_0123098706540321_ffffffff00000000;
    localparam bit [25:0] LAST_DDR = 26'h1ffffff;
    task automatic read_write_targets;
        int d_addr, before_rd, before_wr, rx_before, tx_before;
        bit [63:0] target_addr;
        for (int target = 0; target < 3; ++target) begin
            scenario = $sformatf("DMA-target-%0d", target);
            target_addr = target == 0 ? 64'h7fffffc0 : 64'h800;
            d_addr = int'(target_addr);
            before_rd = n_rd; before_wr = n_wr;
            rx_before = n_rx_beats; tx_before = n_tx_beats;
            wr(4, 8);
            if (target == 0) begin
                queue_ddr(1, LAST_DDR, 64'h00000000ffffffff, {256'b0, A});
                queue_ddr(1, LAST_DDR, 64'hffffffff00000000, {B, 256'b0});
            end
            allow_rd = 1;
            descriptor('h1fe0, target_addr, 64, 64'(target*4 + 1));
            wait_native(0, 'h1fe0);
            reg_eq(20, 1); reg_eq(21, 0);
            wr(17, 0);      // Busy descriptor writes must leave the accepted target intact.
            reg_eq(15, 3); reg_eq(17, target_addr);
            native_input('h1fe0, A);
            wait_native(0, 'h2000);
            reg_eq(21, 32);
            native_input('h2000, B);
            dma_ok(64); allow_rd = 0;
            if (target != 0) begin
                for (int k = 0; k < (target == 1 ? 8 : 4); ++k) begin
                    if (target == 1) begin
                        read_word(1, d_addr + 4*k, {32'b0, A[k*32+:32]});
                        read_word(1, d_addr + 32 + 4*k, {32'b0, B[k*32+:32]});
                    end else begin
                        read_word(0, d_addr + 8*k, A[k*64+:64]);
                        read_word(0, d_addr + 32 + 8*k, B[k*64+:64]);
                    end
                end
            end else begin
                queue_ddr(0, LAST_DDR, 64'h00000000ffffffff, 0);
                queue_ddr(0, LAST_DDR, 64'hffffffff00000000, 0);
            end
            wr(4, 8);
            allow_wr = 1; validating_tx = 1; expected_tx = A;
            descriptor('h2fe0, target_addr, 64, 64'(target*4 + 3));
            native_output('h2fe0, A, 0); expected_tx = B;
            native_output('h3000, B, 32);
            dma_ok(64); allow_wr = 0; validating_tx = 0;
            if (n_rd != before_rd+2 || n_wr != before_wr+2 || n_rx_beats != rx_before+4 ||
                n_tx_beats != tx_before+4 || queue.size() != 0) fail("dma_counts", "unexpected descriptor/frame count");
            $display("HAMMER_DMA_TARGET %0d %0d %0d", target, n_rd-before_rd, n_wr-before_wr);
        end
        reg_eq(24, 6); reg_eq(25, 6);
    endtask

    task automatic invalid_descriptor(input logic [63:0] host, device_addr, bytes, command, error_code);
        wr(4, 8);
        descriptor(host, device_addr, bytes, command);
        reg_eq(20, 4); reg_eq(15, error_code);
        repeat (16) @(negedge clk);
    endtask

    task automatic identities;
        logic [63:0] words [0:11];
        logic [17:0] addresses [0:11];
        words = '{MAGIC, 64'h20000, 64'h24856, 64'h8926fc9c4e6256d9, 64'h8926fc9c4e6256d9,
                  64'd65536, 64'd64, 64'd128, 64'd0, 64'd0, 64'd0, 64'd0};
        addresses = '{18'd0, 18'd1, 18'd2, 18'd63, 18'h20000, 18'h20001, 18'h20002, 18'h20003,
                       18'h10000, 18'h20004, 18'h30000, 18'h3ffff};
        scenario = "softreg";
        if ({role_id, role_version, role_status} !== {32'h24856, 32'h20000, 32'h1} ||
            {asl_id, asl_version, asl_status} !== {role_id, role_version, role_status})
            fail("identity_pins", "wrong shell or role identity");
        for (int k = 0; k < 12; ++k) begin
            @(negedge clk); sr_read = 1; sr_b_read = 1; sr_addr = addresses[k];
            #1;
            if (k != 0 && (!sr_valid || sr_rdata !== words[k-1]))
                fail("softreg_sample_hold", $sformatf("previous address=%h next=%h", addresses[k-1], sr_addr));
            @(posedge clk); #1;
            if (!sr_valid || sr_rdata !== words[k] || !sr_b_valid || sr_b_data !== 0)
                fail("softreg_sample", $sformatf("addr=%h expected=%h got=%h", sr_addr, words[k], sr_rdata));
        end
        @(negedge clk); sr_read = 0; sr_b_read = 0;
        @(posedge clk); #1;
        if (sr_valid || sr_b_valid) fail("softreg_valid", "unexpected idle read valid");
        wr('h10005, 65536); reg_eq(15, 5); reg_eq(5, 0);
        wr(4, 3); reg_eq(15, 1);
        wr(4, 16); reg_eq(15, 2);
        wr(5, 64'h100000000); wr(4, 4); reg_eq(15, 4); reg_eq(3, 'h11);
    endtask

    int fd, instructions, datasets;
    logic [31:0] program_words[0:255];
    task automatic workloads;
        int count, retired, n_queue, before_reads, before_writes;
        logic [63:0] a, b, expected, trap, cycles, r_before, w_before, r_after, w_after, enables;
        logic [25:0] address;
        logic [511:0] data;
        bit write_cmd;
        logic [63:0] expected_words[0:255];
        string tape;
        if (!$value$plusargs("workload=%s", tape)) $fatal(1, "missing workload tape");
        fd = $fopen(tape, "r");
        if (!fd || $fscanf(fd, "%d %d", instructions, datasets) != 2 || instructions > 256)
            $fatal(1, "invalid workload header");
        for (int k = 0; k < instructions; ++k)
            if ($fscanf(fd, "%h", program_words[k]) != 1) $fatal(1, "bad program word");
        for (int dataset = 0; dataset < datasets; ++dataset) begin
            if ($fscanf(fd, "%s %d %d %h %d", scenario, count, retired, trap, n_queue) != 5 ||
                count < 1 || count > 64 || n_queue != 8*count) $fatal(1, "invalid workload dataset header");
            core_reset();
            for (int k = 0; k < instructions; ++k) load_word(1, k*4, {32'b0, program_words[k]});
            load_word(0, 0, 64'(count));
            for (int k = 0; k < count; ++k) begin
                if ($fscanf(fd, "%h %h", a, b) != 2) $fatal(1, "invalid operand row");
                load_word(0, 'h1000+k*16, a); load_word(0, 'h1008+k*16, b);
            end
            for (int k = 0; k < 4*count; ++k) begin
                if ($fscanf(fd, "%h", expected) != 1) $fatal(1, "invalid expected word");
                expected_words[k] = expected;
                load_word(0, 'h2000+k*8, ~expected);
            end
            for (int k = 0; k < n_queue; ++k) begin
                if ($fscanf(fd, "%d %h %h %h", write_cmd, address, enables, data) != 4)
                    $fatal(1, "invalid DDR expectation row");
                queue_ddr(write_cmd, address, enables, data);
            end
            before_reads = ddr_reads; before_writes = ddr_writes;
            rd(22, r_before); rd(23, w_before);
            hold_ready = 1;
            wr(4, 2);
            wait (ddr_write);
            wr(5, 0); wr(4, 4); reg_eq(15, 7);   // Host cannot own scratchpad while running.
            invalid_descriptor('h1000, 0, 32, 9, 7);
            repeat (8) @(negedge ddr_clk);
            hold_ready = 0;
            poll(3, 3, 3);
            reg_eq(11, trap); reg_eq(12, 3); reg_eq(14, 64'(retired)); rd(13, cycles);
            rd(22, r_after); rd(23, w_after);
            if (cycles <= 64'(retired) || queue.size() != 0 || pending ||
                r_after-r_before != 64'(4*count) || w_after-w_before != 64'(4*count) ||
                ddr_reads-before_reads != 4*count || ddr_writes-before_writes != 4*count)
                fail("ddr_count", "workload retirement/traffic incomplete");
            for (int k = 0; k < 4*count; ++k) read_word(0, 'h2000+8*k, expected_words[k]);
            wr(4, 2); reg_eq(15, 7); reg_eq(13, cycles);
            $display("HAMMER_VECTOR %s %0d %0d %0d %0d", scenario, count, cycles,
                     r_after-r_before, w_after-w_before);
        end
        $fclose(fd);
    endtask

    task automatic partial_and_aperture;
        scenario = "ddr-partial-and-aperture";
        core_reset();
        load_word(1,  0, 'h400100b7); // lui x1,0x40010
        load_word(1,  4, 'hfff08093); // addi x1,x1,-1
        load_word(1,  8, 'h08100113); // addi x2,x0,0x81
        load_word(1, 12, 'h00208023); // sb x2,0(x1)
        load_word(1, 16, 'h00008183); // lb x3,0(x1)
        load_word(1, 20, 'h00108083); // lb x1,1(x1), outside the aperture
        load_word(1, 24, 'h00208023); // poisoned store behind the fault
        queue_ddr(1, 26'h3ff, 64'h8000000000000000, {8'h81, 504'b0});
        queue_ddr(0, 26'h3ff, '1, 0);
        wr(4, 2); poll(3, 3, 3);
        reg_eq(11, 20); reg_eq(12, 5); reg_eq(14, 5);
        wr(9, 3); reg_eq(10, 64'hffffffffffffff81);
        if (queue.size() != 0) fail("ddr_count", "partial access did not complete");
    endtask

    task automatic resets_and_ownership;
        int errors;
        scenario = "ddr-arbitration";
        core_reset();
        load_word(1, 0, 'h400000b7); load_word(1, 4, 'h0180b103); load_word(1, 8, 'h00100073);
        queue_ddr(0, LAST_DDR, 64'h00000000ffffffff, 0);
        queue_ddr(0, 0, '1, 0);
        hold_reply = 1; allow_wr = 1; validating_tx = 1; expected_tx = A;
        descriptor('h4000, 'h7fffffc0, 32, 3);
        wait (pending);
        wr(4, 2);
        repeat (25) @(negedge ddr_clk);
        if (queue.size() != 1 || !pending) fail("ddr_ownership", "pending read ownership lost");
        hold_reply = 0;
        native_output('h4000, A, 0); dma_ok(32);
        allow_wr = 0; validating_tx = 0;
        poll(3, 3, 3); reg_eq(11, 8); reg_eq(12, 3);
        if (queue.size() != 0) fail("ddr_count", "queued arbitration read lost");

        scenario = "ddr-role-only-reset";
        core_reset();
        hold_reply = 1;
        queue_ddr(0, 0, '1, 0);
        wr(4, 2);
        wait (pending);
        @(negedge clk); rst = 1;
        repeat (8) @(negedge clk);
        rst = 0;
        repeat (24) @(negedge clk);
        if (!pending) fail("ddr_ownership", "Role reset unexpectedly reset the physical read");
        hold_reply = 0;
        wait (!pending);
        repeat (24) @(negedge clk);
        reg_eq(3, 1);
        load_word(1, 0, 'h400030b7);
        ddr_memory['hc0][255:192] = 64'h8401dec0de881235;
        queue_ddr(0, 26'hc0, '1, 0);
        wr(4, 2); poll(3, 3, 3);
        reg_eq(11, 8); reg_eq(12, 3);
        wr(9, 2); reg_eq(10, 64'h8401dec0de881235);
        load_word(1, 0, 'h400000b7);

        scenario = "ddr-ddr-only-reset";
        core_reset();
        hold_reply = 1;
        queue_ddr(0, 0, '1, 0);
        wr(4, 2);
        wait (pending);
        @(negedge ddr_clk); ddr_rst = 1;
        repeat (5) @(negedge ddr_clk);
        ddr_rst = 0; hold_reply = 0;
        poll(3, 3, 3); reg_eq(11, 4); reg_eq(12, 5); reg_eq(14, 1);
        reg_eq(0, MAGIC);

        scenario = "ddr-cancel-drains-pcie";
        core_reset(); allow_rd = 1;
        descriptor('h4060, 0, 32, 1);
        wait_native(0, 'h4060);
        @(negedge ddr_clk); ddr_rst = 1;
        dma_bad(0);
        native_input('h4060, B);
        repeat (20) @(negedge ddr_clk);
        ddr_rst = 0; allow_rd = 0;
        repeat (20) @(negedge clk);
        dma_bad(0);
        if (queue.size() != 0) fail("ddr_count", "canceled frame committed DDR");

        scenario = "pcie-error-completion";
        wr(4, 8);
        errors = n_cpl_errors;
        allow_rd = 1;
        descriptor('h4080, 'h800, 32, 9);
        wait_native(0, 'h4080);
        wr_done = 1;    // Illegal native write completion faults the active read.
        @(negedge pcie_clk); wr_done = 0;
        dma_bad(0);
        repeat (24) @(negedge clk);
        if (n_cpl_errors != errors + 1 || !dut.role_abort)
            fail("dma_abort_completion", "fault completion was not retired exactly once");
        allow_rd = 0;
        @(negedge pcie_clk); pcie_rst = 1;
        repeat (7) @(negedge pcie_clk);
        pcie_rst = 0;
        repeat (24) @(negedge clk);
        reg_eq(0, MAGIC); read_word(0, 'h800, A[63:0]);

        scenario = "role-reset-unsettled-credit";
        wr(4, 8); allow_rd = 1;
        descriptor('h4100, 'h800, 32, 9);
        wait_native(0, 'h4100);
        @(negedge clk); rst = 1;
        repeat (8) @(negedge clk);
        rst = 0; allow_rd = 0;
        repeat (24) @(negedge clk);
        invalid_descriptor('h4120, 'h800, 32, 9, 8);
        @(negedge pcie_clk); pcie_rst = 1;
        repeat (7) @(negedge pcie_clk);
        pcie_rst = 0;
        repeat (25) @(negedge clk);
        read_word(0, 'h800, A[63:0]);

        scenario = "pcie-reset-abort-and-recovery";
        wr(4, 8); allow_rd = 1;
        descriptor('h4140, 'h800, 32, 9);
        wait_native(0, 'h4140);
        @(negedge pcie_clk); pcie_rst = 1;
        dma_bad(0);
        repeat (7) @(negedge pcie_clk);
        pcie_rst = 0; allow_rd = 0;
        repeat (24) @(negedge clk);
        read_word(0, 'h800, A[63:0]);
        wr(4, 8); allow_rd = 1;
        descriptor('h4160, 'h800, 32, 9);
        native_input('h4160, B); dma_ok(32); allow_rd = 0;
        read_word(0, 'h800, B[63:0]);
        $display("HAMMER_RESET DDR_ROLE_PCIE settled");
    endtask

    initial begin
        repeat (8) @(negedge ddr_clk);
        @(negedge clk); rst = 0;
        @(negedge pcie_clk); pcie_rst = 0;
        @(negedge ddr_clk); ddr_rst = 0;
        repeat (25) @(negedge clk);
        identities();
        if ($test$plusargs("dma_first")) read_write_targets();
        workloads();
        partial_and_aperture();
        scenario = "invalid-dma";
        invalid_descriptor('h1001, 0, 32, 1, 4);
        invalid_descriptor('h1000, 16, 32, 1, 4);
        invalid_descriptor('h1000, 0, 0, 1, 4);
        invalid_descriptor('h1000, 0, 33, 1, 4);
        invalid_descriptor('h1000, 0, 4128, 1, 4);
        invalid_descriptor(64'hffffffffffffffe0, 0, 32, 1, 4);
        invalid_descriptor('h1000, 64'hffffffffffffffe0, 64, 1, 4);
        invalid_descriptor('h1000, 'h7fffffe0, 64, 1, 4);
        invalid_descriptor('h1000, 'h10000, 32, 5, 4);
        invalid_descriptor('h1000, 'h10000, 32, 9, 4);
        invalid_descriptor('h1000, 0, 32, 13, 2);
        read_write_targets();
        resets_and_ownership();
        @(negedge clk); peer_start = 1;
        wait (peer_done);
        repeat (32) @(negedge clk);
        if (ready_stalls == 0 || delayed_reads == 0 || pending || queue.size() != 0)
            fail("coverage", "no actual DDR stall/delay or unsettled transaction");
        $display("HAMMER_DDR_STALLS %0d DELAYED_READS %0d", ready_stalls, delayed_reads);
        $display("HAMMER_PASS softshell");
        $finish;
    end

    initial begin
        #10000000;
        $fatal(1, "SoftShell timed out in %s", scenario);
    end
endmodule

module hammer_dma_peer(input bit clk, enable, output bit finished);
    bit rst_n, cancel, block_valid, block_write, dma_cmd_ready;
    wire block_ready, transport_unavailable, block_done, block_error, rx_block, tx_block;
    bit [63:0] block_addr;
    bit [255:0] block_wdata;
    wire [255:0] block_rdata;
    wire dma_cmd_valid, dma_cmd_write, dma_cpl_ready, dma_tx_valid, dma_tx_last, dma_rx_ready;
    wire [63:0] dma_cmd_addr;
    wire [25:0] dma_cmd_bytes;
    wire [127:0] dma_tx_data;
    wire [15:0] dma_tx_keep;
    bit dma_cpl_valid, dma_cpl_error, dma_abort, dma_tx_ready, dma_rx_valid, dma_rx_last;
    bit [127:0] dma_rx_data;
    bit [15:0] dma_rx_keep;
    hammer_dma_block dut (.*);
    localparam bit [63:0] ADDRESS = 64'h1000ffe0;
    localparam bit [127:0] LOW = 128'hfeca531290323841_0123abcdedcba321;
    localparam bit [127:0] HIGH = 128'h87456921f0eabcd0_86754321cdef1248;

    task automatic cmp(input bit predicate, input string field);
        if (!predicate) begin
            $display("HAMMER_MISMATCH dma_peer_%s controlled role interface", field);
            $fatal(1, "DMA transaction comparison");
        end
    endtask

    task automatic launch(input bit write_cmd);
        @(negedge clk);
        cmp(block_ready && !transport_unavailable && !block_done, "launch_credit");
        block_valid = 1;
        block_write = write_cmd;
        block_addr = ADDRESS;
        block_wdata = {HIGH, LOW};
        @(negedge clk);
        block_valid = 0;
        block_write = !write_cmd;
        block_addr = 0;
        block_wdata = 0;
        repeat (5) begin
            cmp(dma_cmd_valid && dma_cmd_write === write_cmd && dma_cmd_addr === ADDRESS &&
                dma_cmd_bytes === 26'd32 && !dma_tx_valid && !block_done && !block_ready, "command_hold");
            @(negedge clk);
        end
        dma_cmd_ready = 1;
        @(negedge clk);
        dma_cmd_ready = 0;
    endtask

    task automatic completion(input bit failed);
        @(negedge clk);
        cmp(dma_cpl_ready && !block_done, "completion_credit");
        dma_cpl_valid = 1;
        dma_cpl_error = failed;
        @(negedge clk);
        dma_cpl_valid = 0;
        dma_cpl_error = 0;
    endtask

    task automatic receive(input bit second);
        cmp(dma_rx_ready && !block_done, "receive_ready");
        dma_rx_valid = 1;
        dma_rx_keep = '1;
        dma_rx_last = second;
        dma_rx_data = second ? HIGH : LOW;
        @(negedge clk);
        dma_rx_valid = 0;
        dma_rx_last = 0;
        dma_rx_data = 0;
    endtask

    initial begin
        wait (enable);
        repeat (3) @(negedge clk);
        rst_n = 1;
        launch(1);
        for (int half = 0; half < 2; ++half) begin
            repeat (5) begin
                cmp(dma_tx_valid && dma_tx_keep === 16'hffff && dma_tx_last === (half == 1) &&
                    dma_tx_data === (half == 1 ? HIGH : LOW) && !block_done, "tx_hold");
                @(negedge clk);
            end
            dma_tx_ready = 1;
            @(negedge clk);
            dma_tx_ready = 0;
        end
        repeat (6) begin
            cmp(!block_done && !dma_tx_valid && !block_ready, "uncompleted_tx");
            @(negedge clk);
        end
        completion(0);
        cmp(block_done && !block_error, "settled_tx");
        repeat (2) @(negedge clk);
        for (int completion_first = 0; completion_first <= 1; ++completion_first) begin
            launch(0);
            if (completion_first == 1) completion(0);
            receive(0);
            repeat (5) begin
                cmp(!block_done && !block_ready, "incomplete_rx");
                @(negedge clk);
            end
            receive(1);
            if (completion_first == 0) begin
                cmp(!block_done && !block_ready, "uncompleted_rx");
                completion(0);
            end
            cmp(block_done && !block_error && block_rdata === {HIGH, LOW}, "settled_rx");
            repeat (2) @(negedge clk);
        end
        $display("HAMMER_DMA_PEER held_commands_streams and both_completion_orders");
        finished = 1;
    end
endmodule
