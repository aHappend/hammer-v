<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo.svg" width="420" alt="Vulcan">
  </picture>
  <h1>Hammer-V · 流水线、特权级与直启 Linux 的 RISC-V 处理器芯片家族</h1>
  <p><strong>可综合 100 MHz+ RV32IM / RV32IMA / 多发射特权级 RISC-V 处理器与高速缓存子系统 · Intel Arria 10 GX 真机闭环验证</strong></p>
  <p>
    <img src="https://img.shields.io/badge/目标器件-Intel_Arria_10_GX_(10AX115N3F40E2SG)-0f766e?style=flat-square" alt="FPGA">
    <img src="https://img.shields.io/badge/全壳时序签核-四温度角_100_MHz%2B_闭合-0f766e?style=flat-square" alt="STA">
    <img src="https://img.shields.io/badge/物理板卡_HIL-PCIe_Gen3x8_%2B_DDR4-1d4ed8?style=flat-square" alt="HIL">
    <img src="https://img.shields.io/badge/异构对标-同口径_EPYC_CPU_与_V100_GPU-334155?style=flat-square" alt="Benchmarks">
    <img src="https://img.shields.io/badge/开源协议-MIT-64748b?style=flat-square" alt="License">
  </p>
  <p>
    <a href="https://github.com/aHappend/vulcan-showcase"><strong>Vulcan 总览</strong></a> · <a href="https://github.com/aHappend/anvil-q">Anvil-Q (LLM)</a> · <a href="https://github.com/aHappend/anvil-e">Anvil-E (编码器)</a> · <a href="https://github.com/aHappend/anvil-en">Anvil-EN (Gemma)</a> · <a href="https://github.com/aHappend/anvil-d">Anvil-D (MLA/MoE)</a> · <a href="https://github.com/aHappend/anvil-qn">Anvil-QN (Qwen3)</a> · <a href="https://github.com/aHappend/bellows-l">Bellows-L</a> · <a href="https://github.com/aHappend/bellows-n">Bellows-N</a> · <a href="https://github.com/aHappend/billet-f">Billet-F</a> · <a href="https://github.com/aHappend/billet-t">Billet-T</a> · <a href="https://github.com/aHappend/crucible-g">Crucible-G</a> · <a href="https://github.com/aHappend/furnace-x">Furnace-X</a> · <a href="https://github.com/aHappend/hammer-v">Hammer-V</a> · <a href="https://github.com/aHappend/rivet-a">Rivet-A</a> · <a href="https://github.com/aHappend/rivet-h">Rivet-H</a> · <a href="https://github.com/aHappend/swage-s">Swage-S</a> · <a href="https://github.com/aHappend/sable">SABLE</a> · <a href="README.md"><strong>English</strong></a>
  </p>
</div>

---

**Hammer-V** 是 Vulcan 芯片舰队的 RISC-V 处理器与计算机系统产品线，已完结签核五级流水线 `RV32IM`（`HAMMER-V1`）、带独立缓存与原子指令的 `RV32IMA`（`HAMMER-V2`）及高阶多发射系统处理器（`HAMMER-V4`），并正推进 Mini-PC SoC（`HAMMER-S1`）与直启 Linux 6.6 内核的 `HAMMER-V5.1`。

## Vulcan 3.0 全壳物理硅片签核总表

`chips/` 目录下的芯片均在 **完整 Intel Arria 10 GX PCIe Gen3x8 + DDR4-2133 平台外壳**（`10AX115N3F40E2SG`，Quartus Prime Standard `17.1.0`）内完成布局布线与四角静态时序闭合，并通过物理板卡真机上板逐字节验证（`board_hil`）及同口径 `AMD EPYC 7662` CPU 与 `NVIDIA Tesla V100` GPU 基准测试。

