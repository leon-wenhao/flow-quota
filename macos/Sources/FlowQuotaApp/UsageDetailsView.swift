import SwiftUI

struct UsageDetailsView: View {
    let state: AppState
    let showCharts: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text("流量诊断").flowQuotaPageTitle()
                Spacer()
                Button(action: showCharts) { Label("用量图表", systemImage: "chart.pie") }
                    .settingsAction()
            }
            if MonitoringPresentation(state: state).showsFailureReason, let message = state.snapshot?.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            if let failure = state.categorySnapshot?.applicationError {
                Text(failure).font(.caption).foregroundStyle(.orange)
            }
            DailyTrafficOverview(state: state)
        }
    }
}
