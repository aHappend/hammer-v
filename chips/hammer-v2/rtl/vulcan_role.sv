`default_nettype none

module vulcan_role #(
    parameter integer IMEM_WORDS = 16384,
    parameter integer DMEM_WORDS = 8192,
    parameter integer PRED_MODE = 1,
    parameter integer BTB_ENTRIES = 16,
    parameter integer ICACHE_LINES = 64,
    parameter integer DCACHE_LINES = 64,
    parameter integer LEGACY_TRAPS = 0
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
    localparam [63:0] MAGIC = 64'h4841_4d4d_4552_5632;
    localparam [31:0] ROLE_ID = 32'h0002_4857;
    localparam [31:0] ROLE_VERSION = 32'h0002_0000;
    localparam [2:0] CMD_IDLE = 0, HOST_SEND = 1, HOST_WAIT = 2,
        START_SEND = 3, START_WAIT = 4, HALT_WAIT = 5, RESET_WAIT = 6;
    localparam [7:0] ERR_BUSY = 1, ERR_COMMAND = 2, ERR_HOST = 3,
        ERR_ADDRESS = 4, ERR_DMA = 5, ERR_CPU = 6, ERR_INTERFACE = 7;

    wire ctrl_rst_n, cpu_rst_n;
    reg soft_reset_q;
    hammer_bedrock_reset u_control_reset (.clk(clk), .arst(reset), .rst_n(ctrl_rst_n));
    hammer_bedrock_reset u_cpu_reset (
        .clk(clk), .arst(!ctrl_rst_n || soft_reset_q), .rst_n(cpu_rst_n)
    );

    reg [2:0] command_state;
    reg done_sticky, error_sticky;
    reg [7:0] error_code;
    reg [63:0] host_offset, host_data, host_descriptor, last_host_data;
    reg [31:0] host_offset_q;
    reg [63:0] host_data_q;
    reg [7:0] host_strb_q;
    reg host_imem_q, host_write_q;
    reg [4:0] debug_index;
    reg [63:0] last_trap_pc, last_trap_cause, last_trap_tval;
    reg [63:0] retirement_count, cycle_count, aperture_base;
    reg [63:0] dma_host_address, dma_ddr_address, dma_length;
    reg [63:0] completion_sequence;
    wire [63:0] dma_completed, ddr_read_count, ddr_write_count, pcie_payload_count;
    wire command_busy = command_state != CMD_IDLE;
    wire dma_busy, dma_complete, dma_interface_error, dma_frame_error;
    wire halted, host_ready, host_rsp_valid, host_rsp_error, trap_valid, retire_valid;
    wire [63:0] host_rdata, debug_data, trap_pc, trap_cause, trap_tval;
    assign role_id = ROLE_ID;
    assign role_version = ROLE_VERSION;
    assign role_status = {16'b0, error_code, 3'b0, error_sticky,
        done_sticky, dma_busy, command_busy, halted};

    wire [31:0] awaddr, araddr;
    wire [63:0] wdata, rdata;
    wire [7:0] wstrb;
    wire awvalid, awready, wvalid, wready, bvalid, bready;
    wire arvalid, arready, rvalid, rready;
    wire [1:0] bresp, rresp;

    hammer_v2_top #(
        .IMEM_WORDS(IMEM_WORDS), .DMEM_WORDS(DMEM_WORDS),
        .PRED_MODE(PRED_MODE), .BTB_ENTRIES(BTB_ENTRIES),
        .ICACHE_LINES(ICACHE_LINES), .DCACHE_LINES(DCACHE_LINES),
        .LEGACY_TRAPS(LEGACY_TRAPS)
    ) u_hammer_v2_top (
        .clk(clk), .rst_n(cpu_rst_n),
        .start(command_state == START_SEND),
        .halt_req(command_state == HALT_WAIT),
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
        .m_axi_awaddr(awaddr), .m_axi_awprot(), .m_axi_awvalid(awvalid),
        .m_axi_awready(awready), .m_axi_wdata(wdata), .m_axi_wstrb(wstrb),
        .m_axi_wvalid(wvalid), .m_axi_wready(wready), .m_axi_bresp(bresp),
        .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_araddr(araddr), .m_axi_arprot(), .m_axi_arvalid(arvalid),
        .m_axi_arready(arready), .m_axi_rdata(rdata), .m_axi_rresp(rresp),
        .m_axi_rvalid(rvalid), .m_axi_rready(rready)
    );

    wire ddr_online, ddr_req_ready, ddr_rsp_valid;
    wire [1023:0] ddr_rsp_data;
    reg ddr_busy, ddr_owner_dma, last_owner_dma;
    wire cpu_idle, cpu_error, cpu_req_valid, cpu_req_ready;
    wire [602:0] cpu_req_data;
    wire cpu_rsp_valid = ddr_busy && !ddr_owner_dma && ddr_online && ddr_rsp_valid;
    wire cpu_transport_abort = ddr_busy && !ddr_owner_dma && !ddr_online;
    hammer_bedrock_axi #(.HAS_TRANSPORT_STATUS(1)) u_cpu_ddr (
        .clk(clk), .rst_n(cpu_rst_n), .aperture_base(aperture_base),
        .awaddr(awaddr), .awvalid(awvalid), .awready(awready),
        .wdata(wdata), .wstrb(wstrb), .wvalid(wvalid), .wready(wready),
        .bresp(bresp), .bvalid(bvalid), .bready(bready),
        .araddr(araddr), .arvalid(arvalid), .arready(arready),
        .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(rready),
        .req_valid(cpu_req_valid), .req_ready(cpu_req_ready), .req_data(cpu_req_data),
        .rsp_valid(cpu_rsp_valid), .rsp_data(ddr_rsp_data[511:0]),
        .transport_available(ddr_online), .transport_abort(cpu_transport_abort),
        .idle(cpu_idle), .error_event(cpu_error)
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
        !((&dma_host_address[63:26]) && host_low_end[21]) && ddr_end <= 27'd67108864;
    wire dma_issue_busy = dma_busy || command_state == RESET_WAIT || !cpu_rst_n;
    wire dma_start = reg_write && reg_addr == 20 && !dma_issue_busy &&
        dma_description_ok && reg_wdata[63:1] == 0 && ddr_online && !dma_abort;

    wire ctrl_write = reg_write && reg_addr == 2;
    wire [2:0] ctrl_op = reg_wdata[2:0];
    wire ctrl_valid = reg_wdata[63:4] == 0 &&
        (ctrl_op == 0 || ctrl_op == 1 || ctrl_op == 2 || ctrl_op == 4);
    wire start_allowed = halted && host_ready && !(LEGACY_TRAPS != 0 && trap_valid);
    wire reset_allowed = !dma_busy && cpu_idle && !ddr_busy && (!ddr_online || ddr_req_ready);
    wire ctrl_allowed = ctrl_valid && (ctrl_op == 0 || (!command_busy && cpu_rst_n &&
        (ctrl_op != 1 || start_allowed) && (ctrl_op != 4 || reset_allowed)));
    wire clear_sticky = ctrl_write && ctrl_allowed && reg_wdata[3];
    wire clear_complete = clear_sticky && ctrl_op == 0;
    wire reset_start = ctrl_write && ctrl_allowed && ctrl_op == 4;

    wire dma_ddr_valid, dma_ddr_ready;
    wire [1179:0] dma_ddr_request;
    wire dma_ddr_response = ddr_busy && ddr_owner_dma && ddr_online && ddr_rsp_valid;
    hammer_bedrock_dma u_dma (
        .clk(clk), .rst_n(ctrl_rst_n), .clear_counts(reset_start),
        .start(dma_start), .direction(reg_wdata[0]), .host_address(dma_host_address),
        .ddr_address(dma_ddr_address[30:5]), .length(dma_length[25:5]),
        .busy(dma_busy), .complete(dma_complete), .interface_error(dma_interface_error),
        .frame_error(dma_frame_error), .completed_bytes(dma_completed),
        .pcie_payload_count(pcie_payload_count),
        .ddr_online(ddr_online), .ddr_req_valid(dma_ddr_valid), .ddr_req_ready(dma_ddr_ready),
        .ddr_req_data(dma_ddr_request), .ddr_rsp_valid(dma_ddr_response), .ddr_rsp_data(ddr_rsp_data),
        .dma_cmd_valid(dma_cmd_valid), .dma_cmd_write(dma_cmd_write), .dma_cmd_ready(dma_cmd_ready),
        .dma_cmd_addr(dma_cmd_addr), .dma_cmd_bytes(dma_cmd_bytes),
        .dma_cpl_valid(dma_cpl_valid), .dma_cpl_error(dma_cpl_error),
        .dma_cpl_ready(dma_cpl_ready), .dma_abort(dma_abort),
        .dma_tx_valid(dma_tx_valid), .dma_tx_last(dma_tx_last), .dma_tx_ready(dma_tx_ready),
        .dma_tx_data(dma_tx_data), .dma_tx_keep(dma_tx_keep),
        .dma_rx_valid(dma_rx_valid), .dma_rx_last(dma_rx_last), .dma_rx_ready(dma_rx_ready),
        .dma_rx_data(dma_rx_data), .dma_rx_keep(dma_rx_keep)
    );

    wire choose_dma = dma_ddr_valid && (!cpu_req_valid || !last_owner_dma);
    wire ddr_req_valid = !ddr_busy && (cpu_req_valid || dma_ddr_valid);
    wire [1179:0] cpu_ddr_request = {cpu_req_data[602], 1'b0, cpu_req_data[601:576],
        512'b0, cpu_req_data[575:64], 64'b0, cpu_req_data[63:0]};
    assign cpu_req_ready = ddr_req_ready && !ddr_busy && !choose_dma;
    assign dma_ddr_ready = ddr_req_ready && !ddr_busy && choose_dma;
    hammer_bedrock_ddr u_ddr (
        .clk(clk), .rst_n(ctrl_rst_n), .clear_counts(reset_start), .online(ddr_online),
        .req_valid(ddr_req_valid), .req_ready(ddr_req_ready),
        .req_data(choose_dma ? dma_ddr_request : cpu_ddr_request),
        .rsp_valid(ddr_rsp_valid), .rsp_data(ddr_rsp_data),
        .read_count(ddr_read_count), .write_count(ddr_write_count),
        .ddr_clk(ddr_clk), .ddr_reset(ddr_reset), .amm_ready(amm_ready),
        .amm_read(amm_read), .amm_write(amm_write), .amm_address(amm_address),
        .amm_writedata(amm_writedata), .amm_byteenable(amm_byteenable),
        .amm_burstcount(amm_burstcount), .amm_readdata(amm_readdata),
        .amm_readdatavalid(amm_readdatavalid)
    );
    always @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            ddr_busy <= 0;
            ddr_owner_dma <= 0;
            last_owner_dma <= 1;
        end else if (!ddr_online || ddr_rsp_valid) ddr_busy <= 0;
        else if (ddr_req_valid && ddr_req_ready) begin
            ddr_busy <= 1;
            ddr_owner_dma <= choose_dma;
            last_owner_dma <= choose_dma;
        end
    end

    wire command_complete = (command_state == HOST_WAIT && host_rsp_valid && !host_rsp_error) ||
        (command_state == START_WAIT && !halted) ||
        (command_state == HALT_WAIT && halted) ||
        (command_state == RESET_WAIT && cpu_rst_n && !soft_reset_q);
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
            aperture_base <= 0;
            dma_host_address <= 0;
            dma_ddr_address <= 0;
            dma_length <= 0;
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
            if (command_state == START_SEND) command_state <= START_WAIT;
            if (command_state == HOST_SEND && host_ready) command_state <= HOST_WAIT;
            if (command_state == HOST_WAIT && host_rsp_valid) begin
                command_state <= CMD_IDLE;
                if (host_rsp_error) begin
                    error_sticky <= 1;
                    error_code <= ERR_HOST;
                end else if (!host_write_q) last_host_data <= host_rdata;
            end
            if (cpu_error || cpu_transport_abort) begin
                error_sticky <= 1;
                error_code <= ddr_online ? ERR_CPU : ERR_INTERFACE;
            end

            if (reg_write) case (reg_addr)
                2: begin
                    if (!ctrl_allowed) begin
                        error_sticky <= 1;
                        if (!ctrl_valid) error_code <= ERR_COMMAND;
                        else if (command_busy || !cpu_rst_n) error_code <= ERR_BUSY;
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
                    if (command_busy || !cpu_rst_n) begin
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
                    if (!cpu_idle || ddr_busy) begin
                        error_sticky <= 1;
                        error_code <= ERR_BUSY;
                    end else if (reg_wdata[5:0] != 0 || reg_wdata >= 64'h8000_0000) begin
                        error_sticky <= 1;
                        error_code <= ERR_ADDRESS;
                    end else aperture_base <= reg_wdata;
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
                16: reg_rdata <= aperture_base;
                17: reg_rdata <= dma_host_address;
                18: reg_rdata <= dma_ddr_address;
                19: reg_rdata <= dma_length;
                21: reg_rdata <= dma_completed;
                22: reg_rdata <= ddr_read_count;
                23: reg_rdata <= ddr_write_count;
                24: reg_rdata <= pcie_payload_count;
                25: reg_rdata <= completion_sequence;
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