| 代际 | 芯片代号 | 微架构与工程验证范围 | 全壳四角静态时序（STA） | 含外壳整芯片资源占用 | 物理板卡上板（HIL） | 公开工程交付物 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Gen-1 (v3.0)** | [**HAMMER-V1**](chips/hammer-v1/README.zh-CN.md) | 五级流水线 RV32IM RISC-V 处理器 · 动态分支预测、全旁路冒险转发、硬件乘除法器与 DDR4 存储桥 | **`103.63 MHz`**（`WNS +0.350 ns`）<br><sub>PCIe `274.57` · DDR4 `295.68 MHz`</sub> | `48,580 ALMs (11 %)`<br><sub>`1 DSPs` · `267 M20K`</sub> | **实测通过**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v1/REPORT.pdf) · [RTL](chips/hammer-v1/rtl/) · [凭证](chips/hammer-v1/evidence/) |
| **Gen-2 (v3.0)** | [**HAMMER-V2**](chips/hammer-v2/README.zh-CN.md) | 支持原子指令与机器态异常中断的 RV32IMA 处理器 · 独立指令/数据缓存、LR/SC/AMO 原子单元、CLINT 定时器与 DDR4 桥 | **`106.95 MHz`**（`WNS +0.650 ns`）<br><sub>PCIe `270.93` · DDR4 `291.89 MHz`</sub> | `56,831 ALMs (13 %)`<br><sub>`1 DSPs` · `248 M20K`</sub> | **实测通过**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v2/REPORT.pdf) · [RTL](chips/hammer-v2/rtl/) · [凭证](chips/hammer-v2/evidence/) |
| **Gen-4 (v3.0)** | [**HAMMER-V4**](chips/hammer-v4/README.zh-CN.md) | 高阶特权级多发射 RISC-V 系统处理器（Gen-4） · 并行执行流水线、高速缓存层次与高吞吐 DDR4 访存子系统 | **`106.51 MHz`**（`WNS +0.611 ns`）<br><sub>PCIe `263.50` · DDR4 `292.31 MHz`</sub> | `59,166 ALMs (14 %)`<br><sub>`1 DSPs` · `295 M20K`</sub> | **实测通过**<br><sub>PCIe Gen3x8 + DDR4</sub> | [**`REPORT.pdf`**](chips/hammer-v4/REPORT.pdf) · [RTL](chips/hammer-v4/rtl/) · [凭证](chips/hammer-v4/evidence/) |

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

### HAMMER-V4 · Vulcan 3.0 工程签核报告图文预览（[`chips/hammer-v4/REPORT.pdf`](chips/hammer-v4/REPORT.pdf)）
<table>
  <tr>
    <td align="center" width="33%"><a href="chips/hammer-v4/REPORT.pdf"><img src="chips/hammer-v4/report_preview/page-1.png" width="100%" alt="HAMMER-V4 第 1 页"></a><br><sub><strong>第 1 页 · 芯片定位与微架构总览</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v4/REPORT.pdf"><img src="chips/hammer-v4/report_preview/page-2.png" width="100%" alt="HAMMER-V4 第 2 页"></a><br><sub><strong>第 2 页 · 数据通路设计与验证矩阵</strong></sub></td>
    <td align="center" width="33%"><a href="chips/hammer-v4/REPORT.pdf"><img src="chips/hammer-v4/report_preview/page-3.png" width="100%" alt="HAMMER-V4 第 3 页"></a><br><sub><strong>第 3 页 · 全壳时序、上板实测与基准对比</strong></sub></td>
  </tr>
</table>

## 仓库目录结构

```text
hammer-v/
├── README.md               # 正式英文技术文档
├── README.zh-CN.md         # 正式简体中文技术文档
├── brand/                  # 浅色/深色自适应矢量品牌标识
├── chips/
│   ├── hammer-v1/             # HAMMER-V1（RTL、测试、STA/HIL 凭证与工程报告）
│   ├── hammer-v2/             # HAMMER-V2（RTL、测试、STA/HIL 凭证与工程报告）
│   ├── hammer-v4/             # HAMMER-V4（RTL、测试、STA/HIL 凭证与工程报告）
├── archive-v2/             # 3.0 之前历史探索版本归档
└── LICENSE                 # MIT 开源协议
```

---
<p align="center"><sub>作者：<strong>郭苏峰（Sufeng Guo）</strong> · <a href="https://github.com/aHappend/vulcan-showcase">Vulcan 硅片成果总览</a> · <a href="LICENSE">MIT 开源协议</a></sub></p>
