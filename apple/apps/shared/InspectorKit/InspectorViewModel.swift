import Combine
import Foundation
import SwiftUI
import WeaverCore

/// View model for the main inspector screen. Owns the screen's UI state
/// (search, filters, sidebar selection, row selection) and all
/// derivation of the visible flow list and sidebar groups from the session's
/// captured flows. Views bind to this and stay presentation-only; the captured
/// data itself lives in the session store (macOS: `CaptureController`,
/// iOS: `IOSCaptureStore`). Shared by both Apple apps.
@MainActor
public final class InspectorViewModel: ObservableObject {
    public let search = FlowSearchModel()
    @Published public var filter = FlowFilter()
    @Published public var typeFilter: FlowKind? = nil
    @Published public var sidebarSelection: SidebarSelection = .allTraffic
    @Published public var selectedFlowID: Flow.ID?

    private var searchObserver: AnyCancellable?

    public init() {
        // Views observe this object, not the nested one.
        searchObserver = search.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    public var searchText: String {
        get { search.query }
        set { search.query = newValue }
    }

    public var searchScope: FlowSearchScope {
        get { search.scope }
        set { search.scope = newValue }
    }

    /// Flows matching the current sidebar selection, filters, and search.
    public func filtered(_ flows: [Flow], marks: FlowMarks? = nil) -> [Flow] {
        flows.filter { flow in
            switch sidebarSelection {
            case .allTraffic: break
            case .saved: return false
            case .marked: if marks?.isMarked(flow.id) != true { return false }
            case .app(let name): if flow.appDisplayName != name { return false }
            case .domain(let host): if flow.host != host { return false }
            }
            return passesFilters(flow) && search.matches(flow, marks: marks)
        }
    }

    /// Whether `flow` meets the type tab and the filter, whatever the search.
    public func passesFilters(_ flow: Flow) -> Bool {
        (typeFilter == nil || flow.kind == typeFilter) && filter.matches(flow)
    }

    public var hasFilters: Bool { typeFilter != nil || filter.isActive }

    /// Turns off everything that narrows the list except the sidebar.
    public func clearFilters() {
        typeFilter = nil
        filter = FlowFilter()
        searchText = ""
    }

    /// The currently selected flow, resolved against the live flow list.
    public func selectedFlow(in flows: [Flow]) -> Flow? {
        flows.first { $0.id == selectedFlowID }
    }

    /// Traffic grouped by client app, most-active first. Groups backed by a
    /// resolved local process carry its bundle path so the sidebar can show
    /// the real app icon.
    public func appGroups(_ flows: [Flow]) -> [FlowGroup] {
        group(flows, by: { $0.appDisplayName }, bundlePath: { $0.clientProcess?.bundlePath })
    }

    /// Traffic grouped by host, most-active first.
    public func domainGroups(_ flows: [Flow]) -> [FlowGroup] {
        group(flows, by: { $0.host })
    }

    private func group(_ flows: [Flow], by key: (Flow) -> String,
                       bundlePath: (Flow) -> String? = { _ in nil }) -> [FlowGroup] {
        var counts: [String: Int] = [:]
        var paths: [String: String] = [:]
        var failures: [String: Int] = [:]
        var latest: [String: Date] = [:]
        for flow in flows {
            let k = key(flow)
            counts[k, default: 0] += 1
            if FlowFilter.Status.failed.matches(flow) || (flow.statusCode ?? 0) >= 400 { failures[k, default: 0] += 1 }
            latest[k] = max(latest[k] ?? .distantPast, flow.startedAt)
            if paths[k] == nil, let path = bundlePath(flow) { paths[k] = path }
        }
        return counts
            .sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
            .map { FlowGroup(name: $0.key, count: $0.value, bundlePath: paths[$0.key],
                             failures: failures[$0.key] ?? 0, latest: latest[$0.key]) }
    }
}

/// A named group of flows (by app or domain) with its request count.
public struct FlowGroup: Identifiable, Hashable {
    public let name: String
    public let count: Int
    /// `.app` bundle path when the group is a resolved local process (macOS).
    public let bundlePath: String?
    /// Requests that failed or were answered with a 4xx or 5xx.
    public let failures: Int
    public let latest: Date?
    public var id: String { name }
    public init(name: String, count: Int, bundlePath: String? = nil, failures: Int = 0, latest: Date? = nil) {
        self.name = name
        self.count = count
        self.bundlePath = bundlePath
        self.failures = failures
        self.latest = latest
    }
}

/// What the sidebar is filtering the traffic list by.
public enum SidebarSelection: Hashable {
    case allTraffic
    /// Pinned, highlighted or with a note.
    case marked
    /// Kept in `SavedRequests`, apart from the captured traffic.
    case saved
    case app(String)
    case domain(String)
}
