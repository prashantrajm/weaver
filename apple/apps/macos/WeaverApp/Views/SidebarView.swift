import SwiftUI
import WeaverCore
import InspectorKit

/// Left sidebar: traffic grouped by client app and by domain — the core
/// app-and-domain mental model (M1.3). Counts update live. Grouping and selection
/// state live in `InspectorViewModel`; this view renders them.
struct SidebarView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var marks: FlowMarks
    @EnvironmentObject var saved: SavedRequests
    @ObservedObject var model: InspectorViewModel

    var body: some View {
        let apps = model.appGroups(controller.flows)
        let domains = model.domainGroups(controller.flows)

        List(selection: Binding(
            get: { model.sidebarSelection },
            set: { if let value = $0 { model.sidebarSelection = value } }
        )) {
            Label("All Traffic", systemImage: "globe")
                .tag(SidebarSelection.allTraffic)
            rowLabel("Marked", count: controller.flows.count { marks.isMarked($0.id) }, icon: "pin")
                .tag(SidebarSelection.marked)
            rowLabel("Saved", count: saved.requests.count, icon: "bookmark")
                .tag(SidebarSelection.saved)

            Section("Apps") {
                ForEach(apps) { item in
                    appRow(item)
                        .tag(SidebarSelection.app(item.name))
                        .contextMenu {
                            Button("Clear \(item.name) requests (\(item.count))", role: .destructive) {
                                controller.clearApp(item.name)
                                if model.sidebarSelection == .app(item.name) { model.sidebarSelection = .allTraffic }
                            }
                            .disabled(controller.session != nil)
                        }
                }
            }

            Section("Domains") {
                ForEach(domains) { item in
                    rowLabel(item.name, count: item.count, icon: "network")
                        .tag(SidebarSelection.domain(item.name))
                        .contextMenu {
                            Button("Clear \(item.name) requests (\(item.count))", role: .destructive) {
                                controller.clearDomain(item.name)
                                if model.sidebarSelection == .domain(item.name) { model.sidebarSelection = .allTraffic }
                            }
                            .disabled(controller.session != nil)
                            Button("Bypass \(item.name)") { controller.addBypass(item.name) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
    }

    /// A resolved local app gets its real icon; User-Agent groups (devices,
    /// unknown processes) keep the generic glyph.
    private func appRow(_ item: FlowGroup) -> some View {
        HStack {
            if let path = item.bundlePath {
                Label {
                    Text(item.name).lineLimit(1)
                } icon: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                        .resizable()
                        .frame(width: 16, height: 16)
                }
            } else {
                Label(item.name, systemImage: "app.dashed").lineLimit(1)
            }
            Spacer()
            countBadge(item.count)
        }
    }

    private func rowLabel(_ name: String, count: Int, icon: String) -> some View {
        HStack {
            Label(name, systemImage: icon)
                .lineLimit(1)
            Spacer()
            countBadge(count)
        }
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}
