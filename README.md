# Hammer-V — RISC-V processor and system RTL

[English](README.md) · [简体中文](README.zh-CN.md) · [Repository guide / 文件导航](REPOSITORY_GUIDE.md)

Documentation updated: 2026-11-17. This page describes a repository snapshot, not a live job dashboard.

## Overview

**Hammer-V** publishes chip RTL, technical reports and verification artifacts. Pipelined RISC-V cores, privileged execution, virtual memory, system-software integration and tensor-coprocessor research across V1–V5.

The chip project is public; Vulcan itself remains private and closed-source. Future public releases must be limited to chip technology and public reproducibility materials, excluding Vulcan internal architecture and operating materials. This refresh organizes documentation only; it is not a comprehensive disclosure audit of historical material and does not claim that the existing repository tree has undergone such clearance.

## Scope and evidence

Use the [exact-directory result index](REPOSITORY_GUIDE.md). Functional simulation, synthesis, standalone/virtual-pin timing, board-bridge probing, workload readback and system-software execution are different evidence scopes. A pass at one scope does not establish another. Existing historical results are retained; this documentation refresh neither upgrades nor invalidates them.

Read timing, utilization and performance values from their specific records and applicability conditions; results from differently located copies are not merged. This page makes no fleet-wide claim of physical-board completion, full-model inference, physical Linux boot or measured power/energy efficiency.

## Repository guide

The [repository guide](REPOSITORY_GUIDE.md) lists existing source, constraints, tests, reports and result paths. Hyphenated, underscored and `chips/` directories can be different publication copies; none is silently designated authoritative, moved or deleted.

Start reproduction from the selected chip’s public specification, test instructions and scripts. Tool, input and board requirements belong to that directory. Chip experiments were not rerun as part of this documentation update.

## Existing chip directories

| Chip / variant | Existing root paths | Public artifacts |
| --- | --- | --- |
| HAMMER-V1 | [`hammer-v1/`](hammer-v1/) · [`hammer_v1/`](hammer_v1/) | [REPORT.md](hammer-v1/REPORT.md) · [REPORT.pdf](hammer-v1/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v1/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v1/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V2 | [`hammer-v2/`](hammer-v2/) · [`hammer_v2/`](hammer_v2/) | [REPORT.md](hammer-v2/REPORT.md) · [REPORT.pdf](hammer-v2/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v2/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v2/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V3 | [`hammer-v3/`](hammer-v3/) · [`hammer_v3/`](hammer_v3/) | [REPORT.md](hammer-v3/REPORT.md) · [REPORT.pdf](hammer-v3/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v3/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v3/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V4 | [`hammer-v4/`](hammer-v4/) · [`hammer_v4/`](hammer_v4/) | [REPORT.md](hammer-v4/REPORT.md) · [REPORT.pdf](hammer-v4/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v4/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v4/SHOWCASE_REPORT.zh-CN.pdf) |
| HAMMER-V5 | [`hammer-v5/`](hammer-v5/) · [`hammer_v5/`](hammer_v5/) | [REPORT.md](hammer-v5/REPORT.md) · [REPORT.pdf](hammer-v5/REPORT.pdf) · [SHOWCASE_REPORT.pdf](hammer-v5/SHOWCASE_REPORT.pdf) · [SHOWCASE_REPORT.zh-CN.pdf](hammer-v5/SHOWCASE_REPORT.zh-CN.pdf) |

## 1. Architecture & Post-Place-and-Route PPA Summary (Intel Arria 10 GX `10AX115N2F45E1SG`)

The retained V1–V4 publication describes synthesis, placement and routing using **Quartus Prime 17.1 Standard (`quartus_map` + `quartus_fit` + `quartus_sta`)** against a **100.0 MHz (`10.0 ns`)** clock constraint across Slow 900mV 100C / 0C and Fast 900mV 0C timing corners.

| Core | Architecture / ISA | Result navigation |
| --- | --- | --- |
| **HAMMER-V1** | 5-Stage Pipelined `RV32I` + Forwarding + Hazard Unit | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |
| **HAMMER-V2** | 5-Stage Pipelined `RV64IMAC` + M/S/U Privileged CSR + CLINT | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |
| **HAMMER-V3** | `RV64IMA` + Hardware `Sv39` PTW/TLB + M/S/U + CLINT/PLIC + 16550A UART + AXI4 | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |
| **HAMMER-V4** | `RV64GC (IMAFDC)` + Hardware `Sv39` MMU + OpenSBI v1.5.1 + Linux 6.6.63 + BusyBox 1.36.1 Boot SoC | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |
| **HAMMER-V5** | `RV64GC` + `Custom-0` INT8/BF16 Matrix-Vector Tensor Coprocessor + 4-Way L2 Cache + Linux Driver Stack | [Exact-directory records](REPOSITORY_GUIDE.md#public-result-records--公开结果记录) |

## Recorded integration profiles

The [retained co-execution record](hammer-v5/evidence/soc-board-coexecution.json) lists pipeline-profile labels, SoftReg telemetry and output vectors. Those labels alone do not prove execution of every named IP, a complete model or a Linux application stack; inspect the original image, workload and output bindings. The [directory index](REPOSITORY_GUIDE.md) keeps the record copies separate.

## Verification tiers

- L1: cycle-accurate ISA, privilege/MMU and mutation tests.
- L2: synthesis and standalone/virtual-pin timing; not board frequency qualification.
- L3: distinguish bridge-connectivity records from a flashed chip image executing its workload.
- L4: distinguish bare-metal architectural tests, software emulation and physical Linux boot.

See [per-directory records](REPOSITORY_GUIDE.md); V1–V3 bridge-only records do not establish full CPU board execution, and V4/V5 records do not upgrade earlier generations.

## Related projects

- AI / embeddings: [Anvil-Q](https://github.com/aHappend/anvil-q), [Anvil-E](https://github.com/aHappend/anvil-e), [Anvil-QN](https://github.com/aHappend/anvil-qn), [Anvil-EN](https://github.com/aHappend/anvil-en), [Anvil-D](https://github.com/aHappend/anvil-d).
- Systems: [Hammer-V](https://github.com/aHappend/hammer-v), [Furnace-X](https://github.com/aHappend/furnace-x).
- DSP / vision: [Billet-F](https://github.com/aHappend/billet-f), [Billet-T](https://github.com/aHappend/billet-t), [Swage-S](https://github.com/aHappend/swage-s).
- Data / security / graphics: [Bellows-L](https://github.com/aHappend/bellows-l), [Bellows-N](https://github.com/aHappend/bellows-n), [Rivet-A](https://github.com/aHappend/rivet-a), [Rivet-H](https://github.com/aHappend/rivet-h), [Crucible-G](https://github.com/aHappend/crucible-g), [SABLE](https://github.com/aHappend/sable).
- [Public fleet catalog](https://github.com/aHappend/vulcan-showcase). Related independent research: [ACE-2](https://github.com/aHappend/ace-2), [ACE-3](https://github.com/aHappend/ace-3); these retain their own provenance and acceptance boundaries.
- DSpark is a research direction, not a published chip delivery in this repository; no implementation or repository link is asserted here.
