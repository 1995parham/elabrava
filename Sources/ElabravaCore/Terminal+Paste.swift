import Foundation
import GhosttyVt

extension Terminal {
    /// The program set bracketed paste (mode 2004).
    public var bracketedPaste: Bool { mode(2004) }

    /// The bytes a paste of `text` sends to the program (paste.h): framed
    /// by `CSI 200 ~` and `CSI 201 ~` when the program set bracketed paste
    /// (mode 2004), so that a shell does not run each line and an editor
    /// does not indent each line again; else with each line end as a
    /// Return. Control bytes such as ESC become spaces in both, so the text
    /// cannot end the frame early. A Windows line end (`\r\n`) is one
    /// line end.
    public func pasteData(_ text: String) -> Data {
        var bytes = text.replacingOccurrences(of: "\r\n", with: "\n").utf8.map { CChar(bitPattern: $0) }
        let bracketed = bracketedPaste
        var needed = 0
        let sized = bytes.withUnsafeMutableBufferPointer {
            ghostty_paste_encode($0.baseAddress, $0.count, bracketed, nil, 0, &needed)
        }
        guard sized == GHOSTTY_SUCCESS || sized == GHOSTTY_OUT_OF_SPACE, needed > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: needed)
        var written = 0
        let result = bytes.withUnsafeMutableBufferPointer { data in
            output.withUnsafeMutableBufferPointer {
                ghostty_paste_encode(data.baseAddress, data.count, bracketed, $0.baseAddress, $0.count, &written)
            }
        }
        guard result == GHOSTTY_SUCCESS else { return Data() }
        return Data(output.prefix(written))
    }
}

/// What a paste or a drop of files types: each path with a backslash
/// before every character a shell reads in a special way, the paths
/// apart by a space, as Terminal.app and Ghostty paste them.
public enum PastedFiles {
    /// The characters a backslash goes before.
    private static let special = Set(" \\\"'`$!&|;<>()[]{}*?#~=%^\t".unicodeScalars)

    public static func text(_ paths: [String]) -> String {
        paths.map(quoted).joined(separator: " ")
    }

    static func quoted(_ path: String) -> String {
        var out = ""
        for scalar in path.unicodeScalars {
            if special.contains(scalar) { out += "\\" }
            out.unicodeScalars.append(scalar)
        }
        return out
    }
}
