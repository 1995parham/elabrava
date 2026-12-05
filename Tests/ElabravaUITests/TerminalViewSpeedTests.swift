import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// How long one frame takes on a big window full of coloured text: the
/// screen read from the library, and the drawing into a bitmap. A frame at
/// 120 Hz has 8.3 ms. The budgets here are loose, for a slow CI runner;
/// `ELABRAVA_SPEED=1` prints the times.
@MainActor @Suite(.serialized) struct TerminalViewSpeedTests {
    init() { TerminalFonts.register() }

    /// A view of 200 by 60 cells, every row full: a prompt, a coloured file
    /// list, bold and italic, some Persian and box drawing, as `ls`, `git
    /// log` and tmux write.
    private func fullView(_ settings: Settings = .standard) -> TerminalView {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 200 * view.cell.width + 2 * padding, height: 60 * view.cell.height + 2 * padding))
        var text = ""
        for row in 0..<60 {
            if row > 0 { text += "\r\n" }
            var line = ""
            switch row % 6 {
            case 0: line = "\u{1b}[1;32mparham@death-star\u{1b}[0m:\u{1b}[1;34m~/Documents/Git\u{1b}[0m$ ls -la --color"
            case 1: line = "\u{1b}[34mdrwxr-xr-x\u{1b}[0m  12 parham staff  384 Dec  3 21:11 \u{1b}[1;34mSources\u{1b}[0m"
            case 2: line = "\u{1b}[33m129d0df\u{1b}[0m \u{1b}[3mSay in the README what 0.3.0 has\u{1b}[0m (HEAD -> main)"
            case 3: line = "│ سلام دنیا، این یک خط فارسی است │ and Latin text after it"
            case 4: line = "\u{1b}[38;5;208mwarning:\u{1b}[0m the quick brown fox jumps over the lazy dog 0123456789"
            default: line = "\u{1b}[48;5;236m func draw(_ dirtyRect: NSRect) { let screen = terminal.screen() } \u{1b}[0m"
            }
            while line.count < 400 { line += "  " + line }
            text += String(line.prefix(380))
        }
        view.terminal.write(text)
        return view
    }

    /// The median of `runs` runs of `body`, in milliseconds: slower code
    /// makes most runs slower, while another process on the machine (a
    /// shared CI runner) makes only some runs slower, which the mean took in.
    private func milliseconds(_ runs: Int, _ body: () -> Void) -> Double {
        body()  // the first frame fills the caches
        let times = (0..<runs).map { _ in
            let start = ContinuousClock.now
            body()
            let elapsed = ContinuousClock.now - start
            return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        }
        return times.sorted()[runs / 2]
    }

    @Test func aFullScreenFrameFitsTheBudget() {
        let view = fullView()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        if let loop = ProcessInfo.processInfo.environment["ELABRAVA_SPEED_LOOP"].flatMap(Int.init) {
            for _ in 0..<loop { view.cacheDisplay(in: view.bounds, to: rep) }
        }
        let screen = milliseconds(20) { _ = view.terminal.screen() }
        let frame = milliseconds(20) { view.cacheDisplay(in: view.bounds, to: rep) }
        // A key press or a line of output: one row (and its neighbours).
        let row = milliseconds(50) { view.cacheDisplay(in: view.rowRect(30), to: rep) }
        if let folder = ProcessInfo.processInfo.environment["ELABRAVA_TEST_PICTURES"], !folder.isEmpty {
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("speed-full.png"))
        }
        if ProcessInfo.processInfo.environment["ELABRAVA_SPEED"] != nil {
            print(
                "speed (median): screen \(String(format: "%.2f", screen)) ms, frame \(String(format: "%.2f", frame)) ms,"
                    + " row \(String(format: "%.2f", row)) ms")
        }
        // The CI runner is about twice as slow as a Mac at a desk (a frame
        // took 65 ms there on average, 2026-12-03).
        let slack = ProcessInfo.processInfo.environment["CI"] == nil ? 1.0 : 2.0
        #expect(screen < 20 * slack, "the screen read took \(screen) ms")
        #expect(frame < 60 * slack, "a frame took \(frame) ms")
        #expect(row < 15 * slack, "a row took \(row) ms")
    }

    /// With `font.features` the letters are shaped by Core Text; a shaped
    /// run is cached, so a frame of the same text costs little more, and
    /// the first frame, which shapes every row, stays under the budget too.
    /// The first frame is timed on three new views, each with a cold cache
    /// of its own, and the fastest counts: one sample on the shared CI
    /// runner took 333 ms once (2026-12-05) while the code was unchanged.
    @Test func aFrameWithLigaturesFitsTheBudget() {
        let settings = Settings(
            config: ConfigFile(text: "[font]\nfamily = \"Maple Mono\"\nfeatures = [\"calt\", \"cv04\"]\n"))
        var view = fullView(settings)
        var rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        var first = Double.infinity
        for run in 0..<3 {
            if run > 0 {
                view = fullView(settings)
                rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            }
            let start = ContinuousClock.now
            view.cacheDisplay(in: view.bounds, to: rep)
            let elapsed = ContinuousClock.now - start
            first = min(first, Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
        }
        let frame = milliseconds(20) { view.cacheDisplay(in: view.bounds, to: rep) }
        if ProcessInfo.processInfo.environment["ELABRAVA_SPEED"] != nil {
            print("speed with features: first \(String(format: "%.2f", first)) ms, frame \(String(format: "%.2f", frame)) ms")
        }
        let slack = ProcessInfo.processInfo.environment["CI"] == nil ? 1.0 : 2.0
        #expect(first < 120 * slack, "the first frame took \(first) ms")
        #expect(frame < 60 * slack, "a frame took \(frame) ms")
    }
}
