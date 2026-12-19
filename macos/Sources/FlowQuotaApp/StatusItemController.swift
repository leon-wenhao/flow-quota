import AppKit
import FlowQuotaCore
import Observation
import SwiftUI

/// Owns the public AppKit status item so secondary clicks can open a native menu.
/// The existing SwiftUI panel and application-lifetime polling remain independent.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    let statusItem: NSStatusItem
    private let state: AppState
    private let openPreferences: (PreferencesNavigation.Page) -> Void
    private let openApplication: (ApplicationSnapshot) -> Void
    private let openLiveConnections: (() -> Void)?
    private let checkForUpdates: () -> Void
    private let quit: () -> Void
    private let defaults: UserDefaults
    private var stopped = false
    private(set) var panel: NSPopover?
    private weak var panelAnchor: NSView?
    private var localPanelMonitor: Any?
    private var globalPanelMonitor: Any?
    private var panelPresentationID: UUID?

    init(state: AppState, defaults: UserDefaults = .standard,
         openPreferences: @escaping (PreferencesNavigation.Page) -> Void,
         openApplication: @escaping (ApplicationSnapshot) -> Void,
         checkForUpdates: @escaping () -> Void, quit: @escaping () -> Void,
         openLiveConnections: (() -> Void)? = nil) {
        self.state = state
        self.defaults = defaults
        self.openPreferences = openPreferences
        self.openApplication = openApplication
        self.openLiveConnections = openLiveConnections
        self.checkForUpdates = checkForUpdates
        self.quit = quit
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        let button = statusItem.button
        button?.image = BrandIdentity.menuBarImage
        button?.imagePosition = .imageLeading
        button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button?.target = self
        button?.action = #selector(clicked(_:))
        button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
                                               name: UserDefaults.didChangeNotification, object: defaults)
        observePresentation()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                if let localPanelMonitor { NSEvent.removeMonitor(localPanelMonitor) }
                if let globalPanelMonitor { NSEvent.removeMonitor(globalPanelMonitor) }
                if !stopped {
                    NSStatusBar.system.removeStatusItem(statusItem)
                }
            }
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        panel?.close()
        stopPanelDismissal()
        NotificationCenter.default.removeObserver(self)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func observePresentation() {
        guard !stopped else { return }
        withObservationTracking {
            refreshButton()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observePresentation() }
        }
    }

    @objc private func preferencesChanged() { refreshButton() }

    private func refreshButton() {
        guard !stopped, let button = statusItem.button else { return }
        let showUsage = defaults.object(forKey: "showMenuBarUsage") as? Bool ?? true
        button.title = showUsage ? state.menuBarUsageText : ""
        button.alphaValue = state.interfaceUsageAvailable && !state.interfaceUsageIsPreserved ? 1 : 0.55
        button.toolTip = state.interfaceMenuHelp
        button.setAccessibilityLabel(state.menuBarUsageAccessibilityLabel)
        button.setAccessibilityHelp("点按查看用量概览；右键或 Control 点按打开快捷菜单。")
    }

    /// Control-click also uses the system's conventional secondary-click behavior.
    static func isSecondaryClick(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        return event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if Self.isSecondaryClick(NSApplication.shared.currentEvent) {
            panel?.close()
            let menu = makeMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.minX, y: sender.bounds.maxY), in: sender)
        } else {
            togglePanel(relativeTo: sender)
        }
    }

    func togglePanel(relativeTo button: NSView) {
        if let panel, panel.isShown {
            panel.close()
            return
        }
        if panel == nil {
            let host = NSHostingController(rootView: PanelView(state: state,
                openPreferences: { [weak self] page in self?.showPreferences(page) },
                openApplication: { [weak self] application in
                    self?.panel?.close()
                    self?.openApplication(application)
                }).appAppearance().environment(\.openLiveConnections, { [weak self] in
                    guard let self else { return }
                    self.panel?.close()
                    if let open = self.openLiveConnections { open() }
                    else { self.openPreferences(.details) }
                }))
            let popover = NSPopover()
            popover.delegate = self
            popover.behavior = .applicationDefined
            popover.animates = false
            host.sizingOptions = .preferredContentSize
            popover.contentViewController = host
            popover.contentSize = host.view.fittingSize
            panel = popover
        }
        panelAnchor = button
        panelPresentationID = UUID()
        if let contentView = panel?.contentViewController?.view {
            panel?.contentSize = contentView.fittingSize
        }
        // NSStatusBarButton is flipped (isFlipped == true), so .maxY is its bottom
        // edge below the menu bar; .minY anchors to the top of the screen on macOS 26+.
        let preferredEdge: NSRectEdge = button.isFlipped ? .maxY : .minY
        panel?.show(relativeTo: button.bounds, of: button, preferredEdge: preferredEdge)
        panel?.contentViewController?.view.window?.makeKey()
        if panel?.isShown == true { startPanelDismissal() }
    }

    private func startPanelDismissal() {
        stopPanelDismissal()
        // Use applicationDefined behavior + explicit monitors so status-bar clicks cleanly
        // toggle without mouseDown/mouseUp bounce, child popovers stay open, and clicking
        // Preferences or another app dismisses deterministically.
        let localEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        let globalClicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localPanelMonitor = NSEvent.addLocalMonitorForEvents(matching: localEvents) { [weak self] event in
            MainActor.assumeIsolated {
                if event.type == .keyDown {
                    if event.keyCode == 53 { self?.dismissPanelForEscape() }
                } else {
                    self?.dismissPanelForOutsideClick(event)
                }
            }
            return event
        }
        globalPanelMonitor = NSEvent.addGlobalMonitorForEvents(matching: globalClicks) { [weak self] event in
            MainActor.assumeIsolated { self?.dismissPanelForOutsideClick(event) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(applicationResignedActive),
            name: NSApplication.didResignActiveNotification, object: NSApplication.shared)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification, object: nil)
    }

    private func stopPanelDismissal() {
        if let localPanelMonitor { NSEvent.removeMonitor(localPanelMonitor) }
        if let globalPanelMonitor { NSEvent.removeMonitor(globalPanelMonitor) }
        localPanelMonitor = nil
        globalPanelMonitor = nil
        NotificationCenter.default.removeObserver(self,
            name: NSApplication.didResignActiveNotification, object: NSApplication.shared)
        NotificationCenter.default.removeObserver(self,
            name: NSWindow.didBecomeKeyNotification, object: nil)
    }

    func popoverDidClose(_ notification: Notification) {
        stopPanelDismissal()
        panelAnchor = nil
        panelPresentationID = nil
    }

    @objc private func applicationResignedActive() { schedulePanelDismissal() }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        guard let keyWindow = notification.object as? NSWindow,
              let panel, panel.isShown else { return }
        if isPanelOrChildWindow(keyWindow) { return }
        schedulePanelDismissal()
    }

    private func dismissPanelForEscape() {
        guard let panel, panel.isShown,
              let panelWindow = panel.contentViewController?.view.window else { return }
        // Let child popovers (e.g. hotspot toggle, feedback) consume Escape first.
        if !(panelWindow.childWindows ?? []).isEmpty || panelWindow.attachedSheet != nil { return }
        schedulePanelDismissal()
    }

    private func isPanelOrChildWindow(_ candidate: NSWindow) -> Bool {
        guard let panelWindow = panel?.contentViewController?.view.window else { return false }
        var current: NSWindow? = candidate
        while let win = current {
            if win === panelWindow { return true }
            current = win.parent
        }
        func contains(_ parent: NSWindow, target: NSWindow) -> Bool {
            for child in parent.childWindows ?? [] {
                if child === target || contains(child, target: target) { return true }
            }
            return false
        }
        return contains(panelWindow, target: candidate)
    }

    private func schedulePanelDismissal() {
        guard let id = panelPresentationID else { return }
        // Finish dispatching the original click before mutating its window hierarchy.
        // A queued dismissal belongs only to this opening, never a reopened panel.
        Task { @MainActor [weak self] in
            guard let self, self.panelPresentationID == id else { return }
            self.panel?.close()
        }
    }

    func dismissPanelForOutsideClick(_ event: NSEvent) {
        guard let panel, panel.isShown else { return }
        // Let the status button's mouse-up action toggle the existing panel;
        // closing on mouse-down would otherwise reopen it on that same click.
        if let anchor = panelAnchor, let window = anchor.window, event.window === window,
           anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) { return }
        if event.window == nil {
            // AppKit supplies screen coordinates when no window is attached.
            // A missing window is not evidence that the click was outside.
            let point = event.locationInWindow
            if let window = panel.contentViewController?.view.window,
               window.frame.contains(point) { return }
            if let anchor = panelAnchor, let window = anchor.window,
               window.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(point) { return }
        }
        if let eventWindow = event.window, isPanelOrChildWindow(eventWindow) { return }
        schedulePanelDismissal()
    }

    private func showPreferences(_ page: PreferencesNavigation.Page) {
        panel?.close()
        openPreferences(page)
    }

    private enum Shortcut: Int, CaseIterable {
        case applications, charts, history, general, updates, quit

        var title: String {
            switch self {
            case .applications: "应用用量"
            case .charts: "用量图表"
            case .history: "预警记录"
            case .general: "通用设置"
            case .updates: "检查更新"
            case .quit: "退出并停止采集"
            }
        }
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for shortcut in Shortcut.allCases {
            if shortcut == .general || shortcut == .quit { menu.addItem(.separator()) }
            let item = NSMenuItem(title: shortcut.title, action: #selector(selectedShortcut(_:)), keyEquivalent: "")
            item.tag = shortcut.rawValue
            item.target = self
            switch shortcut {
            case .updates: item.isEnabled = state.updater.canCheck && !state.busy && !state.quitRequested
            case .quit: item.isEnabled = !state.busy && !state.quitRequested
            default: break
            }
            menu.addItem(item)
        }
        return menu
    }

    @objc private func selectedShortcut(_ item: NSMenuItem) {
        guard item.isEnabled, let shortcut = Shortcut(rawValue: item.tag) else { return }
        switch shortcut {
        case .applications: showPreferences(.applications)
        case .charts: showPreferences(.charts)
        case .history: showPreferences(.history)
        case .general: showPreferences(.general)
        case .updates:
            guard state.updater.canCheck, !state.busy, !state.quitRequested else { return }
            checkForUpdates()
        case .quit:
            guard !state.busy, !state.quitRequested else { return }
            quit()
        }
    }
}
