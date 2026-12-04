# 007 · 全仓审查整改执行计划

计划建立：2026-11-10。执行完成：2026-11-11。状态：已完成本轮代码整改与离线验收；平台实测单列。

## 目标与边界

修复本轮审查 F01–F13、连接读取边界 R01，收敛维护问题 M01–M05，并完成 U01–U08 的原生界面改进。沿用 Swift/SwiftUI、SQLite v9 和提醒版架构；不改变原始应用阈值身份、两类网络隔离、当日留存和单一接口计量语义。保留已有未提交功能及其测试。

只使用离线输入、临时数据库、原生模拟渲染及编译／签名检查；不产生实验性网络流量，不操作真实采集或数据库。本轮不安装、不发布、不推送。真实系统格式、权限可见范围、长期资源使用及跨版本安装仍单列平台验收。

## 执行顺序与验收

| 阶段 | 任务 | 完成标准 |
|---|---|---|
| A | F01/F02/F03、M01：日常来源统一入口；失败不回退原始进程量；断连／过期／跨日失效 | 接口100、进程1100的错误场景不展示1100；无接口父项不返回已核对的原始来源；前三项只用有效正用量 |
| A | F08：按分钟隔离无效数字和身份冲突 | 两分钟中一坏一好，坏分钟父项全部未识别，好分钟保留；不缩放或借量 |
| B | F04/F05：安全HTTP分块解析、Darwin socket信号处理 | 空长度、极大长度、截断均抛错；断开的Unix socket只返回错误，不终止进程 |
| B | F07：更新按已确认采集意图交接 | false保持false；nil、过期或矛盾状态拒绝交接；停止／注销失败不进入替换 |
| B | R01：连接子进程退出有界、取消可回收 | 可注入子进程测试验证超时、取消、关闭输出仍存活等路径；未确认退出不报成功 |
| C | F06：应用／预警读取错误与接口状态隔离 | 注入应用读取失败仍返回接口总量与分钟，错误直接可见，不伪装零 |
| C | F09：时间线有界紧凑传输 | 合法128来源×48桶及最坏字段长度不突破1MiB；不丢来源、不放宽上限 |
| C | F10：摘要读取避免每轮重建证据 | 同样256事件×128应用对比；常规读取只取紧凑字段，详情展开仍完整校验；缓存／投影有明确容量与失效 |
| D | F11/F13：更新导航、可执行文件名 | 新版入口直达关于；python3.13名称完整，身份不变 |
| D | F12/M04：固定提交构建、版本说明独立输入 | 两架构使用同一不可变源码；附件白名单／签名校验保留；未来说明无需修改校验器 |
| D | M02/M03/M05：状态类型、错误重试、历史刷新 | 健康／异常不依赖中文包含判断；暂停时失败可重试；展开历史合并实时摘要，不回填历史证据 |
| E | U01–U08：标题、紧凑设置、详情首屏、排行高度、稳定色、摘要提示、悬停、完整名称 | 原生浅／深色、最小窗口模拟渲染可读；开关三态／二态语义和完整点击区域保持，悬停不加描边 |
| F | 回归、两架构构建、文档与交付 | 全量Swift与Python测试、diff检查、构建／签名结果记录；未实测项明确，逐项更新本表状态 |

## 实施约束与设计选择

- F09 优先用来源字典＋整数桶引用减少重复字段，复用现有请求／查询模型；先验证编码上界，不引入无界服务端快照。
- F10 优先采用Store actor内最多256项的事件摘要缓存：事件证据不可变，ACK仅改变调度字段；首次读取完整校验，后续查询只读取元数据。新增／删除／跨日清理对应缓存，失败不缓存。避免本轮无必要schema迁移。
- 应用／接口／预警故障分别带类型与错误；旧字段只承担既有协议兼容，不能成为日常原始用量回退。
- 每阶段补充行为回归用例；纯布局不增加镜像实现的测试。重要官方依据、性能测量环境和剩余限制随结果记录。

## 进度

- [x] 核对AGENTS、工具链、工作区与另一窗口完成状态。
- [x] 建立本执行计划与逐项验收标准。
- [x] A 来源展示与分钟错误隔离。
- [x] B 传输、更新及子进程生命周期。
- [x] C 独立状态、IPC容量和摘要性能。
- [x] D 导航、身份、发布与维护收敛。
- [x] E 原生界面优化。
- [x] F 全量验证与交付记录。

## 验证结果

执行环境：Apple M5、macOS 27.2.1、Swift 6.4.2、SDK 27.2；包最低 macOS 14，Swift tools 6，Sparkle 2.10.1。源码基线为审查时的 `9d81733` 加另一窗口已有修改及本计划整改，尚未提交／安装／发布。

