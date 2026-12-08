import AppKit
import ElabravaCore

/// The settings while the app runs: the config file, read again when it
/// or a theme file it names changes (`ConfigWatch`) or when asked (the menu, the control socket's
/// `reload`), with the theme of the macOS appearance, which it follows too.
@MainActor
final class LiveConfig {
    /// The settings now, the theme for the macOS appearance picked.
    private(set) var settings: Settings
    /// After each change of `settings`, to show them in every window.
    var onChange: ((Settings) -> Void)?
    /// A problem of the file that keeps the old settings, to show the person.
    var onProblem: ((String) -> Void)?

    private let url: URL
    private var state: ConfigState
    private var watch: ConfigWatch?
    private var appearance: NSKeyValueObservation?

    init(environment: [String: String]) {
        url = ConfigFile.url(environment: environment)
        state = ConfigState(ConfigText.read(url), path: url.path, environment: environment)
        settings = state.settings.appearance(systemIsDark: Self.systemIsDark)
    }

    /// The problem of the file at launch, when it had one.
    var launchProblem: String? { state.problem }

    /// Starts to watch the file and the macOS appearance.
    func start() {
        watch = ConfigWatch(url: url) { [weak self] in self?.reload() }
        followThemes()
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    /// Reads the file again and shows what changed. `again` is a reload the
    /// person or an agent asked for: a problem is said even when it was
    /// said before.
    @discardableResult
    func reload(again: Bool = false) -> ConfigState.Change {
        let change = state.reload(ConfigText.read(url), again: again)
        followThemes()
        switch change {
        case .applied: update()
        case .refused(let problem, let show): if show { onProblem?(problem) }
        case .unchanged: break
        }
        return change
    }

    /// Watches the theme files the file names now, also when it was refused.
    private func followThemes() {
        watch?.follow(state.themePaths.map { URL(filePath: $0) })
    }

    private func update() {
        let new = state.settings.appearance(systemIsDark: Self.systemIsDark)
        guard new != settings else { return }
        settings = new
        onChange?(new)
    }

    private static var systemIsDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
