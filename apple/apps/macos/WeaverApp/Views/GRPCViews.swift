import SwiftUI
import WeaverCore
import InspectorKit

/// How a gRPC call ended, above the response tabs.
struct GRPCStatusBanner: View {
    let status: GRPCStatus

    var body: some View {
        let color = GRPCPresentation.statusColor(status)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(status.name)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
            if let message = status.message {
                Text(message).font(.system(size: 11)).textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(color.opacity(0.1))
    }
}
