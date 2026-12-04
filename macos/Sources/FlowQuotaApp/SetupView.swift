import SwiftUI

struct SetupView: View {
    let state: AppState
    let continueToOverview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("快速上手", systemImage: "personalhotspot").font(.title2.bold())
            Text("帮你看清电脑连手机热点时是哪些应用在耗流量，并在超额前及时提醒。所有统计只保存在本机，不上传任何数据。")
                .font(.body)
                .foregroundStyle(.secondary)
            step("1", title: "自动区分热点与常规网络", detail: "连接手机热点时会自动归入「手机热点」统计并开启预警；连普通 Wi‑Fi 时独立归入「常规网络」。若系统未识别出热点，可在菜单栏顶部点击网络状态一键手动标记。")
            step("2", title: "开启流量监控", detail: "确认下方监控开关已开启，即可实时统计本机总流量与各个应用的真实消耗（如使用 Clash Verge，也会自动拆分出经过代理的应用流量）。")
            MonitoringBanner(state: state)
            step("3", title: "开启提醒通知", detail: "允许本地通知后，当今日总流量、短时突发流量或单个应用达到你设置的阈值时，系统会立即弹窗提醒（本工具只提醒，不会强行断网）。")
            NotificationPermissionView(permission: state.notifications)
            step("4", title: "按需开启开机启动", detail: "可在「通用设置」中开启开机自动启动，方便随时查看热点流量。")
            Button("开始使用", systemImage: "arrow.right") { continueToOverview() }
                .settingsAction(prominent: true)
        }
    }

    private func step(_ number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number).font(.headline).frame(width: 24, height: 24)
                .background(.quaternary, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
