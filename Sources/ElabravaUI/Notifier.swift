import Foundation
import UserNotifications
import os

/// Shows what a program asks for with OSC 9 or OSC 777 as a macOS
/// notification. macOS asks the person once; a request waits for that
/// answer, and a refusal is logged, never dropped without a word.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let log = Logger(subsystem: "me.parham1995.elabrava", category: "notifications")
    private var center: UNUserNotificationCenter?

    override init() {
        super.init()
        // UNUserNotificationCenter aborts the process outside an app bundle (`swift run`).
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        self.center = center
    }

    /// Asks macOS once, at launch, as Daftar for macOS does; a first request
    /// made only when a program asks was refused at once ("Notifications are
    /// not allowed for this application") with no dialog.
    func prepare() {
        guard let center else { return }
        let log = log
        Task {
            do {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                log.info("notifications allowed: \(allowed, privacy: .public)")
            } catch {
                log.error("asking for notifications failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func show(title: String, body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? "Elabrava" : title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        let log = log
        log.info("a program asks for a notification: \(content.title, privacy: .private)")
        Task {
            do {
                // Asks the first time and answers at once after that.
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    log.error("notifications are turned off for Elabrava in System Settings")
                    return
                }
                try await center.add(request)
                log.info("notification shown: \(content.title, privacy: .private)")
            } catch {
                log.error("notification failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// A program asks for a notification while its window is in front too
    /// (a build that ends while you read another tab); macOS hides a banner
    /// of the front app unless the app asks for it here.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
