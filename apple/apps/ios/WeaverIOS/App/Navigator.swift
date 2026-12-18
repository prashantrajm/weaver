#if os(iOS)
import SwiftUI
import InspectorKit

/// Screens that can be opened from anywhere, the dock's menu included.
enum Route: Hashable {
    case certificates, setupGuide, wifiProxy
    case hostList(IOSCaptureStore.RuleList)
    case mapLocal
    case breakpoints
}

/// Which section is showing and what is pushed in each.
@MainActor
final class Navigator: ObservableObject {
    enum Section: CaseIterable, Hashable {
        case traffic, saved, settings

        var title: String {
            switch self {
            case .traffic: return "Traffic"
            case .saved: return "Saved"
            case .settings: return "Settings"
            }
        }
        var icon: String {
            switch self {
            case .traffic: return "arrow.left.arrow.right"
            case .saved: return "bookmark"
            case .settings: return "gearshape"
            }
        }
    }

    @Published var section: Section = .traffic
    @Published var traffic = NavigationPath()
    @Published var saved = NavigationPath()
    @Published var settings = NavigationPath()
    @Published var isMenuOpen = false
    /// Bumped by the dock's search button; the section's screen opens its search.
    @Published private(set) var searchRequests: [Section: Int] = [:]

    /// The dock gives its place up to the pushed screen's own bar.
    var isAtRoot: Bool {
        switch section {
        case .traffic: return traffic.isEmpty
        case .saved: return saved.isEmpty
        case .settings: return settings.isEmpty
        }
    }

    var canSearch: Bool { section != .settings && isAtRoot }

    func requestSearch() {
        searchRequests[section, default: 0] += 1
    }

    func searchActivation(_ section: Section) -> Int { searchRequests[section, default: 0] }

    func show(_ section: Section) {
        self.section = section
        isMenuOpen = false
    }

    func openSetting(_ route: Route) {
        show(.settings)
        settings = NavigationPath([route])
    }

    func openMarked() {
        show(.traffic)
        traffic = NavigationPath([SidebarSelection.marked])
    }
}

extension View {
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .certificates: CertificateScreen()
            case .setupGuide: SetupGuideScreen()
            case .hostList(let list): HostListScreen(list: list)
            case .wifiProxy: WiFiProxyScreen()
            case .mapLocal: MapLocalScreen()
            case .breakpoints: BreakpointsScreen()
            }
        }
    }
}
#endif
