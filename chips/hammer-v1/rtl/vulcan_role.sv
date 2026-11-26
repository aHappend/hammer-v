`default_nettype none

module vulcan_role #(
    parameter integer IMEM_WORDS = 16384,
    parameter integer DMEM_WORDS = 8192,
    parameter integer PRED_MODE = 1,
    parameter integer BTB_ENTRIES = 16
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
    output wire [511:0] amm_writedata,
    output wire [63:0] amm_byteenable,
    output wire [6:0] amm_burstcount,
    input wire [511:0] amm_readdata,
    input wire amm_readdatavalid,

    output wire dma_cmd_valid, dma_cmd_write,
    input wire dma_cmd_ready,
    output wire [63:0] dma_cmd_addr,
    output wire [25:0] dma_cmd_bytes,
    input wire dma_cpl_valid, dma_cpl_error, dma_abort,
    output wire dma_cpl_ready,
    output wire dma_tx_valid, dma_tx_last,
    input wire dma_tx_ready,
    output wire [127:0] dma_tx_data,
    output wire [15:0] dma_tx_keep,
    input wire dma_rx_valid, dma_rx_last,
    output wire dma_rx_ready,
    input wire [127:0] dma_rx_data,
    input wire [15:0] dma_rx_keep
);
    localparam [63:0] MAGIC = 64'h4841_4D4D_4552_5631;
    localparam [31:0] ROLE_ID = 32'h0002_4856;
    localparam [31:0] ROLE_VERSION = 32'h0002_0000;
    localparam [63:0] IMEM_BYTES = 64'd4 * IMEM_WORDS;
    localparam [63:0] DMEM_BYTES = 64'd8 * DMEM_WORDS;
    // The supplied ECC EMIF has 25 beat-address bits, not 26.
    localparam [64:0] DDR_BYTES = 65'h0_0000_0000_8000_0000;
    localparam [63:0] E_COMMAND = 1, E_RESERVED = 2, E_BUSY = 3,
        E_RANGE = 4, E_UNSUPPORTED = 5, E_HOST = 6, E_STATE = 7,
        E_TRANSPORT = 8;
    assign role_id = ROLE_ID;
    assign role_version = ROLE_VERSION;

    wire control_rst_n, ddr_rst_n, core_rst_n;
    wire ddr_request_enable_n, ddr_link_ready;
    reg core_reset_pulse;
    hammer_reset_sync u_control_reset (.clk(clk), .arst(reset),
        .rst_n(control_rst_n));
    hammer_reset_sync u_ddr_reset (.clk(ddr_clk), .arst(ddr_reset),
        .rst_n(ddr_rst_n));
    hammer_reset_sync u_core_reset (.clk(clk),
        .arst(reset || core_reset_pulse), .rst_n(core_rst_n));
    // Inhibit logical requests without resetting accepted physical ownership.
    hammer_reset_sync u_ddr_request_release (.clk(ddr_clk), .arst(reset),
        .rst_n(ddr_request_enable_n));

    reg [63:0] host_address, host_write_data, host_attributes, host_read_data;
    reg [4:0] debug_index;
    reg host_busy, host_issued, host_done, host_error;
    reg [63:0] sticky_error, execution_cycles, retirement_count;
    reg [63:0] dma_host_address, dma_device_address, dma_length;
    reg dma_direction;
    reg [1:0] dma_target;
    reg dma_done, dma_error;
    reg [12:0] dma_offset, completed_bytes;
    reg [2:0] dma_word;
    reg [255:0] dma_block;
    localparam [3:0] DMA_IDLE = 0, DMA_PCIE_REQUEST = 1,
        DMA_PCIE_RESPONSE = 2, DMA_DDR_REQUEST = 3, DMA_DDR_RESPONSE = 4,
        DMA_HOST_REQUEST = 5, DMA_HOST_RESPONSE = 6, DMA_NEXT = 7;
    reg [3:0] dma_state;
    wire dma_busy = dma_state != DMA_IDLE;
    wire dma_transport_abort = dma_busy &&
        (dma_abort || (dma_target == 0 && !ddr_link_ready));
    wire dma_scratchpad = dma_busy && dma_target != 0;
    wire [63:0] dma_current_device = dma_device_address + {51'd0, dma_offset};
    wire [63:0] dma_current_host = dma_host_address + {51'd0, dma_offset};

    wire halted, trap_valid, retire_valid;
    wire [63:0] debug_data, trap_pc, trap_cause;
    wire cpu_host_ready, cpu_host_response_valid, cpu_host_response_error;
    wire [63:0] cpu_host_read_data;
    wire dma_host_valid = dma_state == DMA_HOST_REQUEST && !dma_transport_abort;
    wire cpu_host_valid = core_rst_n &&
        (dma_host_valid || (host_busy && !host_issued));
    wire cpu_host_imem = dma_host_valid ? dma_target == 1 : host_attributes[1];
    wire cpu_host_write = dma_host_valid ? !dma_direction : host_attributes[0];
    wire [31:0] dma_word_offset = dma_target == 1 ?
        {27'd0, dma_word, 2'b00} : {27'd0, dma_word[1:0], 3'b000};
    wire [31:0] cpu_host_address = dma_host_valid ?
        dma_current_device[31:0] + dma_word_offset : host_address[31:0];
    wire [255:0] dma_shifted_word = dma_target == 1 ?
        dma_block >> {dma_word, 5'b00000} :
        dma_block >> {dma_word[1:0], 6'b000000};
    wire [63:0] cpu_host_write_data = dma_host_valid ?
        (dma_target == 1 ? {32'd0, dma_shifted_word[31:0]} :
         dma_shifted_word[63:0]) : host_write_data;
    wire [7:0] cpu_host_strobes = dma_host_valid ?
        (dma_target == 1 ? 8'h0f : 8'hff) : host_attributes[15:8];
    wire [31:0] axi_awaddr, axi_araddr;
    wire [63:0] axi_wdata;
    wire [7:0] axi_wstrb;
    wire axi_awvalid, axi_wvalid, axi_arvalid, axi_bready, axi_rready;
    wire axi_awready, axi_wready, axi_arready;
    reg axi_bvalid, axi_rvalid;
    reg [1:0] axi_bresp, axi_rresp;
    reg [63:0] axi_rdata;
    wire start_command;

    hammer_v1_top #(
        .IMEM_WORDS(IMEM_WORDS), .DMEM_WORDS(DMEM_WORDS),
        .PRED_MODE(PRED_MODE), .BTB_ENTRIES(BTB_ENTRIES)
    ) u_hammer_v1_top (
        .clk(clk), .rst_n(core_rst_n), .start(start_command),
        .host_valid(cpu_host_valid), .host_write(cpu_host_write),
        .host_imem(cpu_host_imem), .host_addr(cpu_host_address),
        .host_wdata(cpu_host_write_data), .host_wstrb(cpu_host_strobes),
        .dbg_raddr(debug_index), .halted(halted), .host_ready(cpu_host_ready),
        .host_rsp_valid(cpu_host_response_valid),
        .host_rsp_error(cpu_host_response_error), .host_rdata(cpu_host_read_data),
        .dbg_rdata(debug_data), .trap_valid(trap_valid),
        .trap_pc(trap_pc), .trap_cause(trap_cause), .retire_valid(retire_valid),
        .retire_pc(), .retire_next_pc(), .retire_insn(), .retire_rd_we(),
        .retire_rd(), .retire_rd_data(), .retire_mem_valid(), .retire_mem_write(),
        .retire_mem_addr(), .retire_mem_wmask(), .retire_mem_wdata(), .retire_mem_rdata(),
        .stall_load_use(), .stall_mem(), .stall_muldiv(), .redirect_valid(), .redirect_pc(),
        .ex_valid(), .ex_pc(), .ex_rs1_sel(), .ex_rs2_sel(), .ex_store_sel(),
        .m_axi_awaddr(axi_awaddr), .m_axi_awprot(),
        .m_axi_awvalid(axi_awvalid), .m_axi_wdata(axi_wdata),
        .m_axi_wstrb(axi_wstrb), .m_axi_wvalid(axi_wvalid),
        .m_axi_bready(axi_bready), .m_axi_araddr(axi_araddr),
        .m_axi_arprot(), .m_axi_arvalid(axi_arvalid), .m_axi_rready(axi_rready),
        .m_axi_awready(axi_awready), .m_axi_wready(axi_wready),
        .m_axi_bresp(axi_bresp), .m_axi_bvalid(axi_bvalid),
        .m_axi_arready(axi_arready), .m_axi_rdata(axi_rdata),
        .m_axi_rresp(axi_rresp), .m_axi_rvalid(axi_rvalid)
    );

    wire ddr_source_ready, ddr_source_response_valid;
    wire [511:0] ddr_source_response_data;
    wire ddr_destination_valid, ddr_destination_ready, ddr_destination_response_valid;
    wire [601:0] ddr_destination_data;
    wire [511:0] ddr_destination_response_data;
    wire ddr_read_toggle, ddr_write_toggle;
    wire ddr_cancel, ddr_quiescent;
    wire [63:0] accepted_ddr_reads, accepted_ddr_writes;
    reg aw_saved, w_saved, ar_saved, core_ddr_wait, core_ddr_aborted;
    reg [31:0] aw_address, ar_address;
    reg [63:0] w_data;
    reg [7:0] w_strobes;
    wire core_write_request = aw_saved && w_saved;
    wire core_read_request = ar_saved;
    wire [31:0] core_ddr_address = core_write_request ? aw_address : ar_address;
    wire core_bad_address = core_ddr_address[31:16] != 16'h4000 ||
                            core_ddr_address[2:0] != 0;
    wire core_ddr_request = core_rst_n && !core_ddr_wait &&
        !axi_bvalid && !axi_rvalid &&
        (core_write_request || core_read_request) && !core_bad_address &&
        !core_ddr_aborted;
    wire dma_ddr_request = dma_state == DMA_DDR_REQUEST && !dma_transport_abort;
    reg last_was_dma, ddr_owner_dma, ddr_owner_write;
    reg [2:0] ddr_owner_lane;
    wire choose_dma = dma_ddr_request && (!core_ddr_request || !last_was_dma);
    wire ddr_source_valid = control_rst_n && ddr_link_ready &&
        (core_ddr_request || dma_ddr_request);
    wire ddr_accept = ddr_source_valid && ddr_source_ready;
    wire [511:0] core_ddr_wdata = {448'd0, w_data} <<
        {core_ddr_address[5:3], 6'b000000};
    wire [63:0] core_ddr_be = {56'd0, w_strobes} <<
        {core_ddr_address[5:3], 3'b000};
    wire [511:0] dma_ddr_wdata = dma_current_device[5] ?
        {dma_block, 256'd0} : {256'd0, dma_block};
    wire [63:0] dma_ddr_be = dma_current_device[5] ?
        64'hffff_ffff_0000_0000 : 64'h0000_0000_ffff_ffff;
    wire [601:0] ddr_source_data = choose_dma ?
        {!dma_direction, dma_current_device[30:6], dma_ddr_wdata, dma_ddr_be} :
        {core_write_request, 15'd0, core_ddr_address[15:6],
         core_ddr_wdata, (core_write_request ? core_ddr_be : 64'hffff_ffff_ffff_ffff)};
    assign axi_awready = core_rst_n && !aw_saved && !ar_saved &&
        !core_ddr_wait && !axi_bvalid && !axi_rvalid;
    assign axi_wready = core_rst_n && !w_saved && !ar_saved &&
        !core_ddr_wait && !axi_bvalid && !axi_rvalid;
    assign axi_arready = core_rst_n && !aw_saved && !w_saved && !ar_saved &&
        !axi_awvalid && !axi_wvalid && !core_ddr_wait && !axi_bvalid && !axi_rvalid;
    wire bridge_busy = aw_saved || w_saved || ar_saved || core_ddr_wait ||
                       axi_bvalid || axi_rvalid;
    always @(posedge clk or negedge control_rst_n) begin
        if (!control_rst_n) begin
            aw_saved <= 0;
            w_saved <= 0;
            ar_saved <= 0;
            core_ddr_wait <= 0;
            core_ddr_aborted <= 0;
            aw_address <= 0;
            ar_address <= 0;
            w_data <= 0;
            w_strobes <= 0;
            axi_bvalid <= 0;
            axi_rvalid <= 0;
            axi_bresp <= 0;
            axi_rresp <= 0;
            axi_rdata <= 0;
            last_was_dma <= 0;
            ddr_owner_dma <= 0;
            ddr_owner_write <= 0;
            ddr_owner_lane <= 0;
        end else begin
            if (axi_awvalid && axi_awready) begin
                aw_saved <= 1;
                aw_address <= axi_awaddr;
            end
            if (axi_wvalid && axi_wready) begin
                w_saved <= 1;
                w_data <= axi_wdata;
                w_strobes <= axi_wstrb;
            end
            if (axi_arvalid && axi_arready) begin
                ar_saved <= 1;
                ar_address <= axi_araddr;
            end
            if (axi_bvalid && axi_bready) axi_bvalid <= 0;
            if (axi_rvalid && axi_rready) axi_rvalid <= 0;
            if (!ddr_link_ready &&
                (aw_saved || w_saved || ar_saved ||
                 (axi_awvalid && axi_awready) || (axi_wvalid && axi_wready) ||
                 (axi_arvalid && axi_arready)))
                core_ddr_aborted <= 1;
            if (!core_ddr_wait && !axi_bvalid && !axi_rvalid &&
                (core_write_request || core_read_request) &&
                (core_bad_address || core_ddr_aborted || !ddr_link_ready)) begin
                core_ddr_aborted <= 0;
                if (core_write_request) begin
                    aw_saved <= 0;
                    w_saved <= 0;
                    axi_bvalid <= 1;
                    axi_bresp <= 2'b10;
                end else begin
                    ar_saved <= 0;
                    axi_rvalid <= 1;
                    axi_rresp <= 2'b10;
                    axi_rdata <= 0;
                end
            end
            if (ddr_accept) begin
                last_was_dma <= choose_dma;
                ddr_owner_dma <= choose_dma;
                ddr_owner_write <= choose_dma ? !dma_direction : core_write_request;
                ddr_owner_lane <= core_ddr_address[5:3];
                if (!choose_dma) begin
                    core_ddr_wait <= 1;
                    if (core_write_request) begin
                        aw_saved <= 0;
                        w_saved <= 0;
                    end else ar_saved <= 0;
                end
            end
            if (core_ddr_wait && !ddr_link_ready) begin
                core_ddr_wait <= 0;
                if (ddr_owner_write) begin
                    axi_bvalid <= 1;
                    axi_bresp <= 2'b10;
                end else begin
                    axi_rvalid <= 1;
                    axi_rresp <= 2'b10;
                    axi_rdata <= 0;
                end
            end
            if (core_ddr_wait && ddr_link_ready &&
                ddr_source_response_valid && !ddr_owner_dma) begin
                core_ddr_wait <= 0;
                if (ddr_owner_write) begin
                    axi_bvalid <= 1;
                    axi_bresp <= 0;
                end else begin
                    axi_rvalid <= 1;
                    axi_rresp <= 0;
                    axi_rdata <= ddr_source_response_data[{ddr_owner_lane, 6'b000000} +: 64];
                end
            end
        end
    end

    hammer_mailbox #(.REQUEST_W(602), .RESPONSE_W(512)) u_ddr_mailbox (
        .s_clk(clk), .s_rst_n(control_rst_n), .s_link_ready(ddr_link_ready),
        .s_cancel(dma_transport_abort && ddr_owner_dma &&
            dma_state == DMA_DDR_RESPONSE),
        .s_valid(ddr_source_valid), .s_ready(ddr_source_ready), .s_data(ddr_source_data),
        .s_response_valid(ddr_source_response_valid),
        .s_response_data(ddr_source_response_data),
        .d_clk(ddr_clk), .d_rst_n(ddr_rst_n),
        .d_enable_n(ddr_request_enable_n),
        .d_cancel(ddr_cancel), .d_quiescent(ddr_quiescent),
        .d_valid(ddr_destination_valid), .d_ready(ddr_destination_ready),
        .d_data(ddr_destination_data), .d_response_valid(ddr_destination_response_valid),
        .d_response_data(ddr_destination_response_data)
    );
    hammer_ddr_endpoint u_ddr_endpoint (
        .clk(ddr_clk), .rst_n(ddr_rst_n), .cancel(ddr_cancel), .quiescent(ddr_quiescent),
        .request_valid(ddr_destination_valid),
        .request_ready(ddr_destination_ready), .request_data(ddr_destination_data),
        .response_valid(ddr_destination_response_valid),
        .response_data(ddr_destination_response_data),
        .read_toggle(ddr_read_toggle), .write_toggle(ddr_write_toggle),
        .ready(amm_ready), .read(amm_read), .write(amm_write),
        .address(amm_address), .writedata(amm_writedata),
        .byteenable(amm_byteenable), .burstcount(amm_burstcount),
        .readdata(amm_readdata), .readdatavalid(amm_readdatavalid)
    );
    hammer_event_counter u_ddr_reads (.clk(clk), .rst_n(control_rst_n),
        .event_toggle(ddr_read_toggle), .count(accepted_ddr_reads));
    hammer_event_counter u_ddr_writes (.clk(clk), .rst_n(control_rst_n),
        .event_toggle(ddr_write_toggle), .count(accepted_ddr_writes));

    wire pcie_block_ready, pcie_block_done, pcie_block_error, pcie_unavailable;
    wire pcie_rx_block, pcie_tx_block;
    wire [255:0] pcie_block_rdata;
    reg [63:0] accepted_pcie_input, consumed_pcie_output;
    hammer_dma_block u_dma_block (
        .clk(clk), .rst_n(control_rst_n), .cancel(dma_transport_abort),
        .block_valid(dma_state == DMA_PCIE_REQUEST && !dma_transport_abort),
        .block_ready(pcie_block_ready), .transport_unavailable(pcie_unavailable),
        .block_write(dma_direction),
        .block_addr(dma_current_host), .block_wdata(dma_block),
        .block_done(pcie_block_done), .block_error(pcie_block_error),
        .block_rdata(pcie_block_rdata), .rx_block(pcie_rx_block), .tx_block(pcie_tx_block),
        .dma_cmd_valid(dma_cmd_valid), .dma_cmd_write(dma_cmd_write),
        .dma_cmd_ready(dma_cmd_ready), .dma_cmd_addr(dma_cmd_addr),
        .dma_cmd_bytes(dma_cmd_bytes),
        .dma_cpl_valid(dma_cpl_valid), .dma_cpl_error(dma_cpl_error),
        .dma_cpl_ready(dma_cpl_ready), .dma_abort(dma_abort),
        .dma_tx_valid(dma_tx_valid), .dma_tx_last(dma_tx_last), .dma_tx_ready(dma_tx_ready),
        .dma_tx_data(dma_tx_data), .dma_tx_keep(dma_tx_keep),
        .dma_rx_valid(dma_rx_valid), .dma_rx_last(dma_rx_last), .dma_rx_ready(dma_rx_ready),
        .dma_rx_data(dma_rx_data), .dma_rx_keep(dma_rx_keep)
    );
    always @(posedge clk or negedge control_rst_n) begin
        if (!control_rst_n) begin
            accepted_pcie_input <= 0;
            consumed_pcie_output <= 0;
        end else begin
            if (pcie_rx_block) accepted_pcie_input <= accepted_pcie_input + 1'b1;
            if (pcie_tx_block) consumed_pcie_output <= consumed_pcie_output + 1'b1;
        end
    end

    wire [64:0] dma_host_end = {1'b0, dma_host_address} + {1'b0, dma_length};
    wire [64:0] dma_device_end = {1'b0, dma_device_address} + {1'b0, dma_length};
    wire [1:0] submitted_target = reg_wdata[3:2];
    wire dma_range_bad = dma_length == 0 || dma_length > 4096 ||
        dma_length[4:0] != 0 || dma_host_address[4:0] != 0 ||
        dma_device_address[4:0] != 0 || dma_host_end[64] || dma_device_end[64] ||
        (submitted_target == 0 && dma_device_end > DDR_BYTES) ||
        (submitted_target == 1 && dma_device_end > {1'b0, IMEM_BYTES}) ||
        (submitted_target == 2 && dma_device_end > {1'b0, DMEM_BYTES});
    wire host_range_bad = host_address[63:32] != 0 ||
        (host_attributes[1] ?
            (host_address[1:0] != 0 || host_address >= IMEM_BYTES ||
             host_write_data[63:32] != 0 || host_attributes[15:12] != 0) :
            (host_address[2:0] != 0 || host_address >= DMEM_BYTES));
    wire [2:0] command_operations = reg_wdata[2:0];
    wire command_multiple = (command_operations &
        (command_operations - 3'd1)) != 0;
    reg [63:0] write_error;
    always @* begin
        write_error = 0;
        if (reg_write) begin
            case (reg_addr)
                18'd4: begin
                    if (reg_wdata[63:4] != 0) write_error = E_RESERVED;
                    else if (command_multiple) write_error = E_COMMAND;
                    else if (command_operations != 0 && !core_rst_n)
                        write_error = E_BUSY;
                    else if (command_operations[0]) begin
                        if (host_busy || dma_busy || bridge_busy ||
                            axi_awvalid || axi_wvalid || axi_arvalid)
                            write_error = E_BUSY;
                    end else if (command_operations[1]) begin
                        if (host_busy || dma_scratchpad) write_error = E_BUSY;
                        else if (!halted || trap_valid) write_error = E_STATE;
                        else if (!cpu_host_ready) write_error = E_BUSY;
                    end else if (command_operations[2]) begin
                        if (host_busy || dma_busy) write_error = E_BUSY;
                        else if (!halted) write_error = E_STATE;
                        else if ((host_attributes & ~64'h0000_0000_0000_ff03) != 0)
                            write_error = E_RESERVED;
                        else if (host_range_bad) write_error = E_RANGE;
                    end
                end
                18'd5, 18'd6, 18'd7: if (host_busy) write_error = E_BUSY;
                18'd9: if (reg_wdata[63:5] != 0) write_error = E_RESERVED;
                18'd16, 18'd17, 18'd18: if (dma_busy) write_error = E_BUSY;
                18'd19: begin
                    if (reg_wdata[63:4] != 0 || submitted_target == 3)
                        write_error = E_RESERVED;
                    else if (dma_busy) write_error = E_BUSY;
                    else if (reg_wdata[0]) begin
                        if (!core_rst_n || host_busy) write_error = E_BUSY;
                        else if (submitted_target != 0 && !halted) write_error = E_STATE;
                        else if (dma_range_bad) write_error = E_RANGE;
                        else if (pcie_unavailable ||
                            (submitted_target == 0 && !ddr_link_ready))
                            write_error = E_TRANSPORT;
                        else if (!pcie_block_ready ||
                            (submitted_target == 0 && ddr_owner_dma && !ddr_source_ready))
                            write_error = E_BUSY;
                    end
                end
                default: write_error = E_UNSUPPORTED;
            endcase
        end
    end
    wire command_accepted = control_rst_n && reg_write &&
        reg_addr == 18'd4 && write_error == 0;
    wire dma_accepted = control_rst_n && reg_write &&
        reg_addr == 18'd19 && reg_wdata[0] && write_error == 0;
    assign start_command = command_accepted && reg_wdata[1];
    wire [31:0] status = {26'd0, dma_busy, host_error, host_done,
                          host_busy, trap_valid, halted};
    assign role_status = status;
    always @(posedge clk) begin
        reg_rvalid <= !reset && reg_read;
        reg_rdata <= 0;
        if (!reset && reg_read) begin
            case (reg_addr)
                18'd0: reg_rdata <= MAGIC;
                18'd1: reg_rdata <= {32'd0, ROLE_VERSION};
                18'd2: reg_rdata <= {32'd0, ROLE_ID};
                18'd3: reg_rdata <= {32'd0, status};
                18'd5: reg_rdata <= host_address;
                18'd6: reg_rdata <= host_write_data;
                18'd7: reg_rdata <= host_attributes;
                18'd8: reg_rdata <= host_read_data;
                18'd9: reg_rdata <= {59'd0, debug_index};
                18'd10: reg_rdata <= debug_data;
                18'd11: reg_rdata <= trap_pc;
                18'd12: reg_rdata <= trap_cause;
                18'd13: reg_rdata <= execution_cycles;
                18'd14: reg_rdata <= retirement_count;
                18'd15: reg_rdata <= sticky_error;
                18'd16: reg_rdata <= dma_host_address;
                18'd17: reg_rdata <= dma_device_address;
                18'd18: reg_rdata <= dma_length;
                18'd19: reg_rdata <= {60'd0, dma_target, dma_direction, 1'b0};
                18'd20: reg_rdata <= {61'd0, dma_error, dma_done, dma_busy};
                18'd21: reg_rdata <= {51'd0, completed_bytes};
                18'd22: reg_rdata <= accepted_ddr_reads;
                18'd23: reg_rdata <= accepted_ddr_writes;
                18'd24: reg_rdata <= accepted_pcie_input;
                18'd25: reg_rdata <= consumed_pcie_output;
                18'd63, 18'h20000: reg_rdata <= 64'h8926_FC9C_4E62_56D9;
                18'h20001: reg_rdata <= 64'd65536;
                18'h20002: reg_rdata <= 64'd64;
                18'h20003: reg_rdata <= 64'd128;
                default: reg_rdata <= 0;
            endcase
        end
    end
    always @(posedge clk or negedge control_rst_n) begin
        if (!control_rst_n) begin
            core_reset_pulse <= 0;
            host_address <= 0;
            host_write_data <= 0;
            host_attributes <= 0;
            host_read_data <= 0;
            debug_index <= 0;
            host_busy <= 0;
            host_issued <= 0;
            host_done <= 0;
            host_error <= 0;
            sticky_error <= 0;
            execution_cycles <= 0;
            retirement_count <= 0;
            dma_host_address <= 0;
            dma_device_address <= 0;
            dma_length <= 0;
            dma_direction <= 0;
            dma_target <= 0;
            dma_done <= 0;
            dma_error <= 0;
            dma_offset <= 0;
            completed_bytes <= 0;
            dma_word <= 0;
            dma_block <= 0;
            dma_state <= DMA_IDLE;
        end else begin
            core_reset_pulse <= 0;
            if (!halted) execution_cycles <= execution_cycles + 1'b1;
            if (retire_valid) retirement_count <= retirement_count + 1'b1;
            if (command_accepted) begin
                if (reg_wdata[3]) begin
                    host_done <= 0;
                    host_error <= 0;
                    dma_done <= 0;
                    dma_error <= 0;
                    sticky_error <= 0;
                end
                if (reg_wdata[0]) begin
                    core_reset_pulse <= 1;
                    execution_cycles <= 0;
                    retirement_count <= 0;
                end
                if (reg_wdata[1]) begin
                    execution_cycles <= 0;
                    retirement_count <= 0;
                end
                if (reg_wdata[2]) begin
                    host_busy <= 1;
                    host_issued <= 0;
                    host_done <= 0;
                    host_error <= 0;
                end
            end
            if (reg_write && write_error == 0) begin
                case (reg_addr)
                    18'd5: host_address <= reg_wdata;
                    18'd6: host_write_data <= reg_wdata;
                    18'd7: host_attributes <= reg_wdata;
                    18'd9: debug_index <= reg_wdata[4:0];
                    18'd16: dma_host_address <= reg_wdata;
                    18'd17: dma_device_address <= reg_wdata;
                    18'd18: dma_length <= reg_wdata;
                    18'd19: begin
                        dma_direction <= reg_wdata[1];
                        dma_target <= reg_wdata[3:2];
                    end
                    default: begin end
                endcase
            end
            if (host_busy && cpu_host_valid && cpu_host_ready)
                host_issued <= 1;
            if (host_busy && host_issued && cpu_host_response_valid) begin
                host_busy <= 0;
                host_done <= 1;
                host_error <= cpu_host_response_error;
                host_read_data <= cpu_host_read_data;
                if (cpu_host_response_error) sticky_error <= E_HOST;
            end
            if (dma_accepted) begin
                dma_offset <= 0;
                completed_bytes <= 0;
                dma_word <= 0;
                dma_block <= 0;
                dma_done <= 0;
                dma_error <= 0;
                if (!reg_wdata[1]) dma_state <= DMA_PCIE_REQUEST;
                else if (submitted_target == 0) dma_state <= DMA_DDR_REQUEST;
                else dma_state <= DMA_HOST_REQUEST;
            end
            case (dma_state)
                DMA_IDLE: begin end
                DMA_PCIE_REQUEST: if (pcie_block_ready)
                    dma_state <= DMA_PCIE_RESPONSE;
                DMA_PCIE_RESPONSE: if (pcie_block_done) begin
                    if (pcie_block_error) begin
                        dma_state <= DMA_IDLE;
                        dma_error <= 1;
                        sticky_error <= E_TRANSPORT;
                    end else if (dma_direction) dma_state <= DMA_NEXT;
                    else begin
                        dma_block <= pcie_block_rdata;
                        dma_word <= 0;
                        if (dma_target == 0) dma_state <= DMA_DDR_REQUEST;
                        else dma_state <= DMA_HOST_REQUEST;
                    end
                end
                DMA_DDR_REQUEST: if (ddr_accept && choose_dma)
                    dma_state <= DMA_DDR_RESPONSE;
                DMA_DDR_RESPONSE: if (ddr_source_response_valid && ddr_owner_dma) begin
                    if (dma_direction) begin
                        if (dma_current_device[5])
                            dma_block <= ddr_source_response_data[511:256];
                        else dma_block <= ddr_source_response_data[255:0];
                        dma_state <= DMA_PCIE_REQUEST;
                    end else dma_state <= DMA_NEXT;
                end
                DMA_HOST_REQUEST: if (cpu_host_valid && cpu_host_ready)
                    dma_state <= DMA_HOST_RESPONSE;
                DMA_HOST_RESPONSE: if (cpu_host_response_valid) begin
                    if (cpu_host_response_error) begin
                        dma_state <= DMA_IDLE;
                        dma_error <= 1;
                        sticky_error <= E_HOST;
                    end else begin
                        if (dma_direction) begin
                            if (dma_target == 1)
                                dma_block[{dma_word, 5'b00000} +: 32] <= cpu_host_read_data[31:0];
                            else dma_block[{dma_word[1:0], 6'b000000} +: 64] <= cpu_host_read_data;
                        end
                        if ((dma_target == 1 && dma_word == 7) ||
                            (dma_target == 2 && dma_word == 3)) begin
                            if (dma_direction) dma_state <= DMA_PCIE_REQUEST;
                            else dma_state <= DMA_NEXT;
                        end else begin
                            dma_word <= dma_word + 1'b1;
                            dma_state <= DMA_HOST_REQUEST;
                        end
                    end
                end
                DMA_NEXT: begin
                    completed_bytes <= dma_offset + 13'd32;
                    if ({51'd0, dma_offset} + 64'd32 == dma_length) begin
                        dma_done <= 1;
                        dma_state <= DMA_IDLE;
                    end else begin
                        dma_offset <= dma_offset + 13'd32;
                        dma_word <= 0;
                        if (!dma_direction) dma_state <= DMA_PCIE_REQUEST;
                        else if (dma_target == 0) dma_state <= DMA_DDR_REQUEST;
                        else dma_state <= DMA_HOST_REQUEST;
                    end
                end
                default: begin
                    dma_state <= DMA_IDLE;
                    dma_error <= 1;
                    sticky_error <= E_STATE;
                end
            endcase
            // Both the DDR slot and the PCIe block retain their own ownership
            // until a canceled transaction is drained or the channel resets.
            if (dma_transport_abort) begin
                dma_state <= DMA_IDLE;
                dma_done <= 0;
                dma_error <= 0;
                completed_bytes <= 0;
                dma_offset <= 0;
                dma_word <= 0;
                dma_block <= 0;
                sticky_error <= E_TRANSPORT;
            end
            // Rejection has priority over simultaneous clear and completion.
            if (reg_write && write_error != 0) begin
                sticky_error <= write_error;
                host_error <= 1;
                if (reg_addr == 18'd19) dma_error <= 1;
            end
        end
    end
endmodule

`default_nettype wire
