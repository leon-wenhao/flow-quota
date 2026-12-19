import FlowQuotaCore
import FlowQuotaPlatform
import SwiftUI

struct UsageTimelineView: View {
    let state: AppState
    @State private var range: TimeRange = .lastHour
    @State private var customStart = Calendar.current.startOfDay(for: Date())
    @State private var customEnd = UsageTimeRangePicker.minute(Date())
    @State private var result: ApplicationUsageTimeline?
    @State private var presentation: ApplicationTimelinePresentation?
    @State private var loadError: String?
    @State private var initialDate = Date()

    private enum TimeRange: String, CaseIterable {
        case lastHour = "最近一小时", today = "今天", custom = "自定义"
    }
    private struct Refresh: Equatable {
        let query: ApplicationTimelineQuery?
        let usable: Bool
        let interfaceTotalBytes: Int64?
        let applicationTotalBytes: Int64?
        let clashObservationCount: Int
        let sampledMinute: Int64?
    }

    private var snapshotUsable: Bool { state.connected && state.snapshotIsCurrent }

    var body: some View {
        let now = state.snapshot?.generatedAt ?? initialDate
        let dayStart = Calendar.current.startOfDay(for: Date())
        let query = query(now: now, dayStart: dayStart)
        let data = result?.query == query ? presentation : nil
        let meter = query.flatMap { MacTrafficTimeline.make(query: $0, minutes: state.categorySnapshot?.interfaceUsageMinutes) }
        VStack(alignment: .leading, spacing: 12) {
            // Keep the timeline and source charts readable in the normal preference-window viewport without changing their data.
            SettingsSection(title: "Mac 分时总流量", cardPadding: 12) {
                FlowQuotaSegmentedControl(
                    options: TimeRange.allCases,
                    selection: $range,
                    title: { $0.rawValue },
                    accessibilityLabel: "图表时间范围"
                )
                if range == .custom {
                    UsageTimeRangePicker(start: $customStart, end: $customEnd,
                        bounds: dayStart...max(dayStart, now))
                }
                if let meter, snapshotUsable {
                    chart(meter, processes: data)
                } else if !state.connected {
                    FlowQuotaEmptyState.disconnected(state: state, inCard: false, minHeight: 190)
                } else {
                    FlowQuotaEmptyState(
                        symbol: "chart.bar.xaxis",
                        tint: .secondary,
                        title: !snapshotUsable ? "数据已过期" : query == nil ? "请选择当天有效时段" : "此时段暂无流量记录",
                        description: !snapshotUsable ? "点击右上角刷新按钮同步最新数据。" : "产生流量后，这里会按时间展示上传与下载变化。",
                        inCard: false,
                        minHeight: 190
                    )
                }
                if let loadError { Text("应用明细读取失败：\(loadError)").font(.caption).foregroundStyle(.orange) }
                if snapshotUsable, meter == nil, let failure = state.clashSourceFailure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .zIndex(1)
            if snapshotUsable, let data, data.summary.totalBytes != nil {
                UsageChartsView(data: data, chartHeight: 150)
            }
        }
        .task(id: refreshKey(query: query)) {
            guard let query, snapshotUsable else {
                loadError = nil
                return
            }
            do {
                let next = try await state.client.fetchApplicationTimeline(query)
                try Task.checkCancellation()
                guard next.query == query, let built = ApplicationTimelinePresentation.make(next) else {
                    throw PlatformError.malformedReply
                }
                result = next
                presentation = built
                loadError = nil
            } catch is CancellationError {
                // Range/category changes invalidate the old reply without a layout reset.
            } catch {
                guard !Task.isCancelled else { return }
                result = nil
                presentation = nil
                loadError = error.localizedDescription
            }
        }
        .onChange(of: dayStart) {
            customStart = dayStart
            customEnd = max(dayStart, UsageTimeRangePicker.minute(now))
        }
        .onChange(of: state.selectedTrafficCategory) { loadError = nil }
    }

    private func refreshKey(query: ApplicationTimelineQuery?) -> Refresh {
        let sampledAt = state.categorySnapshot?.sampledAt ?? state.snapshot?.sampledAt
        let sampledMinute = sampledAt.map { Int64(floor($0.timeIntervalSince1970 / 60)) }
        let appTotal = state.usageAvailable
            ? UsageFormatter.total(state.categoryApplications.compactMap { state.knownUsage($0) })
            : nil
        return Refresh(
            query: query,
            usable: snapshotUsable,
            interfaceTotalBytes: state.totalUsage,
            applicationTotalBytes: appTotal,
            clashObservationCount: state.categorySnapshot?.clashSourceObservations?.count ?? 0,
            sampledMinute: sampledMinute
        )
    }

    private func query(now: Date, dayStart: Date) -> ApplicationTimelineQuery? {
        guard now >= dayStart, let day = AppState.localDay() else { return nil }
        let upper = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 / 60) * 60)
        let lower = range == .today ? dayStart : range == .lastHour ? max(dayStart, upper.addingTimeInterval(-3_600)) : customStart
        let end = range == .custom ? min(customEnd, now) : now
        guard lower < end else { return nil }
        return ApplicationTimelineQuery(day: day, category: state.selectedTrafficCategory,
            start: Date(timeIntervalSince1970: floor(lower.timeIntervalSince1970 / 60) * 60),
            end: Date(timeIntervalSince1970: ceil(end.timeIntervalSince1970 / 60) * 60), appKey: nil)
    }

    private func chart(_ data: ApplicationTimelinePresentation, processes: ApplicationTimelinePresentation?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(UsageFormatter.bytes(data.summary.totalBytes))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .accessibilityLabel("所选时段 Mac 接口上传与下载总量")
                    .accessibilityValue(UsageFormatter.bytes(data.summary.totalBytes))
                Spacer()
                HStack(spacing: 12) {
                    Text("\(time(data.summary.interval.start))–\(time(data.summary.interval.end))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Circle().fill(UsageChartPalette.upload).frame(width: 6, height: 6)
                            Text("上传")
                        }
                        HStack(spacing: 4) {
                            Circle().fill(UsageChartPalette.download).frame(width: 6, height: 6)
                            Text("下载")
                        }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                    if let failure = state.clashSourceFailure {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .help(failure)
                    }
                }
            }
            if data.summary.totalBytes != nil {
                UsageTimelineChart(data: data, processes: processes, isInterface: true, chartHeight: 180)
            } else {
                message("此时段暂无流量记录。")
            }
        }
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    private func message(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 190, alignment: .center)
    }
}
