# 实时联网进程（原按需连接线索，2026-12-04 更新）

## 范围与生命周期

用户授权在应用用量主界面、流量诊断及未识别项直接打开「实时联网进程」面板，查看当前连接的进程、原始连接标识、远端 IP／端口及 Clash 提供的域名。打开面板时自动读取一次当前 `nettop` 与 Clash 活跃连接，并允许用户主动开启仅限本窗口打开期间的 2 秒实时刷新（突出显示正在产生新增流量的活跃进程/域名）；不执行 DNS、探测、下载、上传或配置写入。关闭面板、暂停采集、服务重启、切网、类别变化或跨日后立即停止刷新并清空内存，页面关闭会取消在途请求。采集暂停时不启动诊断子进程。

`nettop` 连接解析跳过空闲监听套接字（`bytes_in,bytes_out` 为空），并解析 `<->` 远端 IPv4／IPv6 端点作为直连进程目标显示；Clash 代理通过本机 Unix Socket 只读 `GET /connections` 获取应用路径与域名／IP（已改用 `poll(2)` 控制读写总时限）。

数据仅在本次请求及打开的明细窗口内存中存在，不写 SQLite、日志、偏好或通知。服务不缓存连接快照；没有 schema 变更。2026-11-11用户另行批准后台采样的目标域名／IP及分钟聚合只留存本机当天，见任务008；本按需连接快照仍不落库。正常快照／历史分页不携带连接信息。接口账本、进程账本、Clash 来源聚合与阈值语义不变。当前连接不能解释历史未识别余量，连接累计值不是今日用量，nettop 与 Clash 两套观测可能重叠，不合计为接口流量。

## 应用与目标分组（2026-11-14）

每个采样来源独立显示。默认列表按应用路径身份合并多进程、多连接，展开应用先查看按有效域名／IP归组的目标，再展开查看原始连接。名称相同但路径不同的应用不合并；沿用平台最外层应用包归并规则，不把进程名当作应用身份。来源只有目标时显示目标并注明“应用未确认”；只有进程证据或目标冲突的记录默认收进“系统与未确认来源”，展开后保留进程名、PID、路径及全部原始字段，不按名称猜测用途。

`LiveConnectionEvidence` 复用现有 `ProcessIdentityResolver` 与 `MihomoDestinationResolver`，不引入网站品牌表或进程用途映射。nettop 的原始连接文本仍不按未经验证的格式解析目标；Clash 的结构化地址及域名沿用已有校验，矛盾的 host/sniffHost 保留原始值供排查，不选择其中一个强行归组。应用路径仅作为平台证据，不代表经过签名验证的逐字节归属。VPN／代理来源细节仍仅支持已接入的 Clash Verge 本地 Clash／Mihomo API。

每组标明“已返回连接合计”及返回连接条数，仅相加该来源本次已返回记录，上传／下载分别检查整数溢出，溢出显示“合计超出范围”且不删除原始记录。容量仍为每来源 128 条，截断提示明确说明分组合计不完整；两来源不相加，不改接口总量、原始账本或未识别量。系统记录仅收起展示，不因没有应用界面而丢弃其对外用量。分组只在成功读取后计算一次；刷新、关闭或状态失效会清空分组与原始快照，展开状态不保存。

交互复用现有 `FlowQuotaRowButtonStyle` 和 SwiftUI `Button`，整行空白可展开／收起，保留禁用与无障碍描述。适用范围仍为 Swift 6、macOS 14 及以上；以当前 Xcode 的 Swift 6.4.2 / macOS SDK 27.2 编译验证。使用已有 SwiftUI 组件与平台解析规则，无新增系统权限、依赖、后台采样或数据库实体。

## 窗口承载与关闭顺序（2026-11-11 修复）

连接明细的 `sheet` 仅由常驻的 `PreferencesWindowView` 根视图呈现，`PreferencesNavigation` 管理显示标记。计量详情和未识别行通过共享环境动作请求打开，不在来源行或临时菜单栏面板上附加模态 `sheet`。从菜单进入时，先关闭来源说明和状态项概览，再通过现有 `PreferencesWindowController.showLiveConnections()` 打开计量详情及连接明细，不新增独立窗口或第二套导航。

原实现可按“概览 → 其他未识别 → 连接明细 → 点外部关闭 → 重开概览”重现类别按钮无响应：临时宿主被收起后，嵌套模态呈现仍阻塞交互。修复后，点外部不会撤掉连接明细的常驻宿主，用户可用“完成”关闭。`完成`先清空并取消；根 `sheet` 的关闭回调和显示状态变化也执行相同的幂等清理；关闭偏好窗口或切换导航会重置显示标记，防止下一次进入残留。关闭概览仍按原行为收起，不影响后台采集或轮询。

