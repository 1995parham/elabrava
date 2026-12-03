import Foundation
import Testing

@testable import ElabravaCore

@Suite struct PointerShapeTests {
    /// The shape after a program wrote OSC 22 with `name`.
    private func shape(_ name: String) -> PointerShape {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write("\u{1b}]22;\(name)\u{1b}\\")
        return terminal.pointerShape
    }

    @Test func theIBeamShowsUntilAProgramAsks() {
        #expect(Terminal(columns: 20, rows: 3).pointerShape == .text)
    }

    @Test func eachNameGetsTheClosestShape() {
        #expect(shape("default") == .arrow)
        #expect(shape("text") == .text)
        #expect(shape("vertical-text") == .verticalText)
        #expect(shape("pointer") == .pointingHand)
        #expect(shape("crosshair") == .crosshair)
        #expect(shape("cell") == .crosshair)
        #expect(shape("context-menu") == .contextualMenu)
        #expect(shape("alias") == .dragLink)
        #expect(shape("copy") == .dragCopy)
        #expect(shape("grab") == .openHand)
        #expect(shape("move") == .openHand)
        #expect(shape("grabbing") == .closedHand)
        #expect(shape("not-allowed") == .notAllowed)
        #expect(shape("no-drop") == .notAllowed)
        #expect(shape("col-resize") == .columnResize)
        #expect(shape("row-resize") == .rowResize)
        #expect(shape("zoom-in") == .zoomIn)
        #expect(shape("zoom-out") == .zoomOut)
    }

    @Test func aResizeNameGetsItsEdgeAndItsWays() {
        #expect(shape("n-resize") == .frameResize(.top, outwardOnly: true))
        #expect(shape("e-resize") == .frameResize(.right, outwardOnly: true))
        #expect(shape("s-resize") == .frameResize(.bottom, outwardOnly: true))
        #expect(shape("w-resize") == .frameResize(.left, outwardOnly: true))
        #expect(shape("ne-resize") == .frameResize(.topRight, outwardOnly: true))
        #expect(shape("nw-resize") == .frameResize(.topLeft, outwardOnly: true))
        #expect(shape("se-resize") == .frameResize(.bottomRight, outwardOnly: true))
        #expect(shape("sw-resize") == .frameResize(.bottomLeft, outwardOnly: true))
        #expect(shape("ew-resize") == .frameResize(.right, outwardOnly: false))
        #expect(shape("ns-resize") == .frameResize(.top, outwardOnly: false))
        #expect(shape("nesw-resize") == .frameResize(.topRight, outwardOnly: false))
        #expect(shape("nwse-resize") == .frameResize(.topLeft, outwardOnly: false))
    }

    @Test func aNameMacOSHasNoShapeForIsTheArrow() {
        #expect(shape("help") == .arrow)
        #expect(shape("wait") == .arrow)
        #expect(shape("progress") == .arrow)
        #expect(shape("all-scroll") == .arrow)
    }

    @Test func anUnknownNameKeepsTheShape() {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write("\u{1b}]22;pointer\u{1b}\\\u{1b}]22;no-such-shape\u{1b}\\")
        #expect(terminal.pointerShape == .pointingHand)
    }

    /// A full reset (RIS) keeps the shape, as in Ghostty: the program
    /// that asked gives the I-beam back by its name.
    @Test func onlyTheProgramGivesTheIBeamBack() {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write("\u{1b}]22;crosshair\u{1b}\\")
        terminal.write("\u{1b}c")
        #expect(terminal.pointerShape == .crosshair)
        terminal.write("\u{1b}]22;text\u{1b}\\")
        #expect(terminal.pointerShape == .text)
    }

    @Test func theHandOverALinkWins() {
        #expect(PointerShape.shown(requested: .crosshair, overLink: true) == .pointingHand)
        #expect(PointerShape.shown(requested: .crosshair, overLink: false) == .crosshair)
        #expect(PointerShape.shown(requested: .text, overLink: false) == .text)
    }
}
