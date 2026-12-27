import AppKit
import FlowQuotaCore
import SwiftUI
import Testing
@testable import FlowQuotaApp

@MainActor
extension StatusItemControllerTests {
    enum ConnectionDismissal: CaseIterable { case outsideClick, done, closePreferences }

    @Test(arguments: ConnectionDismissal.allCases)
    func unknownConnectionSheetDoesNotBlockReopenedOverview(dismissal: ConnectionDismissal) async throws {
        let previousGuide = UserDefaults.standard.object(forKey: "hasShownInstallationGuide")
        UserDefaults.standard.set(true, forKey: "hasShownInstallationGuide")
        defer {
            if let previousGuide { UserDefaults.standard.set(previousGuide, forKey: "hasShownInstallationGuide") }
            else { UserDefaults.standard.removeObject(forKey: "hasShownInstallationGuide") }
        }
        let day = try LocalDay.key(for: Date(), in: .current)
        let usage = InterfaceUsage(day: day, uploadedBytes: 100, downloadedBytes: 100)
        let category = TrafficCategorySnapshot(category: .ordinary, applications: [], applicationsAvailable: true,
            sampledAt: Date(), interfaceUsage: usage, interfaceSampledAt: Date(), interfaceMessage: "Fixture",
            trafficAlertPolicy: .disabled, trafficAlertEvents: [],
            reconciledTraffic: ReconciledTrafficBreakdown(sources: [ReconciledTrafficBreakdown.unknown(upload: 100, download: 100)]))
        let client = FakeAgentClient()
        client.state = AgentSnapshot(generatedAt: Date(), network: .ordinary, readiness: .notInstalled,
            applications: [], message: "Fixture", monitoring: .collecting, samplingEnabled: true,
            trafficCategories: [category])
        let state = AppState(client: client, scheduler: FakeReminderScheduler())
        await state.refresh()
        state.selectedTrafficCategory = .ordinary
        let preferences = PreferencesWindowController(state: state)
        defer { preferences.window?.close() }
        let controller = StatusItemController(state: state, openPreferences: { preferences.show($0) },
            openApplication: { _ in }, checkForUpdates: {}, quit: {},
            openLiveConnections: { preferences.showLiveConnections() })
        defer { controller.stop() }
        let anchorWindow = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 100, height: 30),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        anchorWindow.isReleasedWhenClosed = false
        defer { anchorWindow.close() }
        let anchor = try #require(anchorWindow.contentView)
        anchorWindow.makeKeyAndOrderFront(nil)
        controller.togglePanel(relativeTo: anchor)
        let panel = try #require(controller.panel)
        let host = try #require(panel.contentViewController?.view)
        await navigationSettle(host)
        let before = Set(NSApplication.shared.windows.map(\.windowNumber))
        try navigationClick(NSPoint(x: 160, y: 268), view: host)
        await navigationSettle(host)
        let details = try #require(NSApplication.shared.windows.first { !before.contains($0.windowNumber) && $0.isVisible })
        let detailView = try #require(details.contentView)
        try navigationClick(NSPoint(x: 110, y: 106), view: detailView)
        await navigationSettle(host)
        let preferencesWindow = try #require(preferences.window)
        let sheet = try #require(preferencesWindow.attachedSheet)
        #expect(preferences.navigation.showsLiveConnections)
        #expect(!panel.isShown)
        #expect(host.window?.attachedSheet == nil)
        // Per 2026-12-04 spec, opening LiveConnectionsView performs one initial live read.
        #expect(client.liveConnectionRequests.count == 1)
        let outside = try #require(NSEvent.mouseEvent(with: .leftMouseDown,
            location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        switch dismissal {
        case .outsideClick:
            NSApplication.shared.sendEvent(outside)
            await navigationSettle(host)
            // An outside click cannot remove the retained host under its sheet.
            #expect(preferencesWindow.isVisible)
            #expect(preferencesWindow.attachedSheet === sheet)
        case .done:
            try navigationClick(NSPoint(x: sheet.frame.width - 45, y: 34), view: try #require(sheet.contentView))
            await navigationSettle(host)
            #expect(!preferences.navigation.showsLiveConnections)
            try await expectSheetDismissed(from: preferencesWindow)
        case .closePreferences:
            preferencesWindow.close()
            await navigationSettle(host)
            #expect(!preferences.navigation.showsLiveConnections)
            #expect(!preferencesWindow.isVisible)
        }
        controller.togglePanel(relativeTo: anchor)
        await navigationSettle(host)
        try navigationClick(NSPoint(x: 90, y: 76), view: host)
        await navigationSettle(host)
        #expect(state.selectedTrafficCategory == .metered)
        try navigationClick(NSPoint(x: 270, y: 76), view: host)
        await navigationSettle(host)
        #expect(state.selectedTrafficCategory == .ordinary)
        try navigationClick(NSPoint(x: 326, y: 30), view: host)
        await navigationSettle(host)
        #expect(preferences.navigation.page == .general)
        #expect(!preferences.navigation.showsLiveConnections)
        #expect(!panel.isShown)
        #expect(client.liveConnectionRequests.count == 1)
        #expect(client.stoppedCount == 0)
    }

    @Test(arguments: [false, true])
    func closingHostedConnectionsCancelsReadAndAllowsReopening(closeParent: Bool) async throws {
        let (state, client, _) = try await LiveConnectionsPresentationTests().fixture()
        client.holdLiveConnections = true
        defer { client.resumeLiveConnections() }
        let preferences = PreferencesWindowController(state: state)
        defer { preferences.window?.close() }
        preferences.showLiveConnections()
        let parent = try #require(preferences.window)
        let host = try #require(parent.contentView)
        await navigationSettle(host)
        let sheet = try #require(parent.attachedSheet)
        let id = try #require(client.liveConnectionRequests.first)
        #expect(client.hasHeldLiveConnections)
        if closeParent { parent.close() }
        else {
            try navigationClick(NSPoint(x: sheet.frame.width - 45, y: 34), view: try #require(sheet.contentView))
        }
        await navigationSettle(host)
        #expect(!preferences.navigation.showsLiveConnections)
        try await expectSheetDismissed(from: parent)
        #expect(client.cancelledLiveConnectionRequests.contains(id))
        preferences.showLiveConnections()
        await navigationSettle(host)
        #expect(preferences.window === parent)
        #expect(parent.attachedSheet != nil)
        // Reopening triggers a fresh initial live read per 2026-12-04 spec.
        #expect(client.liveConnectionRequests.count == 2)
        preferences.show(.general)
        await navigationSettle(host)
        try await expectSheetDismissed(from: parent)
        #expect(client.stoppedCount == 0)
    }

    private func expectSheetDismissed(from window: NSWindow, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        // AppKit can finish detaching the sheet after SwiftUI clears the presentation binding.
        let deadline = ContinuousClock.now + .seconds(2)
        while window.attachedSheet != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(window.attachedSheet == nil, sourceLocation: sourceLocation)
    }

    private func navigationSettle(_ view: NSView) async {
        view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(250))
        view.layoutSubtreeIfNeeded()
    }

    private func navigationClick(_ point: NSPoint, view: NSView) throws {
        let window = try #require(view.window)
        let local = NSPoint(x: point.x, y: view.isFlipped ? point.y : view.bounds.height - point.y)
        let location = view.convert(local, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApplication.shared.sendEvent(event)
        }
    }
}
