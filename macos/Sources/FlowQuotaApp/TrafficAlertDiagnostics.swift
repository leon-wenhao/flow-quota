import Foundation
import FlowQuotaCore

enum TrafficAlertDiagnostics {
    static func warning(issues: [ServiceDiagnostic]?, legacyMessage: String) -> String? {
        // A missing typed status is unknown. Preserve the older service's entire
        // message; never classify new failures using localized keyword matching.
        let messages = issues?.map(\.message) ?? [legacyMessage]
        let result = messages.filter { !$0.isEmpty }.joined(separator: " ")
        return result.isEmpty ? nil : result
    }
}
