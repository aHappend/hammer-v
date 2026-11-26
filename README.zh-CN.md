<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo.svg" width="420" alt="Vulcan">
  </picture>
  <h1>Hammer-V · 五级流水线 RISC-V 处理器核与缓存子系统芯片家族</h1>
  <p><strong>可综合 100 MHz+ RV32IM 与 RV32IMA（含原子指令/CSR/CLINT/指令数据缓存）处理器 · Intel Arria 10 GX 全壳时序收敛与物理上板验证</strong></p>
  <p>
    <img src="https://img.shields.io/badge/目标器件-Intel_Arria_10_GX_(10AX115N3F40E2SG)-0f766e?style=flat-square" alt="FPGA">
    <img src="https://img.shields.io/badge/全壳时序签核-四温度角_100_MHz%2B_闭合-0f766e?style=flat-square" alt="STA">
    <img src="https://img.shields.io/badge/物理板卡_HIL-PCIe_Gen3x8_%2B_DDR4_实测通过-1d4ed8?style=flat-square" alt="HIL">
    <img src="https://img.shields.io/badge/异构对标-同口径_EPYC_CPU_与_V100_GPU-334155?style=flat-square" alt="Benchmarks">
    <img src="https://img.shields.io/badge/开源协议-MIT-64748b?style=flat-square" alt="License">
  </p>
  <p>
    <a href="https://github.com/aHappend/vulcan-showcase"><strong>Vulcan 总览</strong></a> · <a href="https://github.com/aHappend/bellows-l">Bellows-L (LZ4)</a> · <a href="https://github.com/aHappend/billet-t">Billet-T (FFT)</a> · <a href="https://github.com/aHappend/billet-f">Billet-F (FIR)</a> · <a href="https://github.com/aHappend/crucible-g">Crucible-G (3D)</a> · <a href="https://github.com/aHappend/furnace-x">Furnace-X (DMA/CRC)</a> · <a href="https://github.com/aHappend/hammer-v">Hammer-V (RISC-V)</a> · <a href="https://github.com/aHappend/rivet-a">Rivet-A (AES-GCM)</a> · <a href="https://github.com/aHappend/rivet-h">Rivet-H (SHA-256)</a> · <a href="https://github.com/aHappend/swage-s">Swage-S (ISP)</a> · <a href="https://github.com/aHappend/sable">SABLE</a> · <a href="README.md"><strong>English</strong></a>
  </p>
</div>

---

**Hammer-V** 是 Vulcan 芯片舰队中的 RISC-V 处理器产品线，已实现从带分支预测与数据前递的五级流水 `RV32IM` 标量核（`HAMMER-V1`），平滑演进至支持硬件原子指令（`RV32IMA`）、机器态异常中断 `CSR/Trap`、`CLINT` 定时器、独立指令缓存/数据缓存（`I$/D$`）及 Bedrock AXI/DDR4 桥接的完整子系统（`HAMMER-V2`）。后续代际 `HAMMER-V3..V5` 正按序推进 v3.0 全流程验证。

## Vulcan 3.0 全壳物理上板签核总表

`chips/` 目录下的所有芯片均在 **完整 Intel Arria 10 GX PCIe Gen3x8 + DDR4-2133 平台外壳**（`10AX115N3F40E2SG`，Quartus Prime Standard `17.1.0`）内完成布局布线与四温度电压角静态时序闭合，并通过真实物理板卡上板闭环测试（`board_hil`）以及同机 `AMD EPYC 7662` CPU 与 `NVIDIA Tesla V100` GPU 同口径基准测试。

