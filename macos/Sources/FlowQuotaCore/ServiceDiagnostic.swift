import Foundation

/// An actionable failure; healthy status stays in the human-readable diagnostics
/// panel. Clients never infer severity from localized text.
public struct ServiceDiagnostic: Codable, Sendable, Equatable {
    public enum Area: String, Codable, Sendable { case interfaceAlert, applicationAlert, attribution, storage }
    public let area: Area
    public let message: String
    public init(area: Area, message: String) { self.area = area; self.message = message }
}
