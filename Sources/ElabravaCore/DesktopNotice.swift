import Foundation

/// A notice the app would show as a desktop notification: what a program
/// asks for (OSC 9, OSC 777), a long command that ended behind, a
/// program status, a tmux alert. The rules are in `docs/specs/notifications.md`.
public struct DesktopNotice: Sendable, Equatable {
    /// What the notice is about; `[notifications] command` gets it as
    /// `ELABRAVA_NOTICE_KIND`.
    public enum Kind: String, Sendable, CaseIterable {
        /// A command ran longer than `[shell_integration] notify_after`
        /// and ended behind.
        case command
        /// A program asked with OSC 9 or OSC 777.
        case program
        /// A program status (OSC 7501): blocked on the person, done or failed.
        case blocked, done, error
        /// A tmux window behind rang the bell, had output or went silent
        /// (`[tmux] notify`).
        case bell, activity, silence

        /// The kind of a program status notice in `state`.
        public init(_ state: AgentReport.State) {
            switch state {
            case .blocked: self = .blocked
            case .error: self = .error
            default: self = .done
            }
        }

        /// A program status notice: when it cannot go, the Dock icon
        /// bounces once, so a blocked agent still gets attention.
        public var isStatus: Bool { self == .blocked || self == .done || self == .error }

        /// A tmux alert's kind.
        public init(_ alert: TmuxWatch.Alert) {
            switch alert {
            case .bell: self = .bell
            case .activity: self = .activity
            case .silence: self = .silence
            }
        }
    }

    public var kind: Kind
    public var title: String
    public var body: String
    /// The tab the notice came from, when it came from one tab.
    public var tab: Int?
    /// The tmux pane of a program status record, when it is a pane's.
    public var pane: String?

    public init(kind: Kind, title: String, body: String, tab: Int? = nil, pane: String? = nil) {
        self.kind = kind
        self.title = title
        self.body = body
        self.tab = tab
        self.pane = pane
    }
}

/// What macOS lets the app's notifications do.
public enum NotificationPermission: String, Sendable, Equatable {
    case allowed
    /// Delivered quietly to the Notification Center; reported as allowed.
    case provisional
    case denied
    /// macOS has not asked the person yet.
    case notDetermined = "not_determined"
    /// No notification center: the binary runs outside an app bundle.
    case unavailable

    /// As `ctl list` gives it: allowed, denied, not_determined or unavailable.
    public var report: String { self == .provisional ? Self.allowed.rawValue : rawValue }

    /// Notifications reach the person.
    public var allows: Bool { self == .allowed || self == .provisional }

    /// Elabrava › Turn On Notifications… shows: an app bundle whose
    /// notifications macOS does not let through.
    public var offersTurnOn: Bool { self == .denied || self == .notDetermined }

    /// System Settings at the notification settings of the app `bundle`.
    public static func settingsURL(bundle: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "x-apple.systempreferences"
        parts.path = "com.apple.Notifications-Settings.extension"
        parts.queryItems = [URLQueryItem(name: "id", value: bundle)]
        return parts.url
    }
}

/// Whether to tell the person that notifications are off: once a launch,
/// when a notice is refused, or when macOS says denied, and never with
/// `[notifications] desktop = false` or outside an app bundle.
public struct NotificationAdvice: Sendable, Equatable {
    public private(set) var told = false

    public init() {}

    /// True once: the banner shows now. `refused` is a notice macOS refused.
    public mutating func tell(permission: NotificationPermission, refused: Bool, desktop: Bool) -> Bool {
        guard !told, desktop, permission != .unavailable, refused || permission == .denied else { return false }
        told = true
        return true
    }
}
