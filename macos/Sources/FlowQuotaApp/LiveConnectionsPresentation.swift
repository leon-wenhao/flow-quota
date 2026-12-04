import SwiftUI

/// A transient source popover only requests navigation. The retained preferences
/// window owns the connection sheet so closing the status popover cannot orphan it.
private struct OpenLiveConnectionsKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

extension EnvironmentValues {
    var openLiveConnections: (@MainActor @Sendable () -> Void)? {
        get { self[OpenLiveConnectionsKey.self] }
        set { self[OpenLiveConnectionsKey.self] = newValue }
    }
}
