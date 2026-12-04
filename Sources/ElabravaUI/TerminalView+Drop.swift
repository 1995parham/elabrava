import AppKit
import ElabravaCore

/// Paste and drop from other apps: files come in as their paths, quoted
/// for a shell (`PastedFiles`), and text as a paste, so a program that
/// set bracketed paste gets it framed and paste protection asks first.
extension TerminalView {
    /// From `init`: the view takes dropped files and text.
    func connectDrop() {
        registerForDraggedTypes([.fileURL, .string])
    }

    /// What a paste from `pasteboard` types: the paths of copied files
    /// (Finder puts a file's name as its text too), else the text.
    func pastedText(from pasteboard: NSPasteboard) -> String? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            return PastedFiles.text(urls.map(\.path))
        }
        return pasteboard.string(forType: .string)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        pastedText(from: sender.draggingPasteboard) == nil ? [] : .copy
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let text = pastedText(from: sender.draggingPasteboard), !text.isEmpty else { return false }
        pasteChecked(text)
        window?.makeFirstResponder(self)
        return true
    }
}
