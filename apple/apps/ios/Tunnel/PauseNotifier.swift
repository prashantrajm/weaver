import UserNotifications
import WeaverCore

/// Posts a notification for each pause the tunnel holds, so it is seen while
/// another app is in front, and takes it away once the pause is answered.
/// Used from one queue.
final class PauseNotifier: @unchecked Sendable {
    private let center = UNUserNotificationCenter.current()
    private var posted: Set<UUID> = []

    init() {
        // Left by a run that ended without answering its pauses.
        center.getDeliveredNotifications { notes in
            let stale = notes.filter { $0.request.content.categoryIdentifier == PauseAlert.category }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: stale.map(\.request.identifier))
        }
    }

    func update(_ hits: [BreakpointHit]) {
        let waiting = Set(hits.map(\.id))
        let answered = posted.subtracting(waiting).map(\.uuidString)
        if !answered.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: answered)
            center.removeDeliveredNotifications(withIdentifiers: answered)
        }
        for hit in hits where !posted.contains(hit.id) {
            let content = UNMutableNotificationContent()
            content.title = PauseAlert.title(for: hit)
            content.body = PauseAlert.body(for: hit)
            content.sound = .default
            content.categoryIdentifier = PauseAlert.category
            content.threadIdentifier = PauseAlert.category
            content.userInfo = PauseAlert.userInfo(for: hit)
            center.add(UNNotificationRequest(identifier: hit.id.uuidString, content: content, trigger: nil))
        }
        posted = waiting
    }
}
