# Hammer-V — RISC-V 处理器与系统 RTL

[English](README.md) · [简体中文](README.zh-CN.md) · [Repository guide / 文件导航](REPOSITORY_GUIDE.md)

文档更新：2026-11-17。本页对应仓库快照，不是实时作业看板。

## 概览

**Hammer-V**：RISC-V 处理器与系统 RTL。下方保留芯片技术与报告入口；具体实现范围以所链接目录、规范、测试和结果原件为准。

芯片项目公开；Vulcan 本身保持私有、闭源。今后公开发布仅限芯片技术与公开复现资料，不得包含 Vulcan 内部架构或运作资料。本次更新仅整理文档，并非对全部历史材料进行全面披露审查，也不声称既有仓库树已完成此类清查。

## 范围与证据

按实际目录核对[公开结果索引](REPOSITORY_GUIDE.md)。功能仿真、综合、独立 IP／虚拟引脚时序、板卡桥接探测、工作负载数值读回和系统软件执行是不同层级；一种通过不能替代另一种。现有历史结果保留，不因本次文档更新自动升级或作废。

时钟、资源与性能指标必须读取对应目录的原始记录和适用条件；同名副本不合并为一个数值。此处不宣称全系完成上板、完整模型推理、Linux 实机启动或功耗／能效测量。

## 文件导航

[文件与证据导航](REPOSITORY_GUIDE.md)列出真实存在的源码、约束、测试、报告及结果路径。连字符、下划线和 `chips/` 目录可能是不同发布副本，不自动指定某份为权威，也不移动或删除原件。

公开复现从对应芯片的规范、测试说明和脚本开始；所需工具、输入和板卡条件以该目录为准。文档更新没有重新执行芯片实验。

## 已有芯片目录

| 芯片／变体 | 现存根路径 | 公开交付物 |
| --- | --- | --- |
| HAMMER-V1 | [`hammer-v1/`](hammer-v1/) · [`hammer_v1/`](hammer_v1/) | [REPORT.md](hammer-v1/REPORT.md) · [REPORT.pdf](hammer-v1/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v1/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v1/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V2 | [`hammer-v2/`](hammer-v2/) · [`hammer_v2/`](hammer_v2/) | [REPORT.md](hammer-v2/REPORT.md) · [REPORT.pdf](hammer-v2/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v2/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v2/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V3 | [`hammer-v3/`](hammer-v3/) · [`hammer_v3/`](hammer_v3/) | [REPORT.md](hammer-v3/REPORT.md) · [REPORT.pdf](hammer-v3/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v3/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v3/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V4 | [`hammer-v4/`](hammer-v4/) · [`hammer_v4/`](hammer_v4/) | [REPORT.md](hammer-v4/REPORT.md) · [REPORT.pdf](hammer-v4/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v4/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v4/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V5 | [`hammer-v5/`](hammer-v5/) · [`hammer_v5/`](hammer_v5/) | [REPORT.md](hammer-v5/REPORT.md) · [REPORT.pdf](hammer-v5/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v5/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v5/SHOWCASE_REPORT.zh-CN.pdf) |

## 1. 架构演进与 Quartus 17.1 布局布线后真实 PPA 资源对比（Intel Arria 10 GX `10AX115N2F45E1SG`）

`HAMMER-V` 四代核心（`V1`–`V4`）的历史报告列出 **Quartus Prime 17.1 Standard (`quartus_map` + `quartus_fit` + `quartus_sta`)** 完成综合、布局布线与多工艺角（Slow 900mV 100C / 0C、Fast 900mV 0C）100.0 MHz（`10.0 ns`）静态时序签核。

| 核心 | 架构／指令集 | 结果导航 |
| --- | --- | --- |
| **HAMMER-V1** | 5 级流水线 `RV32I` + 全旁路转发 + 冒险控制 | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |
| **HAMMER-V2** | 5 级流水线 `RV64IMAC` + M/S/U 特权 CSR + CLINT | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |
| **HAMMER-V3** | `RV64IMA` + 硬件 `Sv39` 页表遍历/TLB + M/S/U + CLINT/PLIC + 16550A UART + AXI4 | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |
| **HAMMER-V4** | `RV64GC (IMAFDC)` + 硬件 `Sv39` MMU + OpenSBI v1.5.1 + Linux 6.6.63 + BusyBox 1.36.1 完整交互式终端引导 | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |

## 验证层级

- L1：周期精确指令集、特权／MMU 与缺陷突变测试。
- L2：综合与独立 IP／虚拟引脚时序，不等于板卡工作频率资格。
- L3：桥接连通性与刷入芯片镜像后的工作负载执行分别核对。
- L4：裸机架构测试、软件仿真与物理 Linux 引导分别核对。

参见[逐目录记录](REPOSITORY_GUIDE.md)。V1–V3 的仅桥接记录不证明完整 CPU 上板执行，V4/V5 的结果也不提升早期代际的验证层级。

## 关联项目

- AI / embeddings: [Anvil-Q](https://github.com/aHappend/anvil-q), [Anvil-E](https://github.com/aHappend/anvil-e), [Anvil-QN](https://github.com/aHappend/anvil-qn), [Anvil-EN](https://github.com/aHappend/anvil-en), [Anvil-D](https://github.com/aHappend/anvil-d).
- Systems: [Hammer-V](https://github.com/aHappend/hammer-v), [Furnace-X](https://github.com/aHappend/furnace-x).
- DSP / vision: [Billet-F](https://github.com/aHappend/billet-f), [Billet-T](https://github.com/aHappend/billet-t), [Swage-S](https://github.com/aHappend/swage-s).
- Data / security / graphics: [Bellows-L](https://github.com/aHappend/bellows-l), [Bellows-N](https://github.com/aHappend/bellows-n), [Rivet-A](https://github.com/aHappend/rivet-a), [Rivet-H](https://github.com/aHappend/rivet-h), [Crucible-G](https://github.com/aHappend/crucible-g), [SABLE](https://github.com/aHappend/sable).
- [Public fleet catalog](https://github.com/aHappend/vulcan-showcase). Related independent research: [ACE-2](https://github.com/aHappend/ace-2), [ACE-3](https://github.com/aHappend/ace-3); these retain their own provenance and acceptance boundaries.
- DSpark 是研究方向，不代表本仓库已交付对应芯片；此处不虚构实现或仓库链接。
