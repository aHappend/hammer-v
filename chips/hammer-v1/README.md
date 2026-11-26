# HAMMER-V1 (Gen-1 (v3.0))

[English](README.md) · [简体中文](README.zh-CN.md) · [Family Home](../../README.md) · [**Full Engineering Report (`REPORT.pdf`)**](REPORT.pdf)

## Overview

5-stage pipelined RV32IM processor · Dynamic branch predictor, full hazard forwarding, hardware mul/div & AXI-Lite/DDR4 DMA.

This directory contains the **Vulcan 3.0 full-shell silicon release** of `HAMMER-V1`, verified end-to-end through cycle-accurate simulation, negative-control mutation testing, matched `AMD EPYC 7662` CPU and `NVIDIA Tesla V100` GPU benchmarking, 4-corner full-shell Quartus Prime 17.1 static timing closure on Intel Arria 10 GX (`10AX115N3F40E2SG`), and physical PCIe Gen3x8 + DDR4-2133 hardware-in-the-loop (`board_hil`) execution.

## Physical Silicon Signoff Summary

| Metric | Verified Full-Shell Result |
| :--- | :--- |
| **Target FPGA Device** | Intel Arria 10 GX `10AX115N3F40E2SG` |
| **Platform Integration Scope** | Full PCIe Gen3x8 + DDR4-2133 Platform Shell (All 95 Active Clocks Closed) |
| **Core Clock STA (`100 MHz` Target)** | **`103.63 MHz`** (`WNS +0.350 ns`, `WHS +0.012 ns`) |
| **PCIe / DDR4 Clock Closure** | PCIe `coreclkout`: **`274.57 MHz`** · DDR4 `usr_clk`: **`295.68 MHz`** |
| **Whole-Shell Resource Utilization** | `48,487 / 427,200 ( 11 % ) ALMs` · `1 / 1,518 ( < 1 % ) DSPs` · `267 / 2,713 ( 10 % ) M20K` |
| **Physical Board HIL (`PCIe Gen3x8 + DDR4`)** | **PASSED** (`rpd_sha256: 2a22c7d6cb25ecb0…`) |

## Directory Contents

- [`REPORT.pdf`](REPORT.pdf) — Complete engineering report (architecture, RTL design, verification matrix, 4-corner STA, physical HIL, and matched CPU/GPU benchmarks)
- [`rtl/`](rtl/) — Synthesizable SystemVerilog RTL and timing constraints (`16` files: `hammer_cdc.sv`, `hammer_ddr_endpoint.sv`, `hammer_dma_block.sv`, `hammer_v1_alu.sv`, `hammer_v1_axi_lite.sv`, `hammer_v1_core.sv`, `hammer_v1_decode.sv`, `hammer_v1_dmem.sv`, `hammer_v1_hazard.sv`, `hammer_v1_imem.sv`, `hammer_v1_muldiv.sv`, `hammer_v1_predictor.sv`, `hammer_v1_regfile.sv`, `hammer_v1_top.sv`, `vulcan_role.sdc`, `vulcan_role.sv`)
- [`tests/`](tests/) — Verification testbenches, reference models, and matched CPU/GPU benchmark harnesses (`9` files)
- [`evidence/`](evidence/) — Public post-fit STA ([`quartus-sta-summary.json`](evidence/quartus-sta-summary.json)) and physical board HIL ([`board-hil-summary.json`](evidence/board-hil-summary.json)) receipts