官方依据：Apple SwiftUI `sheet(isPresented:onDismiss:content:)` 由 Boolean binding 控制模态呈现；AppKit `NSWindow.beginSheet(_:completionHandler:)` 明确 sheet 存续期间会禁止多数发往宿主窗口的事件，`attachedSheet` 用于验证实际承载窗口。这里的具体复现与修复结论来自本机原生视图测试，非仅据文档推断：

- https://developer.apple.com/documentation/swiftui/view/sheet(ispresented:ondismiss:content:)
- https://developer.apple.com/documentation/appkit/nswindow/beginsheet(_:completionhandler:)
- https://developer.apple.com/documentation/appkit/nswindow/attachedsheet

## 数据与容量

受现有双向身份校验保护的 XPC 增加 `liveConnections(id)` 与 `cancelLiveConnections(id)`，取消只匹配自己的 UUID。服务同一时刻只接受一个连接查询，相邻读取的启动时间至少间隔两秒。查询开始／完成都校验采集代次、网络代次、当前类别及本地日期；变化则丢弃结果。两个来源独立读取，失败保留各自错误，不掩盖另一个来源的结果；重复请求、权限、退出状态、超时、输出格式及容量错误直接可见。

每来源最多返回 128 条，按观测用量降序；截断明确可见。字符串各有 UTF-8 长度与控制字符限制；nettop 原始输出最多 512 KiB，最多解析 4096 行。现有 IPC 1 MiB 限制不放宽。行 ID 仅为本次响应的序号，不保存原始连接 ID。名称与路径只作标识，不能确认代码签名或共享服务的原请求方。

## 官方依据与实现边界

- Apple 随系统提供的 `/usr/share/man/man1/nettop.1` 和 `nettop -h`：`-P` 省略连接详情，`-L 1` 只输出一个 CSV 样本，`-n` 不做名称解析，`-x` 使用数值字节，`-J bytes_in,bytes_out` 固定列。诊断单独运行不带 `-P` 的命令，使用独立 I/O 线程和 PTY，三秒截止，取消后终止并回收子进程；不改现有持续进程采样。CSV 必须匹配表头，连接标识原样展示，只接受有明确进程父行的连接记录；无法解析时报告错误，不猜测归属。不按未验证的字符串格式硬拆 nettop 的目标 IP；其原始连接标识可包含本地／远端地址，实际平台格式仍须后续验收。
- Mihomo v1.19.33 官方 `constant/metadata.go`、`tunnel/statistic/tracker.go` 和 `hub/route/connections.go`：通过已有 Clash Verge 本地 Unix Socket 只读 `GET /connections`，保留 process、processPath、host、sniffHost、destinationIP、destinationPort、network 与连接 upload/download。没有域名时显示目标地址，未知字段直接留空，非空但矛盾的 host/sniffHost 分开展示，不翻译为网站品牌。读取设定总截止时间并响应取消。
- VPN／代理内部来源目前仅接入 Clash／Mihomo，实际为 Clash Verge；其他 VPN／代理及未接入 Mihomo 客户端不会自动获得同类明细。nettop 仅提供自身可观测连接，不承诺识别其他 VPN 内部来源。

## 未识别原因

来源核对增加可选派生诊断：出现接口未归属余量的分钟数、方向超限而整分钟放弃归属的分钟数、只有进程证据没有接口父项的分钟数。与现有 Clash 核对说明一起展示，不将这些不同计数相加或伪称未知应用用量。旧响应缺失诊断时显示原因尚无细分，不回填历史连接。

## 验证边界

只使用离线输出、模拟读取器、临时数据库和原生视图测试，覆盖畸形输出、缺失字段、IPv6 原始标识、计数溢出、容量、单源失败、取消、暂停／切网后丢弃及 IPC 大小。不得运行真实流量对照或生成热点流量。nettop 连接 CSV 的目标系统兼容性、真实进程可见性与长期性能没有实机验收，不将离线样例冒充真实捕获。

取消请求同时保留最多 16 个、十秒有效的 UUID 取消标记，以覆盖取消先于读取请求到达的 XPC 竞态；不含连接内容。连接文本最大 256 bytes、路径 512 bytes、域名各 253 bytes，并验证整个回复仍小于现有 1 MiB 上限。普通服务快照仅新增可选网络代次，用于已打开窗口在同类别切网后清空旧线索。

### 本轮验证结果

