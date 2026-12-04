import AppKit
import FlowQuotaCore
import SwiftUI
import Testing
@testable import FlowQuotaApp

/// Native views, synthetic service only. No AppDelegate, live sampling, updater
/// start, installation or network request runs in this rendering fixture.
@Suite(.serialized) @MainActor
struct RemediationRenderingTests {
    @Test func renderAllPreferencePagesAtMinimumSizeInBothAppearances() async throws {
        _ = NSApplication.shared
        let (state, _) = try await remediationState()
        for dark in [false, true] {
            for page in PreferencesNavigation.Page.allCases {
                let navigation = PreferencesNavigation()
                navigation.select(page)
                let host = NSHostingView(rootView: PreferencesWindowView(state: state, navigation: navigation)
                    .environment(\.colorScheme, dark ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                    styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                host.frame = NSRect(x: 0, y: 0, width: 820, height: 620)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
                host.layoutSubtreeIfNeeded()
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: "/tmp/fq-remediation-\(page.rawValue)-\(dark ? "dark" : "light").png"))
                window.close()
            }
        }
    }
    @Test func sourceChartsRenderWithOneAndManyRowsInBothAppearances() async throws {
        _ = NSApplication.shared
        for count in [1, 18] {
            for dark in [false, true] {
                let fixture = applicationTimelineFixture()
                let rows = (0..<count).map { index in
                    ApplicationUsageBucket(appKey: "exec:/fixture/\(index)", name: "完整来源名称 \(index)",
                        startMilliseconds: 1_800_000_000_000, uploadedBytes: Int64(index + 1),
                        downloadedBytes: Int64(count - index), sampleCount: 1)
                }
                let timeline = ApplicationUsageTimeline(query: fixture.query, bucketMinutes: 5, buckets: rows, sourcesResolved: true)
                let data = try #require(ApplicationTimelinePresentation.make(timeline))
                let host = NSHostingView(rootView: UsageChartsView(data: data, chartHeight: 150)
                    .padding(16).frame(width: 586).environment(\.colorScheme, dark ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 586, height: 620),
                    styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: "/tmp/fq-remediation-sources-\(count)-\(dark ? "dark" : "light").png"))
                window.close()
            }
        }
    }

    @Test func genericDestinationRowsRenderInBothAppearances() async throws {
        _ = NSApplication.shared
        let label = String(repeating: "a", count: 63)
        let longHost = [label, label, label, String(repeating: "b", count: 61)].joined(separator: ".")
        let targets = [ClashDestination(kind: .domain, value: "api.alpha.example"),
                       ClashDestination(kind: .ip, value: "2001:db8::7"),
                       ClashDestination(kind: .domain, value: longHost)]
        for dark in [false, true] {
            let content = VStack(alignment: .leading, spacing: 6) {
                Text("模拟来源 · 应用身份未提供").font(.caption).foregroundStyle(.secondary)
                ForEach(targets, id: \.sourceID) { target in
                    let source = MihomoProxySource(id: target.sourceID, displayName: target.value + "（Clash）",
                        connectionCount: 0, uploadedBytes: 100, downloadedBytes: 900)
                    ClashSourceRow(source: source, usage: 1000, status: .observing)
                }
                Divider()
                Text("菜单栏紧凑显示").font(.caption).foregroundStyle(.secondary)
                let target = targets[0]
                ClashSourceRow(source: MihomoProxySource(id: target.sourceID,
                    displayName: target.value + "（Clash）", connectionCount: 0, uploadedBytes: 100,
                    downloadedBytes: 900), usage: 1000, status: .observing, compact: true)
            }
            .padding(12).frame(width: 340).background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "/tmp/fq-generic-targets-\(dark ? "dark" : "light").png"))
            window.close()
        }
    }

}
