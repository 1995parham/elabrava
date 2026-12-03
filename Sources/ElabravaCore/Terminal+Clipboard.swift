import Foundation
import GhosttyVt

/// A program's clipboard requests: libghostty-vt parses OSC 52, OSC 1337
/// Copy and the kitty clipboard protocol (OSC 5522), decodes the data and
/// calls back during `write`; `Clipboard` decides, and the view's closures
/// reach the pasteboard.
extension Terminal {
    /// The library's callbacks for the clipboard, from `connect`.
    func connectClipboard() {
        let write: GhosttyTerminalClipboardWriteFn = { _, userdata, request in
            guard let userdata, let request else { return }
            Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue().clipboardWrite(request)
        }
        let read: GhosttyTerminalClipboardReadFn = { _, userdata, request in
            guard let userdata, let request else { return }
            Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue().clipboardRead(request)
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_CLIPBOARD_WRITE, unsafeBitCast(write, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_CLIPBOARD_READ, unsafeBitCast(read, to: UnsafeRawPointer.self))
    }

    private func clipboardWrite(_ request: UnsafePointer<GhosttyClipboardWrite>) {
        let write = request.pointee
        let contents = (0..<write.contents_len).map { index in
            let content = write.contents[index]
            return Clipboard.Content(mime: String(content.mime), data: Data(content.data))
        }
        var reply = GhosttyClipboardWriteReply()
        reply.size = MemoryLayout<GhosttyClipboardWriteReply>.size
        switch Clipboard.write(contents, to: ClipboardLocation(write.location), options: clipboard) {
        case .set(let text) where onCopy != nil:
            onCopy?(text)
            reply.result = GHOSTTY_CLIPBOARD_WRITE_RESULT_SUCCESS
        case .clear where onCopy != nil:
            onCopy?(nil)
            reply.result = GHOSTTY_CLIPBOARD_WRITE_RESULT_SUCCESS
        case .set, .clear, .refused(.unsupported):
            reply.result = GHOSTTY_CLIPBOARD_WRITE_RESULT_UNSUPPORTED
        case .refused(.denied):
            reply.result = GHOSTTY_CLIPBOARD_WRITE_RESULT_DENIED
        case .refused(.invalid):
            reply.result = GHOSTTY_CLIPBOARD_WRITE_RESULT_INVALID_DATA
        }
        write.reply(request, &reply)
    }

    private func clipboardRead(_ request: UnsafePointer<GhosttyClipboardRead>) {
        let read = request.pointee
        var reply = GhosttyClipboardReadReply()
        reply.size = MemoryLayout<GhosttyClipboardReadReply>.size
        // Only the list of types (kitty): served without asking, as kitty does.
        let wanted = (0..<read.mimes_len).map { String(read.mimes[$0]) }
        let decision =
            wanted.isEmpty && read.list
            ? .serve : Clipboard.read(from: ClipboardLocation(read.location), granted: read.granted, options: clipboard)
        switch decision {
        case .serve:
            let text = Clipboard.readable(readPasteboard?())
            let mime = wanted.first(where: Clipboard.isText) ?? "text/plain"
            reply.result = GHOSTTY_CLIPBOARD_READ_RESULT_SUCCESS
            Array(mime.utf8).withUnsafeBufferPointer { mimeBytes in
                Array((text ?? "").utf8).withUnsafeBufferPointer { textBytes in
                    let name = GhosttyString(ptr: mimeBytes.baseAddress, len: mimeBytes.count)
                    var content = GhosttyClipboardContent(
                        mime: name, data: GhosttyString(ptr: textBytes.baseAddress, len: textBytes.count))
                    var available = name
                    withUnsafePointer(to: &content) { content in
                        withUnsafePointer(to: &available) { available in
                            if text != nil, wanted.contains(where: Clipboard.isText) {
                                reply.contents = content
                                reply.contents_len = 1
                            }
                            if text != nil, read.list {
                                reply.available = available
                                reply.available_len = 1
                            }
                            read.reply(request, &reply)
                        }
                    }
                }
            }
        case .ask:
            // The library writes its empty answer during `reply`; hold it.
            heldAnswer = Data()
            reply.result = GHOSTTY_CLIPBOARD_READ_RESULT_DENIED
            read.reply(request, &reply)
            let held = heldAnswer ?? Data()
            heldAnswer = nil
            if let waiting = Clipboard.ReadRequest(emptyAnswer: held), let onClipboardRead {
                onClipboardRead(waiting)
            } else if !held.isEmpty {
                // Not an OSC 52 answer (a kitty refusal), or no one to ask.
                onReply?(held)
            }
        case .refuse:
            reply.result = GHOSTTY_CLIPBOARD_READ_RESULT_DENIED
            read.reply(request, &reply)
        }
    }
}

extension ClipboardLocation {
    init(_ location: GhosttyClipboardLocation) {
        switch location {
        case GHOSTTY_CLIPBOARD_LOCATION_SELECTION: self = .selection
        case GHOSTTY_CLIPBOARD_LOCATION_PRIMARY: self = .primary
        default: self = .standard
        }
    }
}

extension Data {
    /// A borrowed library string's bytes, copied.
    init(_ text: GhosttyString) {
        guard let pointer = text.ptr else {
            self.init()
            return
        }
        self.init(bytes: pointer, count: text.len)
    }
}
