import SwiftUI

/// Manage the bypass list: hosts here are tunnelled without decryption, so
/// pinned apps keep working and noisy hosts stay out of capture.
struct BypassEditorView: View {
    @EnvironmentObject var controller: CaptureController
    @Environment(\.dismiss) private var dismiss
    @State private var newPattern = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bypass list")
                .font(.headline)
            Text("Hosts here are tunnelled through without decryption — use it for pinned apps (so they keep working) and hosts you don't want to inspect. Wildcards like `*.example.com` are supported.")
                .font(.caption)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                TextField("host or *.domain", text: $newPattern)
                    .fieldSurface()
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.pill)
                    .disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if controller.bypassList.isEmpty {
                Text("No bypassed hosts yet.")
                    .font(.caption).foregroundStyle(.inkFaint)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                List {
                    ForEach(controller.bypassList, id: \.self) { pattern in
                        HStack {
                            Image(systemName: "lock.open").foregroundStyle(.inkMuted).font(.caption)
                            Text(pattern).font(.system(size: 12, design: .monospaced))
                            Spacer()
                            Button {
                                controller.removeBypass(pattern)
                            } label: {
                                Image(systemName: "xmark").foregroundStyle(.inkFaint)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .frame(minHeight: 140, maxHeight: 240)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.pill(.primary))
            }
        }
        .padding(16)
        .frame(width: 420)
        .background(Color.floating.padding(-80))
    }

    private func add() {
        controller.addBypass(newPattern)
        newPattern = ""
    }
}
