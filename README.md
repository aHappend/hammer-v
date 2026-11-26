<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo.svg" width="420" alt="Vulcan">
  </picture>
  <h1>Hammer-V · Pipelined RISC-V Processor Cores & Cache Subsystem Silicon</h1>
  <p><strong>Synthesizable 100 MHz+ RV32IM & RV32IMA+CSR/CLINT/I$+D$ Processors · Intel Arria 10 GX Full-Shell STA & PCIe Gen3x8 HIL</strong></p>
  <p>
    <img src="https://img.shields.io/badge/Target_FPGA-Intel_Arria_10_GX_(10AX115N3F40E2SG)-0f766e?style=flat-square" alt="FPGA">
    <img src="https://img.shields.io/badge/Full--Shell_STA-4--Corner_100_MHz%2B_Closed-0f766e?style=flat-square" alt="STA">
    <img src="https://img.shields.io/badge/Physical_Board_HIL-PCIe_Gen3x8_%2B_DDR4_Passed-1d4ed8?style=flat-square" alt="HIL">
    <img src="https://img.shields.io/badge/Benchmarks-Matched_EPYC_CPU_%26_V100_GPU-334155?style=flat-square" alt="Benchmarks">
    <img src="https://img.shields.io/badge/License-MIT-64748b?style=flat-square" alt="License">
  </p>
  <p>
    <a href="https://github.com/aHappend/vulcan-showcase"><strong>Vulcan Showcase</strong></a> · <a href="https://github.com/aHappend/bellows-l">Bellows-L (LZ4)</a> · <a href="https://github.com/aHappend/billet-t">Billet-T (FFT)</a> · <a href="https://github.com/aHappend/billet-f">Billet-F (FIR)</a> · <a href="https://github.com/aHappend/crucible-g">Crucible-G (3D)</a> · <a href="https://github.com/aHappend/furnace-x">Furnace-X (DMA/CRC)</a> · <a href="https://github.com/aHappend/hammer-v">Hammer-V (RISC-V)</a> · <a href="https://github.com/aHappend/rivet-a">Rivet-A (AES-GCM)</a> · <a href="https://github.com/aHappend/rivet-h">Rivet-H (SHA-256)</a> · <a href="https://github.com/aHappend/swage-s">Swage-S (ISP)</a> · <a href="https://github.com/aHappend/sable">SABLE</a> · <a href="README.zh-CN.md"><strong>简体中文</strong></a>
  </p>
</div>

---

**Hammer-V** is the RISC-V processor architecture line in the Vulcan fleet, advancing cleanly from a 5-stage hazard-forwarded `RV32IM` core with branch prediction (`HAMMER-V1`) to an `RV32IMA + Zicsr` processor featuring hardware atomic `LR/SC + AMO`, machine-mode trap/CSR handling, `CLINT` timer interrupts, split `I-Cache` / `D-Cache`, and Bedrock AXI/DDR4 integration (`HAMMER-V2`). Generations `HAMMER-V3..V5` are actively advancing through the v3.0 silicon pipeline.

## Vulcan 3.0 Full-Shell Silicon Signoff Matrix

All chips in `chips/` are synthesized, placed, routed, and timing-closed inside the **complete Intel Arria 10 GX PCIe Gen3x8 + DDR4-2133 platform shell** (`10AX115N3F40E2SG`, Quartus Prime Standard `17.1.0`) and executed on physical board hardware (`board_hil`) alongside matched `AMD EPYC 7662` CPU and `NVIDIA Tesla V100` GPU baselines.

| Generation | Chip | Architecture & Verification Scope | Full-Shell 4-Corner STA | Whole-Shell Utilization (`10AX115`) | Physical Board HIL | Deliverables |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Gen-1 (v3.0)** | [**HAMMER-V1**](chips/hammer-v1/) | 5-stage pipelined RV32IM processor · Dynamic branch predictor, full hazard forwarding, hardware mul/div & AXI-Lite/DDR4 DMA | **`103.63 MHz`** (`WNS +0.350 ns`)<br><sub>PCIe `274.57` · DDR4 `295.68 MHz`</sub> | `48,487 ALMs (11%)`<br><sub>`1 DSPs` · `267 M20K`</sub> | **PASSED**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v1/REPORT.pdf) · [RTL](chips/hammer-v1/rtl/) |
| **Gen-2 (v3.0)** | [**HAMMER-V2**](chips/hammer-v2/) | RV32IMA + M-mode CSR/Trap processor · Split I-Cache & D-Cache, atomic LR/SC/AMO unit, CLINT timer & Bedrock DDR4 bridge | **`106.95 MHz`** (`WNS +0.650 ns`)<br><sub>PCIe `270.93` · DDR4 `291.89 MHz`</sub> | `56,831 ALMs (13%)`<br><sub>`1 DSPs` · `248 M20K`</sub> | **PASSED**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v2/REPORT.pdf) · [RTL](chips/hammer-v2/rtl/) |

> **Active Pipeline Update:** `HAMMER-V3` (v3.0) is actively executing verification gates (`negative_controls` passed), with `HAMMER-V4` and `HAMMER-V5` queued next.

## Engineering Report Visual Preview

### HAMMER-V1 · Vulcan 3.0 Engineering Report Preview ([`chips/hammer-v1/REPORT.pdf`](chips/hammer-v1/REPORT.pdf))
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-1.png" width="100%" alt="HAMMER-V1 Page 1"></a><br><sub><strong>Page 1 · Executive Summary & Architecture</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-2.png" width="100%" alt="HAMMER-V1 Page 2"></a><br><sub><strong>Page 2 · Microarchitecture & Verification</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-3.png" width="100%" alt="HAMMER-V1 Page 3"></a><br><sub><strong>Page 3 · Full-Shell STA, HIL & Benchmarks</strong></sub></td>
  </tr>
</table>
### HAMMER-V2 · Vulcan 3.0 Engineering Report Preview ([`chips/hammer-v2/REPORT.pdf`](chips/hammer-v2/REPORT.pdf))
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-1.png" width="100%" alt="HAMMER-V2 Page 1"></a><br><sub><strong>Page 1 · Executive Summary & Architecture</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-2.png" width="100%" alt="HAMMER-V2 Page 2"></a><br><sub><strong>Page 2 · Microarchitecture & Verification</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-3.png" width="100%" alt="HAMMER-V2 Page 3"></a><br><sub><strong>Page 3 · Full-Shell STA, HIL & Benchmarks</strong></sub></td>
  </tr>
</table>

## Clean Repository Structure

```text
hammer-v/
├── README.md               # Formal English documentation
├── README.zh-CN.md         # Formal Simplified Chinese documentation
├── brand/                  # Light/dark vector identity assets
├── chips/
│   ├── hammer-v1/          # HAMMER-V1 (RTL, tests, STA/HIL receipts, REPORT.pdf)
│   └── hammer-v2/          # HAMMER-V2 (RTL, tests, STA/HIL receipts, REPORT.pdf)
├── archive-v2/             # Deduplicated pre-3.0 historical design snapshots
└── LICENSE                 # MIT License
```

## Historical Pre-3.0 Archive (`archive-v2/`)

Earlier pre-3.0 exploration snapshots ([`hammer-v3`](archive-v2/hammer-v3/), [`hammer-v4`](archive-v2/hammer-v4/), [`hammer-v5`](archive-v2/hammer-v5/)) are retained cleanly under [`archive-v2/`](archive-v2/README.md) with explicit standalone/simulation scope boundaries, separate from the full-shell silicon-verified `chips/` lineup above.
