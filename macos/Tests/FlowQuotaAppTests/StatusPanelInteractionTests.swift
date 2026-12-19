import AppKit
import FlowQuotaCore
import SwiftUI
import Testing
@testable import FlowQuotaApp

/// Exercise the actual hosted overview, rather than only the outside-click classifier.
@MainActor
extension StatusItemControllerTests {
    @Test(arguments: [false, true])
    func categoryAndPreferencesReceiveClicksInsideThePopover(accessory: Bool) async throws {
        let previousPolicy = NSApplication.shared.activationPolicy()
        _ = NSApplication.shared.setActivationPolicy(accessory ? .accessory : .regular)
        defer { _ = NSApplication.shared.setActivationPolicy(previousPolicy) }
        let previousGuide = UserDefaults.standard.object(forKey: "hasShownInstallationGuide")
        UserDefaults.standard.set(true, forKey: "hasShownInstallationGuide")
        defer {
            if let previousGuide { UserDefaults.standard.set(previousGuide, forKey: "hasShownInstallationGuide") }
            else { UserDefaults.standard.removeObject(forKey: "hasShownInstallationGuide") }
        }
        _ = NSApplication.shared
        let state = AppState(client: FakeAgentClient(monitoring: .paused), scheduler: FakeReminderScheduler())
        await state.refresh()
        var pages: [PreferencesNavigation.Page] = []
        let controller = StatusItemController(state: state, openPreferences: { pages.append($0) },
            openApplication: { _ in }, checkForUpdates: {}, quit: {})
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
        let window = try #require(host.window)
        await settle(host)
        #expect(panel.isShown)
        #expect(!state.busy)
        #expect(state.selectedTrafficCategory == .metered)
        try click(NSPoint(x: 270, y: 76), host: host, window: window)
        await settle(host)
        #expect(panel.isShown)
        #expect(state.selectedTrafficCategory == .ordinary)
        try click(NSPoint(x: 90, y: 76), host: host, window: window)
        await settle(host)
        #expect(state.selectedTrafficCategory == .metered)
        try click(NSPoint(x: 326, y: 30), host: host, window: window)
        await settle(host)
        #expect(pages == [.general])
        #expect(!panel.isShown)
    }

    private func settle(_ host: NSView) async {
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
    }

    private func click(_ point: NSPoint, host: NSView, window: NSWindow) throws {
        let pointInHost = NSPoint(x: point.x, y: host.isFlipped ? point.y : host.bounds.height - point.y)
        let location = host.convert(pointInHost, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApplication.shared.sendEvent(event)
        }
    }
}