| 代际 | 芯片代号 | 微架构与工程验证范围 | 全壳四角静态时序（STA） | 含外壳整芯片资源占用 | 物理板卡上板（HIL） | 公开工程交付物 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Gen-1 (v3.0)** | [**HAMMER-V1**](chips/hammer-v1/README.zh-CN.md) | 五级流水线 RV32IM 处理器核 · 动态分支预测、全旁路冒险前递、硬件乘除法器与 AXI-Lite/DDR4 DMA | **`103.63 MHz`**（`WNS +0.350 ns`）<br><sub>PCIe `274.57` · DDR4 `295.68 MHz`</sub> | `48,487 ALMs (11%)`<br><sub>`1 DSPs` · `267 M20K`</sub> | **实测通过**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v1/REPORT.pdf) · [RTL](chips/hammer-v1/rtl/) |
| **Gen-2 (v3.0)** | [**HAMMER-V2**](chips/hammer-v2/README.zh-CN.md) | RV32IMA + 机器态 CSR/Trap 处理器 · 独立指令/数据缓存、硬件原子指令单元、CLINT 中断器与 DDR4 桥接 | **`106.95 MHz`**（`WNS +0.650 ns`）<br><sub>PCIe `270.93` · DDR4 `291.89 MHz`</sub> | `56,831 ALMs (13%)`<br><sub>`1 DSPs` · `248 M20K`</sub> | **实测通过**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v2/REPORT.pdf) · [RTL](chips/hammer-v2/rtl/) |

> **在研流水线进展：** `HAMMER-V3`（v3.0）已进入独立验证门禁（已通过 `negative_controls` 变异测试），`HAMMER-V4` 与 `HAMMER-V5` 已自动入列接续推进。

## 工程签核报告图文预览

### HAMMER-V1 · Vulcan 3.0 工程签核报告图文预览（[`chips/hammer-v1/REPORT.pdf`](chips/hammer-v1/REPORT.pdf)）
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-1.png" width="100%" alt="HAMMER-V1 第 1 页"></a><br><sub><strong>第 1 页 · 芯片定位与微架构总览</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-2.png" width="100%" alt="HAMMER-V1 第 2 页"></a><br><sub><strong>第 2 页 · 数据通路设计与验证矩阵</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v1/REPORT.pdf"><img src="chips/hammer-v1/report_preview/page-3.png" width="100%" alt="HAMMER-V1 第 3 页"></a><br><sub><strong>第 3 页 · 全壳时序、上板实测与基准对比</strong></sub></td>
  </tr>
</table>
### HAMMER-V2 · Vulcan 3.0 工程签核报告图文预览（[`chips/hammer-v2/REPORT.pdf`](chips/hammer-v2/REPORT.pdf)）
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-1.png" width="100%" alt="HAMMER-V2 第 1 页"></a><br><sub><strong>第 1 页 · 芯片定位与微架构总览</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-2.png" width="100%" alt="HAMMER-V2 第 2 页"></a><br><sub><strong>第 2 页 · 数据通路设计与验证矩阵</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v2/REPORT.pdf"><img src="chips/hammer-v2/report_preview/page-3.png" width="100%" alt="HAMMER-V2 第 3 页"></a><br><sub><strong>第 3 页 · 全壳时序、上板实测与基准对比</strong></sub></td>
  </tr>
</table>

## 仓库目录结构

```text
hammer-v/
├── README.zh-CN.md         # 正式简体中文技术文档
├── README.md               # 正式英文技术文档
├── brand/                  # 深浅色自适应矢量品牌标识
├── chips/
│   ├── hammer-v1/          # HAMMER-V1 (RTL, tests, STA/HIL receipts, REPORT.pdf)
│   └── hammer-v2/          # HAMMER-V2 (RTL, tests, STA/HIL receipts, REPORT.pdf)
├── archive-v2/             # Deduplicated pre-3.0 historical design snapshots
└── LICENSE                 # MIT 开源许可证
```

## 早期版本归档（`archive-v2/`）

尚未合入 3.0 真板主线的早期探索代际（[`hammer-v3`](archive-v2/hammer-v3/), [`hammer-v4`](archive-v2/hammer-v4/), [`hammer-v5`](archive-v2/hammer-v5/)）已统一归整至 [`archive-v2/`](archive-v2/README.zh-CN.md) 独立目录，并与上方 100% 真板上板签核的 `chips/` 主展目录严格区分。
