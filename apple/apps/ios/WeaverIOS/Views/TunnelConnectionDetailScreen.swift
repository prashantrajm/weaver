#if os(iOS)
import SwiftUI
import InspectorKit

/// Detail for one captured tunnel connection. Iteration 1 is connection-level
/// (no decrypted request/response yet), so this shows what the packet stack
/// actually knows — endpoint, protocol, live/closed state, byte counts — and is
/// honest that full HTTP bodies arrive once CA decryption lands. It reads the
/// live record from the poller by id, so byte counts keep ticking while open.
struct TunnelConnectionDetailScreen: View {
    @EnvironmentObject var captures: TunnelCaptureReader
    let recordID: UUID

    private var record: TunnelCaptureRecord? {
        captures.records.first { $0.id == recordID }
    }

    var body: some View {
        Group {
            if let record {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header(record)
                        factsCard(record)
                        DecryptionNote(port: record.port, proto: record.proto)
                    }
                    .padding(16)
                }
            } else {
                EmptyState("Connection cleared", message: "This connection is no longer in the capture list.")
            }
        }
        .screen(record?.host ?? "Connection", subtitle: record.map(TunnelConnectionStyle.kind))
        .onAppear { captures.startPolling() }
    }

    private func header(_ record: TunnelCaptureRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: TunnelConnectionStyle.icon(record))
                    .font(.system(size: 22)).foregroundStyle(.inkMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.host)
                        .font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(TunnelConnectionStyle.kind(record))
                        .font(.caption).foregroundStyle(.inkMuted)
                }
                Spacer()
                statusPill(record)
            }
        }
        .card()
    }

    private func statusPill(_ record: TunnelCaptureRecord) -> some View {
        HStack(spacing: 5) {
            Circle().fill(record.closed ? Color.inkMuted : Color.success).frame(width: 8, height: 8)
            Text(record.closed ? "Closed" : "Live")
                .font(.caption.weight(.semibold))
                .foregroundStyle(record.closed ? Color.inkMuted : Color.success)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.raised, in: .capsule)
    }

    private func factsCard(_ record: TunnelCaptureRecord) -> some View {
        Panel {
            factRow("Host", record.host)
            factRow("Destination IP", record.destIP)
            factRow("Port", String(record.port))
            factRow("Protocol", record.proto)
            factRow("Sent", FlowPresentation.byteString(record.bytesUp))
            factRow("Received", FlowPresentation.byteString(record.bytesDown))
            factRow("Started", record.startedAt.formatted(date: .omitted, time: .standard))
        }
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(.inkMuted)
            Spacer()
            Text(value).font(.subheadline.monospaced())
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
        }
        .panelPadding()
    }
}

/// Honest explainer about why there's no request/response body yet, tuned to
/// what this specific connection is.
private struct DecryptionNote: View {
    let port: Int
    let proto: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(.inkMuted)
            Text(message).font(.caption).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .card()
    }

    private var message: String {
        if proto == "UDP" && port == 443 {
            return "This is QUIC (HTTP/3 over UDP). QUIC can't be decrypted by a proxy — it's part of the honest ceiling. The connection is captured; its contents aren't."
        }
        if port == 443 {
            return "This HTTPS connection is captured at the packet level. Decrypting it into full request/response — headers and body — needs the CA-based TLS interception that's the next build step."
        }
        if proto == "UDP" && port == 53 {
            return "A DNS lookup relayed through the tunnel. Full query/answer parsing is a later nicety."
        }
        if proto == "TCP" && port == 80 {
            return "The app sent this without using the system proxy, so only the first request line was read. Headers and bodies aren't available."
        }
        return "Captured at the connection level. Full HTTP request/response inspection arrives with the decryption step."
    }
}
#endif
