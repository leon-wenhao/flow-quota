import Foundation
import FlowQuotaCore
import FlowQuotaPlatform

struct TimelineTransfer: Sendable {
    let id: UUID
    let day: String
    let expires: UInt64
    let data: Data
}

extension AgentRuntime {
    func beginTimelineTransfer(_ query: ApplicationTimelineQuery) async throws -> AgentReply {
        timelineTransfer = nil
        let day = try LocalDay.key(for: Date(), in: .current)
        try await pruneIfNeeded(day: day)
        let timeline = try await store.sourceTimeline(query)
        guard query.day == day, day == (try LocalDay.key(for: Date(), in: .current)) else {
            throw PlatformError.unavailable("应用分时查询日期已变化，请刷新。")
        }
        let data = try JSONEncoder().encode(timeline)
        guard data.count <= ApplicationTimelineChunk.maximumTransferBytes else {
            throw PlatformError.unavailable("分时来源超过传输容量；请缩短时段。接口图表仍独立可用。")
        }
        let transfer = TimelineTransfer(id: UUID(), day: day,
            expires: SamplingClock.nowNanoseconds + 30_000_000_000, data: data)
        timelineTransfer = transfer
        return try timelineChunk(id: transfer.id, offset: 0)
    }

    func timelineChunk(id: UUID, offset: Int) throws -> AgentReply {
        guard let transfer = timelineTransfer, transfer.id == id,
              transfer.expires > SamplingClock.nowNanoseconds,
              transfer.day == (try LocalDay.key(for: Date(), in: .current)),
              offset >= 0, offset < transfer.data.count,
              offset % ApplicationTimelineChunk.maximumChunkBytes == 0 else {
            throw PlatformError.unavailable("分时查询已过期或被替换，请刷新。")
        }
        let end = min(transfer.data.count, offset + ApplicationTimelineChunk.maximumChunkBytes)
        let chunk = ApplicationTimelineChunk(id: id, offset: offset, totalBytes: transfer.data.count,
            data: transfer.data.subdata(in: offset..<end))
        if end == transfer.data.count { timelineTransfer = nil }
        return .applicationTimelineChunk(chunk)
    }

    func expireTimelineTransfer() {
        if let transfer = timelineTransfer,
           transfer.expires <= SamplingClock.nowNanoseconds || transfer.day != (try? LocalDay.key(for: Date(), in: .current)) {
            timelineTransfer = nil
        }
    }
}
