# 来源名称与身份展示

更新：2026-11-10。取消过去为壁纸、共享下载服务等特定系统组件维护的中文名称与职责白名单，本文取代原白名单设计。流量总量及来源核对仍以 [流量总量与应用来源](traffic-accounting.md) 为准。

## 名称来自哪里

`ProcessIdentityResolver` 通过进程身份及实际可执行路径形成 `AppIdentity`。当前名称解析保持已有行为：外层 `.app` 使用自身 `CFBundleDisplayName`，缺失时使用 `CFBundleName`，再缺失时回退到文件名；独立可执行程序使用自身文件名。例如 `WallpaperAerialsExtension`、`WallpaperAgent`、`nsurlsessiond` 都沿用解析结果，不再翻译为组件职责。此变更没有扩展本地化名称或 `.appex` 元数据读取策略。

`SystemProcessClassification.displayName` 直接返回 `identity.name`，包括应用列表、菜单栏、图表、计量详情、规则页和预警记录的调用方。输入的 key/name 原样保留，不改变 PID 防复用、应用分组、账本、阈值、字节数或数据库结构。按身份附加的壁纸与共享下载专属类别已删除，普通应用与未确认进程保留通用说明。

名称只是组件自身提供的元数据或文件名，不能证明每条连接用途。非应用进程的详情统一提示组件职责、来源应用和连接用途未确认，可能包含共享服务代传流量；不能据此把 `nsurlsessiond` 的流量归给壁纸、浏览器或其他请求应用。实际已保存的原始名称不做历史重写。

## Clash 接入边界

Clash/Mihomo 来源拆分仍需要辨认当前已接入的 Clash Verge 内核父项。完整身份 `exec:/Library/Application Support/clash-verge-service/cores/verge-mihomo` 的匹配集中在 `ClashUsageBreakdown.isProxy`，不通过展示名称推断，不接受同名或相似路径。分类器只复用这个判定以保留共享代理说明，原始内核名称仍是 `verge-mihomo` 等平台解析值。此判定不是签名认证或连接用途证明。

VPN／代理来源明细目前仅支持已接入的 Clash／Mihomo，实际接入 Clash Verge 本地接口；其他 VPN／代理及未接入的其他 Mihomo 客户端不会自动出现同类来源明细，普通接口／进程采样不代表识别 VPN 内部来源。已有 Clash 来源拆分及其标签不因删除系统组件名称映射而改变。

## 为什么来源未知时仍能测到流量

接口计量独立读取选定的单一物理接口累计收发字节，使用连续两次有效读数的差值。实现入口为 `InterfaceSysctlReader`（`NET_RT_IFLIST2`）、`InterfaceTrafficMessages`（`ifi_ibytes`／`ifi_obytes`）和 `InterfaceTrafficAccumulator`。接口计数不需要进程名称；`nettop` 进程观测和 Clash API 是另行查询的来源证据。

来源按同一分钟分别核对上传和下载。可靠来源不足时保留差额；任一方向来源超过接口父项时该分钟整体保留为未识别。因而“其他未识别”是接口流量的归属状态，不是某个匿名进程的独立实测值。启动、重启、切网、跨日和采样间断重建基线，不追补未知区间。接口计量也不等于运营商账单。

## 验证与限制

使用 Swift tools 6.0／Swift 6 模式、macOS 14 下限，Sparkle 固定 2.10.1。复用现有平台 API，没有增加采样、权限请求、网络请求或数据库迁移。测试覆盖系统／任意进程原名与身份保留、同名进程不合并、分时名称一致性，以及 Clash 精确父项判定与来源拆分回归；相关应用视图和预警展示测试通过。真实流量归属、共享服务请求方及运营商计量误差仍未验收。
