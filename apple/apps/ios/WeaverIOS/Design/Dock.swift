#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// The floating bar at the bottom, in three parts: a round button that opens
/// the menu of every place in the app, a pill for what the current section is
/// about with capture's start and stop, and a round search button.
struct Dock: View {
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var store: IOSCaptureStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var marks: FlowMarks

    static let height: CGFloat = 60
    @Namespace private var parts
    @Namespace private var tabSelection
    /// Folded, the bar shows the tabs; unfolded, the current tab shrinks to a
    /// circle and the capture orb opens into the section's pill.
    @State private var isUnfolded = false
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
            // Each part's surface is matched by id, so the tab bar shrinks into
            // the circle, the orb stretches into the pill, and the menu grows
            // out of either.
            Group {
                if isOpen {
                    menu
                        .frame(maxWidth: 360)
                        .clipShape(.rect(cornerRadius: 30))
                        .dockPart("places", in: parts)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                } else {
                    // Search keeps its place on the right in both states.
                    HStack(spacing: 8) {
                        if isUnfolded { unfolded } else { folded }
                        if navigator.canSearch { searchButton }
                    }
                    .animation(.spring(duration: 0.26, bounce: 0.15), value: navigator.canSearch)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
            .padding(.top, 24)
            .background { if !isOpen { BottomFade() } }
        }
        .sensoryFeedback(.selection, trigger: navigator.section)
        .sensoryFeedback(.impact(weight: .light), trigger: isOpen)
        .sensoryFeedback(.impact(weight: .light), trigger: isUnfolded)
    }

    /// The orb is capture's own button: when it's off, the tap that opens the
    /// pill also starts it.
    private func openOrb() {
        if !tunnel.isActive, !tunnel.isTransitioning, store.authority != nil {
            Task { await store.startCapture(tunnel) }
        }
        setUnfolded(true)
    }

    private func setUnfolded(_ unfolded: Bool) {
        withAnimation(.spring(duration: 0.3, bounce: 0.15)) { isUnfolded = unfolded }
    }

    /// Parts fade through a blur while the surface beneath them changes shape.
    private var morph: AnyTransition {
        AnyTransition(.blurReplace).combined(with: .scale(scale: 0.92))
    }

