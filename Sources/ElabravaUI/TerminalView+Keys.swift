import AppKit
import ElabravaCore

/// The keyboard: each key goes through AppKit's text input (for dead keys
/// and input methods), then through libghostty-vt's key encoder in the
/// core, which follows the modes the program set.
extension TerminalView {
    public override func keyDown(with event: NSEvent) {
        let mods = KeyMods(macFlags: event.modifierFlags.rawValue)
        // While hints show, every key is theirs.
        if hintKey(event) { return }
        // An ssh tab that lost its connection takes Return and Escape only.
        if reconnectKey(event) { return }
        // The person's own keys (`[keybindings]`) come first.
        if bindingKey(event) { return }
        let unbound = boundAction(event) == .unbound
        // ⌘↑ and ⌘↓ go to the previous and the next prompt.
        if !unbound, promptKey(event) { return }
        // Command is for the menus; a key with it that no menu took is not
        // typed, unless a binding of `none` gave it to the program.
        if mods.contains(.command), !unbound { return super.keyDown(with: event) }
        // Shift-Page Up and Down move through the scrollback on the primary screen.
        if scrollKey(event) { return }
        // Only a key that goes to the program keeps the cursor solid: a menu
        // shortcut or a move through the scrollback does not.
        cursorTyped()
        hidePointerWhileTyping()

        // An Option key that is Alt: the layout looks the key up without
        // Option, so Option-B is Alt and "b", not "∫".
        var translation = event.modifierFlags
        if settings.optionAsAlt.applies(to: mods) { translation.remove(.option) }
        let translated =
            translation == event.modifierFlags
            ? event
            : NSEvent.keyEvent(
                with: event.type, location: event.locationInWindow, modifierFlags: translation,
                timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                characters: event.characters(byApplyingModifiers: translation) ?? "",
                charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "", isARepeat: event.isARepeat,
                keyCode: event.keyCode) ?? event

        let composedBefore = markedText.length > 0
        typedText = []
        keyCommanded = false
        interpretKeyEvents([translated])
        let typed = typedText ?? []
        let commanded = keyCommanded
        typedText = nil
        keyCommanded = false
        // What the key changed; its echo comes back as output.
        redraw(terminal.changedRows())

        // The text of the key itself, without Control: the encoder makes the
        // control byte from the key.
        let keyText = event.characters(byApplyingModifiers: translation.subtracting(.control)) ?? ""
        func press(_ text: String, composing: Bool = false) -> KeyPress {
            KeyPress(
                keyCode: event.keyCode, action: event.isARepeat ? .repeat : .press, mods: mods,
                consumedMods: KeyMods(macFlags: translation.rawValue).subtracting([
                    .control, .rightControl, .command, .rightCommand,
                ]),
                text: text, unshifted: event.characters(byApplyingModifiers: [])?.unicodeScalars.first,
                composing: composing)
        }

        if composedBefore {
            // An input method or a dead key gave its text (é after ´ and e).
            for text in typed where !KeyPress.typed(text).isEmpty { typeText(text) }
            // A key that ended the composition and also acts (Return after
            // 한 or ´) got a command from AppKit, so it goes too; a key that
            // only ended the composition sends nothing.
            if commanded, markedText.length == 0 { sendKey(press(keyText)) }
            return
        }
        if !typed.isEmpty {
            for text in typed { sendKey(press(KeyPress.typed(text).isEmpty ? keyText : text)) }
            return
        }
        // Nothing typed: a function key, Return, an arrow, a control key, or
        // the first key of a composition.
        sendKey(press(keyText, composing: markedText.length > 0))
    }

    /// A key's press through the encoder, here and in the other tabs of a
    /// broadcast (`TerminalView+Broadcast`), each with its own modes.
    private func sendKey(_ press: KeyPress) {
        typeKey(press)
        for view in broadcastReceivers() { view.typeKey(press) }
    }

    /// A key's press through this tab's encoder; a press that is not part
    /// of a composition gets its release later.
    func typeKey(_ press: KeyPress) {
        if !press.composing { pressedKeys.insert(press.keyCode) }
        // A key brings the view back to the bottom, as typed text does.
        if !terminal.isAtBottom {
            terminal.scrollToBottom()
            needsDisplay = true
        }
        write(terminal.encode(press, optionAsAlt: settings.optionAsAlt))
    }

    /// The release of a key whose press went to the encoder; not of a key
    /// a menu took (⌘C) or that only composed text.
    public override func keyUp(with event: NSEvent) {
        guard pressedKeys.remove(event.keyCode) != nil else { return }
        let mods = KeyMods(macFlags: event.modifierFlags.rawValue)
        var translation = event.modifierFlags
        if settings.optionAsAlt.applies(to: mods) { translation.remove(.option) }
        let release = KeyPress(
            keyCode: event.keyCode, action: .release, mods: mods,
            text: event.characters(byApplyingModifiers: translation.subtracting([.control, .command])) ?? "",
            unshifted: event.characters(byApplyingModifiers: [])?.unicodeScalars.first)
        write(terminal.encode(release, optionAsAlt: settings.optionAsAlt))
        broadcastRelease(release)
    }

