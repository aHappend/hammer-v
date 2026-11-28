`default_nettype none

module Role_HammerV4 #(
    parameter integer IMEM_WORDS = 16384,
    parameter integer DMEM_WORDS = 8192,
    parameter integer PRED_MODE = 1,
    parameter integer BTB_ENTRIES = 16,
    parameter integer ICACHE_LINES = 64,
    parameter integer DCACHE_LINES = 64,
    parameter integer LEGACY_TRAPS = 0,
    parameter integer ITLB_ENTRIES = 8,
    parameter integer DTLB_ENTRIES = 8,
    parameter integer BOOT_ENABLE = 1
) (
    input wire clk, reset,
    input wire reg_read, reg_write,
    input wire [17:0] reg_addr,
    input wire [63:0] reg_wdata,
    output reg [63:0] reg_rdata,
    output reg reg_rvalid,
    output wire [31:0] role_id, role_version, role_status,

    input wire ddr_clk, ddr_reset, amm_ready,
    output wire amm_read, amm_write,
    output wire [25:0] amm_address,
    input wire [511:0] amm_readdata,
    output wire [511:0] amm_writedata,
    output wire [6:0] amm_burstcount,
    output wire [63:0] amm_byteenable,
    input wire amm_readdatavalid,

    output wire dma_cmd_valid, dma_cmd_write,
    input wire dma_cmd_ready,
    output wire [63:0] dma_cmd_addr,
    output wire [25:0] dma_cmd_bytes,
    input wire dma_cpl_valid, dma_cpl_error,
    output wire dma_cpl_ready,
    input wire dma_abort,
    output wire dma_tx_valid, dma_tx_last,
    input wire dma_tx_ready,
    output wire [127:0] dma_tx_data,
    output wire [15:0] dma_tx_keep,
    input wire dma_rx_valid, dma_rx_last,
    output wire dma_rx_ready,
    input wire [127:0] dma_rx_data,
    input wire [15:0] dma_rx_keep
);
    localparam [63:0] MAGIC = 64'h4841_4d4d_4552_5634;
    localparam [31:0] ROLE_ID = 32'h0002_4859;
    localparam [31:0] ROLE_VERSION = 32'h0002_0000;
    localparam [3:0] CMD_IDLE = 0, HOST_SEND = 1, HOST_WAIT = 2,
        START_SEND = 3, START_WAIT = 4, HALT_WAIT = 5, RESET_WAIT = 6,
        EXT_SEND = 7, EXT_WAIT = 8;
    localparam [7:0] ERR_BUSY = 1, ERR_COMMAND = 2, ERR_HOST = 3,
        ERR_ADDRESS = 4, ERR_DMA = 5, ERR_CPU = 6, ERR_INTERFACE = 7;

    wire ctrl_rst_n, cpu_rst_n;
    reg soft_reset_q;
    hammer_bedrock_reset u_control_reset (.clk(clk), .arst(reset), .rst_n(ctrl_rst_n));
    hammer_bedrock_reset u_cpu_reset (
        .clk(clk), .arst(!ctrl_rst_n || soft_reset_q), .rst_n(cpu_rst_n)
    );

    reg [3:0] command_state;
    reg done_sticky, error_sticky;
    reg [7:0] error_code;
    reg [63:0] host_offset, host_data, host_descriptor, last_host_data;
    reg [31:0] host_offset_q;
    reg [63:0] host_data_q;
    reg [7:0] host_strb_q;
    reg host_imem_q, host_write_q;
    reg [4:0] debug_index;
    reg [63:0] last_trap_pc, last_trap_cause, last_trap_tval;
    reg [63:0] retirement_count, cycle_count;
    reg [63:0] dma_host_address, dma_ddr_address, dma_length;
    reg [63:0] external_address, external_wdata, last_external_data;
    reg [63:0] external_addr_q, external_data_q;
    reg external_write_q;
    reg [63:0] completion_sequence;
    wire [63:0] dma_completed, ddr_read_count, ddr_write_count, pcie_payload_count;
    wire [63:0] ddr_stall_count, ddr_read_beats, ddr_burst_count;
    wire command_busy = command_state != CMD_IDLE;
    wire dma_busy, dma_draining, dma_complete, dma_interface_error, dma_frame_error;
    wire boot_ready, boot_error;
    wire halted, host_ready, host_rsp_valid, host_rsp_error, trap_valid, retire_valid;
    wire [63:0] host_rdata, debug_data, trap_pc, trap_cause, trap_tval;
    assign role_id = ROLE_ID;
    assign role_version = ROLE_VERSION;
    assign role_status = {16'b0, error_code, 3'b0, error_sticky,
        done_sticky, dma_busy, command_busy, halted};

    wire legacy_awvalid, legacy_awready, legacy_wvalid, legacy_wready, legacy_bvalid, legacy_bready;
    wire legacy_arvalid, legacy_arready, legacy_rvalid, legacy_rready;
    wire [63:0] awaddr, araddr;
    wire [63:0] wdata, rdata;
    wire [7:0] wstrb;
    wire awvalid, awready, wvalid, wready, wlast, bvalid, bready;
    wire arvalid, arready, rvalid, rready;
    wire [1:0] bresp, rresp;

    wire [63:0] coh_addr, coh_wdata, coh_rdata;
    wire [7:0] coh_len;
    wire [1:0] coh_bresp, coh_rresp;
    wire coh_awvalid, coh_awready, coh_wvalid, coh_wready, coh_wlast, coh_bvalid, coh_bready;
    wire coh_arvalid, coh_arready, coh_rvalid, coh_rready, coh_rlast;
    hammer_v4_top #(
        .IMEM_WORDS(IMEM_WORDS), .DMEM_WORDS(DMEM_WORDS),
        .PRED_MODE(PRED_MODE), .BTB_ENTRIES(BTB_ENTRIES),
        .ICACHE_LINES(ICACHE_LINES), .DCACHE_LINES(DCACHE_LINES),
        .LEGACY_TRAPS(LEGACY_TRAPS), .ITLB_ENTRIES(ITLB_ENTRIES), .DTLB_ENTRIES(DTLB_ENTRIES),
        .BOOT_ENABLE(BOOT_ENABLE)
    ) u_hammer_v4_top (
        .clk(clk), .rst_n(cpu_rst_n),
        .boot_ready(boot_ready), .boot_error(boot_error),
        .start(command_state == START_SEND),
        .halt_req(command_state == HALT_WAIT), .uart_rx(1'b1), .uart_tx(), .plic_sources(31'b0),
        .irq_meip(1'b0), .irq_seip(1'b0),
        .host_valid(command_state == HOST_SEND),
        .host_write(host_write_q), .host_imem(host_imem_q),
        .host_addr(host_offset_q), .host_wdata(host_data_q),
        .host_wstrb(host_strb_q), .dbg_raddr(debug_index),
        .halted(halted), .host_ready(host_ready),
        .host_rsp_valid(host_rsp_valid), .host_rsp_error(host_rsp_error),
        .host_rdata(host_rdata), .dbg_rdata(debug_data),
        .trap_valid(trap_valid), .trap_pc(trap_pc), .trap_cause(trap_cause),
        .trap_tval(trap_tval), .retire_valid(retire_valid),
        .retire_pc(), .retire_next_pc(), .retire_insn(), .retire_priv(),
        .retire_rd_we(), .retire_rd(), .retire_rd_data(),
        .retire_mem_valid(), .retire_mem_write(), .retire_mem_addr(),
        .retire_mem_wmask(), .retire_mem_wdata(), .retire_mem_rdata(),
        .stall_load_use(), .stall_mem(), .stall_muldiv(),
        .redirect_valid(), .redirect_pc(), .ex_valid(), .ex_pc(),
        .ex_rs1_sel(), .ex_rs2_sel(), .ex_store_sel(),
        .trap_target_priv(), .trap_interrupt(),
        .m_axi_awaddr(), .m_axi_awprot(), .m_axi_awvalid(legacy_awvalid),
        .m_axi_awready(legacy_awready), .m_axi_wdata(), .m_axi_wstrb(),
        .m_axi_wvalid(legacy_wvalid), .m_axi_wready(legacy_wready), .m_axi_bresp(2'b11),
        .m_axi_bvalid(legacy_bvalid), .m_axi_bready(legacy_bready),
        .m_axi_araddr(), .m_axi_arprot(), .m_axi_arvalid(legacy_arvalid),
        .m_axi_arready(legacy_arready), .m_axi_rdata(64'b0), .m_axi_rresp(2'b11),
        .m_axi_rvalid(legacy_rvalid), .m_axi_rready(legacy_rready),
        .m_mem_axi_awid(), .m_mem_axi_awaddr(awaddr), .m_mem_axi_awlen(), .m_mem_axi_awsize(),
        .m_mem_axi_awburst(), .m_mem_axi_awlock(), .m_mem_axi_awcache(), .m_mem_axi_awprot(), .m_mem_axi_awqos(),
        .m_mem_axi_awvalid(awvalid), .m_mem_axi_awready(awready),
        .m_mem_axi_wdata(wdata), .m_mem_axi_wstrb(wstrb), .m_mem_axi_wlast(wlast),
        .m_mem_axi_wvalid(wvalid), .m_mem_axi_wready(wready),
        .m_mem_axi_bid(4'b0), .m_mem_axi_bresp(bresp), .m_mem_axi_bvalid(bvalid), .m_mem_axi_bready(bready),
        .m_mem_axi_arid(), .m_mem_axi_araddr(araddr), .m_mem_axi_arlen(), .m_mem_axi_arsize(),
        .m_mem_axi_arburst(), .m_mem_axi_arlock(), .m_mem_axi_arcache(), .m_mem_axi_arprot(), .m_mem_axi_arqos(),
        .m_mem_axi_arvalid(arvalid), .m_mem_axi_arready(arready),
        .m_mem_axi_rid(4'b0), .m_mem_axi_rdata(rdata), .m_mem_axi_rresp(rresp),
        .m_mem_axi_rlast(1'b1), .m_mem_axi_rvalid(rvalid), .m_mem_axi_rready(rready),
        .s_acc_axi_awid(4'b0), .s_acc_axi_awaddr(coh_addr), .s_acc_axi_awlen(coh_len), .s_acc_axi_awsize(3'd3),
        .s_acc_axi_awburst(2'b01), .s_acc_axi_awlock(1'b0), .s_acc_axi_awcache(4'b0),
        .s_acc_axi_awprot(3'b0), .s_acc_axi_awqos(4'b0),
        .s_acc_axi_awvalid(coh_awvalid), .s_acc_axi_awready(coh_awready),
        .s_acc_axi_wdata(coh_wdata), .s_acc_axi_wstrb(8'hff), .s_acc_axi_wlast(coh_wlast),
        .s_acc_axi_wvalid(coh_wvalid), .s_acc_axi_wready(coh_wready),
        .s_acc_axi_bid(), .s_acc_axi_bresp(coh_bresp), .s_acc_axi_bvalid(coh_bvalid), .s_acc_axi_bready(coh_bready),
        .s_acc_axi_arid(4'b0), .s_acc_axi_araddr(coh_addr), .s_acc_axi_arlen(coh_len), .s_acc_axi_arsize(3'd3),
        .s_acc_axi_arburst(2'b01), .s_acc_axi_arlock(1'b0), .s_acc_axi_arcache(4'b0),
        .s_acc_axi_arprot(3'b0), .s_acc_axi_arqos(4'b0),
        .s_acc_axi_arvalid(coh_arvalid), .s_acc_axi_arready(coh_arready),
        .s_acc_axi_rid(), .s_acc_axi_rdata(coh_rdata), .s_acc_axi_rresp(coh_rresp),
        .s_acc_axi_rlast(coh_rlast), .s_acc_axi_rvalid(coh_rvalid), .s_acc_axi_rready(coh_rready)
    );
    hammer_bedrock_axil_decerr u_legacy_decerr (
        .clk(clk), .rst_n(cpu_rst_n),
        .awvalid(legacy_awvalid), .wvalid(legacy_wvalid), .bready(legacy_bready),
        .arvalid(legacy_arvalid), .rready(legacy_rready),
        .awready(legacy_awready), .wready(legacy_wready), .bvalid(legacy_bvalid),
        .arready(legacy_arready), .rvalid(legacy_rvalid)
    );

    wire ddr_online, ddr_req_ready, ddr_rsp_valid, ddr_req_valid, ddr_req_write, ddr_req_burst;
    wire [25:0] ddr_req_address;
    wire [511:0] ddr_req_data;
    wire [63:0] ddr_req_mask;
    wire [1023:0] ddr_rsp_data;
    wire cpu_idle, cpu_error;
    hammer_bedrock_axi u_cpu_ddr (
        .clk(clk), .rst_n(cpu_rst_n),
        .awaddr(awaddr), .awvalid(awvalid), .awready(awready),
        .wdata(wdata), .wstrb(wstrb), .wvalid(wvalid), .wready(wready), .wlast(wlast),
        .bresp(bresp), .bvalid(bvalid), .bready(bready),
        .araddr(araddr), .arvalid(arvalid), .arready(arready),
        .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(rready),
        .req_valid(ddr_req_valid), .req_ready(ddr_req_ready), .req_write(ddr_req_write), .req_burst(ddr_req_burst),
        .req_address(ddr_req_address), .req_writedata(ddr_req_data), .req_byteenable(ddr_req_mask),
        .rsp_valid(ddr_rsp_valid), .rsp_data(ddr_rsp_data), .online(ddr_online),
        .idle(cpu_idle), .transport_error(cpu_error)
    );

    wire host_description_ok = host_descriptor[63:16] == 0 &&
        host_descriptor[7:2] == 0 && host_offset[63:32] == 0 &&
        (host_descriptor[0] ?
            (host_offset[1:0] == 0 && host_offset < IMEM_WORDS * 64'd4 &&
             host_data[63:32] == 0 && host_descriptor[15:12] == 0) :
            (host_offset[2:0] == 0 && host_offset < DMEM_WORDS * 64'd8));
    wire [21:0] host_low_end = {1'b0, dma_host_address[25:5]} + {1'b0, dma_length[25:5]};
    wire [26:0] ddr_end = {1'b0, dma_ddr_address[30:5]} + {6'b0, dma_length[25:5]};
    wire dma_description_ok = dma_length[25:5] != 0 && dma_length[63:26] == 0 &&
        dma_length[4:0] == 0 && dma_host_address[4:0] == 0 &&
        dma_ddr_address[4:0] == 0 && dma_ddr_address[63:31] == 0 &&
        !((&dma_host_address[63:26]) && host_low_end > 22'd2097152) && ddr_end <= 27'd67108864;
    wire dma_issue_busy = dma_busy || command_busy || !boot_ready;
    wire dma_start = reg_write && reg_addr == 20 && !dma_issue_busy &&
        dma_description_ok && reg_wdata[63:1] == 0 && ddr_online && !dma_abort && !dma_draining;

    wire ctrl_write = reg_write && reg_addr == 2;
    wire [2:0] ctrl_op = reg_wdata[2:0];
    wire ctrl_valid = reg_wdata[63:4] == 0 &&
        (ctrl_op == 0 || ctrl_op == 1 || ctrl_op == 2 || ctrl_op == 4);
    wire start_allowed = boot_ready && halted && host_ready && !(LEGACY_TRAPS != 0 && trap_valid);
    wire reset_allowed = cpu_idle && (!ddr_online || ddr_req_ready);
    wire ctrl_allowed = ctrl_valid && (ctrl_op == 0 || (!command_busy && !dma_busy && cpu_rst_n &&
        (ctrl_op != 1 || start_allowed) && (ctrl_op != 4 || reset_allowed)));
    wire clear_sticky = ctrl_write && ctrl_allowed && reg_wdata[3];
    wire clear_complete = clear_sticky && ctrl_op == 0;
    wire reset_start = ctrl_write && ctrl_allowed && ctrl_op == 4;

    wire external_good = external_address[63:31] == 33'd1 && external_address[2:0] == 0;
    wire coh_ready, coh_response, coh_error;
    wire [1023:0] coh_words;
    wire dma_mem_valid, dma_mem_write;
    wire [63:0] dma_mem_addr;
    wire [4:0] dma_mem_words;
    wire [1023:0] dma_mem_data;
    wire external_send = command_state == EXT_SEND;
    hammer_bedrock_coherent u_coherent (
        .clk(clk), .rst_n(cpu_rst_n),
        .req_valid(external_send || dma_mem_valid), .req_ready(coh_ready),
        .req_write(dma_busy ? dma_mem_write : external_send && external_write_q),
        .req_addr(dma_busy ? dma_mem_addr : external_addr_q),
        .req_words(dma_busy ? dma_mem_words : 5'd1),
        .req_wdata(dma_busy ? dma_mem_data : {960'b0, external_data_q}),
        .rsp_valid(coh_response), .rsp_error(coh_error), .rsp_rdata(coh_words),
        .axi_addr(coh_addr), .axi_len(coh_len), .axi_wdata(coh_wdata),
        .axi_awvalid(coh_awvalid), .axi_awready(coh_awready),
        .axi_wvalid(coh_wvalid), .axi_wready(coh_wready), .axi_wlast(coh_wlast),
        .axi_bvalid(coh_bvalid), .axi_bready(coh_bready), .axi_bresp(coh_bresp),
        .axi_arvalid(coh_arvalid), .axi_arready(coh_arready),
        .axi_rvalid(coh_rvalid), .axi_rready(coh_rready), .axi_rlast(coh_rlast),
        .axi_rdata(coh_rdata), .axi_rresp(coh_rresp)
    );
    hammer_bedrock_dma u_dma (
        .clk(clk), .rst_n(ctrl_rst_n), .clear_counts(reset_start),
        .start(dma_start), .direction(reg_wdata[0]), .host_address(dma_host_address),
        .ddr_address(dma_ddr_address[30:5]), .length(dma_length[25:5]),
        .busy(dma_busy), .draining(dma_draining), .complete(dma_complete), .interface_error(dma_interface_error),
        .frame_error(dma_frame_error), .completed_bytes(dma_completed),
        .pcie_payload_count(pcie_payload_count),
        .ddr_online(ddr_online), .mem_req_valid(dma_mem_valid), .mem_req_ready(coh_ready),
        .mem_req_write(dma_mem_write), .mem_req_addr(dma_mem_addr), .mem_req_words(dma_mem_words),
        .mem_req_wdata(dma_mem_data), .mem_rsp_valid(coh_response && dma_busy), .mem_rsp_error(coh_error),
        .mem_rsp_rdata(coh_words),
        .dma_cmd_valid(dma_cmd_valid), .dma_cmd_write(dma_cmd_write), .dma_cmd_ready(dma_cmd_ready),
        .dma_cmd_addr(dma_cmd_addr), .dma_cmd_bytes(dma_cmd_bytes),
        .dma_cpl_valid(dma_cpl_valid), .dma_cpl_error(dma_cpl_error),
        .dma_cpl_ready(dma_cpl_ready), .dma_abort(dma_abort),
        .dma_tx_valid(dma_tx_valid), .dma_tx_last(dma_tx_last), .dma_tx_ready(dma_tx_ready),
        .dma_tx_data(dma_tx_data), .dma_tx_keep(dma_tx_keep),
        .dma_rx_valid(dma_rx_valid), .dma_rx_last(dma_rx_last), .dma_rx_ready(dma_rx_ready),
        .dma_rx_data(dma_rx_data), .dma_rx_keep(dma_rx_keep)
    );

    hammer_bedrock_ddr u_ddr (
        .clk(clk), .rst_n(ctrl_rst_n), .clear_counts(reset_start), .online(ddr_online),
        .req_valid(ddr_req_valid), .req_ready(ddr_req_ready),
        .req_write(ddr_req_write), .req_burst(ddr_req_burst), .req_address(ddr_req_address),
        .req_writedata(ddr_req_data), .req_byteenable(ddr_req_mask),
        .rsp_valid(ddr_rsp_valid), .rsp_data(ddr_rsp_data),
        .read_count(ddr_read_count), .write_count(ddr_write_count), .stall_count(ddr_stall_count),
        .read_beats(ddr_read_beats), .burst_count(ddr_burst_count),
        .ddr_clk(ddr_clk), .ddr_reset(ddr_reset), .amm_ready(amm_ready),
        .amm_read(amm_read), .amm_write(amm_write), .amm_address(amm_address),
        .amm_writedata(amm_writedata), .amm_byteenable(amm_byteenable),
        .amm_burstcount(amm_burstcount), .amm_readdata(amm_readdata),
        .amm_readdatavalid(amm_readdatavalid)
    );
    wire coherent_command_done = command_state == EXT_WAIT && coh_response;
    wire command_complete = (command_state == HOST_WAIT && host_rsp_valid && !host_rsp_error) ||
        (command_state == START_WAIT && !halted) ||
        (command_state == HALT_WAIT && halted) ||
        (coherent_command_done && !coh_error) ||
        (command_state == RESET_WAIT && boot_ready);
    wire [1:0] sequence_delta = {1'b0, command_complete} +
        {1'b0, dma_complete} + {1'b0, clear_complete};
    always @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            command_state <= CMD_IDLE;
            soft_reset_q <= 0;
            done_sticky <= 0;
            error_sticky <= 0;
            error_code <= 0;
            host_offset <= 0;
            host_data <= 0;
            host_descriptor <= 0;
            host_offset_q <= 0;
            host_data_q <= 0;
            host_strb_q <= 0;
            host_imem_q <= 0;
            host_write_q <= 0;
            last_host_data <= 0;
            debug_index <= 0;
            last_trap_pc <= 0;
            last_trap_cause <= 0;
            last_trap_tval <= 0;
            retirement_count <= 0;
            cycle_count <= 0;
            dma_host_address <= 0;
            dma_ddr_address <= 0;
            dma_length <= 0;
            external_address <= 0;
            external_wdata <= 0;
            last_external_data <= 0;
            external_addr_q <= 0;
            external_data_q <= 0;
            external_write_q <= 0;
            completion_sequence <= 0;
        end else begin
            soft_reset_q <= reset_start;
            if (cpu_rst_n) cycle_count <= cycle_count + 1'b1;
            if (retire_valid) retirement_count <= retirement_count + 1'b1;
            if (trap_valid) begin
                last_trap_pc <= trap_pc;
                last_trap_cause <= trap_cause;
                last_trap_tval <= trap_tval;
            end
            if (clear_sticky) begin
                done_sticky <= 0;
                error_sticky <= 0;
                error_code <= 0;
            end
            if (sequence_delta != 0)
                completion_sequence <= completion_sequence + {62'b0, sequence_delta};
            if (command_complete || dma_complete) done_sticky <= 1;
            if (command_complete) command_state <= CMD_IDLE;
            if (command_state == RESET_WAIT && boot_error) begin
                command_state <= CMD_IDLE;
                error_sticky <= 1;
                error_code <= ERR_HOST;
            end
            if (command_state == START_SEND) command_state <= START_WAIT;
            if (command_state == HOST_SEND && host_ready) command_state <= HOST_WAIT;
            if (external_send && coh_ready) command_state <= EXT_WAIT;
            if (coherent_command_done) begin
                command_state <= CMD_IDLE;
                if (coh_error) begin
                    error_sticky <= 1;
                    error_code <= ddr_online ? ERR_CPU : ERR_INTERFACE;
                end else if (!external_write_q)
                    last_external_data <= coh_words[63:0];
            end
            if (command_state == HOST_WAIT && host_rsp_valid) begin
                command_state <= CMD_IDLE;
                if (host_rsp_error) begin
                    error_sticky <= 1;
                    error_code <= ERR_HOST;
                end else if (!host_write_q) last_host_data <= host_rdata;
            end
            if (cpu_error) begin
                error_sticky <= 1;
                error_code <= ddr_online ? ERR_CPU : ERR_INTERFACE;
            end

            if (reg_write) case (reg_addr)
                2: begin
                    if (!ctrl_allowed) begin
                        error_sticky <= 1;
                        if (!ctrl_valid) error_code <= ERR_COMMAND;
                        else if (command_busy || dma_busy || !cpu_rst_n) error_code <= ERR_BUSY;
                        else error_code <= ctrl_op == 1 ? ERR_COMMAND : ERR_BUSY;
                    end else case (ctrl_op)
                        1: command_state <= START_SEND;
                        2: command_state <= HALT_WAIT;
                        4: begin
                            command_state <= RESET_WAIT;
                            done_sticky <= 0;
                            error_sticky <= 0;
                            error_code <= 0;
                            last_host_data <= 0;
                            last_external_data <= 0;
                            last_trap_pc <= 0;
                            last_trap_cause <= 0;
                            last_trap_tval <= 0;
                            retirement_count <= 0;
                            cycle_count <= 0;
                        end
                        default: begin end
                    endcase
                end
                4, 5, 6, 9: begin
                    if (command_busy) begin
                        error_sticky <= 1;
                        error_code <= ERR_BUSY;
                    end else if (reg_addr == 9 && reg_wdata >= 32) begin
                        error_sticky <= 1;
                        error_code <= ERR_ADDRESS;
                    end else case (reg_addr)
                        4: host_offset <= reg_wdata;
                        5: host_data <= reg_wdata;
                        6: host_descriptor <= reg_wdata;
                        9: debug_index <= reg_wdata[4:0];
                        default: begin end
                    endcase
                end
                7: begin
                    if (command_busy || dma_busy || !boot_ready) begin
                        error_sticky <= 1;
                        error_code <= ERR_BUSY;
                    end else if (!halted || !host_ready || !host_description_ok) begin
                        error_sticky <= 1;
                        error_code <= ERR_HOST;
                    end else begin
                        host_offset_q <= host_offset[31:0];
                        host_data_q <= host_data;
                        host_strb_q <= host_descriptor[15:8];
                        host_imem_q <= host_descriptor[0];
                        host_write_q <= host_descriptor[1];
                        command_state <= HOST_SEND;
                    end
                end
                16: begin
                    // The physical mapping is fixed, not a remappable AXI-Lite window.
                    if (reg_wdata != 0) begin
                        error_sticky <= 1;
                        error_code <= ERR_ADDRESS;
                    end
                end
                17, 18, 19: begin
                    if (dma_busy) begin
                        error_sticky <= 1;
                        error_code <= ERR_BUSY;
                    end else case (reg_addr)
                        17: dma_host_address <= reg_wdata;
                        18: dma_ddr_address <= reg_wdata;
                        19: dma_length <= reg_wdata;
                        default: begin end
                    endcase
                end
                20: begin
                    if (!dma_start) begin
                        error_sticky <= 1;
                        if (dma_issue_busy) error_code <= ERR_BUSY;
                        else if (!dma_description_ok || reg_wdata[63:1] != 0)
                            error_code <= ERR_DMA;
                        else error_code <= ERR_INTERFACE;
                    end
                end
                26: external_address <= reg_wdata;
                27: external_wdata <= reg_wdata;
                28: begin
                    if (command_busy || dma_busy || !boot_ready) begin
                        error_sticky <= 1;
                        error_code <= ERR_BUSY;
                    end else if (reg_wdata != 64'd1 && reg_wdata != 64'd2) begin
                        error_sticky <= 1;
                        error_code <= ERR_COMMAND;
                    end else if (!external_good) begin
                        error_sticky <= 1;
                        error_code <= ERR_ADDRESS;
                    end else if (!ddr_online) begin
                        error_sticky <= 1;
                        error_code <= ERR_INTERFACE;
                    end else begin
                        external_addr_q <= external_address;
                        external_data_q <= external_wdata;
                        external_write_q <= reg_wdata == 64'd2;
                        command_state <= EXT_SEND;
                    end
                end
                default: begin end
            endcase
            if (dma_interface_error || dma_frame_error) begin
                done_sticky <= command_complete;
                error_sticky <= 1;
                error_code <= dma_interface_error ? ERR_INTERFACE : ERR_DMA;
            end
        end
    end

    always @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            reg_rvalid <= 0;
            reg_rdata <= 0;
        end else begin
            reg_rvalid <= reg_read;
            reg_rdata <= 0;
            if (reg_read) case (reg_addr)
                0: reg_rdata <= MAGIC;
                1: reg_rdata <= {ROLE_VERSION, ROLE_ID};
                3: reg_rdata <= {32'b0, role_status};
                4: reg_rdata <= host_offset;
                5: reg_rdata <= host_data;
                6: reg_rdata <= host_descriptor;
                8: reg_rdata <= last_host_data;
                9: reg_rdata <= {59'b0, debug_index};
                10: reg_rdata <= debug_data;
                11: reg_rdata <= last_trap_pc;
                12: reg_rdata <= last_trap_cause;
                13: reg_rdata <= last_trap_tval;
                14: reg_rdata <= retirement_count;
                15: reg_rdata <= cycle_count;
                16: reg_rdata <= 0;
                17: reg_rdata <= dma_host_address;
                18: reg_rdata <= dma_ddr_address;
                19: reg_rdata <= dma_length;
                21: reg_rdata <= dma_completed;
                22: reg_rdata <= ddr_read_count;
                23: reg_rdata <= ddr_write_count;
                24: reg_rdata <= pcie_payload_count;
                25: reg_rdata <= completion_sequence;
                26: reg_rdata <= external_address;
                27: reg_rdata <= external_wdata;
                29: reg_rdata <= last_external_data;
                30: reg_rdata <= ddr_stall_count;
                31: reg_rdata <= ddr_read_beats;
                32: reg_rdata <= ddr_burst_count;
                33: reg_rdata <= {62'b0, boot_error, boot_ready};
                63, 18'h20000: reg_rdata <= 64'h8926_fc9c_4e62_56d9;
                18'h20001: reg_rdata <= 64'd65536;
                18'h20002: reg_rdata <= 64'd64;
                18'h20003: reg_rdata <= 64'd128;
                default: reg_rdata <= 0;
            endcase
        end
    end
endmodule

`default_nettype wire
