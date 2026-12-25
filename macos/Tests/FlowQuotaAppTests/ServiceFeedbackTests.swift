import Foundation
import FlowQuotaCore
import Testing
import UserNotifications
@testable import FlowQuotaApp

@MainActor @Test func feedbackKeepsFullErrorsAndDoesNotHideThemBehindSuccess() {
    let state = AppState(client: FakeAgentClient(), scheduler: FakeReminderScheduler())
    let error = String(repeating: "完整错误原因：保存未确认。", count: 80)
    state.reportNotice("此前操作已完成。")
    state.reportError(error)
    let presentation = ServiceFeedbackPresentation(state: state)
    #expect(presentation.hasError)
    #expect(presentation.title == "操作失败")
    #expect(presentation.entries.first?.detail == error)
    #expect(presentation.detail.contains("此前操作已完成"))
    state.clearMessages()
    let cleared = ServiceFeedbackPresentation(state: state)
    #expect(cleared.entries.isEmpty)
    #expect(cleared.title == "状态与操作反馈")
}

@MainActor @Test func allServiceOperationsUseTheSameCompactFeedback() async {
    let state = AppState(client: FakeAgentClient(), scheduler: FakeReminderScheduler())
    for name in ["正在保存规则", "正在启用本地服务", "正在更新热点标记", "正在修复开发服务", "正在停止采集"] {
        state.perform(name) { state in state.reportNotice("服务已确认。") }
        #expect(ServiceFeedbackPresentation(state: state).working)
        #expect(ServiceFeedbackPresentation(state: state).title == name)
        await finishOperation(state)
        #expect(ServiceFeedbackPresentation(state: state).detail.contains("服务已确认"))
    }
}

@MainActor @Test func notificationRequestOfferDoesNotDependOnTransientReadingState() {
    #expect(NotificationPermission.offersRequest(for: .notDetermined))
    #expect(NotificationPermission.offersRequest(for: .provisional))
    #expect(!NotificationPermission.offersRequest(for: .authorized))
    #expect(!NotificationPermission.offersRequest(for: .denied))
    #expect(!NotificationPermission.offersRequest(for: nil))
}

@MainActor @Test func categoryPrefixedTrafficAlertNoticeUsesSavedAlertTitle() {
    let state = AppState(client: FakeAgentClient(), scheduler: FakeReminderScheduler())
    state.reportNotice("手机热点流量预警配置已持久化；短时窗口重新积累。")
    let presentation = ServiceFeedbackPresentation(state: state)
    #expect(presentation.title == "预警已保存")
    #expect(!presentation.hasError)
}

@MainActor @Test func disconnectedConnectionAndNotificationErrorsStayVisibleInFeedback() async {
    let client = FakeAgentClient()
    client.fetchFails = true
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()
    #expect(!state.connected)
    #expect(!state.hasDismissibleFeedback)
    let presentation = ServiceFeedbackPresentation(state: state)
    #expect(presentation.hasError)
    #expect(presentation.title == "服务连接异常")
    #expect(presentation.detail.contains("test connection failure"))
}

@MainActor @Test func staleAgentStartupErrorClearsOnlyAfterFreshCollectingSnapshot() async {
    let client = FakeAgentClient(monitoring: .paused, sampledAt: Date())
    client.enableFails = true
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    state.enableAgent()
    await finishOperation(state)
    #expect(state.errorMessage?.contains("正在启用本地服务失败") == true)
    #expect(state.hasDismissibleFeedback)

    // Paused, failed, or expired snapshots must keep the startup failure visible.
    await state.refresh()
    #expect(state.errorMessage != nil)
    client.state = AgentSnapshot(generatedAt: Date().addingTimeInterval(-30), network: .hotspot,
                                 readiness: .notInstalled, applications: [], message: "Expired",
                                 monitoring: .collecting, sampledAt: Date())
    await state.refresh()
    #expect(state.errorMessage != nil)

    // A current snapshot confirming active collection clears the stale startup failure.
    client.state = AgentSnapshot(generatedAt: Date(), network: .hotspot, readiness: .notInstalled,
                                 applications: [], message: "Collecting", monitoring: .collecting,
                                 sampledAt: Date())
    await state.refresh()
    #expect(state.errorMessage == nil)
    #expect(!ServiceFeedbackPresentation(state: state).hasError)
}

@MainActor @Test func nonStartupErrorsDoNotAutoClearWhenPollingSucceeds() async {
    let client = FakeAgentClient(monitoring: .collecting, sampledAt: Date())
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    state.reportError("保存规则失败：测试错误")
    await state.refresh()
    #expect(state.errorMessage == "保存规则失败：测试错误")
    #expect(state.hasDismissibleFeedback)
    state.clearMessages()
    #expect(state.errorMessage == nil)
    #expect(!state.hasDismissibleFeedback)
}
