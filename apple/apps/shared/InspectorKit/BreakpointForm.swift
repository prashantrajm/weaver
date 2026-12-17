import Foundation
import WeaverCore

/// One breakpoint rule being edited. A new rule is dropped again on cancel.
@MainActor
public final class BreakpointForm: ObservableObject, Identifiable {
    public let id: UUID
    public let isNew: Bool
    @Published public var isEnabled: Bool
    /// Empty matches any method.
    @Published public var method: String
    @Published public var url: String
    @Published public var pausesRequest: Bool
    @Published public var pausesResponse: Bool

    public init(rule: BreakpointRule, isNew: Bool) {
        id = rule.id
        self.isNew = isNew
        isEnabled = rule.isEnabled
        method = rule.method ?? ""
        url = rule.url
        pausesRequest = rule.pausesRequest
        pausesResponse = rule.pausesResponse
    }

    public static func blank() -> BreakpointForm {
        BreakpointForm(rule: BreakpointRule(url: ""), isNew: true)
    }

    public var canSave: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty && (pausesRequest || pausesResponse)
    }

    public var rule: BreakpointRule? {
        guard canSave else { return nil }
        return BreakpointRule(id: id, isEnabled: isEnabled, method: method.isEmpty ? nil : method,
                              url: url.trimmingCharacters(in: .whitespaces),
                              pausesRequest: pausesRequest, pausesResponse: pausesResponse)
    }
}

extension BreakpointStore {
    public func save(_ form: BreakpointForm) {
        if let rule = form.rule { save(rule) }
    }

    public func discard(_ form: BreakpointForm) {
        if form.isNew, let rule = rule(withID: form.id) { remove(rule) }
    }
}

public enum BreakpointPresentation {
    public static func label(_ stage: BreakpointStage) -> String {
        switch stage {
        case .request: "Paused before sending"
        case .response: "Paused before the app gets it"
        }
    }

    /// "Request", "Response" or "Request & response".
    public static func stages(of rule: BreakpointRule) -> String {
        switch (rule.pausesRequest, rule.pausesResponse) {
        case (true, true): "Request & response"
        case (false, true): "Response"
        default: "Request"
        }
    }
}
