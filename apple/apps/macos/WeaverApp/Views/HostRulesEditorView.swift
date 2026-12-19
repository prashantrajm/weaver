import SwiftUI

/// The bypass, block and allow lists, one tab each.
struct HostRulesEditorView: View {
    enum Tab: CaseIterable { case bypass, block, allow }

    @EnvironmentObject var controller: CaptureController
    @Environment(\.dismiss) private var dismiss
    @State var tab: Tab = .bypass
    var isEmbedded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TabStrip(options: Tab.allCases, selection: $tab) { title($0) }
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            switch tab {
            case .bypass:
                RuleListEditor(list: .bypass, placeholder: "host or *.domain",
                               emptyText: "No bypassed hosts yet.", icon: "lock.open")
            case .block:
                RuleListEditor(list: .block, placeholder: "host or *.domain",
                               emptyText: "No blocked hosts.", icon: "nosign")
            case .allow:
                RuleListEditor(list: .allow, placeholder: "host or *.domain",
                               emptyText: "No hosts listed.", icon: "checkmark.circle")
                Text("Apps").font(.caption.weight(.medium)).foregroundStyle(.inkMuted)
                RuleListEditor(list: .allowApps, placeholder: "app name or bundle ID",
                               emptyText: "No apps listed.", icon: "app")
            }

            if !isEmbedded {
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.pill(.primary))
                }
            }
        }
        .popoverChrome(width: 420, isEmbedded: isEmbedded)
    }

    private func title(_ tab: Tab) -> String {
        switch tab {
        case .bypass: "Bypass (\(controller.bypassList.count))"
        case .block: "Block (\(controller.blockList.count))"
        case .allow: "Allow (\(controller.allowList.count + controller.allowedApps.count))"
        }
    }

    private var explanation: String {
        switch tab {
        case .bypass:
            "Tunnelled through without decryption. Use it for pinned apps (so they keep working) and hosts you don't want to inspect. Wildcards like `*.example.com` are supported."
        case .block:
            "Requests to these hosts are refused with 403 and never leave this Mac. They still show in the capture, marked Blocked."
        case .allow:
            "When this list isn't empty, only these hosts and apps are captured. Everything else passes through untouched and isn't listed. Apps are matched on this Mac only."
        }
    }
}

private struct RuleListEditor: View {
    let list: CaptureController.RuleList
    let placeholder: String
    let emptyText: String
    let icon: String

    @EnvironmentObject var controller: CaptureController
    @State private var newEntry = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(placeholder, text: $newEntry)
                    .fieldSurface()
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.pill)
                    .disabled(newEntry.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            let entries = controller.entries(in: list)
            if entries.isEmpty {
                Text(emptyText)
                    .font(.caption).foregroundStyle(.inkFaint)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                List {
                    ForEach(entries, id: \.self) { entry in
                        HStack {
                            Image(systemName: icon).foregroundStyle(.inkMuted).font(.caption)
                            Text(entry).font(.system(size: 12, design: .monospaced))
                            Spacer()
                            Button {
                                controller.remove(entry, from: list)
                            } label: {
                                Image(systemName: "xmark").foregroundStyle(.inkFaint)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(entry)")
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .frame(minHeight: 100, maxHeight: 200)
            }
        }
    }

    private func add() {
        controller.add(newEntry, to: list)
        newEntry = ""
    }
}