    @ViewBuilder
    private var folded: some View {
        HStack(spacing: 0) {
            ForEach(Navigator.Section.allCases, id: \.self) { section in
                tab(section)
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
        .dockPart("places", in: parts)
        .onLongPressGesture(perform: toggleMenu)
        .transition(morph)

        Button(action: openOrb) {
            CaptureOrb()
                .frame(width: Self.height, height: Self.height)
                .dockPart("accessory", in: parts)
                .contentShape(.circle)
        }
        .buttonStyle(.press)
        .accessibilityLabel(tunnel.isActive ? "Show capture" : "Start capturing")
        .transition(morph)
    }

    private func tab(_ section: Navigator.Section) -> some View {
        let isSelected = navigator.section == section
        return Button {
            withAnimation(.snappy(duration: 0.18)) { navigator.show(section) }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: section.icon)
                    .symbolVariant(isSelected && section != .traffic ? .fill : .none)
                    .font(.system(size: 17, weight: .semibold))
                Text(section.title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(isSelected ? Color.brand : .inkMuted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isSelected {
                    Capsule().fill(Color.ink.opacity(0.08))
                        .matchedGeometryEffect(id: "tab", in: tabSelection)
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var unfolded: some View {
        Button { setUnfolded(false) } label: {
            Image(systemName: navigator.section.icon)
                .symbolVariant(navigator.section == .traffic ? .none : .fill)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.brand)
                .frame(width: Self.height, height: Self.height)
                .dockPart("places", in: parts)
                .contentShape(.circle)
        }
        .buttonStyle(.press)
        .simultaneousGesture(LongPressGesture().onEnded { _ in toggleMenu() })
        .accessibilityLabel("Show tabs")
        .accessibilityHint("Touch and hold for every place in the app")
        .transition(morph)

        DockAccessory(parts: parts)
            .transition(morph)
    }

    private var searchButton: some View {
        Button(action: navigator.requestSearch) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.ink)
                .frame(width: Self.height, height: Self.height)
                .dockPart("search", in: parts)
                .contentShape(.circle)
        }
        .buttonStyle(.press)
        .accessibilityLabel("Search \(navigator.section.title)")
        .transition(morph)
    }

    private func toggleMenu() {
        withAnimation(.spring(duration: 0.26, bounce: 0.15)) { navigator.isMenuOpen.toggle() }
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
            withAnimation(.spring(duration: 0.22, bounce: 0.1), action)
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

/// A dock part's surface. Every part shares the 30pt radius, so circle, pill,
/// bar and menu are one shape at different sizes and can turn into each other.
private struct DockPart: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .floatingSurface(.rect(cornerRadius: 30))
                .matchedGeometryEffect(id: id, in: namespace)
        }
    }
}

extension View {
    fileprivate func dockPart(_ id: String, in namespace: Namespace.ID) -> some View {
        modifier(DockPart(id: id, namespace: namespace))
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


/// The dock's middle: what the current section is about, which opens when
/// tapped, beside capture's start and stop.
private struct DockAccessory: View {
    let parts: Namespace.ID
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var store: IOSCaptureStore
    @EnvironmentObject private var saved: SavedRequests
    @EnvironmentObject private var tunnel: TunnelController

    private struct Content: Equatable {
        enum Art: Equatable { case host(String), symbol(String, Color) }
        var art: Art
        var title: String
        var detail: String
        var isLive = false
        var action: Action?
    }

    private enum Action: Equatable {
        case saved(SavedRequest.ID), route(Route), section(Navigator.Section)
    }

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if let content {
                    summary(content)
                } else {
                    TrafficPulse().padding(.leading, 9)
                }
            }
            .id(navigator.section)
            .transition(.blurReplace)
            CaptureToggle()
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, minHeight: Dock.height, maxHeight: Dock.height)
        .dockPart("accessory", in: parts)
        .animation(.snappy(duration: 0.18), value: navigator.section)
        .animation(.snappy(duration: 0.18), value: content)
    }

    private func summary(_ content: Content) -> some View {
        Button {
            content.action.map(perform)
        } label: {
            HStack(spacing: 11) {
                art(content)
                VStack(alignment: .leading, spacing: 1) {
                    Text(content.title)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.ink)
                    Text(content.detail)
                        .font(.caption).foregroundStyle(.inkMuted)
                        .contentTransition(.numericText())
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 9)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.press)
        .disabled(content.action == nil)
        .accessibilityElement(children: .combine)
    }

    private func art(_ content: Content) -> some View {
        Group {
            switch content.art {
            case .host(let host):
                HostAvatar(host, size: 42)
            case .symbol(let name, let color):
                Image(systemName: name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 42, height: 42)
                    .background(color.opacity(0.14), in: .circle)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if content.isLive {
                Circle().fill(.success).frame(width: 10, height: 10)
                    .overlay { Circle().stroke(.floating, lineWidth: 2) }
                    .accessibilityHidden(true)
            }
        }
    }

    private func perform(_ action: Action) {
        withAnimation(.snappy(duration: 0.22)) {
            switch action {
            case .saved(let id): navigator.saved.append(id)
            case .route(let route): navigator.openSetting(route)
            case .section(let section): navigator.show(section)
            }
        }
    }

    /// Traffic tells its story with motion instead.
    private var content: Content? {
        switch navigator.section {
        case .traffic: return nil
        case .saved: return savedContent
        case .settings: return settingsContent
        }
    }

    private var captureState: String {
        guard tunnel.isActive else { return tunnel.status == .invalid ? "Not set up" : "Not capturing" }
        return store.isRecording ? "Capturing" : "Paused"
    }

    private var savedContent: Content {
        guard let latest = saved.requests.max(by: { $0.savedAt < $1.savedAt }) else {
            return Content(art: .symbol("bookmark", .inkMuted), title: "Nothing saved yet",
                           detail: "Save a request to keep it here", action: .section(.traffic))
        }
        let host = URL(string: latest.url)?.host() ?? latest.url
        let count = saved.requests.count == 1 ? "1 saved" : "\(saved.requests.count) saved"
        return Content(art: .host(host), title: latest.name,
                       detail: "Last saved · \(count)", action: .saved(latest.id))
    }

    private var settingsContent: Content {
        switch store.trustStatus {
        case .trusted:
            let tools = activeTools
            return Content(art: .symbol("checkmark.seal.fill", .success),
                           title: tunnel.isActive ? captureState : "Ready to capture",
                           detail: tools.isEmpty ? tunnel.statusText : tools,
                           isLive: tunnel.status == .connected, action: .section(.traffic))
        case .installedNotTrusted:
            return Content(art: .symbol("exclamationmark.shield.fill", .warning), title: "Trust the certificate",
                           detail: "Turn on full trust to read HTTPS", action: .route(.certificates))
        case .unknown:
            return Content(art: .symbol("checkmark.seal", .warning), title: "Install the certificate",
                           detail: "Needed to read HTTPS", action: .route(.certificates))
        }
    }

    private var activeTools: String {
        var tools: [String] = []
        if store.breakpoints.enabledCount > 0 { tools.append("\(store.breakpoints.enabledCount) breakpoints") }
        if store.mapLocal.enabledCount > 0 { tools.append("\(store.mapLocal.enabledCount) mapped") }
        if !store.allowList.isEmpty { tools.append("allow list on") }
        return tools.joined(separator: " · ")
    }
}

/// Capture shown as motion: a live dot that ripples with every request, a
/// wave that runs higher the busier traffic is, and the running count.
private struct TrafficPulse: View {
    @EnvironmentObject private var store: IOSCaptureStore
    @EnvironmentObject private var tunnel: TunnelController

    private static let window = 3
    private var isLive: Bool { tunnel.status == .connected && store.isRecording }

    var body: some View {
        TimelineView(.periodic(from: .now, by: isLive ? 1 : 30)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            let activity = Self.activity(store.flows, now: now)
            HStack(spacing: 8) {
                LiveDot(state: dotState, pings: store.flows.count)
                Wave(level: isLive ? Self.level(activity) : 0, isLive: isLive)
                if !store.flows.isEmpty {
                    Text(store.flows.count, format: .number.notation(.compactName))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isLive ? Color.ink : .inkMuted)
                        .contentTransition(.numericText(value: Double(store.flows.count)))
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .animation(.snappy(duration: 0.22), value: store.flows.count)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private var dotState: LiveDot.State {
        guard tunnel.isActive else { return .off }
        return store.isRecording ? .live : .paused
    }

    private var accessibilityText: String {
        let state = tunnel.isActive ? (store.isRecording ? "Capturing" : "Paused") : "Not capturing"
        return "\(state), \(store.flows.count == 1 ? "1 request" : "\(store.flows.count) requests")"
    }

    /// How busy the last few seconds were, from a calm 0.15 up to 1.
    private static func level(_ counts: [Int]) -> Double {
        0.15 + 0.85 * min(1, Double(counts.reduce(0, +)) / 12)
    }

    /// Requests per second over the window, oldest first.
    private static func activity(_ flows: [Flow], now: Int) -> [Int] {
        var counts = [Int](repeating: 0, count: window)
        for flow in flows {
            let age = now - Int(flow.startedAt.timeIntervalSince1970)
            if age >= 0, age < window { counts[window - 1 - age] += 1 }
        }
        return counts
    }
}

/// Capture's state, folded into a circle beside the tabs.
private struct CaptureOrb: View {
    @EnvironmentObject private var store: IOSCaptureStore
    @EnvironmentObject private var tunnel: TunnelController

    var body: some View {
        LiveDot(state: tunnel.isActive ? (store.isRecording ? .live : .paused) : .off,
                pings: store.flows.count)
            .scaleEffect(1.25)
    }
}

/// Breathes while capturing and sends a ring out with every request.
private struct LiveDot: View {
    enum State { case live, paused, off }
    let state: State
    let pings: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.State private var isBreathing = false

    private var color: Color {
        switch state {
        case .live: return .success
        case .paused: return .caution
        case .off: return .inkFaint
        }
    }

    var body: some View {
        let animates = state == .live && !reduceMotion
        ZStack {
            Circle().fill(color.opacity(0.16))
                .scaleEffect(animates && isBreathing ? 1 : 0.7)
            Circle().fill(color).frame(width: 10, height: 10)
            if animates { Ripple(trigger: pings, color: color) }
        }
        .frame(width: 30, height: 30)
        .animation(.snappy, value: state)
        .onChange(of: animates, initial: true) { _, animates in
            isBreathing = false
            guard animates else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever()) { isBreathing = true }
        }
    }
}

private struct Ripple: View {
    let trigger: Int
    let color: Color

    var body: some View {
        Circle().stroke(color, lineWidth: 1.5)
            .keyframeAnimator(initialValue: 1.0, trigger: trigger) { ring, progress in
                ring.scaleEffect(0.35 + (1 - progress) * 0.85).opacity(progress)
            } keyframes: { _ in
                LinearKeyframe(0.9, duration: 0.01)
                CubicKeyframe(0, duration: 0.45)
            }
            .allowsHitTesting(false)
    }
}

/// Bars rippling in a continuous wave. Traffic only sets how high it runs,
/// and the height eases toward that, so it never jumps second to second.
private struct Wave: View {
    let level: Double
    let isLive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var eased = Eased()

    final class Eased { var value = 0.0 }

    private static let bars = 16

    var body: some View {
        TimelineView(.animation(paused: !isLive || reduceMotion)) { context in
            Canvas { canvas, size in
                eased.value += (level - eased.value) * 0.08
                let t = context.date.timeIntervalSinceReferenceDate
                let width: CGFloat = 3, step = size.width / CGFloat(Self.bars)
                for index in 0..<Self.bars {
                    let i = Double(index)
                    let wave = 0.5 + 0.5 * sin(t * 9 - i * 0.6)
                    let jitter = 0.65 + 0.35 * sin(t * 5.3 + i * 1.7)
                    let amount = isLive && !reduceMotion ? eased.value * wave * jitter : 0
                    let height = 4 + (size.height - 4) * amount
                    let rect = CGRect(x: CGFloat(index) * step + (step - width) / 2,
                                      y: (size.height - height) / 2, width: width, height: height)
                    let fade = 0.35 + 0.65 * i / Double(Self.bars - 1)
                    canvas.fill(Path(roundedRect: rect, cornerRadius: width / 2),
                                with: .color((isLive ? Color.brand : .inkFaint).opacity(isLive ? fade : 0.3)))
                }
            }
        }
        .frame(maxWidth: 80, maxHeight: 26)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// Starts and stops the capture VPN.
private struct CaptureToggle: View {
    @EnvironmentObject private var store: IOSCaptureStore
    @EnvironmentObject private var tunnel: TunnelController

    var body: some View {
        Button {
            Task { await store.toggleCapture(tunnel) }
        } label: {
            Group {
                if tunnel.isTransitioning {
                    ProgressView().tint(.ink)
                } else {
                    Image(systemName: tunnel.isActive ? "stop.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(tunnel.isActive ? Color.danger : .white)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 44, height: 44)
            .background(tunnel.isActive || tunnel.isTransitioning ? Color.raised : .brandFill, in: .circle)
            .contentShape(.circle)
        }
        .buttonStyle(.press)
        .disabled(tunnel.isTransitioning || store.authority == nil)
        .accessibilityLabel(tunnel.isActive ? "Stop capturing" : "Start capturing")
        .sensoryFeedback(.impact, trigger: tunnel.isActive)
    }
}
#endif
