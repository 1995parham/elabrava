import Foundation
import Testing

@testable import ElabravaCore

@Suite struct HotkeyTests {
    @Test func aHotkeyIsParsed() throws {
        let standard = try Hotkey("ctrl+`")
        #expect(standard.keyCode == 0x32)
        #expect(standard.mods == .control)
        let many = try Hotkey(" Command+Shift+T ")
        #expect(many.keyCode == 0x11)
        #expect(many.mods == [.command, .shift])
        #expect(many.description == "shift+cmd+t")
        #expect(try Hotkey("option+space").mods == .option)
        #expect(try Hotkey("opt+space") == Hotkey("alt+space"))
        #expect(try Hotkey("control+a") == Hotkey("ctrl+a"))
        // A named key may stand alone; a character may not.
        #expect(try Hotkey("f12").mods == [])
        #expect(try Hotkey("f12").keyCode == 0x6F)
        #expect(try Hotkey("cmd+esc").keyCode == 0x35)
        #expect(try Hotkey("ctrl+return").keyCode == 0x24)
        #expect(try Hotkey("ctrl+alt+shift+cmd+k").description == "ctrl+alt+shift+cmd+k")
    }

    @Test func aBadHotkeySaysWhy() {
        func problem(_ text: String) -> Hotkey.Problem? {
            do {
                _ = try Hotkey(text)
                return nil
            } catch {
                return error
            }
        }
        #expect(problem("") == .empty)
        #expect(problem("   ") == .empty)
        #expect(problem("ctrl+") == .noKey)
        #expect(problem("ctrl+shift") == .unknownKey("shift"))
        #expect(problem("hyper+a") == .unknownModifier("hyper"))
        #expect(problem("ctrl++a") == .unknownModifier(""))
        #expect(problem("ctrl+control+a") == .repeatedModifier("control"))
        #expect(problem("ctrl+f13") == .unknownKey("f13"))
        #expect(problem("ctrl+é") == .unknownKey("é"))
        #expect(problem("a") == .needsModifier("a"))
        #expect(problem("shift+a") == .needsModifier("a"))
        #expect(problem("hyper+a")?.description.contains("hyper") == true)
    }
}
