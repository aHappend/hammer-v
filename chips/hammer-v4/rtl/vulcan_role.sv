`default_nettype none

module vulcan_role #(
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
    output wire [63:0] reg_rdata,
    output wire reg_rvalid,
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
    Role_HammerV4 #(
        .IMEM_WORDS(IMEM_WORDS), .DMEM_WORDS(DMEM_WORDS),
        .PRED_MODE(PRED_MODE), .BTB_ENTRIES(BTB_ENTRIES),
        .ICACHE_LINES(ICACHE_LINES), .DCACHE_LINES(DCACHE_LINES),
        .LEGACY_TRAPS(LEGACY_TRAPS), .ITLB_ENTRIES(ITLB_ENTRIES), .DTLB_ENTRIES(DTLB_ENTRIES),
        .BOOT_ENABLE(BOOT_ENABLE)
    ) u_role (.*);
endmodule

`default_nettype wire
