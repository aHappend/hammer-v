<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo.svg" width="420" alt="Vulcan">
  </picture>
  <h1>Hammer-V · Pipelined, Privileged & Linux-Capable RISC-V Processor Silicon</h1>
  <p><strong>Synthesizable 100 MHz+ RV32IM / RV32IMA / Multi-Issue Privileged RISC-V Cores & DDR4 Subsystems · Arria 10 GX HIL</strong></p>
  <p>
    <img src="https://img.shields.io/badge/Target_FPGA-Intel_Arria_10_GX_(10AX115N3F40E2SG)-0f766e?style=flat-square" alt="FPGA">
    <img src="https://img.shields.io/badge/Full--Shell_STA-4--Corner_100_MHz%2B_Closed-0f766e?style=flat-square" alt="STA">
    <img src="https://img.shields.io/badge/Physical_Board_HIL-PCIe_Gen3x8_%2B_DDR4-1d4ed8?style=flat-square" alt="HIL">
    <img src="https://img.shields.io/badge/Benchmarks-Matched_EPYC_CPU_%26_V100_GPU-334155?style=flat-square" alt="Benchmarks">
    <img src="https://img.shields.io/badge/License-MIT-64748b?style=flat-square" alt="License">
  </p>
  <p>
    <a href="https://github.com/aHappend/vulcan-showcase"><strong>Vulcan Showcase</strong></a> · <a href="https://github.com/aHappend/anvil-q">Anvil-Q (LLM)</a> · <a href="https://github.com/aHappend/anvil-e">Anvil-E (Embed)</a> · <a href="https://github.com/aHappend/anvil-en">Anvil-EN (Gemma)</a> · <a href="https://github.com/aHappend/anvil-d">Anvil-D (MLA/MoE)</a> · <a href="https://github.com/aHappend/anvil-qn">Anvil-QN (Qwen3)</a> · <a href="https://github.com/aHappend/bellows-l">Bellows-L</a> · <a href="https://github.com/aHappend/bellows-n">Bellows-N</a> · <a href="https://github.com/aHappend/billet-f">Billet-F</a> · <a href="https://github.com/aHappend/billet-t">Billet-T</a> · <a href="https://github.com/aHappend/crucible-g">Crucible-G</a> · <a href="https://github.com/aHappend/furnace-x">Furnace-X</a> · <a href="https://github.com/aHappend/hammer-v">Hammer-V</a> · <a href="https://github.com/aHappend/rivet-a">Rivet-A</a> · <a href="https://github.com/aHappend/rivet-h">Rivet-H</a> · <a href="https://github.com/aHappend/swage-s">Swage-S</a> · <a href="https://github.com/aHappend/sable">SABLE</a> · <a href="README.zh-CN.md"><strong>简体中文</strong></a>
  </p>
</div>

---

**Hammer-V** is the RISC-V processor and computer-system family in the Vulcan silicon fleet, progressing from 5-stage pipelined `RV32IM` (`HAMMER-V1`) and cached atomic/M-mode `RV32IMA` (`HAMMER-V2`) to multi-issue system processors (`HAMMER-V4`), Mini-PC SoCs (`HAMMER-S1`), and Sv39 MMU Linux 6.6 computers (`HAMMER-V5.1`).

## Vulcan 3.0 Full-Shell Silicon Signoff Matrix

All chips in `chips/` are synthesized, placed, routed, and timing-closed inside the **complete Intel Arria 10 GX PCIe Gen3x8 + DDR4-2133 platform shell** (`10AX115N3F40E2SG`, Quartus Prime Standard `17.1.0`) and executed bit-exact on physical board hardware (`board_hil`) alongside matched `AMD EPYC 7662` CPU and `NVIDIA Tesla V100` GPU baselines.

