import Foundation
import FlowQuotaCore
import Testing
import UserNotifications
@testable import FlowQuotaApp

func trafficEvent(kind: TrafficAlertKind = .interfaceBurst) throws -> TrafficAlertEvent {
    TrafficAlertEvent(day: try LocalDay.key(for: Date(), in: .current), kind: kind,
        sourceKey: kind == .applicationBurst ? "exec:/usr/libexec/nsurlsessiond" : "",
        sourceName: kind == .applicationBurst ? "nsurlsessiond" : "本机计量接口",
        observedBytes: 12_000_000_000, thresholdBytes: 200_000_000,
        windowSeconds: kind == .dailyInterface ? 0 : TrafficAlertPolicy.initial.windowSeconds,
        observedSeconds: kind == .dailyInterface ? 0 : 2, policyVersion: 1, occurredAt: Date())
}

@MainActor @Test func alertSchedulingACKRetryDoesNotScheduleTwice() async throws {
    let client = FakeAgentClient()
    let scheduler = FakeReminderScheduler()
    let queue = TrafficAlertDelivery(client: client, scheduler: scheduler)
    let event = try trafficEvent()
    client.acknowledgementFails = true
    await queue.deliver([event])
    #expect(scheduler.scheduledAlerts.map(\.id) == [event.id])
    #expect(client.alertAcknowledgements.isEmpty)
    #expect(queue.errorMessage?.contains("确认失败") == true)
    client.acknowledgementFails = false
    await queue.deliver([event])
    await queue.deliver([event])
    #expect(scheduler.scheduledAlerts.count == 1)
    #expect(client.alertAcknowledgements == [event.id])
}

@MainActor @Test func alertAuthorizationAndSchedulingFailureCannotAcknowledge() async throws {
    for denied in [true, false] {
        let client = FakeAgentClient()
        let scheduler = FakeReminderScheduler()
        scheduler.status = denied ? .denied : .authorized
        scheduler.fails = !denied
        let queue = TrafficAlertDelivery(client: client, scheduler: scheduler)
        await queue.deliver([try trafficEvent()])
        #expect(scheduler.scheduledAlerts.isEmpty)
        #expect(client.alertAcknowledgements.isEmpty)
        #expect(queue.errorMessage != nil)
    }
}

@MainActor @Test func pausingWhilePreparingAlertStopsScheduling() async throws {
    let client = FakeAgentClient()
    let scheduler = FakeReminderScheduler()
    scheduler.holdAuthorization = true
    let queue = TrafficAlertDelivery(client: client, scheduler: scheduler)
    var eligible = true
    let event = try trafficEvent()
    let task = Task { await queue.deliver([event], isEligible: { _ in eligible }) }
    while scheduler.authorizationGate == nil { await Task.yield() }
    eligible = false
    scheduler.authorizationGate?.resume()
    await task.value
    #expect(scheduler.scheduledAlerts.isEmpty)
    #expect(client.alertAcknowledgements.isEmpty)
}

@MainActor @Test func trafficAlertNotificationExplainsActualIntervalAndUnconfirmedSource() throws {
    let request = SystemReminderScheduler.request(for: try trafficEvent(kind: .applicationBurst))
    #expect(request.content.body.contains("连续观测 2 秒"))
    #expect(!request.content.body.contains("归因"))
    #expect(request.content.body.contains("12 GB"))
    #expect(!request.content.body.contains("已阻断"))
    let total = SystemReminderScheduler.request(for: try trafficEvent(kind: .dailyInterface))
    #expect(total.content.body.contains("今日累计"))
    #expect(total.content.body.contains("Mac 总流量"))
}

@Test func trafficAlertDraftRejectsInvalidEnabledInputAndSupportsAllOff() throws {
    var draft = TrafficAlertDraft(.initial)
    draft.dailyMB = "0"
    #expect(draft.policy == nil)
    draft.dailyEnabled = false; draft.interfaceEnabled = false; draft.applicationEnabled = false
    #expect(draft.policy?.dailyInterfaceBytes == nil)
    #expect(draft.policy?.applicationBurstBytes == nil)
    #expect(draft.policy?.version == 2)
    draft.interfaceEnabled = true; draft.interfaceMB = "0.000001"
    #expect(draft.policy?.interfaceBurstBytes == 1)
}

@Test func trafficAlertDraftUsesThreeMinuteDefaultAndPreservesSavedWindow() throws {
    #expect(TrafficAlertPolicy.initial.windowSeconds == 180)
    #expect(TrafficAlertDraft(.initial).windowMinutes == 3)
    let usingDefault = try TrafficAlertPolicy(dailyInterfaceBytes: nil, interfaceBurstBytes: nil,
        applicationBurstBytes: nil, version: 1)
    #expect(usingDefault.windowSeconds == 180)
    let saved = try TrafficAlertPolicy(dailyInterfaceBytes: nil, interfaceBurstBytes: 1_000_000,
        applicationBurstBytes: nil, windowSeconds: 300, version: 7)
    let draft = TrafficAlertDraft(saved)
    #expect(draft.windowMinutes == 5)
    #expect(draft.policy?.windowSeconds == 300)
    #expect(draft.policy?.version == 8)
}

