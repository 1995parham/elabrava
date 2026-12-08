import AppKit
import ElabravaCore

/// What macOS lets the notifications do, and telling the person when they
/// are off: the banner in the front tab once a launch, and Elabrava › Turn
/// On Notifications…, which shows only while macOS does not let them
/// through. `ctl list` gives the permission as `notifications`.
extension ElabravaApp {
    /// At launch: the permission's reads and the refusals reach the menu
    /// item and the banner, and `ctl list` reads the permission.
    func startNotifications() {
        notifier.onPermission = { [weak self] permission in self?.permissionRead(permission) }
        notices.onRefused = { [weak self] in self?.tellNotificationsOff(refused: true) }
        terminals.notifications = { [notifier] in notifier.permission.report }
        notifier.readPermission()
    }

    /// The person may come back from System Settings.
    public func applicationDidBecomeActive(_ notification: Notification) {
        notifier.readPermission()
    }

    func permissionRead(_ permission: NotificationPermission) {
        Self.showNotificationsItem(permission, in: NSApp.mainMenu)
        tellNotificationsOff(refused: false)
    }

    /// The banner in the front tab, once a launch (`NotificationAdvice`).
    func tellNotificationsOff(refused: Bool) {
        let desktop = live?.settings.desktopNotifications ?? false
        guard let window = terminals.frontWindow, let view = terminals.view(of: window),
            notificationAdvice.tell(permission: notifier.permission, refused: refused, desktop: desktop)
        else { return }
        view.showNotificationsBanner { [weak self] in self?.turnOnNotifications(nil) }
    }

    /// Elabrava › Turn On Notifications… and the banner's button: System
    /// Settings at Elabrava's notification settings.
    @objc func turnOnNotifications(_ sender: Any?) {
        guard let bundle = Bundle.main.bundleIdentifier, let url = NotificationPermission.settingsURL(bundle: bundle)
        else { return }
        openSettings(url)
    }

    /// The menu item, hidden until the permission is read.
    static func addNotificationsItem(to menu: NSMenu) {
        let item = menu.addItem(
            withTitle: "Turn On Notifications…", action: #selector(turnOnNotifications(_:)), keyEquivalent: "")
        item.isHidden = true
    }

    /// Shows Turn On Notifications… only while macOS does not let the
    /// notifications through; the command palette leaves hidden items out.
    static func showNotificationsItem(_ permission: NotificationPermission, in menu: NSMenu?) {
        for item in menu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        where item.action == #selector(turnOnNotifications(_:)) {
            item.isHidden = !permission.offersTurnOn
        }
    }
}
