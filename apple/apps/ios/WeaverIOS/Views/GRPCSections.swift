#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// How a gRPC call ended: its status name, code and the server's message.
struct GRPCStatusSection: View {
    let status: GRPCStatus

    var body: some View {
        let color = GRPCPresentation.statusColor(status)
        DetailSection("gRPC Status") {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(status.name).font(.subheadline.weight(.bold).monospaced()).foregroundStyle(color)
                    Text("\(status.code)").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                if let message = status.message {
                    Text(message).font(.subheadline).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(color.opacity(0.1), in: .rect(cornerRadius: 10))
        }
    }
}
#endif