@MainActor @Test func interfaceBurstNotificationPinpointsMergedAppBytesAndFallsBackCleanly() throws {
    let day = try LocalDay.key(for: Date(), in: .current)
    let now = Date()
    let chromeKey = "app:/Applications/Google Chrome.app"
    let wechatKey = "app:/Applications/WeChat.app"
    let clashKey = "exec:/Library/Application Support/clash-verge-service/cores/verge-mihomo"
    let applications = TrafficAlertApplications(items: [
        TrafficAlertApplication(identity: AppIdentity(key: chromeKey, name: "Google Chrome"),
            uploadedBytes: 6_000_000, downloadedBytes: 100_000_000),
        TrafficAlertApplication(identity: AppIdentity(key: clashKey, name: "verge-mihomo"),
            uploadedBytes: 0, downloadedBytes: 90_000_000,
            clashSources: [
                ClashUsageSource(id: "application:" + chromeKey, name: "Google Chrome（Clash）",
                    uploadedBytes: 0, downloadedBytes: 90_000_000)
            ]),
        TrafficAlertApplication(identity: AppIdentity(key: wechatKey, name: "微信"),
            uploadedBytes: 5_000_000, downloadedBytes: 10_000_000),
    ], observedAt: now)
    let event = TrafficAlertEvent(category: .metered, day: day, kind: .interfaceBurst,
        sourceName: "本机计量接口", observedBytes: 215_000_000, thresholdBytes: 200_000_000,
        windowSeconds: 180, observedSeconds: 42, policyVersion: 1, occurredAt: now,
        applications: applications)

    let request = SystemReminderScheduler.request(for: event)
    #expect(request.content.title.contains("流量激增"))
    #expect(request.content.title.contains("215 MB"))
    // Direct (106 MB) + Clash (90 MB) for Chrome are merged into 196 MB in the subtitle.
    #expect(request.content.subtitle.contains("Google Chrome"))
    #expect(request.content.subtitle.contains("196 MB"))
    #expect(request.content.body.contains("42 秒"))
    #expect(request.content.body.contains("微信 15 MB"))
    #expect(!request.content.body.contains("已阻断"))

    // Route metadata round-trips for notification tap navigation.
    let route = NotificationRoute.destination(userInfo: request.content.userInfo, identifier: request.identifier)
    #expect(route == .trafficAlert(category: .metered, alertID: event.id))

    // Summary-only fallback still puts the summary into subtitle instead of burying it.
    let summaryOnly = event.summaryOnly()
    let fallback = SystemReminderScheduler.request(for: summaryOnly)
    #expect(fallback.content.subtitle.contains("Google Chrome"))
}

@MainActor @Test func clashApplicationBurstNotificationHighlightsTopSubSourceAndEnrichesBeforeScheduling() async throws {
    let day = try LocalDay.key(for: Date(), in: .current)
    let now = Date()
    let clashKey = "exec:/Library/Application Support/clash-verge-service/cores/verge-mihomo"
    let apps = TrafficAlertApplications(items: [
        TrafficAlertApplication(identity: AppIdentity(key: clashKey, name: "verge-mihomo"),
            uploadedBytes: 10_000_000, downloadedBytes: 200_000_000,
            clashSources: [
                ClashUsageSource(id: "application:app:/Applications/Cursor.app", name: "Cursor（Clash）",
                    uploadedBytes: 10_000_000, downloadedBytes: 185_000_000),
                ClashUsageSource(id: "target:domain:github.com", name: "github.com（Clash）",
                    uploadedBytes: 0, downloadedBytes: 15_000_000),
            ])
    ], observedAt: now)
    let fullEvent = TrafficAlertEvent(category: .ordinary, day: day, kind: .applicationBurst,
        sourceKey: clashKey, sourceName: "verge-mihomo", observedBytes: 210_000_000,
        thresholdBytes: 200_000_000, windowSeconds: 180, observedSeconds: 30, policyVersion: 1,
        occurredAt: now, applications: apps)
    let summaryEvent = fullEvent.summaryOnly()

    let client = FakeAgentClient()
    client.alertDetailsByID[fullEvent.id] = fullEvent
    let scheduler = FakeReminderScheduler()
    let queue = TrafficAlertDelivery(client: client, scheduler: scheduler)
    await queue.deliver([summaryEvent])

    #expect(client.alertDetailsRequests == [fullEvent.id])
    #expect(scheduler.scheduledAlerts.count == 1)
    let delivered = try #require(scheduler.scheduledAlerts.first)
    #expect(delivered.applications != nil)
    let request = SystemReminderScheduler.request(for: delivered)
    #expect(request.content.title.contains("Clash 流量激增 210 MB"))
    #expect(request.content.subtitle.contains("Cursor（Clash）"))
    #expect(request.content.subtitle.contains("195 MB"))
    #expect(request.content.body.contains("github.com（Clash） 15 MB"))
    #expect(NotificationRoute.destination(userInfo: request.content.userInfo, identifier: request.identifier)
            == .trafficAlert(category: .ordinary, alertID: fullEvent.id))
}

@MainActor @Test func notificationTapRoutesToHistoryAndAppReminderTargets() async throws {
    let app = try application(used: 120)
    let client = FakeAgentClient(applications: [app], monitoring: .collecting, sampledAt: Date(), network: .expensive)
    let state = AppState(client: client)
    await state.refresh()
    let navigation = PreferencesNavigation()

    navigation.apply(.trafficAlert(category: .ordinary, alertID: "alert-123"), state: state)
    #expect(state.selectedTrafficCategory == .ordinary)
    #expect(navigation.page == .history)
    #expect(navigation.highlightedAlertID == "alert-123")

    let reminder = try reminder()
    let request = SystemReminderScheduler.request(for: reminder)
    let parsed = NotificationRoute.destination(userInfo: request.content.userInfo, identifier: request.identifier)
    #expect(parsed == .appReminder(category: reminder.key.category, appKey: reminder.key.identity.appKey))
    navigation.apply(.appReminder(category: .metered, appKey: app.identity.key), state: state)
    #expect(state.selectedTrafficCategory == .metered)
    #expect(navigation.page == .applications)
    #expect(navigation.application?.identity.key == app.identity.key)
    #expect(navigation.highlightedAlertID == nil)
}
