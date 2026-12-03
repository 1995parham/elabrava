import Foundation
import GhosttyVt

/// What the terminal says it is when a program asks: the device attributes
/// (DA1 `CSI c`, DA2 `CSI > c`, DA3 `CSI = c`), the name and version
/// (XTVERSION, `CSI > q`) and the terminfo entry (XTGETTCAP `TN`).
/// libghostty-vt parses the queries and writes the replies; these are its
/// answers.
extension Terminal {
    /// The terminfo entry a tab's program runs with: `Pty` sets `TERM` to it
    /// and XTGETTCAP `TN` reports it, so the two always agree. macOS ships
    /// it, also on a host that a program reaches with ssh, which an entry
    /// of Elabrava's own would not be.
    public static let terminfoName = "xterm-256color"

    /// Elabrava's version from the app's bundle, as XTVERSION reports it;
    /// "0.0.0" outside the app (the tests).
    public static let version: String =
        Bundle.main.bundleIdentifier == "me.parham1995.elabrava"
        ? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0" : "0.0.0"

    /// The XTVERSION reply's text, alive for the whole process: the library
    /// reads it after the callback returns.
    nonisolated(unsafe) private static let versionText = strdup("Elabrava \(version)")!

    /// The DA1 feature codes: ANSI colour (22), selective erase (6, DECSCA
    /// with DECSED and DECSEL), and the clipboard (52, OSC 52) only while
    /// `[clipboard] write` allows a program to write it. neovim turns on its
    /// OSC 52 provider when it sees 52. No sixel (4): images come with the
    /// kitty graphics protocol.
    var deviceFeatures: [UInt16] {
        var features = [UInt16(GHOSTTY_DA_FEATURE_SELECTIVE_ERASE), UInt16(GHOSTTY_DA_FEATURE_ANSI_COLOR)]
        if clipboard.write == .allow { features.append(UInt16(GHOSTTY_DA_FEATURE_CLIPBOARD)) }
        return features
    }

    /// The library's callbacks and the terminfo name, from `connect`. The
    /// terminal answers as a VT220 (DA1 62, DA2 1 with version 0, as the
    /// library does), and DA3 reports unit 0.
    func connectIdentity() {
        let attributes: GhosttyTerminalDeviceAttributesFn = { _, userdata, out in
            guard let userdata, let out else { return false }
            let features = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue().deviceFeatures
            out.pointee.primary.conformance_level = UInt16(GHOSTTY_DA_CONFORMANCE_VT220)
            withUnsafeMutablePointer(to: &out.pointee.primary.features) { tuple in
                tuple.withMemoryRebound(to: UInt16.self, capacity: features.count) { slots in
                    for (index, feature) in features.enumerated() { slots[index] = feature }
                }
            }
            out.pointee.primary.num_features = features.count
            out.pointee.secondary.device_type = UInt16(GHOSTTY_DA_DEVICE_TYPE_VT220)
            return true
        }
        let version: GhosttyTerminalXtversionFn = { _, _ in
            GhosttyString(
                ptr: UnsafeRawPointer(Terminal.versionText).assumingMemoryBound(to: UInt8.self), len: strlen(Terminal.versionText)
            )
        }
        ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_DEVICE_ATTRIBUTES, unsafeBitCast(attributes, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_XTVERSION, unsafeBitCast(version, to: UnsafeRawPointer.self))
        // The library copies the name.
        Array(Terminal.terminfoName.utf8).withUnsafeBufferPointer { bytes in
            var name = GhosttyString(ptr: bytes.baseAddress, len: bytes.count)
            ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_TERMINFO_NAME, &name)
        }
    }
}
