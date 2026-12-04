import AppKit
import FlowQuotaCore
import Testing
@testable import FlowQuotaApp

/// Native menu and popover checks use fake snapshots; no service or update check is started.
@Suite(.serialized) @MainActor
struct StatusItemControllerTests {
    @Test func secondaryClickIncludesTrackpadAndControlClick() throws {
        func event(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        }
        #expect(StatusItemController.isSecondaryClick(try event(.rightMouseUp)))
        #expect(StatusItemController.isSecondaryClick(try event(.leftMouseUp, modifiers: .control)))
        #expect(!StatusItemController.isSecondaryClick(try event(.leftMouseUp)))
        #expect(!StatusItemController.isSecondaryClick(nil))
    }

    @Test func menuRoutesPagesAndUsesExistingQuitAction() throws {
        _ = NSApplication.shared
        let client = FakeAgentClient(monitoring: .paused)
        let state = AppState(client: client, scheduler: FakeReminderScheduler())
        var pages: [PreferencesNavigation.Page] = []
        var checks = 0
        var quits = 0
        let controller = StatusItemController(state: state,
            openPreferences: { pages.append($0) }, openApplication: { _ in },
            checkForUpdates: { checks += 1 }, quit: { quits += 1 })
        defer { controller.stop() }
        let menu = controller.makeMenu()
        #expect(menu.items.filter(\.isSeparatorItem).count == 2)
        let items = menu.items.filter { !$0.isSeparatorItem }
        #expect(items.map(\.title) == ["应用用量", "用量图表", "预警记录", "通用设置", "检查更新", "退出并停止采集"])
        for item in items.prefix(4) {
            #expect(NSApplication.shared.sendAction(try #require(item.action), to: item.target, from: item))
        }
        #expect(pages == [.applications, .charts, .history, .general])
        let update = try #require(items.first { $0.title == "检查更新" })
        #expect(!update.isEnabled) // Updater was never started; unknown readiness must not enable checks.
        _ = NSApplication.shared.sendAction(try #require(update.action), to: update.target, from: update)
        #expect(checks == 0)
        let quit = try #require(items.last)
        _ = NSApplication.shared.sendAction(try #require(quit.action), to: quit.target, from: quit)
        #expect(quits == 1)
        #expect(client.enabledCount == 0 && client.stoppedCount == 0)
    }

    @Test func busyStateDisablesQuitEvenForAnAlreadyOpenedMenu() async throws {
        _ = NSApplication.shared
        let client = FakeAgentClient(monitoring: .paused)
        client.holdStop = true
        let state = AppState(client: client, scheduler: FakeReminderScheduler())
        var quits = 0
        let controller = StatusItemController(state: state, openPreferences: { _ in },
            openApplication: { _ in }, checkForUpdates: {}, quit: { quits += 1 })
        defer { controller.stop() }
        let previousQuit = try #require(controller.makeMenu().items.last)
        state.stopForTermination { _ in }
        defer { client.stopGate?.resume(); client.stopGate = nil }
        let busyQuit = try #require(controller.makeMenu().items.last)
        #expect(!busyQuit.isEnabled)
        _ = NSApplication.shared.sendAction(try #require(previousQuit.action), to: previousQuit.target, from: previousQuit)
        #expect(quits == 0)
        // Allow the fake stop continuation to be installed before releasing it.
        for _ in 0..<20 where client.stopGate == nil { await Task.yield() }
    }

    @Test func statusItemKeepsUnknownUsageAndRespondsToDisplayPreference() async throws {
        _ = NSApplication.shared
        let suite = "FlowQuotaTests.statusItem.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeAgentClient(monitoring: .collecting, network: .expensive,
                                     interfaceUsage: try interfaceUsage(), interfaceSampledAt: Date())
        let state = AppState(client: client, scheduler: FakeReminderScheduler())
        let controller = StatusItemController(state: state, defaults: defaults,
            openPreferences: { _ in }, openApplication: { _ in }, checkForUpdates: {}, quit: {})
        defer { controller.stop() }
        let button = try #require(controller.statusItem.button)
        #expect(button.title == "—")
        #expect(button.accessibilityLabel()?.contains("Flow Quota") == true)
        defaults.set(false, forKey: "showMenuBarUsage")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(button.title.isEmpty)
        defaults.set(true, forKey: "showMenuBarUsage")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(button.title == "—")
        await state.refresh()
        for _ in 0..<5 { await Task.yield() }
        #expect(button.title == "200B")
        #expect(button.toolTip == state.interfaceMenuHelp)
        client.fetchFails = true
        await state.refresh()
        for _ in 0..<5 { await Task.yield() }
        #expect(button.title == "—")
    }

    @Test func primaryClickReusesCompactTransientPanel() throws {
        _ = NSApplication.shared
        let state = AppState(client: FakeAgentClient(monitoring: .paused), scheduler: FakeReminderScheduler())
        let controller = StatusItemController(state: state, openPreferences: { _ in },
            openApplication: { _ in }, checkForUpdates: {}, quit: {})
        defer { controller.stop() }
        // The test runner's status-item window has zero height, so it cannot anchor
        // a visible popover. Exercise the same presenter with a real test window.
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 100, height: 30),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        window.contentView = anchor
        window.makeKeyAndOrderFront(nil)
        controller.togglePanel(relativeTo: anchor)
        let panel = try #require(controller.panel)
        #expect(panel.isShown)
        #expect(panel.behavior == .applicationDefined)
        #expect(panel.contentSize.width == 360)
        #expect(panel.contentSize.height <= 680)
        controller.togglePanel(relativeTo: anchor)
        #expect(!panel.isShown)
        controller.togglePanel(relativeTo: anchor)
        #expect(controller.panel === panel)
        #expect(panel.isShown)
    }

    @Test func outsideClicksDismissAndStillReachTheirTarget() async throws {
        let client = FakeAgentClient(monitoring: .collecting)
        let state = AppState(client: client, scheduler: FakeReminderScheduler())
        let controller = StatusItemController(state: state, openPreferences: { _ in },
            openApplication: { _ in }, checkForUpdates: {}, quit: {})
        defer { controller.stop() }
        let window = makePanelTestWindow()
        defer { window.close() }
        let target = PanelClickTarget(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
        window.contentView = target
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 30))
        target.addSubview(anchor)
        window.makeKeyAndOrderFront(nil)
        for type in [NSEvent.EventType.leftMouseDown, .rightMouseDown, .otherMouseDown] {
            controller.togglePanel(relativeTo: anchor)
            #expect(controller.panel?.isShown == true)
            // Same app and same anchor window, but outside the status button.
            NSApplication.shared.sendEvent(try panelClick(type, window: window, point: NSPoint(x: 150, y: 15)))
            await settlePanelDismissal()
            #expect(controller.panel?.isShown == false)
        }
        #expect(target.clicks == 3)
        #expect(client.enabledCount == 0 && client.stoppedCount == 0)
    }

