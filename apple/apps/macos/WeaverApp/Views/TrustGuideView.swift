import SwiftUI
import InspectorKit

/// Shown in the content area while this Mac's capture is on but the CA isn't
/// trusted yet, so trusting it doesn't depend on finding the sidebar control.
struct TrustGuideView: View {
    @EnvironmentObject var controller: CaptureController

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.brand)
                .frame(width: 56, height: 56)
                .background(.raised, in: .circle)

            VStack(spacing: 6) {
                Text("Trust Weaver's certificate")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.ink)
                Text("Weaver reads HTTPS with a certificate it created on this Mac. macOS has to trust it once before requests from this Mac's apps can be captured.")
                    .font(.system(size: 12.5)).foregroundStyle(.inkMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                step(1, "Click Trust Certificate below")
                step(2, "Confirm with Touch ID or your password")
                step(3, controller.isRunning ? "Browse, and requests appear here" : "Start capture and browse")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.raised.opacity(0.6), in: .rect(cornerRadius: 10))

            VStack(spacing: 10) {
                Button(action: controller.installAndTrustCA) {
                    HStack(spacing: 8) {
                        if controller.isTrustingCA {
                            ProgressView().controlSize(.small)
                            Text("Waiting for macOS…")
                        } else {
                            Image(systemName: "checkmark.seal.fill")
                            Text("Trust Certificate…")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill(.brand))

                if controller.trustAttemptFailed {
                    Label("macOS didn't trust the certificate. Try again and confirm the prompt.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.warning)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button("Only capturing a phone? Turn off This Mac") {
                    controller.captureThisMac = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.inkFaint)
            }

            Text("The certificate and its key never leave this Mac.")
                .font(.system(size: 11)).foregroundStyle(.inkFaint)
        }
        .frame(maxWidth: 380)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.ink)
                .frame(width: 20, height: 20)
                .background(.raisedStrong, in: .circle)
            Text(text).font(.system(size: 12.5)).foregroundStyle(.ink)
        }
    }
}
