import AppKit
import ElabravaCore
import UniformTypeIdentifiers

/// What the view keeps for Save History As….
struct HistoryState {
    /// Asks where to save and in which format, then calls back; nil (the
    /// person cancelled) saves nothing. Nil shows `NSSavePanel` as a sheet
    /// on the window; a test records instead, so no panel shows.
    var ask: ((_ name: String, _ answer: @escaping @MainActor (URL?, Export.Format) -> Void) -> Void)?
    /// The file was written, or not: the error's text. Nil shows an alert
    /// sheet for a failure; a test records.
    var done: ((URL, String?) -> Void)?
}

/// Text out of the tab with its colours (`Export`, core): Edit › Copy with
/// Colours and a block's Copy with Colours put HTML, RTF and plain text on
/// the pasteboard; Shell › Save History As… writes the history and the
/// screen to a file.
extension TerminalView {
    /// The colours that show and `[font] family`.
    var exportLook: Export.Look { terminal.exportLook(fontFamily: settings.fontFamily) }

    /// Edit › Copy with Colours (⌥⇧⌘C): the selection. A block's Copy with
    /// Colours: its output.
    @objc func copyWithColors(_ sender: Any?) {
        guard let copy = coloredCopy(sender) else { return }
        putColored(copy)
    }

    /// Whether Copy with Colours of `item` has something to copy, without
    /// formatting it: the block's output, or a selection.
    func canCopyWithColors(_ item: NSMenuItem) -> Bool {
        guard let id = item.representedObject as? Int else { return terminal.selectionRange != nil }
        return commandLog.index(of: id).flatMap { commandLog.outputCells($0, in: terminal) } != nil
    }

    /// What Copy with Colours of `sender` copies: a block's item names its
    /// block (`representedObject`), the Edit menu's the selection.
    private func coloredCopy(_ sender: Any?) -> Export.ColoredText? {
        if let id = (sender as? NSMenuItem)?.representedObject as? Int {
            guard let index = commandLog.index(of: id), let range = commandLog.outputCells(index, in: terminal) else {
                return nil
            }
            return terminal.coloredText(range, look: exportLook)
        }
        return terminal.coloredText(look: exportLook)
    }

    /// Puts `copy` on the pasteboard, the richest first: HTML for a
    /// browser and a mail, RTF for Notes, Pages and TextEdit, then the text.
    /// AppKit's HTML reader takes about a second for 2 MiB, so the RTF is
    /// made only when an app pastes it, and only up to
    /// `Export.maxRTFSource` of HTML.
    func putColored(_ copy: Export.ColoredText) {
        let pasteboard = clipboard.pasteboard
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(copy.html, forType: .html)
        if copy.html.count <= Export.maxRTFSource {
            let promise = RTFPromise(html: copy.html)
            item.setDataProvider(promise, forTypes: [.rtf])
            clipboard.rtfPromise = promise
        }
        item.setString(copy.plain, forType: .string)
        pasteboard.writeObjects([item])
        if settings.clipboard.notice { showNotice(Clipboard.notice(for: copy.plain)) }
    }

    /// RTF of an HTML fragment, through AppKit's HTML reader; nil when it
    /// cannot read it.
    nonisolated static func rtf(fromHTML html: Data) -> Data? {
        guard
            let text = try? NSAttributedString(
                data: html,
                options: [
                    .documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue,
                ],
                documentAttributes: nil)
        else { return nil }
        return try? text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// Shell › Save History As… (⇧⌘S): the history and the screen, as
    /// plain text or HTML, to the file the person names. The formatter
    /// runs here on the main thread (the library is not thread safe); the
    /// file is written off it.
    @objc func saveHistory(_ sender: Any?) {
        let ask = history.ask ?? { [weak self] name, answer in self?.showSavePanel(name: name, answer: answer) }
        ask(Export.fileName(title: title, format: .plain)) { [weak self] url, format in
            guard let self, let url else { return }
            guard let data = terminal.history(format, look: exportLook, title: title) else {
                return saved(url, "The history could not be read.")
            }
            Export.write(data, to: url) { [weak self] failure in self?.saved(url, failure) }
        }
    }

    private func saved(_ url: URL, _ failure: String?) {
        if let done = history.done { return done(url, failure) }
        guard let failure, let window else { return }
        let alert = NSAlert()
        alert.messageText = "The history was not saved"
        alert.informativeText = failure
        alert.beginSheetModal(for: window)
    }

    /// The save panel as a sheet on the tab's window, with a format menu
    /// that changes the name's extension.
    private func showSavePanel(name: String, answer: @escaping @MainActor (URL?, Export.Format) -> Void) {
        guard let window else { return answer(nil, .plain) }
        let panel = NSSavePanel()
        panel.title = "Save History"
        panel.nameFieldStringValue = name
        panel.isExtensionHidden = false
        let picker = HistoryFormatPicker(panel: panel)
        panel.accessoryView = picker.view
        picker.choose(.plain)
        panel.beginSheetModal(for: window) { response in
            answer(response == .OK ? panel.url : nil, picker.format)
        }
    }
}

/// The format menu under the save panel: Plain Text or HTML, and the
/// panel's type and the name's extension follow it.
@MainActor final class HistoryFormatPicker: NSObject {
    static let formats: [(title: String, format: Export.Format, type: UTType)] = [
        ("Plain Text", .plain, .plainText), ("HTML", .html, .html),
    ]
    private weak var panel: NSSavePanel?
    private let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let view: NSView
    private(set) var format = Export.Format.plain

    init(panel: NSSavePanel) {
        self.panel = panel
        let label = NSTextField(labelWithString: "Format:")
        let stack = NSStackView(views: [label, popUp])
        stack.orientation = .horizontal
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        view = stack
        super.init()
        popUp.addItems(withTitles: Self.formats.map(\.title))
        popUp.target = self
        popUp.action = #selector(changed(_:))
    }

    @objc private func changed(_ sender: NSPopUpButton) {
        choose(Self.formats[max(sender.indexOfSelectedItem, 0)].format)
    }

    func choose(_ format: Export.Format) {
        guard let entry = Self.formats.first(where: { $0.format == format }) else { return }
        self.format = format
        popUp.selectItem(withTitle: entry.title)
        guard let panel else { return }
        panel.allowedContentTypes = [entry.type]
        let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = name + "." + format.fileExtension
    }
}

/// The RTF of Copy with Colours, made from its HTML when an app asks the
/// pasteboard for it: AppKit asks on the main thread.
final class RTFPromise: NSObject, NSPasteboardItemDataProvider {
    private let html: Data

    init(html: Data) { self.html = html }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .rtf, let rtf = TerminalView.rtf(fromHTML: html) else { return }
        item.setData(rtf, forType: .rtf)
    }
}
