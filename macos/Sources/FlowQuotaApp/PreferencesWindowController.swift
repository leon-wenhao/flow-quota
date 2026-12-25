import AppKit
import FlowQuotaCore
import SwiftUI

/// One retained native window: closing it never stops the AppDelegate's polling.
@MainActor
final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    let navigation = PreferencesNavigation()
    private let state: AppState

    init(state: AppState) {
        self.state = state
        super.init(window: nil)
    }

    required init?(coder: NSCoder) { nil }

    func showApplication(_ application: ApplicationSnapshot) {
        navigation.select(.applications)
        navigation.application = application
        navigation.applicationCategory = state.selectedTrafficCategory
        presentWindow()
    }

    func openNotification(_ destination: NotificationDestination) {
        navigation.apply(destination, state: state)
        presentWindow()
    }

    func showLiveConnections() {
        navigation.select(.details)
        navigation.showsLiveConnections = true
        presentWindow()
    }

    func windowWillClose(_ notification: Notification) {
        navigation.showsLiveConnections = false
    }

    func show(_ page: PreferencesNavigation.Page = .applications) {
        navigation.select(page)
        presentWindow()
    }

    private func presentWindow() {
        if window == nil {
            // The charts page contains a timeline and two directional pies; give the first layout enough viewport to show both.
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 800),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Flow Quota 偏好设置"
            window.delegate = self
            window.contentViewController = NSHostingController(
                rootView: PreferencesWindowView(state: state, navigation: navigation))
            window.contentMinSize = NSSize(width: 820, height: 620)
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.setFrameAutosaveName("FlowQuotaPreferences")
            if !window.setFrameUsingName("FlowQuotaPreferences") { window.center() }
            self.window = window
        }
        showWindow(nil)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
