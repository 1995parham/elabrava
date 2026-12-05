import Foundation
import Testing

@testable import ElabravaCore

@Suite struct TouchTests {
    @Test func aTapClicksOnlyForAProgramThatAskedForTheMouse() {
        #expect(TouchGesture.tap.action(programHasMouse: false) == .focus)
        #expect(TouchGesture.tap.action(programHasMouse: true) == .click)
    }

    @Test func aDoubleTapAndALongPressSelectEvenWhenTheProgramHasTheMouse() {
        for mouse in [false, true] {
            #expect(TouchGesture.doubleTap.action(programHasMouse: mouse) == .selectWord)
            #expect(TouchGesture.pressBegan.action(programHasMouse: mouse) == .startSelection)
            #expect(TouchGesture.pressMoved.action(programHasMouse: mouse) == .extendSelection)
            #expect(TouchGesture.pressEnded.action(programHasMouse: mouse) == .endSelection)
        }
    }

    @Test func theTextFollowsTheFinger() {
        var scroll = TouchScroll()
        scroll.began()
        // Rows of 16 points: down 10 is not a row yet, down 20 is one, into the history.
        #expect(scroll.moved(to: 10, rowHeight: 16) == 0)
        #expect(scroll.moved(to: 20, rowHeight: 16) == -1)
        #expect(scroll.moved(to: 52, rowHeight: 16) == -2)
        // Back up: toward the bottom at once, what was left dropped.
        #expect(scroll.moved(to: 30, rowHeight: 16) == 1)
        // A new touch starts from its own place.
        scroll.began()
        #expect(scroll.moved(to: -33, rowHeight: 16) == 2)
    }

    @Test func aWordForADoubleTap() {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.resize(columns: 20, rows: 3, cellWidth: 8, cellHeight: 16)
        terminal.write("hola mar brava")
        terminal.pressSelection(at: GridLocation(x: 6.5, y: 0.5), time: 1, interval: 0.5)
        terminal.releaseSelection(at: GridLocation(x: 6.5, y: 0.5))
        // A click just before does not make it a triple click.
        terminal.selectWord(at: GridLocation(x: 6.5, y: 0.5))
        #expect(terminal.selectedText == "mar")
        terminal.selectWord(at: GridLocation(x: 10.5, y: 0.5))
        #expect(terminal.selectedText == "brava")
    }
}
