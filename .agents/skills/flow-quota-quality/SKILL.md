---
name: flow-quota-quality
description: 在 Flow Quota 仓库做质量审查、验证 Swift 或发布脚本变更、排查门禁失败和对比覆盖率。仅用于本仓库。
---

先读根目录 AGENTS.md 和 docs/quality.md。从项目根目录执行脚本，先核对 git status，保留已有改动。

- 日常检查用 scripts/quality.py quick。应用层改动用 scripts/quality.py incremental。涉及计量、存储、平台、采样、脚本或跨模块时用 scripts/quality.py full。
- 审查已提交改动时追加 --base 和评审起点提交。确认报告的 changed_files 与评审范围一致。归档没有 Git 基线时单独标明增量覆盖不可用。
- 发布前只运行 scripts/quality.py release。需要打包、签名发布、推送、安装或切换服务时，按用户实际授权另行处理。
- 核对 .artifacts/quality 下对应模式的 JSON 与失败日志。追溯首个失败条件，给出文件、复现步骤、影响范围、验证与未测边界。复杂度和重复提示需人工核实。
- 使用临时库和合成样本。严禁在热点或高成本网络实验。不要主动调用实机采集、安装或修复服务脚本。
