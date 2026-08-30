import Foundation
import UserNotifications

@MainActor
protocol UserNotificationServing: AnyObject {
    var isAvailable: Bool { get }
    var onAvailabilityChange: ((Bool) -> Void)? { get set }

    func refreshAvailability()
    func requestAuthorization()
    func send(title: String, body: String)
}

@MainActor
final class SystemUserNotificationService: NSObject, UserNotificationServing, UNUserNotificationCenterDelegate {
    private let notificationCenter: UNUserNotificationCenter

    private(set) var isAvailable = false
    var onAvailabilityChange: ((Bool) -> Void)?

    init(notificationCenter: UNUserNotificationCenter = .current()) {
        self.notificationCenter = notificationCenter
        super.init()
        notificationCenter.delegate = self
    }

    func refreshAvailability() {
        Task { [weak self, notificationCenter] in
            let settings = await notificationCenter.notificationSettings()
            self?.updateAvailability(settings.authorizationStatus == .authorized)
        }
    }

    func requestAuthorization() {
        Task { [weak self, notificationCenter] in
            _ = try? await notificationCenter.requestAuthorization(options: [.alert, .sound])
            self?.refreshAvailability()
        }
    }

    func send(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        Task { [notificationCenter] in
            let settings = await notificationCenter.notificationSettings()
            guard settings.authorizationStatus == .authorized else {
                return
            }
            try? await notificationCenter.add(request)
        }
    }

    private func updateAvailability(_ isAvailable: Bool) {
        self.isAvailable = isAvailable
        onAvailabilityChange?(isAvailable)
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
