#if os(iOS)
import SwiftUI
import InspectorKit

/// The floating bar at the bottom: sections on the left, capture on the right.
/// The last button opens the bar into a menu of every place in the app.
struct Dock: View {
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var store: IOSCaptureStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var marks: FlowMarks
    @Namespace private var selection

    static let height: CGFloat = 60
    private var isOpen: Bool { navigator.isMenuOpen }

    var body: some View {
        ZStack(alignment: .bottom) {
            if isOpen {
                Color.canvas.opacity(0.6).ignoresSafeArea()
                    .onTapGesture(perform: toggleMenu)
                    .transition(.opacity)
                    .accessibilityLabel("Close menu")
                    .accessibilityAddTraits(.isButton)
            }
            HStack(alignment: .bottom, spacing: 10) {
                VStack(spacing: 0) {
                    if isOpen { menu } else { bar }
                }
                .frame(maxWidth: 320)
                .clipShape(.rect(cornerRadius: 30))
                .floatingSurface(.rect(cornerRadius: 30))
                CaptureButton()
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 4)
            .padding(.top, 24)
            .background { if !isOpen { BottomFade() } }
        }
        .sensoryFeedback(.selection, trigger: navigator.section)
        .sensoryFeedback(.impact(weight: .light), trigger: isOpen)
    }

    private func toggleMenu() {
        withAnimation(.spring(duration: 0.32, bounce: 0.16)) { navigator.isMenuOpen.toggle() }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(Navigator.Section.allCases, id: \.self) { section in
                let isSelected = navigator.section == section
                Button {
                    withAnimation(.snappy(duration: 0.22)) { navigator.show(section) }
                } label: {
                    Image(systemName: section.icon)
                        .symbolVariant(isSelected && section != .traffic ? .fill : .none)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(isSelected ? Color.ink : .inkMuted)
                        .frame(maxWidth: .infinity, minHeight: Self.height - 10)
                        .background {
                            if isSelected {
                                Capsule().fill(.raisedStrong)
                                    .matchedGeometryEffect(id: "section", in: selection)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(section.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Button(action: toggleMenu) {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: Self.height - 10)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All sections")
        }
        .padding(5)
        .transition(.opacity)
    }

    private var menu: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Weaver").font(.headline).foregroundStyle(.ink)
                    Text(tunnel.statusText).font(.caption).foregroundStyle(.inkMuted)
                }
                Spacer()
                Button(action: toggleMenu) {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.inkMuted)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.press)
                .accessibilityLabel("Close menu")
            }
            .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 6)
            Hairline().padding(.horizontal, 4).padding(.bottom, 6)
            row("Traffic", icon: "arrow.left.arrow.right", count: store.flows.count,
                isSelected: navigator.section == .traffic) { navigator.show(.traffic) }
            row("Marked", icon: "pin", count: store.flows.count { marks.isMarked($0.id) }) { navigator.openMarked() }
            row("Saved", icon: "bookmark", isSelected: navigator.section == .saved) { navigator.show(.saved) }
            row("Certificates", icon: "checkmark.seal", needsAttention: store.trustStatus != .trusted) {
                navigator.openSetting(.certificates)
            }
            row("Bypass List", icon: "arrow.triangle.branch") { navigator.openSetting(.hostList(.bypass)) }
            row("Setup Guide", icon: "book") { navigator.openSetting(.setupGuide) }
            row("Settings", icon: "gearshape", isSelected: navigator.section == .settings) { navigator.show(.settings) }
        }
        .padding(10)
        .transition(.opacity)
    }

    private func row(_ title: String, icon: String, count: Int = 0, needsAttention: Bool = false,
                     isSelected: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(duration: 0.3, bounce: 0.1), action)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 24)
                Text(title).font(.body)
                Spacer()
                if needsAttention {
                    Circle().fill(.warning).frame(width: 7, height: 7).accessibilityLabel("Needs attention")
                } else if count > 0 {
                    Text("\(count)").font(.footnote.monospacedDigit()).foregroundStyle(.inkFaint)
                }
            }
            .foregroundStyle(.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(isSelected ? Color.raisedStrong : .clear, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Fades content out beneath a floating bar, down to the screen's edge.
struct BottomFade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .canvas.opacity(0), location: 0),
                               .init(color: .canvas.opacity(0.9), location: 0.55),
                               .init(color: .canvas, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

/// Starts and stops the capture VPN.
private struct CaptureButton: View {
    @EnvironmentObject private var store: IOSCaptureStore
    @EnvironmentObject private var tunnel: TunnelController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        Button {
            Task { await tunnel.toggle() }
        } label: {
            Group {
                if tunnel.isTransitioning {
                    ProgressView().tint(.ink)
                } else {
                    Image(systemName: tunnel.isActive ? "stop.fill" : "play.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tunnel.isActive ? Color.danger : .white)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: Dock.height, height: Dock.height)
            .floatingSurface(.circle, fill: tunnel.isActive || tunnel.isTransitioning ? .floating : .brandFill)
            .overlay {
                if tunnel.status == .connected {
                    Circle().stroke(.success, lineWidth: 1.5)
                        .scaleEffect(isPulsing ? 1.28 : 1)
                        .opacity(isPulsing ? 0 : 0.8)
                        .onAppear {
                            guard !reduceMotion else { return }
                            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { isPulsing = true }
                        }
                        .onDisappear { isPulsing = false }
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.circle)
        }
        .buttonStyle(.press)
        .disabled(tunnel.isTransitioning || store.authority == nil)
        .accessibilityLabel(tunnel.isActive ? "Stop capturing" : "Start capturing")
        .sensoryFeedback(.impact, trigger: tunnel.isActive)
    }
}
#endif
