import Testing

@testable import ElabravaCore

@Suite struct FontZoomTests {
    @Test func aStepIsOnePointBelowSixteenAndTwoAbove() {
        #expect(FontZoom.larger(than: 14) == 15)
        #expect(FontZoom.larger(than: 15) == 16)
        #expect(FontZoom.larger(than: 16) == 18)
        #expect(FontZoom.larger(than: 18) == 20)
        #expect(FontZoom.smaller(than: 20) == 18)
        #expect(FontZoom.smaller(than: 18) == 16)
        #expect(FontZoom.smaller(than: 16) == 15)
        #expect(FontZoom.smaller(than: 14) == 13)
    }

    @Test func aSizeOffTheGridGoesToTheNextSizeOnIt() {
        #expect(FontZoom.larger(than: 13.5) == 14)
        #expect(FontZoom.smaller(than: 13.5) == 13)
        #expect(FontZoom.larger(than: 15.5) == 16)
        #expect(FontZoom.larger(than: 17) == 18)
        #expect(FontZoom.smaller(than: 17) == 16)
        #expect(FontZoom.smaller(than: 19) == 18)
    }

    @Test func theSizeStaysFromSixToSeventyTwo() {
        #expect(FontZoom.smaller(than: 6) == 6)
        #expect(FontZoom.smaller(than: 6.5) == 6)
        #expect(FontZoom.larger(than: 71) == 72)
        #expect(FontZoom.larger(than: 72) == 72)
        #expect(FontZoom.larger(than: 3) == 6)
        #expect(FontZoom.smaller(than: 90) == 72)
    }

    @Test func stepsGoBothWaysOverTheWholeRange() {
        var size = 6.0
        var up = [size]
        while size < 72 {
            size = FontZoom.larger(than: size)
            up.append(size)
        }
        // 6 to 16 by one point, then 18 to 72 by two.
        #expect(up.count == 11 + 28)
        var down = [size]
        while size > 6 {
            size = FontZoom.smaller(than: size)
            down.append(size)
        }
        #expect(down == up.reversed())
    }

    @Test func resetGoesBackToTheConfiguredSize() {
        #expect(FontZoom.apply(.reset, to: 30, configured: 14) == 14)
        #expect(FontZoom.apply(.larger, to: 14, configured: 14) == 15)
        #expect(FontZoom.apply(.smaller, to: 14, configured: 14) == 13)
    }

    @Test func theControlSocketNamesTheSteps() {
        #expect(FontZoom.Step(rawValue: "in") == .larger)
        #expect(FontZoom.Step(rawValue: "out") == .smaller)
        #expect(FontZoom.Step(rawValue: "reset") == .reset)
        #expect(FontZoom.Step(rawValue: "up") == nil)
    }
}
