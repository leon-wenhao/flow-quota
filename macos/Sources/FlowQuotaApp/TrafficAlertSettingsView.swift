import FlowQuotaCore
import SwiftUI

struct TrafficAlertSettingsView: View {
    let state: AppState
    let category: TrafficCategory
    let policy: TrafficAlertPolicy
    @State private var draft: TrafficAlertDraft

    init(state: AppState, policy: TrafficAlertPolicy) {
        self.category = state.selectedTrafficCategory
        self.state = state
        self.policy = policy
        _draft = State(initialValue: TrafficAlertDraft(policy))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSection(title: "流量提醒阈值") {
                VStack(spacing: 10) {
                    AlertThresholdInput(title: "今日总流量上限", enabled: $draft.dailyEnabled, amount: $draft.dailyMB)
                    Divider()
                    AlertThresholdInput(title: "短时突发总流量", enabled: $draft.interfaceEnabled, amount: $draft.interfaceMB)
                    Divider()
                    AlertThresholdInput(title: "单个应用短时突发", enabled: $draft.applicationEnabled, amount: $draft.applicationMB)
                }
            }
            SettingsSection(title: "突发检测规则") {
                VStack(spacing: 10) {
                    FlowQuotaStepper(title: "检测时间窗口", suffix: "分钟", value: $draft.windowMinutes,
                        range: 1...15, layout: .inline)
                    Divider()
                    FlowQuotaStepper(title: "重复提醒冷却", suffix: "分钟", value: $draft.cooldownMinutes,
                        range: 1...1440, layout: .inline)
                }
            }
            if draft.policy == nil {
                Label("请输入大于 0 的有效数值。", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            }
            Button("保存预警", systemImage: "checkmark") {
                guard let policy = draft.policy else { return }
                state.saveTrafficAlertPolicy(policy, category: category, acknowledged: {})
            }
            .settingsAction(prominent: true)
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!state.canEditTrafficAlerts || draft.policy == nil)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .disabled(!state.canEditTrafficAlerts)
        .onChange(of: policy.version) { _, _ in draft = TrafficAlertDraft(policy) }
    }
}

/// Keeping the input mounted while disabled preserves both its draft and row height.
private struct AlertThresholdInput: View {
    let title: String
    @Binding var enabled: Bool
    @Binding var amount: String

    var body: some View {
        HStack(spacing: 14) {
            Text(title).font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                TextField("阈值", text: $amount)
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .accessibilityLabel("\(title)阈值（MB）")
                Text("MB").font(.caption).foregroundStyle(.secondary)
            }
            .flowQuotaControl()
            .frame(width: 136)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.42)
            Toggle(title, isOn: $enabled)
                .labelsHidden().toggleStyle(FlowQuotaToggleStyle()).fixedSize()
        }
        .frame(minHeight: FlowQuotaTheme.controlHeight)
    }
}
