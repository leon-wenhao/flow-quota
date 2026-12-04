# Clash 来源识别与完整用量拆分

更新：2026-11-11，Asia/Shanghai。适用当前 macOS 提醒版。只读连接信息，不修改 Clash/Mihomo 配置，不负责阻断。

## 兼容范围

**VPN／代理的应用、站点来源拆分及“Clash API 当天原始来源计数”目前仅支持 Clash／Mihomo，实际接入的是 Clash Verge 的本地接口。** 当前没有其他 VPN／代理的来源接口适配，也没有通用 VPN 自动发现能力；其他使用 Mihomo 的客户端也不会仅因使用相同内核而自动兼容。

使用其他 VPN 时，接口总量和普通进程用量仍按各自可观测范围统计；若能采样到 VPN 进程，可保留其进程用量，但不能据此拆出 VPN 内部各应用或站点，也不能保证覆盖所有 VPN／TUN 场景。支持其他客户端需另行接入其可用的来源统计接口并验证。此限制针对来源明细，不表示 Flow Quota 只能在开启 Clash 时使用。

## 产品语义

主列表将已确认内核用量拆分为已确认应用、实际目标域名／IP与 `其他未识别（Clash）`，全部保留父项字节，父项不再重复列出。目标／应用子项不进入每日额度编辑；内核整体提醒与原始记录在用量详情。

“（Clash）”表示经 Mihomo 处理，包含 DIRECT 规则，不等于必经代理节点。各来源以父项为边界按分钟核对，方向冲突时该分钟全量未识别。物理接口保持独立，普通应用不声称已剔除代理成为直连量。方案和边界见 `clash-usage-breakdown.md`、`traffic-accounting.md`。

## 官方依据和接入

本机已有只读验证确认运行 Mihomo v1.19.33。对应版本官方源码：

- [controller 连接路由](https://github.com/MetaCubeX/mihomo/blob/v1.19.33/hub/route/connections.go)：`GET /connections` 返回当前连接快照；其他删除路由不调用。
- [连接元数据](https://github.com/MetaCubeX/mihomo/blob/v1.19.33/constant/metadata.go)：JSON 字段 `host`、`sniffHost`、`process`、`processPath`。`RuleHost()` 在存在 sniffHost 时使用它。
- [连接计数与链路](https://github.com/MetaCubeX/mihomo/blob/v1.19.33/tunnel/statistic/tracker.go)：连接 ID、upload/download、metadata、chains。连接关闭会离开活动集合，不能据后续快照还原已丢失的来源增量。

本轮从官方 GitHub contents API 成功读取上述三个固定版本文件并核对字段；不依赖第三方文章。当前 Clash Verge 使用用户拥有的 Unix Socket：

```text
/var/run/clash-verge-service/users/<uid>/verge-mihomo.sock
```

生产客户端使用 macOS 公共 Unix domain socket API，校验 HTTP 状态、chunked framing、2 MiB 响应上限和 JSON 边界；不启动 curl、不读 controller secret。最多接受 512 条活动连接，ID 非空且唯一，字节非负。元数据是 API 提供的证据，不等同于签名认证应用身份。

## 分层与通用目标识别

- `MihomoSourceResolver`：优先使用完整可执行路径，复用外层app/helper归组；精确共享代理内核路径不作为调用者身份。无有效应用路径时使用实际域名／IP，进程basename不能成为身份。没有品牌名单、域名后缀表或网络探测，不根据名称猜用途。
- `MihomoDestinationResolver`：非空sniffHost优先，空时使用host，再空时使用destinationIP；拒绝URL、端口、控制字符和无效地址。不把无效主证据降级为另一个“确定目标”；两份同类型目标矛盾时保留未知。域名逐标签校验、小写并去一个末尾点，数值IP使用inet_pton/inet_ntop规范化。不同子域/IP不按品牌合并。
- `MihomoProxyAccumulator`：连续性、128来源容量和本次运行API诊断，每帧输出经过验证的连接增量。一个连接只能选应用或目标一个来源；目标更换后新建基线，已确认同一应用的不同目标归入该应用。来源键为application／target:domain／target:ip，目标不是额度身份。首次读取和间断累计不回填。
- `AgentMihomoSampling`：约两秒轮询，Store事务成功后推进累计器；失败重建基线并提示。世代与网络范围拒绝过期响应，接口／进程独立采集。
- `ClashMinutePersistence`：沿用schema v9当前日分类分钟汇总，source_id/name可保存用户已批准的当天目标标识；最多128来源／32768行，超容量批次回滚且可见，跨日／日期回退统一清理。仅本机目标聚合及当天预警冻结标签，不保存连接ID、端口序列、完整URL、DNS流水、原始规则或内容，不写目标日志／偏好。
- `ClashMinuteBreakdown`／`ClashUsageBreakdown`：上下行按分钟核对再合并，任一方向超父项时整分钟未知，不缩放、不借量，缺证据的旧数据不回填。
- `ApplicationUsageItem`：列表、菜单栏和图表共用结果，不重复加入内核父项；目标行注明“来源应用未确认”。旧site来源按既有ID和名称原样读取，预警不被新规则改写。

## 计量与去重边界

1. 首帧只建立基线；Mihomo 重启、计数回退、连接归属变化、切网、跨日、超过 8 秒间断、单调时钟不连续或 API 故障恢复都不补算未知流量。
2. 单条来源只累计同一连接 ID、同一归属、计数未回退的连续区间；两次 API 读取之间出生或关闭的连接可能漏掉部分字节。无法确认的差额不分配给某个目标或应用。
3. 当前日和网络类别隔离；未知网络不分配新增量。暂停和服务重启保留已提交的当天来源分钟，恢复首帧仍重建基线，不导入 session 累计。
4. 父项取 nettop；API 只提供可核对的来源。未捕获连接、不可识别连接与计量差异保留为其他未识别。不从来源反造接口总量，也不能由浏览器和代理相减得到直连量。
5. API 不写 daily_usage、不生成子项每日额度或独立预警。接口和内核预警保持原始阈值判断；新预警可保存冻结的来源子项，旧事件不回填。

## 验证方式

以模拟 JSON、可注入的路径／时钟、临时数据库和原生 SwiftUI 离屏渲染验证。覆盖任意域名、数值IP与恶意目标字段、路径身份、DIRECT 标签、关闭连接后保留累计、网络类别和跨日、采样间断、计数回退、暂停和世代取消、容量限制、列表排序、接口总量不变及不写现有日账本。截图明确标注模拟数据。

上一轮本机 API 只读验证不能替代真实业务端到端验收。本轮不生成下载、上传、测速或热点实验流量，不承诺所有 VPN/TUN/IPv6 场景，也不追补此前未观测字节。
