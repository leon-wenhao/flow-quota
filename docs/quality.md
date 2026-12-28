# Flow Quota 工程质量检查

从仓库根执行。现有 SwiftPM、Python、构建和签名脚本共用这些检查。没有新增应用运行依赖，不安装后台任务，不碰已安装应用或用户流量库。

| 命令 | 适用范围 | 失败处理 |
| --- | --- | --- |
| `./scripts/quality.py quick` | Swift 语法、生产代码强制解包与强制 try、模块导入、脚本语法、凭据特征、锁文件、签名开关、版本与测试向量 | 阻断新增风险。超过 300 行提示复核职责 |
| `./scripts/quality.py incremental` | 先做快检和 Python 回归。仅应用层改动时跑应用测试和关键业务用例。其他改动、无差异或无法判定范围时跑全部 Swift 测试与覆盖率 | 任一失败、无测试、缺关键用例均阻断。应用子集不计算全量覆盖率 |
| `./scripts/quality.py full` | 快检、全部 Python 与 Swift 测试、模块和变更行覆盖率、三次合成负载、技术债候选 | 测试、覆盖率门禁或测量缺失阻断。耗时异常提示同机复测 |
| `./scripts/quality.py release` | 完整检查并校验发布说明存在。正式打包入口在冻结提交上调用 | 失败停止本次打包。检查命令本身不签署更新、不安装、不上传 |

默认比较 HEAD 与工作区，含未跟踪且未忽略的文件。评审分支用 `./scripts/quality.py full --base "$(git merge-base HEAD origin/main)"`。先确认本地引用对应评审起点。模块报告只统计 macos/Sources 下 LLVM 可执行行，同一文件及行号只计一次。完整快照无 Git 元数据时 patch 为 null。没有可执行变更行时百分比为 null。两者都不代表覆盖率达到 100%。

## 使用和停用

