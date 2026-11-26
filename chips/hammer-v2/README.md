# HAMMER-V2 (Gen-2 (v3.0))

[English](README.md) · [简体中文](README.zh-CN.md) · [Family Home](../../README.md) · [**Full Engineering Report (`REPORT.pdf`)**](REPORT.pdf)

## Overview

RV32IMA + M-mode CSR/Trap processor · Split I-Cache & D-Cache, atomic LR/SC/AMO unit, CLINT timer & Bedrock DDR4 bridge.

This directory contains the **Vulcan 3.0 full-shell silicon release** of `HAMMER-V2`, verified end-to-end through cycle-accurate simulation, negative-control mutation testing, matched `AMD EPYC 7662` CPU and `NVIDIA Tesla V100` GPU benchmarking, 4-corner full-shell Quartus Prime 17.1 static timing closure on Intel Arria 10 GX (`10AX115N3F40E2SG`), and physical PCIe Gen3x8 + DDR4-2133 hardware-in-the-loop (`board_hil`) execution.

## Physical Silicon Signoff Summary

| Metric | Verified Full-Shell Result |
| :--- | :--- |
| **Target FPGA Device** | Intel Arria 10 GX `10AX115N3F40E2SG` |
| **Platform Integration Scope** | Full PCIe Gen3x8 + DDR4-2133 Platform Shell (All 95 Active Clocks Closed) |
| **Core Clock STA (`100 MHz` Target)** | **`106.95 MHz`** (`WNS +0.650 ns`, `WHS +0.012 ns`) |
| **PCIe / DDR4 Clock Closure** | PCIe `coreclkout`: **`270.93 MHz`** · DDR4 `usr_clk`: **`291.89 MHz`** |
| **Whole-Shell Resource Utilization** | `56,831 / 427,200 ( 13 % ) ALMs` · `1 / 1,518 ( < 1 % ) DSPs` · `248 / 2,713 ( 9 % ) M20K` |
| **Physical Board HIL (`PCIe Gen3x8 + DDR4`)** | **PASSED** (`rpd_sha256: 2906326e47b7387d…`) |

## Directory Contents

- [`REPORT.pdf`](REPORT.pdf) — Complete engineering report (architecture, RTL design, verification matrix, 4-corner STA, physical HIL, and matched CPU/GPU benchmarks)
- [`rtl/`](rtl/) — Synthesizable SystemVerilog RTL and timing constraints (`26` files: `hammer_bedrock_axi.sv`, `hammer_bedrock_ddr.sv`, `hammer_bedrock_dma.sv`, `hammer_bedrock_reset.sv`, `hammer_bedrock_restart.sv`, `hammer_v2_alu.sv`, `hammer_v2_atomic.sv`, `hammer_v2_axi_lite.sv`, `hammer_v2_cache.sv`, `hammer_v2_clint.sv`, `hammer_v2_core.sv`, `hammer_v2_csr.sv`, `hammer_v2_dcache.sv`, `hammer_v2_decode.sv`, `hammer_v2_dmem.sv`, `hammer_v2_hazard.sv`, `hammer_v2_icache.sv`, `hammer_v2_imem.sv`, `hammer_v2_muldiv.sv`, `hammer_v2_predictor.sv`, `hammer_v2_ram.sv`, `hammer_v2_regfile.sv`, `hammer_v2_top.sv`, `hammer_v2_trap.sv`, `vulcan_role.sdc`, `vulcan_role.sv`)
- [`tests/`](tests/) — Verification testbenches, reference models, and matched CPU/GPU benchmark harnesses (`11` files)
- [`evidence/`](evidence/) — Public post-fit STA ([`quartus-sta-summary.json`](evidence/quartus-sta-summary.json)) and physical board HIL ([`board-hil-summary.json`](evidence/board-hil-summary.json)) receipts
