import Testing

@testable import ElabravaCore

@Suite struct GlassTests {
    private func settings(_ window: String) -> Settings { Settings(config: ConfigFile(text: "[window]\n" + window)) }

    @Test func theWindowIsOpaqueByDefault() {
        #expect(Settings.defaults.opacity == 1)
        #expect(!Settings.defaults.blur)
        #expect(!Settings.defaults.translucent && !Settings.defaults.blursBehind)
    }

    @Test func opacityAndBlurAreRead() {
        let glass = settings("opacity = 0.85\nblur = true\n")
        #expect(glass.opacity == 0.85 && glass.blur)
        #expect(glass.translucent && glass.blursBehind)
        #expect(settings("opacity = 0\n").opacity == 0)
        #expect(settings("opacity = 1\n").opacity == 1)
    }

    @Test func blurNeedsATranslucentBackground() {
        let blurred = settings("blur = true\n")
        #expect(blurred.blur && !blurred.blursBehind)
    }

    @Test func aValueOutOfRangeIsRefused() {
        let broken = settings("opacity = 1.5\nblur = \"yes\"\n")
        #expect(broken.opacity == 1 && !broken.blur)
        #expect(broken.refused == ["window.opacity", "window.blur"])
        #expect(settings("opacity = -0.1\n").refused == ["window.opacity"])
    }
}
