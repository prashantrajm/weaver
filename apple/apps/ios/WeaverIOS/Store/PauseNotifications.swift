#if os(iOS)
import Foundation
import UserNotifications
import WeaverCore

/// Answers the notifications the tunnel posts for its pauses. Resume and
/// Drop work from the notification itself; a tap opens the pause in the app.
@MainActor
public final class PauseNotifications: NSObject, ObservableObject {
    public static let shared = PauseNotifications()
    /// The pause a tapped notification asks to show.
    @Published var opening: UUID?

    /// Call at launch, before the notification that launched the app is
    /// handed over.
    public func install() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: PauseAlert.category, actions: [
                UNNotificationAction(identifier: PauseAlert.resumeAction, title: "Resume"),
                UNNotificationAction(identifier: PauseAlert.dropAction, title: "Drop", options: .destructive),
            ], intentIdentifiers: []),
        ])
    }

    /// Asks once; later calls return the first answer.
    func requestPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    nonisolated static func answer(_ id: UUID, drop: Bool) {
        guard let directory = AppGroup.breakpointsURL else { return }
        let shared = SharedBreakpoints(directory: directory)
        guard let hit = shared.paused().first(where: { $0.id == id }) else { return }
        try? shared.decide(id, drop ? .drop : .resume(hit))
    }
}

extension PauseNotifications: UNUserNotificationCenterDelegate {
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        // In front, the app opens the pause itself.
        notification.request.content.categoryIdentifier == PauseAlert.category ? [] : [.banner, .sound]
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse) async {
        guard let id = PauseAlert.pauseID(in: response.notification.request.content.userInfo) else { return }
        switch response.actionIdentifier {
        case PauseAlert.resumeAction: Self.answer(id, drop: false)
        case PauseAlert.dropAction: Self.answer(id, drop: true)
        case UNNotificationDefaultActionIdentifier: await MainActor.run { opening = id }
        default: break
        }
    }
}
#endif
