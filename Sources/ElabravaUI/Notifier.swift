import ElabravaCore
import Foundation
import UserNotifications
import os

/// Shows what a program asks for with OSC 9 or OSC 777 as a macOS
/// notification. macOS asks the person once; a request waits for that
/// answer, and a refusal is logged and given to `onRefused`, never
/// dropped without a word.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let log = Logger(subsystem: "me.parham1995.elabrava", category: "notifications")
    private var center: UNUserNotificationCenter?
    /// What macOS lets the notifications do, as last read
    /// (`readPermission`); unavailable outside an app bundle.
    private(set) var permission = NotificationPermission.unavailable
    /// Each read of the permission, also when it did not change.
    var onPermission: ((NotificationPermission) -> Void)?
    /// A notice of this kind that macOS refused or that failed.
    var onRefused: ((DesktopNotice.Kind) -> Void)?

    /// `system` false makes a notifier with no notification center, as
    /// outside an app bundle: a test's.
    init(system: Bool = true) {
        super.init()
        // UNUserNotificationCenter aborts the process outside an app bundle (`swift run`).
        guard system, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // A permission request's notice (`ctl ask`), with Always Allow when
        // the ask offers it: Allow and Always Allow need the Mac unlocked;
        // the dismissal comes to `didReceive` too. The rule Always Allow
        // keeps is in the body, as an action's title must stay short.
        let allow = UNNotificationAction(
            identifier: PermissionAsks.allowAction, title: "Allow", options: [.authenticationRequired])
        let always = UNNotificationAction(
            identifier: PermissionAsks.alwaysAction, title: "Always Allow", options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: PermissionAsks.denyAction, title: "Deny", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: PermissionAsks.category, actions: [allow, deny], intentIdentifiers: [],
                options: [.customDismissAction]),
            UNNotificationCategory(
                identifier: PermissionAsks.alwaysCategory, actions: [allow, always, deny], intentIdentifiers: [],
                options: [.customDismissAction]),
        ])
        self.center = center
        permission = .notDetermined
    }

    /// Whether notifications can go at all (not outside an app bundle).
    var canShow: Bool { center != nil }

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
            readPermission()
        }
    }

    /// Reads what macOS lets the notifications do and gives it to
    /// `onPermission`: at launch, when the app becomes active (the person
    /// may come back from System Settings) and after a refusal.
    func readPermission() {
        guard let center else { return }
        Task {
            let settings = await center.notificationSettings()
            let permission: NotificationPermission =
                switch settings.authorizationStatus {
                case .authorized: .allowed
                case .provisional: .provisional
                case .denied: .denied
                case .notDetermined: .notDetermined
                @unknown default: .denied
                }
            self.permission = permission
            onPermission?(permission)
        }
    }

    /// A click on a notification of a program's status, with the tab and
    /// the pane it came from; the app delegate shows them.
    var onOpen: ((Agents.Place) -> Void)?
    /// The answer to a permission request's notice (`Agents.Place.ask`):
    /// Allow, Always Allow, Deny, or `none` for a click on the notice, its dismissal, or
    /// a notice the system refused.
    var onDecide: ((Agents.Place, String, PermissionAsks.Decision) -> Void)?

    /// `place` is the tab and pane of a program status notice, kept in the
    /// notification for a click (`onOpen`); with an `ask` the notice has
    /// Allow and Deny (`onDecide`), and Always Allow with `offersAlways`,
    /// and the ask's token is its identifier. `identifier` names any other
    /// notice that `remove` takes away later. `kind` goes to `onRefused`.
    func show(
        title: String, body: String, kind: DesktopNotice.Kind = .program, place: Agents.Place? = nil,
        offersAlways: Bool = false, identifier: String? = nil
    ) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? "Elabrava" : title
        content.body = body
        content.sound = .default
        if let place { content.userInfo = place.userInfo }
        if place?.ask != nil {
            content.categoryIdentifier = offersAlways ? PermissionAsks.alwaysCategory : PermissionAsks.category
        }
        let request = UNNotificationRequest(
            identifier: place?.ask ?? identifier ?? UUID().uuidString, content: content, trigger: nil)
        let log = log
        log.info("a program asks for a notification: \(content.title, privacy: .private)")
        Task {
            do {
                // Asks the first time and answers at once after that.
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    log.error("notifications are turned off for Elabrava in System Settings")
                    refused(place, kind: kind)
                    return
                }
                try await center.add(request)
                log.info("notification shown: \(content.title, privacy: .private)")
            } catch {
                log.error("notification failed: \(error.localizedDescription, privacy: .public)")
                refused(place, kind: kind)
            }
        }
    }

    /// A notice the system refused: `onRefused` hears of it, the
    /// permission is read again, and a permission request gives the
    /// question back to the agent.
    private func refused(_ place: Agents.Place?, kind: DesktopNotice.Kind) {
        onRefused?(kind)
        readPermission()
        guard let place, let ask = place.ask else { return }
        onDecide?(place, ask, .none)
    }

    /// The notice of `identifier` goes: a permission request (its ask's
    /// token) or a password request that ended without a click.
    func remove(_ identifier: String) {
        center?.removeDeliveredNotifications(withIdentifiers: [identifier])
        center?.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    /// A program asks for a notification while its window is in front too
    /// (a build that ends while you read another tab); macOS hides a banner
    /// of the front app unless the app asks for it here.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    /// A click on a notification: a program status notice shows its tab
    /// and pane; any other only brings the app forward, as macOS does. On a
    /// permission request's notice Allow, Always Allow and Deny answer it, and the notice
    /// itself and its dismissal answer `none`. Only this click (and the tab
    /// icon's popover, `TabAskPopover`) answers an
    /// ask: nothing a program writes reaches it.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        guard let place = Agents.Place(userInfo: response.notification.request.content.userInfo) else { return }
        await MainActor.run {
            if let ask = place.ask { onDecide?(place, ask, PermissionAsks.decision(forAction: action)) }
            if action == UNNotificationDefaultActionIdentifier { onOpen?(place) }
        }
    }
}