- 本机使用完整 Xcode 27.3、Swift 和 swift-format 6.4.4、SDK 27.3、系统 Python 3.9.6、Git 2.54、macOS 27.3 arm64。应用目标 macOS 14，Swift tools 6.0。通过进程内 DEVELOPER_DIR 和 SDKROOT 选择工具链。其他机器可显式设置 DEVELOPER_DIR 后先跑 quick 和 full，无需修改 xcode-select。首次构建或缓存缺失可能需要获取锁定的 Sparkle。本地验证使用已有缓存，勿用热点试验。
- 新克隆用 `./scripts/quality_hooks.py install` 启用本仓库钩子，用 `git config --local --get core.hooksPath` 核对 .githooks。安装器遇到其他钩子会保留并提示手动合并。`./scripts/quality_hooks.py uninstall` 撤销本地设置。首次提交要包含质量入口及其依赖。旧提交无入口时会明确失败。
- 前台运行 `./scripts/quality_watch.py` 时，每 0.5 秒检查文件状态，连续保存静止约 1 秒后做一次快检。只提示，不阻止保存，不自动修复。用 Ctrl-C 停止。无开机任务。
- pre-commit 将暂存内容导出到临时目录运行 quick。pre-push 解析 Git 传入的每个本地对象，对去重后的实际提交运行 full，删除引用不测试。每个副本使用独立编译目录，仅复制依赖缓存。双端推送可能触发两次检查，不能把本地检查当成远端保护。切勿在不信任的候选上执行脚本。
- GitHub Actions 配置在 .github/workflows/quality.yml，面向 main 的 PR、main 推送和手动触发，用 macos-26 运行 full，actions/checkout 固定到 [v6.0.2 对应提交](https://github.com/actions/checkout/commit/de0fac2e4500dabe0009e67214ff5f5447ce83dd)。只读仓库，不保留凭据，无部署步骤。工作流随源码同步后才可能执行。远端运行、分支必需检查与 Gitee 服务端约束待验证。调整或移除工作流需单独审查。Gitee 日常同步仍走 scripts/push_sources.py。
- 结果在 .artifacts/quality 下。各模式 JSON 记录耗时和状态，python.log、swift.log、coverage.info 和 workload-*.log 为最近相关运行的明细。runs.jsonl 用于按模式比较失败率、用时、覆盖率和负载中位数。钩子复制结果到 pre-commit 或 pre-push，发布脚本按提交保留结果。先核对命令退出码与本次 JSON，早期失败可能没有新日志。报告只在本机使用，不随安装包分发。清理时只移除该质量目录内生成的报告。没有额外工具包需要卸载。
- 项目 Skill 的唯一正文在 .agents/skills/flow-quota-quality/SKILL.md，CLAUDE.md 和 GEMINI.md 指向同一份规则。客户端未发现时直接运行上述命令。平台原生调用均须另行确认。

## 审查与回归标准

| 变更 | 必查内容 |
| --- | --- |
| 计量和来源 | 两类网络隔离、上传下载独立核对、父子项守恒、未知与零量区分、应用预警使用原始账本 |
| 服务与存储 | 跨日与日期回退、重启与暂停、迁移回滚、清理保留规则、通知去重和 IPC 边界 |
| UI 与更新 | 面板收起、实时线索清空、窗口生命周期、GitHub 超时与 Gitee 回退、取消、签名和暂停恢复 |
| 交付脚本 | 临时 Git 仓库及本地裸仓库、签名反例、不可变源码、双架构和附件白名单。正式流程另见 [发布说明](release-macos.md) |

开发者在评审中列出需求、影响模块、失败复现和未验证边界。审查者核对失败时数据是否保留、任务是否取消、用户能否看到异常。性能敏感路径附环境和前后测量。数据库结构变更仍先更新设计，检查迁移、查询计划与失败恢复。纯文档无需手动启动全量或实机实验。

### 本轮基线与证据

对照提交 `91b1b2f`。同机运行现有检查后再运行新入口。数字反映本次样本，不作其他系统的性能承诺。

| 指标 | 初始 | 本轮实测 |
| --- | ---: | ---: |
| Swift Testing / XCTest | 557 / 33 | 559 / 33 |
| Python | 69 | 75 |
| 生产代码强制解包 / 强制 try | 18 / 2 | 4 / 2 |
| LLVM 生产代码行覆盖率 | 10897 / 13675，79.69% | 10890 / 13674，79.64% |
| 本次变更可执行行 | 无差异 | 15 / 17，88.24% |
| 本地快检 / 独立干净推送快照 | 无统一入口 | 约 0.4 秒 / 58.5 秒 |

- 以 Core 95.47%、Store 96.78%、Platform 72.02%、Agent 71.17%、App 77.27% 为首轮参考，每模块暂留 2 个百分点的工具链和渲染波动空间。低于下限或变更有可执行行却零命中时阻断。两处未命中为开发服务自检的分类验证。没有为覆盖这两行启动服务。Platform 覆盖从 72.02% 到 71.72%，应继续关注。无图形会话时报告失败和待测项，不跳过界面测试。
- 三次单独运行取中位数。一次 release 预检中，临时 SQLite 每帧 32 项、24 帧共 30.00 毫秒，32 来源的 90 个有效滚动区间共 32.68 毫秒。测试命令 CPU 1.16 秒、峰值 RSS 73.06 MiB，包含工具链开销。耗时超过初测 30 / 31 毫秒的两倍时提示复测。无历史同负载数据，不声称加速。实际采样 CPU、内存、网络吞吐量未测。真实采集生命周期另有 scripts/check-sampler-lifecycle.py，须事先确认普通 Wi-Fi、非热点且 NWPath.isExpensive 为 false。
- 临时仓库连存三次引入非法导入，仅触发一次失败，修复后退出 0。暂存区有非法依赖、工作区已修好时提交退出 1。正确暂存提交退出 0，向本地裸仓库实际推送成功。另用失败的候选和成功的旧提交验证 pre-push 拒绝及放行，发布夹具验证退出 7 时不进入构建。未向公网推送。
- 首次套接字回归偶发未抛错，改为对本地 socketpair 显式 shutdown 对端，保留原抛错断言。并跑两套 UI 测试观察到轮询和关闭时序失败，单独复测应用及关键子集 223 项通过。非快速质量命令用本机临时文件锁串行执行，直接运行原始 Swift 测试脚本不受锁控制。
- 两架构 Release 应用在临时副本完成 ad-hoc 签名、codesign 严格检查及现有审计。未做 Intel 或最低系统实机、DMG 交互、跨版本替换、远端同步、正式签名或公证。

### 技术债、维护与回退

首次 GitHub Actions 检查使用 Xcode 26.6、Swift 6.3.3。运行器上的 `/usr/local/bin/python3.13` 是符号链接，版本后缀测试改用独立的合成路径。并发运行时，设置 0.3 秒的模拟超时用例耗时 6.84 秒，另有连接读取等待超时和两秒冷却已过的失败。GitHub Actions 显式传入 `--no-parallel` 隔离测试间的调度干扰，保留原有用例、时间断言和覆盖率要求，测试内部的并发操作不变。本机按该参数复核 667 项通过，生产行覆盖率 79.65%。

2026-12-28 在本机也复现了调度干扰。并行运行时，主线程轮询测试的等待上限为 3 秒，整个测试耗时 16.74 秒仍未观察到第二次读取。应用测试共报告 54 项断言问题，涉及退出回调、布局、轮询等。质量脚本统一显式使用 `--no-parallel`，避免多个测试争用主线程和窗口。用例内部并发、计时限制、检查范围及覆盖率基线保持不变。调整后同机完整检查通过 559 项 Swift Testing、33 项 XCTest 和 84 项 Python 测试，生产行覆盖率 79.65%。两次机器负载不同，不据此判断运行速度。如需对比并跑行为，可单独运行 `scripts/test-macos.sh --force-resolved-versions --enable-code-coverage`。

- swift-format 只阻断新增的 NeverForceUnwrap 和 NeverUseForceTry。历史 6 处按文件、规则、语句摘要及次数限制，见 scripts/quality_checks/lint-baseline.json。涉及固定网址、常量策略、非空发送缓冲区及旧迁移模板，修改相关代码时复验并移除已消除的条目。其他格式规则无批量改写。
- 本轮 196 个生产 Swift 文件中，AppUpdater、StatusItemController、ReconciledTrafficBreakdown 超过 300 行。分支提示优先复核 AgentRuntime、MihomoProxyAccumulator、DevelopmentServiceCheck。重复和单次引用仅作文本线索，尤其留意平台回调、动态入口和旧迁移，禁止据此删除代码。凭据扫描只覆盖常见私钥、令牌、带密码网址及私有产物，不替代历史审计或漏洞公告核查。
- 每次发布前维护者复跑反例、审查 [Sparkle 公告](https://github.com/sparkle-project/Sparkle/security/advisories)、核对签名、MIT 类许可文件与官方来源。本轮核对了锁定的 2.10.1、依赖提交和官方安全公告，以下两项需跟踪。每月按 runs.jsonl 复盘失败、误报及性能漂移，按季度在独立副本对照 Xcode、SDK、SwiftPM 和 CI 镜像。不自动升级。升级需复核 Package.swift、Package.resolved、二进制清单、许可证和版本相关代码，重跑本地及双架构验证。失败则放弃临时副本，恢复已审查的工具链和锁文件。保留用户修改，不生成流量备份，不回退已激活的发布版本。
- 跨项目可复用暂存快照、负例、测试报告和保存合并逻辑。Swift 模块约束、Sparkle 校验、覆盖率、负载样本和双平台发布步骤仅适用本仓库。

依据本机 Xcode 的 `xcrun swift test --help`、`xcrun swift-format lint --help`、`xcrun llvm-cov export --help`、Darwin `man 2 shutdown` 和 Git `man githooks` 做了命令及行为验证。维护时参照 [Git 钩子](https://git-scm.com/docs/githooks)、[SwiftPM](https://github.com/swiftlang/swift-package-manager)、[swift-format](https://github.com/swiftlang/swift-format)、[LLVM 覆盖率导出](https://llvm.org/docs/CommandGuide/llvm-cov.html#llvm-cov-export) 和 [Actions 语法](https://docs.github.com/actions/writing-workflows/workflow-syntax-for-github-actions)。


### Sparkle 风险跟踪

本次核对的两则公告均列出 2.10.2 为修复版本。当前锁定的 2.10.1 落在所列范围内。下列判断来自本仓库交付路径的静态对照，未做利用验证，也未更换运行依赖。

- [GHSA-rw5q-p75w-q253](https://github.com/sparkle-project/Sparkle/security/advisories/GHSA-rw5q-p75w-q253) 涉及增量更新。本仓库的 release_bundle.py 只列两架构完整 DMG，未生成增量包。若将来启用增量，必须先复查。
- [GHSA-hcv5-4ch5-x92m](https://github.com/sparkle-project/Sparkle/security/advisories/GHSA-hcv5-4ch5-x92m) 涉及启用安装器 XPC 的沙盒应用和交互式包安装。当前应用是 ad-hoc 直接签名，发布路径不含交互式 pkg，Info.plist 未设置 SUEnableInstallerLauncherService。未观察到该组合。SwiftPM 构建命令的 sandbox 参数不能用来判断应用沙盒。
- 下次发布前优先在独立副本评估修复版本，联合复验二进制白名单、嵌套签名、User-Agent、更新恢复、两架构安装和回退。版本命中须保留提示，不能凭这一检查宣称依赖问题已修复。