    /// A modifier key alone: only the kitty protocol's "report all keys"
    /// sends something for it.
    public override func flagsChanged(with event: NSEvent) {
        hoverLink(flags: event.modifierFlags)
        guard let down = MacKeyCode.modifierIsDown(event.keyCode, macFlags: event.modifierFlags.rawValue) else { return }
        let press = KeyPress(
            keyCode: event.keyCode, action: down ? .press : .release, mods: KeyMods(macFlags: event.modifierFlags.rawValue))
        for view in [self] + broadcastReceivers() {
            view.write(view.terminal.encode(press, optionAsAlt: view.settings.optionAsAlt))
        }
    }

    /// Keys an agent named, through the same encoder.
    func press(_ chords: [KeyChord]) {
        for chord in chords { write(chord.bytes(in: terminal)) }
    }

    /// Bytes for the program's input.
    func write(_ bytes: Data) {
        guard !bytes.isEmpty else { return }
        if let typedOutput { typedOutput(bytes) } else { pty?.write(bytes) }
        inputSent(bytes)
    }

    // MARK: Focus

    /// Tells the program the focus came or went, when it asked (mode 1004).
    func reportFocus(_ gained: Bool) {
        if let bytes = terminal.focusReport(gained: gained) { write(bytes) }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow !== window { leaveWindow() }
        let center = NotificationCenter.default
        if let window {
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        }
        guard let newWindow else { return }
        center.addObserver(
            self, selector: #selector(windowFocusChanged), name: NSWindow.didBecomeKeyNotification, object: newWindow)
        center.addObserver(
            self, selector: #selector(windowFocusChanged), name: NSWindow.didResignKeyNotification, object: newWindow)
    }

    @objc private func windowFocusChanged(_ notification: Notification) {
        updateBlink()
        // A block's bar shows only in the window in front.
        if notification.name == NSWindow.didResignKeyNotification { hoverBlock(at: nil) }
        guard let window, window.firstResponder === self else { return }
        needsDisplay = true
        reportFocus(notification.name == NSWindow.didBecomeKeyNotification)
    }

    // MARK: Marked text

    /// The text being composed, at the cursor, underlined on the theme's
    /// background, over the cell it will go to: `span` is where that cell
    /// shows, in cells (`cursorSpan`).
    func drawMarkedText(at origin: CGPoint, span: Range<Double>, row: Int) {
        guard markedText.length > 0 else { return }
        let text = NSAttributedString(
            string: markedText.string,
            attributes: [
                .font: fonts.font(bold: false, italic: false), .foregroundColor: NSColor(settings.foreground),
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ])
        let point = CGPoint(x: origin.x + CGFloat(span.lowerBound) * cell.width, y: origin.y + CGFloat(row) * cell.height)
        let width = CGFloat(span.upperBound - span.lowerBound) * cell.width
        NSColor(settings.background).setFill()
        CGRect(x: point.x, y: point.y, width: max(text.size().width, width), height: cell.height).fill()
        text.draw(at: CGPoint(x: point.x, y: point.y + fonts.inset))
    }
}

extension TerminalView: @preconcurrency NSTextInputClient {
    public func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        unmarkText()
        if typedText != nil {
            typedText?.append(text)
        } else if !text.isEmpty {
            // Text from outside a key (the Character Viewer, dictation).
            typeText(text)
        }
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        markedText = NSMutableAttributedString(string: text)
        needsDisplay = true
    }

    public func unmarkText() {
        guard markedText.length > 0 else { return }
        markedText = NSMutableAttributedString()
        needsDisplay = true
    }

    public func hasMarkedText() -> Bool { markedText.length > 0 }

    public func markedRange() -> NSRange {
        markedText.length > 0 ? NSRange(location: 0, length: markedText.length) : NSRange(location: NSNotFound, length: 0)
    }

    public func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }

    public func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        nil
    }

    public func characterIndex(for point: NSPoint) -> Int { NSNotFound }

    /// The cursor's cell on the screen, where an input method puts its
    /// window: on its letter inside a right-to-left run, as the block is.
    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let cursor = cursorSpan(terminal.screen()) ?? (0..<1, 0)
        let origin = gridOrigin
        let cellRect = NSRect(
            x: origin.x + CGFloat(cursor.span.lowerBound) * cell.width, y: origin.y + CGFloat(cursor.row) * cell.height,
            width: CGFloat(cursor.span.upperBound - cursor.span.lowerBound) * cell.width, height: cell.height)
        guard let window else { return cellRect }
        return window.convertToScreen(convert(cellRect, to: nil))
    }

    /// AppKit's commands for keys (insertNewline:, moveUp:, …): the encoder
    /// sends those keys, so only the fact is kept, and nothing beeps.
    public override func doCommand(by selector: Selector) { keyCommanded = true }
}