| 项目 | 结果 |
|---|---|
| Swift 全量 | 486 项通过：Store 94、Platform 134、Core 32、App 172、Agent 54；无编译警告 |
| Python 离线 | 69 项通过；发布打印来自测试替身，未访问平台发布接口 |
| arm64 / x86_64 | 两架构 release 优化构建、Sparkle 嵌入检查、严格 ad-hoc 签名与 Release app audit 均通过 |
| 原生界面 | 八页 × 浅／深两种外观在 820×620 pt 模拟渲染；另渲染单来源／18来源双外观；重点目检通用设置、计量详情及来源图表 |
| 时间线容量 | 128来源×48桶编码169,240 bytes；协议层256来源长字段样例编码4,636,440 bytes，完整往返，各分块含base64与协议字段仍小于1MiB |
| 预警摘要 | 256事件×128应用：首次校验约0.73–0.80秒，随后三次摘要读取合计约0.0036–0.0038秒；ACK时间实时读取，证据仍按需完整校验 |
| 元数据查询计划 | `traffic_alert_lookup`按day/category查找；ORDER BY使用临时B树，但事件总数硬上限256，不新增索引 |
| 工作区 | `git diff --check`通过；另一窗口已完成，保留其实时连接与名称展示修改 |

性能数字来自临时库和Debug测试，不能外推为真实采集CPU、内存或长期资源指标。长字段是协议压力样例，不表示允许Clash持久化超过每类128来源。

## 已执行变更与复核入口

| 对应项 | 实施结果 | 主要代码／回归入口 |
|---|---|---|
| F01/F02/M01 | 日常来源入口先确认连接、快照与当天接口；核对缺失／失败仅保留可确认接口未识别量，禁止原始进程回退；断连、过期、跨日不排名 | `ApplicationUsageItem.swift`、`SourceAvailabilityRegressionTests.swift`（App） |
| F03 | 无接口分钟不生成原始来源展示；单应用原始账本查询保持明确的规则／诊断用途 | `ClashSourcePresentation.swift`、`SourceAvailabilityRegressionTests.swift`（Store） |
| F04/F05 | 分块长度、剩余容量、CRLF受检；Darwin socket开启SO_NOSIGPIPE，断开返回错误 | `MihomoControllerClient.swift`、`TransportBoundaryRegressionTests.swift` |
| F06 | 应用／规则及预警读取错误带独立字段与可见诊断，不使接口总量、分钟消失；规则读取失败时有效核对来源以只读行展示，不伪造原始账本；独立预警配置仍可编辑；读取失败不显示0条／今天暂无 | `AgentSnapshot.swift`、`TrafficCategory.swift`、`ApplicationEvidenceRow.swift`、`SnapshotIsolationRegressionTests.swift` |
| F07 | 更新只保存新鲜、已确认的samplingEnabled；false保留，nil／过期／矛盾拒绝交接 | `UpdateHandoff.swift`、`UpdateHandoffTests.swift` |
| F08 | 负数、溢出、身份冲突、Clash子项冲突限于对应分钟；坏分钟完整父项未识别，好分钟保留 | `ReconciledTrafficBreakdown.swift`、`MinuteIsolationRegressionTests.swift` |
| F09 | 来源字典＋整数行；单个冻结编码、512KiB分块、32MiB总容量、30秒有效期；新查询替换、末块释放、后台清理过期缓存；大编码解码离开UI主线程 | `ApplicationTimelineCoding.swift`、`ApplicationTimelineChunk.swift`、`AgentTimelineTransfer.swift`、`TimelineTransferRegressionTests.swift`、`TimelineTransferLifecycleTests.swift` |
| F10 | Store actor最多256项已校验摘要；常规SELECT不加载applications_json，冷读校验后缓存，失败不缓存；ACK读取新时间；清理提交清缓存；详情不走摘要 | `TrafficAlertSummaries.swift`、`AlertSummaryRegressionTests.swift`；schema v9不变 |
| F11/F13 | 新版入口进入关于；可执行文件名保留python3.13等后缀，身份键不变 | `PanelView.swift`、`ProcessIdentityResolver.swift`、`ProcessIdentityResolverTests.swift` |
| F12/M04 | 两架构从记录提交的git archive构建；原工作区可继续编辑；锁定依赖解析；说明按版本独立输入，记录notesSHA256，白名单与签名验证保留 | `release-macos.sh`、`release_bundle.py`、`test_release_source_snapshot.py`、`test_release_bundle.py` |
| M02/M03 | 显式ServiceDiagnostic及capacityLimited替代中文字符串故障判断；异步异常只在同代状态确认后提交；移除失败缓存，暂停状态也会重试 | `ServiceDiagnostic.swift`、`AgentTrafficAlerts.swift`、`AgentRuntime.swift`、暂停读取恢复回归 |
| M05 | 查看全部时按ID合并最新摘要与ACK；跨日旧列表失效，不用当前应用用量填充历史证据 | `TrafficAlertHistoryView.swift` |
| R01 | 连接读取有可注入命令与超时；EOF、取消、TERM不退出均有限等待，必要时KILL并确认回收；清理失败直接可见 | `BoundedProcessExit.swift`、`NettopConnectionReader.swift`、终端EOF／取消／忽略TERM回归 |
| U01–U04 | 统一标题；通用设置合为紧凑分隔行；计量详情优先数据，正常说明折叠、异常直接展示；来源排行随行数收缩 | `SettingsView.swift`、`UsageDetailsView.swift`、`InterfaceUsageSummary.swift`、`UsageSourceBarChart.swift` |
| U05–U08 | 来源ID稳定色，不随排名换色；排行色点对应饼图，上传／下载图例独立；悬停超过8项提示剩余数量及完整入口；文字／整行悬停仅改变明暗，按钮使用轻微中性色，不加描边；完整名称与ID可查看；移除重复静态反馈 | `UsagePieChart.swift`、`UsageTimelineTooltip.swift`、`SettingsActionStyle.swift`、`RemediationRenderingTests.swift` |

