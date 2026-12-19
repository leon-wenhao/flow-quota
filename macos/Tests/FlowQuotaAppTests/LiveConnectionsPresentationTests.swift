import AppKit
import Foundation
import FlowQuotaCore
import SwiftUI
import Testing
@testable import FlowQuotaApp

@MainActor
struct LiveConnectionsPresentationTests {
    func fixture() async throws -> (AppState, FakeAgentClient, LiveConnectionsModel) {
        let client = FakeAgentClient(monitoring: .collecting, network: .ordinary)
        client.liveConnectionResult = LiveConnectionSnapshot(capturedAt: Date(), day: try LocalDay.key(for: Date(), in: .current),
            category: .ordinary, networkGeneration: 1, batches: [
                LiveConnectionBatch(source: .nettop, rows: [LiveConnection(id: "n:1", processName: "Example Helper",
                    pid: 42, processPath: "/example/helper", connection: "tcp6 [2001:db8::1]:52000<->[2001:db8::2]:443",
                    uploadedBytes: 300, downloadedBytes: 250_000),
                    LiveConnection(id: "n:2", processName: "Example Browser", pid: 43,
                        processPath: "/Applications/Example Browser.app", connection: "udp4 *:59980<->*:*",
                        uploadedBytes: 200, downloadedBytes: 300_000),
                    LiveConnection(id: "n:3", processName: "Example Browser", pid: 44,
                        processPath: "/Applications/Example Browser.app", connection: "udp6 *.60558<->*.*",
                        uploadedBytes: 100, downloadedBytes: 100_000)]),
                LiveConnectionBatch(source: .clash, rows: [LiveConnection(id: "c:1", processName: "example-client",
                    destination: "203.0.113.2:443", host: "media.example.test", sniffHost: "sniff.example.test",
                    network: "tcp", uploadedBytes: 100, downloadedBytes: 200_000),
                    LiveConnection(id: "c:2", processName: "example-client", destination: "203.0.113.3:443",
                        host: "media.example.test", network: "tcp", uploadedBytes: 100, downloadedBytes: 300_000)], truncated: true)
            ])
        let state = AppState(client: client, scheduler: FakeReminderScheduler())
        state.selectedTrafficCategory = .ordinary
        await state.refresh()
        return (state, client, LiveConnectionsModel())
    }

    func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        #expect(condition())
    }

    @Test func openingDoesNotReadAndClosingClearsAllConnectionMetadata() async throws {
        let (state, client, model) = try await fixture()
        #expect(client.liveConnectionRequests.isEmpty)
        #expect(model.snapshot == nil)
        #expect(model.groups.isEmpty)
        model.read(state: state)
        await waitUntil { !model.reading }
        #expect(model.snapshot?.batches[0].rows.first?.pid == 42)
        #expect(model.groups[.nettop]?.system.count == 1)
        #expect(model.groups[.clash]?.system.count == 1)
        #expect(client.liveConnectionRequests.count == 1)
        model.clear(state: state)
        #expect(model.snapshot == nil)
        #expect(model.groups.isEmpty)
        #expect(model.error == nil)
        #expect(!model.reading)
    }

    @Test func closingCancelsInFlightRequestAndDiscardsItsLateReply() async throws {
        let (state, client, model) = try await fixture()
        client.holdLiveConnections = true
        defer { client.resumeLiveConnections() }
        model.read(state: state)
        await waitUntil { client.hasHeldLiveConnections }
        let id = try #require(client.liveConnectionRequests.first)
        model.clear(state: state)
        await waitUntil { client.cancelledLiveConnectionRequests.contains(id) }
        client.resumeLiveConnections()
        await Task.yield()
        #expect(model.snapshot == nil)
        #expect(model.groups.isEmpty)
        #expect(!model.reading)
    }

    @Test func invalidationDuringRefreshPurgesMemoryAndStopsAutoRefresh() async throws {
        let (state, client, model) = try await fixture()
        model.read(state: state)
        await waitUntil { !model.reading }
        #expect(model.snapshot != nil)
        #expect(!model.groups.isEmpty)
        model.autoRefresh = true
        client.holdLiveConnections = true
        defer { client.resumeLiveConnections() }
        model.read(state: state, preserveExisting: true)
        await waitUntil { client.hasHeldLiveConnections }
        state.selectedTrafficCategory = .metered
        client.resumeLiveConnections()
        await waitUntil { !model.reading }
        #expect(model.snapshot == nil)
        #expect(model.groups.isEmpty)
        #expect(model.recentDeltas.isEmpty)
        #expect(!model.autoRefresh)
        #expect(model.error != nil)
    }

    @Test func wrongCategoryAndSourceReadFailuresStayVisible() async throws {
        let (state, client, model) = try await fixture()
        state.selectedTrafficCategory = .metered
        model.read(state: state)
        #expect(model.error != nil)
        #expect(client.liveConnectionRequests.isEmpty)
        state.selectedTrafficCategory = .ordinary
        client.liveConnectionResult = nil
        model.read(state: state)
        await waitUntil { !model.reading }
        #expect(model.error == "test live read failure")
        #expect(model.snapshot == nil)
        #expect(model.groups.isEmpty)
    }

    @Test(arguments: [false, true], [560, 700]) func nativeConnectionViewFitsLightAndDarkAppearance(dark: Bool, width: Int) async throws {
        _ = NSApplication.shared
        let (state, _, model) = try await fixture()
        model.read(state: state)
        await waitUntil { !model.reading }
        let controller = NSHostingController(rootView: LiveConnectionsView(state: state, model: model)
            .environment(\.colorScheme, dark ? .dark : .light))
        let host = controller.view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: CGFloat(width), height: 640),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setContentSize(NSSize(width: CGFloat(width), height: 640))
        host.frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: 640)
        defer { model.clear(state: state); window.close() }
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        // fittingSize asks for the 700pt ideal width; measure the actual
        // proposed window width to verify the supported 560pt minimum.
        let measured = controller.sizeThatFits(in: NSSize(width: CGFloat(width), height: 640))
        #expect(measured.width <= CGFloat(width))
        #expect(measured.height <= 640)
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let data = try #require(image.representation(using: .png, properties: [:]))
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("flow-quota-live-connections-\(dark ? "dark" : "light")-\(width)-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: outputURL) }
        try data.write(to: outputURL)
    }
}