    @Test func panelAndChildClicksStayOpenAndAnchorStillToggles() throws {
        let controller = StatusItemController(
            state: AppState(client: FakeAgentClient(monitoring: .paused), scheduler: FakeReminderScheduler()),
            openPreferences: { _ in }, openApplication: { _ in }, checkForUpdates: {}, quit: {})
        defer { controller.stop() }
        let window = makePanelTestWindow()
        defer { window.close() }
        let anchor = try #require(window.contentView)
        window.makeKeyAndOrderFront(nil)
        controller.togglePanel(relativeTo: anchor)
        let panelWindow = try #require(controller.panel?.contentViewController?.view.window)
        controller.dismissPanelForOutsideClick(try panelClick(.leftMouseDown, window: panelWindow))
        #expect(controller.panel?.isShown == true)
        let child = makePanelTestWindow()
        defer { panelWindow.removeChildWindow(child); child.close() }
        panelWindow.addChildWindow(child, ordered: .above)
        controller.dismissPanelForOutsideClick(try panelClick(.rightMouseDown, window: child))
        #expect(controller.panel?.isShown == true)
        controller.dismissPanelForOutsideClick(try panelClick(.leftMouseDown, window: window))
        #expect(controller.panel?.isShown == true)
        controller.togglePanel(relativeTo: anchor)
        #expect(controller.panel?.isShown == false)
    }

    @Test func deactivationClosesPanelAndReopeningRestoresDismissal() async throws {
        let client = FakeAgentClient(monitoring: .collecting)
        let controller = StatusItemController(
            state: AppState(client: client, scheduler: FakeReminderScheduler()),
            openPreferences: { _ in }, openApplication: { _ in }, checkForUpdates: {}, quit: {})
        defer { controller.stop() }
        let window = makePanelTestWindow()
        defer { window.close() }
        let anchor = try #require(window.contentView)
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<2 {
            controller.togglePanel(relativeTo: anchor)
            #expect(controller.panel?.isShown == true)
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification,
                                            object: NSApplication.shared)
            await settlePanelDismissal()
            #expect(controller.panel?.isShown == false)
        }
        #expect(client.enabledCount == 0 && client.stoppedCount == 0)
    }

    @Test func windowlessInsideClicksDoNotDismissThePanel() throws {
        let controller = StatusItemController(
            state: AppState(client: FakeAgentClient(monitoring: .paused), scheduler: FakeReminderScheduler()),
            openPreferences: { _ in }, openApplication: { _ in }, checkForUpdates: {}, quit: {})
        defer { controller.stop() }
        let window = makePanelTestWindow()
        defer { window.close() }
        let anchor = try #require(window.contentView)
        window.makeKeyAndOrderFront(nil)
        controller.togglePanel(relativeTo: anchor)
        let panelWindow = try #require(controller.panel?.contentViewController?.view.window)
        let screenPoint = NSPoint(x: panelWindow.frame.midX, y: panelWindow.frame.midY)
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: screenPoint,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1))
        #expect(event.window == nil)
        controller.dismissPanelForOutsideClick(event)
        #expect(controller.panel?.isShown == true)
    }

    @Test func queuedOutsideClickCannotCloseAReopenedPanel() async throws {
        let controller = StatusItemController(
            state: AppState(client: FakeAgentClient(monitoring: .paused), scheduler: FakeReminderScheduler()),
            openPreferences: { _ in }, openApplication: { _ in }, checkForUpdates: {}, quit: {})
        defer { controller.stop() }
        let window = makePanelTestWindow()
        defer { window.close() }
        let anchor = try #require(window.contentView)
        window.makeKeyAndOrderFront(nil)
        controller.togglePanel(relativeTo: anchor)
        let outside = try #require(NSEvent.mouseEvent(with: .leftMouseDown,
            location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        controller.dismissPanelForOutsideClick(outside)
        controller.togglePanel(relativeTo: anchor)
        controller.togglePanel(relativeTo: anchor)
        await settlePanelDismissal()
        #expect(controller.panel?.isShown == true)
    }

    private func settlePanelDismissal() async {
        try? await Task.sleep(for: .milliseconds(30))
    }

    private func makePanelTestWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 200, height: 60),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func panelClick(_ type: NSEvent.EventType, window: NSWindow,
                            point: NSPoint = NSPoint(x: 10, y: 10)) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 0))
    }

}


@MainActor private final class PanelClickTarget: NSView {
    var clicks = 0
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicks += 1 }
    override func rightMouseDown(with event: NSEvent) { clicks += 1 }
    override func otherMouseDown(with event: NSEvent) { clicks += 1 }
}
