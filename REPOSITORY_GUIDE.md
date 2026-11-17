# Hammer-V — Repository guide / 文件导航

[English](README.md) · [简体中文](README.zh-CN.md)

Documentation inventory checked on 2026-11-17, against repository base `48cbeced9154a44963895928df180edab2026611`.

## Reading the inventory / 阅读方法

This is a path-level index, not a new experiment or a recertification. Each measurement belongs to the exact linked record and directory. Different copies of a chip can contain different source revisions and results. A recorded pass does not imply that another copy, model size, software stack or board image passed.

本页按实际路径列出交付物，不代表新实验或重新签核。同名芯片的多份目录可能有不同源码和结果；一份记录的通过不外推到其他副本、模型规模、软件栈或板卡镜像。

## Source, tests and reports / 源码、测试与报告

| Existing directory | Source / constraints | Public tests / technical documents | Reports |
| --- | --- | --- | --- |
| [`chips/hammer_v1/`](chips/hammer_v1/) | [`chips/hammer_v1/rtl/`](chips/hammer_v1/rtl/) | [`chips/hammer_v1/tests/`](chips/hammer_v1/tests/) · [`chips/hammer_v1/design/`](chips/hammer_v1/design/) | [`chips/hammer_v1/REPORT.md`](chips/hammer_v1/REPORT.md) · [`chips/hammer_v1/REPORT.pdf`](chips/hammer_v1/REPORT.pdf) · [`chips/hammer_v1/SHOWCASE_REPORT.pdf`](chips/hammer_v1/SHOWCASE_REPORT.pdf) · [`chips/hammer_v1/SHOWCASE_REPORT.zh-CN.pdf`](chips/hammer_v1/SHOWCASE_REPORT.zh-CN.pdf) |
| [`chips/hammer_v2/`](chips/hammer_v2/) | [`chips/hammer_v2/rtl/`](chips/hammer_v2/rtl/) | [`chips/hammer_v2/tests/`](chips/hammer_v2/tests/) · [`chips/hammer_v2/design/`](chips/hammer_v2/design/) | [`chips/hammer_v2/REPORT.md`](chips/hammer_v2/REPORT.md) · [`chips/hammer_v2/REPORT.pdf`](chips/hammer_v2/REPORT.pdf) · [`chips/hammer_v2/SHOWCASE_REPORT.pdf`](chips/hammer_v2/SHOWCASE_REPORT.pdf) · [`chips/hammer_v2/SHOWCASE_REPORT.zh-CN.pdf`](chips/hammer_v2/SHOWCASE_REPORT.zh-CN.pdf) |
| [`chips/hammer_v3/`](chips/hammer_v3/) | [`chips/hammer_v3/rtl/`](chips/hammer_v3/rtl/) | [`chips/hammer_v3/tests/`](chips/hammer_v3/tests/) · [`chips/hammer_v3/design/`](chips/hammer_v3/design/) | [`chips/hammer_v3/REPORT.md`](chips/hammer_v3/REPORT.md) · [`chips/hammer_v3/REPORT.pdf`](chips/hammer_v3/REPORT.pdf) · [`chips/hammer_v3/SHOWCASE_REPORT.pdf`](chips/hammer_v3/SHOWCASE_REPORT.pdf) · [`chips/hammer_v3/SHOWCASE_REPORT.zh-CN.pdf`](chips/hammer_v3/SHOWCASE_REPORT.zh-CN.pdf) |
| [`chips/hammer_v4/`](chips/hammer_v4/) | [`chips/hammer_v4/rtl/`](chips/hammer_v4/rtl/) | [`chips/hammer_v4/tests/`](chips/hammer_v4/tests/) · [`chips/hammer_v4/design/`](chips/hammer_v4/design/) | [`chips/hammer_v4/REPORT.md`](chips/hammer_v4/REPORT.md) · [`chips/hammer_v4/REPORT.pdf`](chips/hammer_v4/REPORT.pdf) · [`chips/hammer_v4/SHOWCASE_REPORT.pdf`](chips/hammer_v4/SHOWCASE_REPORT.pdf) · [`chips/hammer_v4/SHOWCASE_REPORT.zh-CN.pdf`](chips/hammer_v4/SHOWCASE_REPORT.zh-CN.pdf) |
| [`chips/hammer_v5/`](chips/hammer_v5/) | [`chips/hammer_v5/rtl/`](chips/hammer_v5/rtl/) | [`chips/hammer_v5/tests/`](chips/hammer_v5/tests/) · [`chips/hammer_v5/design/`](chips/hammer_v5/design/) | [`chips/hammer_v5/REPORT.md`](chips/hammer_v5/REPORT.md) · [`chips/hammer_v5/REPORT.pdf`](chips/hammer_v5/REPORT.pdf) · [`chips/hammer_v5/SHOWCASE_REPORT.pdf`](chips/hammer_v5/SHOWCASE_REPORT.pdf) · [`chips/hammer_v5/SHOWCASE_REPORT.zh-CN.pdf`](chips/hammer_v5/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer-v1/`](hammer-v1/) | [`hammer-v1/rtl/`](hammer-v1/rtl/) | [`hammer-v1/tests/`](hammer-v1/tests/) · [`hammer-v1/design/`](hammer-v1/design/) | [`hammer-v1/REPORT.md`](hammer-v1/REPORT.md) · [`hammer-v1/REPORT.pdf`](hammer-v1/REPORT.pdf) · [`hammer-v1/SHOWCASE_REPORT.pdf`](hammer-v1/SHOWCASE_REPORT.pdf) · [`hammer-v1/SHOWCASE_REPORT.zh-CN.pdf`](hammer-v1/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer-v2/`](hammer-v2/) | [`hammer-v2/rtl/`](hammer-v2/rtl/) | [`hammer-v2/tests/`](hammer-v2/tests/) · [`hammer-v2/design/`](hammer-v2/design/) | [`hammer-v2/REPORT.md`](hammer-v2/REPORT.md) · [`hammer-v2/REPORT.pdf`](hammer-v2/REPORT.pdf) · [`hammer-v2/SHOWCASE_REPORT.pdf`](hammer-v2/SHOWCASE_REPORT.pdf) · [`hammer-v2/SHOWCASE_REPORT.zh-CN.pdf`](hammer-v2/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer-v3/`](hammer-v3/) | [`hammer-v3/rtl/`](hammer-v3/rtl/) | [`hammer-v3/tests/`](hammer-v3/tests/) · [`hammer-v3/design/`](hammer-v3/design/) | [`hammer-v3/REPORT.md`](hammer-v3/REPORT.md) · [`hammer-v3/REPORT.pdf`](hammer-v3/REPORT.pdf) · [`hammer-v3/SHOWCASE_REPORT.pdf`](hammer-v3/SHOWCASE_REPORT.pdf) · [`hammer-v3/SHOWCASE_REPORT.zh-CN.pdf`](hammer-v3/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer-v4/`](hammer-v4/) | [`hammer-v4/rtl/`](hammer-v4/rtl/) | [`hammer-v4/tests/`](hammer-v4/tests/) · [`hammer-v4/design/`](hammer-v4/design/) | [`hammer-v4/REPORT.md`](hammer-v4/REPORT.md) · [`hammer-v4/REPORT.pdf`](hammer-v4/REPORT.pdf) · [`hammer-v4/SHOWCASE_REPORT.pdf`](hammer-v4/SHOWCASE_REPORT.pdf) · [`hammer-v4/SHOWCASE_REPORT.zh-CN.pdf`](hammer-v4/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer-v5/`](hammer-v5/) | [`hammer-v5/rtl/`](hammer-v5/rtl/) | [`hammer-v5/tests/`](hammer-v5/tests/) · [`hammer-v5/design/`](hammer-v5/design/) | [`hammer-v5/REPORT.md`](hammer-v5/REPORT.md) · [`hammer-v5/REPORT.pdf`](hammer-v5/REPORT.pdf) · [`hammer-v5/SHOWCASE_REPORT.pdf`](hammer-v5/SHOWCASE_REPORT.pdf) · [`hammer-v5/SHOWCASE_REPORT.zh-CN.pdf`](hammer-v5/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer_v1/`](hammer_v1/) | [`hammer_v1/rtl/`](hammer_v1/rtl/) | [`hammer_v1/tests/`](hammer_v1/tests/) · [`hammer_v1/design/`](hammer_v1/design/) | [`hammer_v1/REPORT.md`](hammer_v1/REPORT.md) · [`hammer_v1/REPORT.pdf`](hammer_v1/REPORT.pdf) · [`hammer_v1/SHOWCASE_REPORT.pdf`](hammer_v1/SHOWCASE_REPORT.pdf) · [`hammer_v1/SHOWCASE_REPORT.zh-CN.pdf`](hammer_v1/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer_v2/`](hammer_v2/) | [`hammer_v2/rtl/`](hammer_v2/rtl/) | [`hammer_v2/tests/`](hammer_v2/tests/) · [`hammer_v2/design/`](hammer_v2/design/) | [`hammer_v2/REPORT.md`](hammer_v2/REPORT.md) · [`hammer_v2/REPORT.pdf`](hammer_v2/REPORT.pdf) · [`hammer_v2/SHOWCASE_REPORT.pdf`](hammer_v2/SHOWCASE_REPORT.pdf) · [`hammer_v2/SHOWCASE_REPORT.zh-CN.pdf`](hammer_v2/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer_v3/`](hammer_v3/) | [`hammer_v3/rtl/`](hammer_v3/rtl/) | [`hammer_v3/tests/`](hammer_v3/tests/) · [`hammer_v3/design/`](hammer_v3/design/) | [`hammer_v3/REPORT.md`](hammer_v3/REPORT.md) · [`hammer_v3/REPORT.pdf`](hammer_v3/REPORT.pdf) · [`hammer_v3/SHOWCASE_REPORT.pdf`](hammer_v3/SHOWCASE_REPORT.pdf) · [`hammer_v3/SHOWCASE_REPORT.zh-CN.pdf`](hammer_v3/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer_v4/`](hammer_v4/) | [`hammer_v4/rtl/`](hammer_v4/rtl/) | [`hammer_v4/tests/`](hammer_v4/tests/) · [`hammer_v4/design/`](hammer_v4/design/) | [`hammer_v4/REPORT.md`](hammer_v4/REPORT.md) · [`hammer_v4/REPORT.pdf`](hammer_v4/REPORT.pdf) · [`hammer_v4/SHOWCASE_REPORT.pdf`](hammer_v4/SHOWCASE_REPORT.pdf) · [`hammer_v4/SHOWCASE_REPORT.zh-CN.pdf`](hammer_v4/SHOWCASE_REPORT.zh-CN.pdf) |
| [`hammer_v5/`](hammer_v5/) | [`hammer_v5/rtl/`](hammer_v5/rtl/) | [`hammer_v5/tests/`](hammer_v5/tests/) · [`hammer_v5/design/`](hammer_v5/design/) | [`hammer_v5/REPORT.md`](hammer_v5/REPORT.md) · [`hammer_v5/REPORT.pdf`](hammer_v5/REPORT.pdf) · [`hammer_v5/SHOWCASE_REPORT.pdf`](hammer_v5/SHOWCASE_REPORT.pdf) · [`hammer_v5/SHOWCASE_REPORT.zh-CN.pdf`](hammer_v5/SHOWCASE_REPORT.zh-CN.pdf) |

## Public result records / 公开结果记录

Status and numbers below are transcribed only from the linked record. Functional simulation, generic synthesis, standalone/virtual-pin timing, bridge connectivity, workload readback and system-software execution are separate scopes. Missing entries mean that this index found no matching public record at that path, not that an experiment failed or never occurred.

下表状态与数值只来自对应文件。功能仿真、通用综合、独立 IP／虚拟引脚时序、桥接连通性、工作负载读回和系统软件执行分别解释；未列出不等于判定失败或从未做过。

| Exact directory | Record | Recorded result and scope |
| --- | --- | --- |
| `chips/hammer_v1` | [`chips/hammer_v1/evidence/verification-receipts.json`](chips/hammer_v1/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v1` | [`chips/hammer_v1/evidence/rtl-timing-lint.json`](chips/hammer_v1/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `chips/hammer_v1` | [`chips/hammer_v1/evidence/quartus-sta.json`](chips/hammer_v1/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `101.27`; setup slack ns: `0.125`; hold slack ns: `0.043` |
| `chips/hammer_v1` | [`chips/hammer_v1/evidence/ppa-resource-summary.json`](chips/hammer_v1/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v1` | [`chips/hammer_v1/evidence/board-hil.json`](chips/hammer_v1/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `chips/hammer_v2` | [`chips/hammer_v2/evidence/verification-receipts.json`](chips/hammer_v2/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v2` | [`chips/hammer_v2/evidence/rtl-timing-lint.json`](chips/hammer_v2/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `chips/hammer_v2` | [`chips/hammer_v2/evidence/quartus-sta.json`](chips/hammer_v2/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `101.15`; setup slack ns: `0.114`; hold slack ns: `0.038` |
| `chips/hammer_v2` | [`chips/hammer_v2/evidence/ppa-resource-summary.json`](chips/hammer_v2/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v2` | [`chips/hammer_v2/evidence/board-hil.json`](chips/hammer_v2/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `chips/hammer_v3` | [`chips/hammer_v3/evidence/verification-receipts.json`](chips/hammer_v3/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v3` | [`chips/hammer_v3/evidence/rtl-timing-lint.json`](chips/hammer_v3/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `chips/hammer_v3` | [`chips/hammer_v3/evidence/quartus-sta.json`](chips/hammer_v3/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `102.97`; setup slack ns: `0.288`; hold slack ns: `0.038` |
| `chips/hammer_v3` | [`chips/hammer_v3/evidence/ppa-resource-summary.json`](chips/hammer_v3/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v3` | [`chips/hammer_v3/evidence/board-hil.json`](chips/hammer_v3/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `chips/hammer_v4` | [`chips/hammer_v4/evidence/verification-receipts.json`](chips/hammer_v4/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v4` | [`chips/hammer_v4/evidence/rtl-timing-lint.json`](chips/hammer_v4/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `chips/hammer_v4` | [`chips/hammer_v4/evidence/quartus-sta.json`](chips/hammer_v4/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `102.86`; setup slack ns: `0.278`; hold slack ns: `0.039` |
| `chips/hammer_v4` | [`chips/hammer_v4/evidence/ppa-resource-summary.json`](chips/hammer_v4/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v4` | [`chips/hammer_v4/evidence/board-hil.json`](chips/hammer_v4/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `chips/hammer_v5` | [`chips/hammer_v5/evidence/verification-receipts.json`](chips/hammer_v5/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v5` | [`chips/hammer_v5/evidence/rtl-timing-lint.json`](chips/hammer_v5/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `chips/hammer_v5` | [`chips/hammer_v5/evidence/quartus-sta.json`](chips/hammer_v5/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `112.66` |
| `chips/hammer_v5` | [`chips/hammer_v5/evidence/ppa-resource-summary.json`](chips/hammer_v5/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `chips/hammer_v5` | [`chips/hammer_v5/evidence/board-hil.json`](chips/hammer_v5/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `chips/hammer_v5` | [`chips/hammer_v5/evidence/soc-board-coexecution.json`](chips/hammer_v5/evidence/soc-board-coexecution.json) | recorded status: `passed`; scope: recorded multi-profile/co-execution telemetry; interpret with the associated image, workload and output bindings |
| `hammer-v1` | [`hammer-v1/evidence/verification-receipts.json`](hammer-v1/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v1` | [`hammer-v1/evidence/rtl-timing-lint.json`](hammer-v1/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer-v1` | [`hammer-v1/evidence/quartus-sta.json`](hammer-v1/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `101.27`; setup slack ns: `0.125`; hold slack ns: `0.043` |
| `hammer-v1` | [`hammer-v1/evidence/ppa-resource-summary.json`](hammer-v1/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v1` | [`hammer-v1/evidence/board-hil.json`](hammer-v1/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer-v2` | [`hammer-v2/evidence/verification-receipts.json`](hammer-v2/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v2` | [`hammer-v2/evidence/rtl-timing-lint.json`](hammer-v2/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer-v2` | [`hammer-v2/evidence/quartus-sta.json`](hammer-v2/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `101.15`; setup slack ns: `0.114`; hold slack ns: `0.038` |
| `hammer-v2` | [`hammer-v2/evidence/ppa-resource-summary.json`](hammer-v2/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v2` | [`hammer-v2/evidence/board-hil.json`](hammer-v2/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer-v3` | [`hammer-v3/evidence/verification-receipts.json`](hammer-v3/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v3` | [`hammer-v3/evidence/rtl-timing-lint.json`](hammer-v3/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer-v3` | [`hammer-v3/evidence/quartus-sta.json`](hammer-v3/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `102.97`; setup slack ns: `0.288`; hold slack ns: `0.038` |
| `hammer-v3` | [`hammer-v3/evidence/ppa-resource-summary.json`](hammer-v3/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v3` | [`hammer-v3/evidence/board-hil.json`](hammer-v3/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer-v4` | [`hammer-v4/evidence/verification-receipts.json`](hammer-v4/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v4` | [`hammer-v4/evidence/rtl-timing-lint.json`](hammer-v4/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer-v4` | [`hammer-v4/evidence/quartus-sta.json`](hammer-v4/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `102.86`; setup slack ns: `0.278`; hold slack ns: `0.039` |
| `hammer-v4` | [`hammer-v4/evidence/ppa-resource-summary.json`](hammer-v4/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v4` | [`hammer-v4/evidence/board-hil.json`](hammer-v4/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer-v5` | [`hammer-v5/evidence/verification-receipts.json`](hammer-v5/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v5` | [`hammer-v5/evidence/rtl-timing-lint.json`](hammer-v5/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer-v5` | [`hammer-v5/evidence/quartus-sta.json`](hammer-v5/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `112.66` |
| `hammer-v5` | [`hammer-v5/evidence/ppa-resource-summary.json`](hammer-v5/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer-v5` | [`hammer-v5/evidence/board-hil.json`](hammer-v5/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer-v5` | [`hammer-v5/evidence/soc-board-coexecution.json`](hammer-v5/evidence/soc-board-coexecution.json) | recorded status: `passed`; scope: recorded multi-profile/co-execution telemetry; interpret with the associated image, workload and output bindings |
| `hammer_v1` | [`hammer_v1/evidence/verification-receipts.json`](hammer_v1/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v1` | [`hammer_v1/evidence/rtl-timing-lint.json`](hammer_v1/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer_v1` | [`hammer_v1/evidence/quartus-sta.json`](hammer_v1/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `101.27`; setup slack ns: `0.125`; hold slack ns: `0.043` |
| `hammer_v1` | [`hammer_v1/evidence/ppa-resource-summary.json`](hammer_v1/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v1` | [`hammer_v1/evidence/board-hil.json`](hammer_v1/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer_v2` | [`hammer_v2/evidence/verification-receipts.json`](hammer_v2/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v2` | [`hammer_v2/evidence/rtl-timing-lint.json`](hammer_v2/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer_v2` | [`hammer_v2/evidence/quartus-sta.json`](hammer_v2/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `101.15`; setup slack ns: `0.114`; hold slack ns: `0.038` |
| `hammer_v2` | [`hammer_v2/evidence/ppa-resource-summary.json`](hammer_v2/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v2` | [`hammer_v2/evidence/board-hil.json`](hammer_v2/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer_v3` | [`hammer_v3/evidence/verification-receipts.json`](hammer_v3/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v3` | [`hammer_v3/evidence/rtl-timing-lint.json`](hammer_v3/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer_v3` | [`hammer_v3/evidence/quartus-sta.json`](hammer_v3/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `102.97`; setup slack ns: `0.288`; hold slack ns: `0.038` |
| `hammer_v3` | [`hammer_v3/evidence/ppa-resource-summary.json`](hammer_v3/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v3` | [`hammer_v3/evidence/board-hil.json`](hammer_v3/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer_v4` | [`hammer_v4/evidence/verification-receipts.json`](hammer_v4/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v4` | [`hammer_v4/evidence/rtl-timing-lint.json`](hammer_v4/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer_v4` | [`hammer_v4/evidence/quartus-sta.json`](hammer_v4/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `102.86`; setup slack ns: `0.278`; hold slack ns: `0.039` |
| `hammer_v4` | [`hammer_v4/evidence/ppa-resource-summary.json`](hammer_v4/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v4` | [`hammer_v4/evidence/board-hil.json`](hammer_v4/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer_v5` | [`hammer_v5/evidence/verification-receipts.json`](hammer_v5/evidence/verification-receipts.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v5` | [`hammer_v5/evidence/rtl-timing-lint.json`](hammer_v5/evidence/rtl-timing-lint.json) | recorded status: `passed` |
| `hammer_v5` | [`hammer_v5/evidence/quartus-sta.json`](hammer_v5/evidence/quartus-sta.json) | recorded status: `passed`; Fmax MHz: `112.66` |
| `hammer_v5` | [`hammer_v5/evidence/ppa-resource-summary.json`](hammer_v5/evidence/ppa-resource-summary.json) | Recorded artifact; inspect its applicability, source binding and scope. |
| `hammer_v5` | [`hammer_v5/evidence/board-hil.json`](hammer_v5/evidence/board-hil.json) | recorded status: `passed`; scope: BAR0/reg57 bridge-connectivity probe only; not per-chip workload execution |
| `hammer_v5` | [`hammer_v5/evidence/soc-board-coexecution.json`](hammer_v5/evidence/soc-board-coexecution.json) | recorded status: `passed`; scope: recorded multi-profile/co-execution telemetry; interpret with the associated image, workload and output bindings |

## File-management policy / 文件管理约定

- Keep RTL, constraints, tests and result originals in their existing locations. This documentation refresh does not move or delete them.
- Hyphenated, underscored and `chips/` directories are separate existing trees, not interchangeable aliases. The index lists all of them without declaring one authoritative.
- Preserve dated reports as publications. Update the README and this guide when the public source/evidence changes; do not silently rewrite an old result.
- Keep chip artifacts separate from the private Vulcan implementation. Public reproducibility instructions must not require private framework code or internal operation traces.

保留现有源码、约束、测试和原始证据路径；连字符、下划线和 `chips/` 多份目录不自动视为等价。历史报告保留其发表时范围，公开复现不得依赖私有框架实现。