| Generation | Chip | Architecture & Verification Scope | Full-Shell 4-Corner STA | Whole-Shell Utilization (`10AX115`) | Physical Board HIL | Deliverables |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Gen-1 (v3.0)** | [**HAMMER-V1**](chips/hammer-v1/README.md) | 5-stage pipelined RV32IM processor · Dynamic branch predictor, full hazard forwarding, hardware mul/div & AXI-Lite/DDR4 DMA | **`103.63 MHz`** (`WNS +0.350 ns`)<br><sub>PCIe `274.57` · DDR4 `295.68 MHz`</sub> | `48,580 ALMs (11 %)`<br><sub>`1 DSPs` · `267 M20K`</sub> | **PASSED**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v1/REPORT.pdf) · [RTL](chips/hammer-v1/rtl/) · [Evidence](chips/hammer-v1/evidence/) |
| **Gen-2 (v3.0)** | [**HAMMER-V2**](chips/hammer-v2/README.md) | RV32IMA + M-mode CSR/Trap processor · Split I-Cache & D-Cache, atomic LR/SC/AMO unit, CLINT timer & DDR4 burst bridge | **`106.95 MHz`** (`WNS +0.650 ns`)<br><sub>PCIe `270.93` · DDR4 `291.89 MHz`</sub> | `56,831 ALMs (13 %)`<br><sub>`1 DSPs` · `248 M20K`</sub> | **PASSED**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v2/REPORT.pdf) · [RTL](chips/hammer-v2/rtl/) · [Evidence](chips/hammer-v2/evidence/) |
| **Gen-4 (v3.0)** | [**HAMMER-V4**](chips/hammer-v4/README.md) | Privileged superscalar/out-of-order-ready RISC-V system processor · Multi-issue execution, coherent cache hierarchy & DDR4 DMA subsystem | **`106.51 MHz`** (`WNS +0.611 ns`)<br><sub>PCIe `263.50` · DDR4 `292.31 MHz`</sub> | `59,166 ALMs (14 %)`<br><sub>`1 DSPs` · `295 M20K`</sub> | **PASSED**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v4/REPORT.pdf) · [RTL](chips/hammer-v4/rtl/) · [Evidence](chips/hammer-v4/evidence/) |

## Engineering Report Visual Preview

### HAMMER-V1 · Vulcan 3.0 Engineering Report Preview ([`chips/hammer-v1/REPORT.pdf`](chips/hammer-v1/REPORT.pdf))
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-1.png" width="100%" alt="HAMMER-V1 Page 1"></a><br><sub><strong>Page 1 · Executive Summary &amp; Architecture</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-2.png" width="100%" alt="HAMMER-V1 Page 2"></a><br><sub><strong>Page 2 · Microarchitecture &amp; Verification</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-3.png" width="100%" alt="HAMMER-V1 Page 3"></a><br><sub><strong>Page 3 · Full-Shell STA, HIL &amp; Benchmarks</strong></sub></td>
  </tr>
</table>

### HAMMER-V2 · Vulcan 3.0 Engineering Report Preview ([`chips/hammer-v2/REPORT.pdf`](chips/hammer-v2/REPORT.pdf))
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-1.png" width="100%" alt="HAMMER-V2 Page 1"></a><br><sub><strong>Page 1 · Executive Summary &amp; Architecture</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-2.png" width="100%" alt="HAMMER-V2 Page 2"></a><br><sub><strong>Page 2 · Microarchitecture &amp; Verification</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-3.png" width="100%" alt="HAMMER-V2 Page 3"></a><br><sub><strong>Page 3 · Full-Shell STA, HIL &amp; Benchmarks</strong></sub></td>
  </tr>
</table>

### HAMMER-V4 · Vulcan 3.0 Engineering Report Preview ([`chips/hammer-v4/REPORT.pdf`](chips/hammer-v4/REPORT.pdf))
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v4/REPORT.pdf"><img src="chips/hammer-v4/report_preview/page-1.png" width="100%" alt="HAMMER-V4 Page 1"></a><br><sub><strong>Page 1 · Executive Summary &amp; Architecture</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v4/REPORT.pdf"><img src="chips/hammer-v4/report_preview/page-2.png" width="100%" alt="HAMMER-V4 Page 2"></a><br><sub><strong>Page 2 · Microarchitecture &amp; Verification</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v4/REPORT.pdf"><img src="chips/hammer-v4/report_preview/page-3.png" width="100%" alt="HAMMER-V4 Page 3"></a><br><sub><strong>Page 3 · Full-Shell STA, HIL &amp; Benchmarks</strong></sub></td>
  </tr>
</table>

## Repository Structure

```text
hammer-v/
├── README.md               # Formal English documentation
├── README.zh-CN.md         # Formal Simplified Chinese documentation
├── brand/                  # Light/dark vector identity assets
├── chips/
│   ├── hammer-v1/             # HAMMER-V1 (RTL, tests, STA/HIL receipts, REPORT.pdf)
│   ├── hammer-v2/             # HAMMER-V2 (RTL, tests, STA/HIL receipts, REPORT.pdf)
│   ├── hammer-v4/             # HAMMER-V4 (RTL, tests, STA/HIL receipts, REPORT.pdf)
├── archive-v2/             # Pre-3.0 historical design snapshots
└── LICENSE                 # MIT License
```

---
<p align="center"><sub>Author: <strong>Sufeng Guo</strong> · <a href="https://github.com/aHappend/vulcan-showcase">Vulcan Silicon Showcase</a> · <a href="LICENSE">MIT License</a></sub></p>
