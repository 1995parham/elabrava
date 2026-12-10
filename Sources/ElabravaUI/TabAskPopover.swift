import AppKit
import ElabravaCore

/// The popover of a tab's icon while its agent asks for a permission: the
/// agent's message and Allow, Always Allow (when the ask offers it, with
/// the rule it keeps) and Deny, as on the ask's notice. A click decides
/// through `decide`, once; the popover then closes.
@MainActor
final class TabAskPopover: NSViewController, NSPopoverDelegate {
    /// The widest the message is before it wraps.
    static let width: CGFloat = 280

    let report: AgentReport
    let always: String?
    let decide: (PermissionAsks.Decision) -> Void
    let popover = NSPopover()

    /// The buttons, in their order, for tests.
    private(set) var buttons: [NSButton] = []

    init(report: AgentReport, always: String?, decide: @escaping (PermissionAsks.Decision) -> Void) {
        self.report = report
        self.always = always
        self.decide = decide
        super.init(nibName: nil, bundle: nil)
        popover.behavior = .transient
        popover.contentViewController = self
        popover.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let name = [report.app, report.title].first { !$0.isEmpty } ?? "The agent"
        let title = NSTextField(labelWithString: "\(name) \(Agents.state(report))")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        var lines: [NSView] = [title]
        if !report.message.isEmpty { lines.append(Self.wrapping(report.message)) }
        if let always { lines.append(Self.wrapping("Always Allow keeps the rule \(always).", secondary: true)) }
        var choices: [(String, PermissionAsks.Decision)] = [("Deny", .deny)]
        if always != nil { choices.append(("Always Allow", .always)) }
        choices.append(("Allow", .allow))
        buttons = choices.map { label, decision in
            let button = NSButton(title: label, target: self, action: #selector(choose(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(decision.rawValue)
            if decision == .allow { button.keyEquivalent = "\r" }
            return button
        }
        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        lines.append(row)
        let stack = NSStackView(views: lines)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view = stack
    }

    private static func wrapping(_ text: String, secondary: Bool = false) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.preferredMaxLayoutWidth = width
        if secondary { field.textColor = .secondaryLabelColor }
        return field
    }

    @objc func choose(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let decision = PermissionAsks.Decision(rawValue: raw) else { return }
        decide(decision)
        popover.performClose(nil)
    }

    /// The popover holds its controller and the controller the popover:
    /// the close breaks the cycle.
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    /// Shows the popover below `view` (the tab's icon).
    func show(below view: NSView) {
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }
}