所有新增源文件均小于300行。本轮未新增表、依赖、网络引擎或系统权限。另一个窗口的名称语义及按需实时连接功能保留；连接线索退出边界R01一并整改。

## 复跑与证据

在仓库根目录执行以下离线回归；构建使用已锁定的依赖与本机缓存，不做真实流量采集：

```sh
scripts/test-macos.sh --disable-automatic-resolution
/usr/bin/python3 -B -m unittest discover -s scripts/tests -v
scripts/build-macos.sh --release --arm64
scripts/build-macos.sh --release --x64
bash -n scripts/release-macos.sh scripts/build-macos.sh
git diff --check
```

本机忽略目录 `.artifacts/audit-remediation/` 保存完整测试／构建日志、20张模拟图和源码文件摘要清单。日志与图片不进入发布附件；回归代码、输入与命令在仓库内，后续可重新生成证据。

## 依据与未完成的平台实测

- Darwin SDK的`sys/socket.h`将SO_NOSIGPIPE定义为EPIPE时不产生SIGPIPE；Apple `send(2)`说明断开写入与SIGPIPE。实现核对了本机SDK头文件，离线socketpair验证返回错误；没有连接真实控制器。
- Foundation [Process](https://developer.apple.com/documentation/foundation/process)、[terminationHandler](https://developer.apple.com/documentation/foundation/process/terminationhandler)与DispatchSemaphore采用公开API，结合本机SDK编译和合成子进程验证；不再使用无界waitUntilExit完成本次按需读取。
- SQLite [查询计划](https://www.sqlite.org/eqp.html)与既有单一写入actor设计支持摘要缓存边界；应用证据不可变，缓存不持久化，不增加留存。说明见`docs/database-design.md`。
- Git [archive](https://git-scm.com/docs/git-archive)导出明确提交；离线脚本集成测试在第一架构后修改原工作区，验证第二架构仍读取原提交输入。
- 真实nettop连接CSV兼容性、系统进程可见范围、Intel真机运行、长期采集CPU／内存、真实跨版本安装交接、Developer ID／公证及各国内网络更新可达性，仍需相应平台条件下单独验收。
- 本轮没有安装替换、提交、推送、构建DMG或发布，也没有实验性热点／下载／上传／测速流量。编译、模拟渲染、测试签名不代表真实采集误差或发布验收完成。

## 2026-11-11 悬停样式纠正

用户截图指出菜单栏说明与“操作已完成”悬停时整片变蓝。原因是通用交互修饰器在扩展后的点击区域覆盖强调色，与文字入口的视觉层级不符。已移除该通用蓝色覆盖：文字、状态、整行及未选中分段选项只改变明暗；有独立底面的普通／图标按钮使用4%中性色悬停。整行按压改为明暗反馈；选中态、错误颜色、完整点击区域和禁用语义保留。核验使用既有点击区域／禁用测试、操作反馈测试和原生模拟渲染，不启动采集或更新。

验证：`scripts/test-macos.sh --disable-automatic-resolution --filter 'ControlHitAreaTests|ServiceFeedbackTests|RemediationRenderingTests'` 编译及8项测试通过（参数化点击测试覆盖16种组合），生成20张既有页面／图表模拟渲染。该渲染未合成鼠标悬停，不作为实际鼠标悬停截图验收。`git diff --check`通过。日志保存在本机忽略目录 `.artifacts/audit-remediation/hover-correction-tests.log`；本次未安装或启动真实采集。
