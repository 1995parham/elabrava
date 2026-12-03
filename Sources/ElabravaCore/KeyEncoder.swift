import Foundation
import GhosttyVt

/// libghostty-vt's key encoder (key.h): a key event to the bytes a program
/// reads, by the modes the program set (application cursor keys, the
/// application keypad, modifyOtherKeys, the kitty keyboard protocol, Alt
/// as ESC). One encoder and one event, reused for each key.
final class KeyEncoder {
    private let encoder: GhosttyKeyEncoder
    private let event: GhosttyKeyEvent

    init() {
        var made: GhosttyKeyEncoder?
        precondition(ghostty_key_encoder_new(nil, &made) == GHOSTTY_SUCCESS && made != nil)
        encoder = made!
        var keyEvent: GhosttyKeyEvent?
        precondition(ghostty_key_event_new(nil, &keyEvent) == GHOSTTY_SUCCESS && keyEvent != nil)
        event = keyEvent!
    }

    deinit {
        ghostty_key_event_free(event)
        ghostty_key_encoder_free(encoder)
    }

    /// The bytes for `press` with the modes of `terminal`; empty when the
    /// key sends nothing (a modifier alone, a release without the kitty
    /// protocol, a dead key).
    func encode(_ press: KeyPress, terminal: GhosttyTerminal, optionAsAlt: OptionAsAlt) -> Data {
        // The terminal's modes first: this call puts option-as-alt back to
        // false, so it is set after.
        ghostty_key_encoder_set_from_terminal(encoder, terminal)
        var alt = optionAsAlt.ghostty
        ghostty_key_encoder_set(encoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &alt)

        ghostty_key_event_set_action(event, press.action.ghostty)
        ghostty_key_event_set_key(event, MacKeyCode.key(press.keyCode))
        ghostty_key_event_set_mods(event, press.mods.rawValue)
        ghostty_key_event_set_consumed_mods(event, press.consumedMods.rawValue)
        ghostty_key_event_set_composing(event, press.composing)
        ghostty_key_event_set_unshifted_codepoint(event, press.unshifted?.value ?? 0)
        // The event borrows the text, so it is cleared before the bytes go.
        let text = Array(press.text.utf8)
        defer { ghostty_key_event_set_utf8(event, GhosttyString(ptr: nil, len: 0)) }
        return text.withUnsafeBufferPointer { utf8 in
            ghostty_key_event_set_utf8(event, GhosttyString(ptr: utf8.baseAddress, len: utf8.count))
            var buffer = [UInt8](repeating: 0, count: 64)
            var written = 0
            var result = ghostty_key_encoder_encode(encoder, event, &buffer, buffer.count, &written)
            if result == GHOSTTY_OUT_OF_SPACE {
                buffer = [UInt8](repeating: 0, count: written)
                result = ghostty_key_encoder_encode(encoder, event, &buffer, buffer.count, &written)
            }
            guard result == GHOSTTY_SUCCESS else { return Data() }
            return Data(buffer.prefix(written))
        }
    }
}

extension KeyPress.Action {
    var ghostty: GhosttyKeyAction {
        switch self {
        case .press: GHOSTTY_KEY_ACTION_PRESS
        case .repeat: GHOSTTY_KEY_ACTION_REPEAT
        case .release: GHOSTTY_KEY_ACTION_RELEASE
        }
    }
}