- `./scripts/test-macos.sh` 全部通过，结果在 `.artifacts/live-connection-tests.log`；包括核心核对、平台解析、服务生命周期和应用呈现测试。
- `./scripts/test-macos.sh --filter LiveConnectionRuntimeTests` 四项通过，补充验证取消先于读取到达时两个平台读取器均不会启动，结果在 `.artifacts/live-connection-cancellation-tests.log`。
- 原生 SwiftUI 明细以模拟进程、文档专用 IP 与测试域名渲染，检查浅色／深色布局、文本及可见截断提示；这些图片不是本机真实连接记录。
- `git diff --check` 通过；未安装开发包或发布新版本，未启动真实连接诊断采样。

### 嵌套弹窗回归结果（2026-11-11）

修复前真实 SwiftUI 概览／未识别小弹窗／连接明细的本地鼠标事件回归失败：重新打开概览后类别无法切换（`.artifacts/status-panel-nested-sheet-before.log`）。修复后 `./scripts/test-macos.sh --no-parallel --filter 'StatusItemControllerTests|LiveConnectionsPresentationTests|ControlHitAreaTests|preferencesWindowIsMovableResizableAndReusedAfterClosing'` 共 21 项测试通过（含参数化用例；`.artifacts/status-panel-sheet-fix-tests.log`）。覆盖点外部、点击完成、关闭偏好窗口三条退出路径，再次操作概览分类／设置；检查 sheet 实际附在偏好窗口，关闭时取消假服务读取，重开不自动读取，且没有停止采集。全部使用模拟数据和假服务，没有真实连接查询或流量实验。

`./scripts/build-macos.sh --debug` 构建及 ad-hoc 严格签名检查通过（`.artifacts/status-panel-sheet-fix-build.log`），只生成本地开发包，未安装替换运行中的版本或发布。连接数据格式和进程可见性等原有实机验收边界继续保留。

### 分组展示验证（2026-11-14）

`./scripts/test-macos.sh --no-parallel --filter 'LiveConnectionGroupingTests|LiveConnectionsPresentationTests|LiveConnectionsNavigationTests|LiveConnectionParserTests|connectionDisclosureRespondsAcrossBlankRowAndHonorsDisabled'` 通过：平台解析 5 项、应用侧 12 项（参数化覆盖浅／深色及 560／700 点窗口宽度、整行空白点击和禁用状态，以及原有菜单栏嵌套呈现回归）。覆盖同名不同路径不合并、多进程归组、目标规范化与冲突、完整原始证据保留、截断不补量、合计溢出及关闭后清空。日志为 `.artifacts/live-connection-grouping-tests.log`。

`./scripts/build-macos.sh --debug` 构建与 ad-hoc 严格签名检查通过，日志为 `.artifacts/live-connection-grouping-build.log`。浅／深色、窄／常规宽度截图为 `.artifacts/live-connections-{light,dark}-{560,700}.png`，均使用模拟数据。当前改动未安装替换 `/Applications/Flow Quota.app`，未发布，未执行真实连接或热点流量实验；原有目标系统格式／进程可见性验收边界继续保留。

### 本机安装替换（2026-11-14）

用户授权替换后，先通过安装版 `--verify-agent-service` 确认原状态 collecting，再用 `--verify-agent-paused` 确认暂停。关闭已暂停的界面，以系统文档化 `launchctl bootout` 移除本用户 LaunchAgent，确认服务、Agent 与 nettop 均不存在后，运行既有 `scripts/install-macos-dev-paused.sh` 整包替换。

首次重注册后 XPC 超时，系统日志记录 `OS_REASON_CODESIGNING / Launch Constraint Violation`。定向注销已知的主工作区、single-repo-release 工作区两架构开发副本及本次临时旧应用的 LaunchServices 记录，重新登记安装版，再经 `open -n -W -a` 执行原有 `--repair-agent-paused`，确认 serviceStatus=1、monitoring=paused、pausedCheck=true；未放宽签名或 XPC 身份要求。这些动作组合执行，不将任一副本判为唯一原因。

恢复原有 launchd 环境后，按安装前开启意图通过既有 `--repair-agent-service` 恢复 collecting 并自检通过，两类别可读，应用数量仍为 131、提醒配置版本仍为 17。安装版主程序、Agent、Info.plist 摘要与已构建开发包相同，严格签名验证通过；删除仅用于本次失败恢复的旧应用，重新打开安装版偏好窗口，原生 AX 确认“流量采集”开关为 on。未复制数据库或生成网络验证流量，安装间断不补量；未做数据库逐行或计费精度验收。

证据：`.artifacts/local-replacement-{before,paused,repair,restored}.json`、`.artifacts/local-replacement-install.log`。最终安装路径 `/Applications/Flow Quota.app`；临时 `FLOW_QUOTA_VERIFY_PAUSED` 已还原，本次临时旧包已删除。
