import AppKit
import ElabravaCore

/// The panel that asks for a secret, a confirmation or a message over the
/// tab of the program that asks (`docs/specs/secrets.md`): gpg's pinentry,
/// sudo's and ssh's askpass, or any program through the control socket's
/// `secret`. The field is an `NSSecureTextField`, which turns on secure
/// input while it has the keys. Return is OK, Escape is Cancel; the panel
/// closes by itself when the request's time runs out. It opens while the
/// person may be typing, so it takes no key until they pause (`quiet`).
@MainActor
final class SecretPanel: GlassPanel, NSTextFieldDelegate {
    let request: SecretRequest
    let field = NSSecureTextField()
    let repeatField = NSSecureTextField()
    let saveBox = NSButton(checkboxWithTitle: "Save in Keychain", target: nil, action: nil)
    let problem = NSTextField(labelWithString: "")
    /// The programs that ask; not in the panel when they are not known.
    let asker = NSTextField(labelWithString: "")
    /// The person's answer, once.
    var onDone: ((SecretBroker.PanelResult) -> Void)?
    private var timer: Timer?
    /// The pause in the typing after which the panel takes keys.
    static let quiet: TimeInterval = 0.5
    /// The panel takes keys and OK: the keys of what the person typed when
    /// it opened neither answer it nor go into the field.
    private(set) var ready = true
    private var quietTimer: Timer?
    private var okButton: NSButton?

    static let width: CGFloat = 420
    static let radius: CGFloat = 12

    init(request: SecretRequest, offersSave: Bool, settings: Settings) {
        self.request = request
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 100), radius: Self.radius, settings: settings)
        let foreground = NSColor(settings.foreground)

        var rows: [NSView] = []
        let title = NSTextField(labelWithString: request.title.isEmpty ? Self.defaultTitle(request) : request.title)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.textColor = foreground
        rows.append(title)
        if let programs = request.asker {
            asker.stringValue = "Asked by \(programs.text)"
            asker.toolTip = programs.details
            asker.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            asker.textColor = foreground.withAlphaComponent(0.7)
            // The program that asks is the last one, so the start is cut.
            asker.lineBreakMode = .byTruncatingHead
            asker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            rows.append(asker)
        }
        if !request.description.isEmpty { rows.append(wrapping(request.description, color: foreground)) }
        if !request.error.isEmpty {
            let error = wrapping(request.error, color: .systemRed)
            rows.append(error)
        }
        if request.kind == .pin {
            field.placeholderString = request.prompt.isEmpty ? "Passphrase" : request.prompt
            field.delegate = self
            rows.append(field)
            if let repeatPrompt = request.repeatPrompt {
                repeatField.placeholderString = repeatPrompt.isEmpty ? "Repeat" : repeatPrompt
                repeatField.delegate = self
                rows.append(repeatField)
            }
            problem.textColor = .systemRed
            problem.isHidden = true
            rows.append(problem)
            if offersSave {
                saveBox.state = .off
                saveBox.toolTip = "Keep it in the login keychain; Elabrava asks for Touch ID or your password before it uses it."
                rows.append(saveBox)
            }
        }
        rows.append(buttons())

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for row in rows where row is NSTextField || row is NSStackView {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        stack.layoutSubtreeIfNeeded()
        setFrameSize(NSSize(width: Self.width, height: stack.fittingSize.height))

        let seconds = TimeInterval(request.timeoutMilliseconds) / 1000
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(.timeout) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func defaultTitle(_ request: SecretRequest) -> String {
        switch request.kind {
        case .pin: request.key?.source == .gpg ? "Passphrase" : "Password"
        case .confirm: "Confirm"
        case .message: "Message"
        }
    }

    private func wrapping(_ text: String, color: NSColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.textColor = color
        label.isSelectable = false
        label.maximumNumberOfLines = 12
        label.preferredMaxLayoutWidth = Self.width - 32
        return label
    }

    private func buttons() -> NSStackView {
        let ok = NSButton(title: request.ok.isEmpty ? "OK" : request.ok, target: self, action: #selector(ok(_:)))
        ok.keyEquivalent = "\r"
        okButton = ok
        var buttons: [NSView] = [NSView()]
        if request.kind != .message {
            let cancel = NSButton(
                title: request.cancel.isEmpty ? "Cancel" : request.cancel, target: self, action: #selector(cancel(_:)))
            cancel.keyEquivalent = "\u{1b}"
            buttons.append(cancel)
        }
        if request.kind == .confirm, let notOK = request.notOK {
            buttons.append(NSButton(title: notOK, target: self, action: #selector(notOK(_:))))
        }
        buttons.append(ok)
        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        row.spacing = 8
        buttons[0].setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }

    /// The view that gets the keys when the panel opens.
    var firstField: NSView { request.kind == .pin ? field : self }

    override var acceptsFirstResponder: Bool { request.kind != .pin || !ready }

    /// Takes the keys, and drops them until `quiet` passed without one.
    func holdKeys() {
        setReady(false)
        window?.makeFirstResponder(self)
        waitForQuiet()
    }

    private func waitForQuiet() {
        quietTimer?.invalidate()
        quietTimer = Timer.scheduledTimer(withTimeInterval: Self.quiet, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.takeKeys() }
        }
    }

    /// The person paused: the field gets the keys, when the panel has them.
    func takeKeys() {
        quietTimer?.invalidate()
        quietTimer = nil
        guard !ready else { return }
        setReady(true)
        if window?.firstResponder === self { window?.makeFirstResponder(firstField) }
    }

    private func setReady(_ now: Bool) {
        ready = now
        for control in [field, repeatField, okButton] as [NSControl?] { control?.isEnabled = now }
    }

    /// Return and Escape are the buttons' keys: dropped too.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !ready, event.type == .keyDown, [36, 76, 53].contains(event.keyCode) else {
            return super.performKeyEquivalent(with: event)
        }
        waitForQuiet()
        return true
    }

    /// Return and Escape while the panel itself has the keys (a
    /// confirmation or a message has no field).
    override func keyDown(with event: NSEvent) {
        guard ready else { return waitForQuiet() }
        switch event.keyCode {
        case 36, 76: ok(nil)
        case 53: cancel(nil)
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { cancel(sender) }

    @objc func ok(_ sender: Any?) {
        switch request.kind {
        case .pin:
            if request.repeatPrompt != nil, field.stringValue != repeatField.stringValue {
                problem.stringValue = "The two entries are not the same."
                problem.isHidden = false
                repeatField.stringValue = ""
                window?.makeFirstResponder(repeatField)
                return
            }
            let secret = field.stringValue
            field.stringValue = ""
            repeatField.stringValue = ""
            finish(.secret(secret, save: saveBox.superview != nil && saveBox.state == .on))
        case .confirm: finish(.confirmed(true))
        case .message: finish(.done)
        }
    }

    @objc func cancel(_ sender: Any?) {
        field.stringValue = ""
        repeatField.stringValue = ""
        finish(request.kind == .message ? .done : .canceled)
    }

    @objc func notOK(_ sender: Any?) { finish(.confirmed(false)) }

    /// Ends the panel with `result`, once; the timer stops.
    func finish(_ result: SecretBroker.PanelResult) {
        timer?.invalidate()
        timer = nil
        quietTimer?.invalidate()
        quietTimer = nil
        guard let onDone else { return }
        self.onDone = nil
        onDone(result)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if control === field, request.repeatPrompt != nil, repeatField.stringValue.isEmpty {
                window?.makeFirstResponder(repeatField)
            } else {
                ok(nil)
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancel(nil)
            return true
        default:
            return false
        }
    }
}
