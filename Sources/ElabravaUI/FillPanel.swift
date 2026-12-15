import AppKit
import ElabravaCore

/// Edit › Fill Password (`docs/specs/secrets.md`): pick a saved password
/// and Fill types it into the tab, or save a new one, or remove the picked
/// one. The view does what the panel asks (`TerminalView+Secrets`).
@MainActor
final class FillPanel: GlassPanel, NSTextFieldDelegate {
    enum Action: Equatable {
        case fill(String)
        case save(name: String, secret: String)
        case remove(String)
        case close
    }

    let items: [SecretItem]
    let names = NSPopUpButton(frame: .zero, pullsDown: false)
    let nameField = NSTextField()
    let field = NSSecureTextField()
    let repeatField = NSSecureTextField()
    let problem = NSTextField(labelWithString: "")
    /// What the person picked.
    var onAction: ((Action) -> Void)?
    private let stack = NSStackView()
    private let promptShown: Bool
    private let settings: Settings
    /// The form for a new password shows.
    private(set) var adding = false

    static let width: CGFloat = 400
    static let radius: CGFloat = 12

    /// `promptShown`: the tab is at a password prompt as the app sees it.
    init(items: [SecretItem], promptShown: Bool, settings: Settings) {
        self.items = items
        self.promptShown = promptShown
        self.settings = settings
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 100), radius: Self.radius, settings: settings)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        for item in items { names.addItem(withTitle: item.name) }
        nameField.placeholderString = "Name (web1 sudo)"
        nameField.delegate = self
        field.placeholderString = "Password"
        field.delegate = self
        repeatField.placeholderString = "Repeat"
        repeatField.delegate = self
        problem.textColor = .systemRed
        if items.isEmpty { showAdd() } else { showPick() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The view that gets the keys now.
    var firstField: NSView { adding ? nameField : names }

    private func label(_ text: String, bold: Bool = false, color: NSColor? = nil) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = bold ? .boldSystemFont(ofSize: NSFont.systemFontSize) : .systemFont(ofSize: NSFont.systemFontSize)
        label.textColor = color ?? NSColor(settings.foreground)
        label.isSelectable = false
        label.preferredMaxLayoutWidth = Self.width - 32
        return label
    }

    private func row(_ buttons: [NSButton]) -> NSStackView {
        let row = NSStackView(views: [NSView()] + buttons)
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func show(_ rows: [NSView]) {
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        for row in rows {
            stack.addArrangedSubview(row)
            if row is NSTextField || row is NSStackView || row is NSPopUpButton {
                row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
            }
        }
        stack.layoutSubtreeIfNeeded()
        setFrameSize(NSSize(width: Self.width, height: stack.fittingSize.height))
        onResize?()
    }

    /// The panel changed its height; the view places it again.
    var onResize: (() -> Void)?

    private func showPick() {
        adding = false
        var rows: [NSView] = [label("Fill Password", bold: true), names]
        if !promptShown {
            rows.append(
                label(
                    "Elabrava sees no password prompt in this tab. Over ssh, and in tmux on a server, it cannot see one.",
                    color: .systemOrange))
        }
        let fill = NSButton(title: "Fill", target: self, action: #selector(fill(_:)))
        fill.keyEquivalent = "\r"
        let close = NSButton(title: "Cancel", target: self, action: #selector(close(_:)))
        close.keyEquivalent = "\u{1b}"
        rows.append(
            row([
                NSButton(title: "Remove", target: self, action: #selector(remove(_:))),
                NSButton(title: "New…", target: self, action: #selector(add(_:))), close, fill,
            ]))
        show(rows)
    }

    private func showAdd() {
        adding = true
        problem.isHidden = true
        let save = NSButton(title: "Save", target: self, action: #selector(save(_:)))
        save.keyEquivalent = "\r"
        let back = NSButton(title: "Cancel", target: self, action: #selector(back(_:)))
        back.keyEquivalent = "\u{1b}"
        show([
            label("New Password", bold: true),
            label("Saved in the login keychain. Elabrava asks for Touch ID or your password before it fills it."),
            nameField, field, repeatField, problem, row([back, save]),
        ])
        window?.makeFirstResponder(nameField)
    }

    @objc func fill(_ sender: Any?) {
        guard let name = names.titleOfSelectedItem else { return }
        onAction?(.fill(name))
    }

    @objc func remove(_ sender: Any?) {
        guard let name = names.titleOfSelectedItem else { return }
        onAction?(.remove(name))
    }

    @objc func add(_ sender: Any?) { showAdd() }

    @objc func back(_ sender: Any?) {
        clearFields()
        if items.isEmpty { onAction?(.close) } else { showPick() }
    }

    @objc func close(_ sender: Any?) { onAction?(.close) }

    @objc func save(_ sender: Any?) {
        let name = SecretAccount.fillName(nameField.stringValue)
        let problemText: String? =
            if name == nil {
                "Give it a name of one line, at most \(SecretAccount.longestName) characters."
            } else if field.stringValue.isEmpty { "The password is empty." } else if field.stringValue != repeatField.stringValue
            { "The two entries are not the same." } else { nil }
        if let problemText {
            problem.stringValue = problemText
            problem.isHidden = false
            stack.layoutSubtreeIfNeeded()
            setFrameSize(NSSize(width: Self.width, height: stack.fittingSize.height))
            onResize?()
            return
        }
        guard let name else { return }
        let secret = field.stringValue
        clearFields()
        onAction?(.save(name: name, secret: secret))
    }

    private func clearFields() {
        field.stringValue = ""
        repeatField.stringValue = ""
    }

    override func cancelOperation(_ sender: Any?) { adding ? back(sender) : close(sender) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if control === nameField {
                window?.makeFirstResponder(field)
            } else if control === field {
                window?.makeFirstResponder(repeatField)
            } else {
                save(nil)
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            back(nil)
            return true
        default:
            return false
        }
    }
}
