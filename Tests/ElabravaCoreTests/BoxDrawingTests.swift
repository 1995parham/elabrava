import Testing

@testable import ElabravaCore

@Suite struct BoxDrawingTests {
    /// Cell sizes in device pixels: JetBrains Mono at 13 and 14 points on a
    /// Retina screen, and an odd one on a plain screen.
    static let sizes: [(Double, Double)] = [(16, 34), (18, 36), (9, 17)]

    static let drawn: [Unicode.Scalar] = (Array(0x2500...0x259F) + Array(0xE0B0...0xE0B7)).compactMap(Unicode.Scalar.init)

    private func rects(_ scalar: Unicode.Scalar, _ width: Double, _ height: Double) -> [BoxDrawing.Rect] {
        BoxDrawing.pieces(String(scalar), width: width, height: height).compactMap {
            if case .fill(let rect, _) = $0 { rect } else { nil }
        }
    }

    @Test func everyCharacterOfTheRangesIsDrawn() {
        for scalar in Self.drawn {
            #expect(BoxDrawing.handles(String(scalar)), "U+\(String(scalar.value, radix: 16))")
            #expect(!BoxDrawing.pieces(String(scalar), width: 16, height: 34).isEmpty)
        }
        #expect(!BoxDrawing.handles("a"))
        #expect(!BoxDrawing.handles(""))
        #expect(!BoxDrawing.handles("\u{2500}\u{0301}"))
        #expect(!BoxDrawing.handles("\u{25A0}"))
    }

    @Test func theTableReadsAsTheUnicodeNamesSay() throws {
        let corner = try #require(BoxDrawing.shape("┌"))
        #expect(corner == .lines(.init(up: .none, right: .light, down: .light, left: .none)))
        #expect(BoxDrawing.shape("╋") == .lines(.init(up: .heavy, right: .heavy, down: .heavy, left: .heavy)))
        #expect(BoxDrawing.shape("╟") == .lines(.init(up: .double, right: .light, down: .double, left: .none)))
        #expect(BoxDrawing.shape("╾") == .lines(.init(up: .none, right: .light, down: .none, left: .heavy)))
        #expect(BoxDrawing.shape("╭") == .rounded(.downRight))
        #expect(BoxDrawing.shape("┅") == .dashed(.horizontal, .heavy, count: 3))
        #expect(BoxDrawing.shape("╎") == .dashed(.vertical, .light, count: 2))
        #expect(BoxDrawing.shape("▒") == .blocks([.init(0, 0, 8, 8)], opacity: 0.5))
    }

    /// Each arm reaches its edge of the cell, and an arm of one weight
    /// meets that edge at the same place in every character: so `─` joins
    /// `┌`, `┼` and `╴` in the next column, and `│` joins them in the next row.
    @Test func armsReachTheEdgesAtTheSamePlace() {
        for (width, height) in Self.sizes {
            var seen: [String: [Double]] = [:]
            for scalar in Self.drawn {
                guard case .lines(let arms) = BoxDrawing.shape(scalar) else { continue }
                let rects = rects(scalar, width, height)
                func meet(
                    _ edge: String, _ weight: BoxDrawing.Weight, _ touches: (BoxDrawing.Rect) -> Bool,
                    _ across: (BoxDrawing.Rect) -> [Double]
                ) {
                    guard weight != .none else { return }
                    let spans = rects.filter(touches).flatMap(across).sorted()
                    #expect(!spans.isEmpty, "U+\(String(scalar.value, radix: 16)) \(edge)")
                    let key = "\(edge) \(weight)"
                    if let first = seen[key] {
                        #expect(first == spans, "U+\(String(scalar.value, radix: 16)) \(key) in \(width)×\(height)")
                    } else {
                        seen[key] = spans
                    }
                }
                meet("up", arms.up, { $0.y == 0 }, { [$0.x, $0.x + $0.width] })
                meet("down", arms.down, { $0.y + $0.height == height }, { [$0.x, $0.x + $0.width] })
                meet("left", arms.left, { $0.x == 0 }, { [$0.y, $0.y + $0.height] })
                meet("right", arms.right, { $0.x + $0.width == width }, { [$0.y, $0.y + $0.height] })
            }
            // Opposite edges meet: up with down, left with right.
            #expect(seen["up light"] == seen["down light"] && seen["left heavy"] == seen["right heavy"])
            #expect(seen["up double"] == seen["down double"] && seen["left double"] == seen["right double"])
            // A light line is one light width, a heavy line two.
            let light = BoxDrawing.lightWidth(cellWidth: width)
            #expect(seen["left light"].map { $0[1] - $0[0] } == light)
            #expect(seen["up heavy"].map { $0[1] - $0[0] } == light * 2)
        }
    }

    @Test func linesStayInsideTheCellAndAreWholePixels() {
        for (width, height) in Self.sizes {
            for scalar in Self.drawn {
                for rect in rects(scalar, width, height) {
                    #expect(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= width && rect.y + rect.height <= height)
                    #expect(rect.x == rect.x.rounded() && rect.y == rect.y.rounded())
                    #expect(rect.width == rect.width.rounded() && rect.height == rect.height.rounded())
                }
            }
        }
    }

    @Test func blocksFillTheCellExactly() {
        for (width, height) in Self.sizes {
            let full = BoxDrawing.Rect(x: 0, y: 0, width: width, height: height)
            #expect(BoxDrawing.pieces("█", width: width, height: height) == [.fill(full, opacity: 1)])
            #expect(BoxDrawing.pieces("░", width: width, height: height) == [.fill(full, opacity: 0.25)])
            #expect(BoxDrawing.pieces("▓", width: width, height: height) == [.fill(full, opacity: 0.75)])
            // The upper and the lower half meet with no gap and no overlap.
            let upper = rects("▀", width, height)[0]
            let lower = rects("▄", width, height)[0]
            #expect(upper.y == 0 && upper.height + lower.height == height && lower.y == upper.height)
            // ▚ is two quadrants that touch at the centre.
            let quadrants = rects("▚", width, height)
            #expect(quadrants.count == 2)
            #expect(quadrants[0].x + quadrants[0].width == quadrants[1].x)
            #expect(quadrants[1].x + quadrants[1].width == width && quadrants[1].y + quadrants[1].height == height)
            // The eighths of htop's meters grow by whole pixels up to the cell.
            let lowers = (0x2581...0x2588).map { rects(Unicode.Scalar($0)!, width, height)[0] }
            #expect(lowers.allSatisfy { $0.y + $0.height == height })
            #expect(zip(lowers, lowers.dropFirst()).allSatisfy { $0.height <= $1.height })
        }
    }

    @Test func dashesAreEvenAndInside() {
        let dashes = rects("┄", 16, 34)
        #expect(dashes.count == 3)
        #expect(dashes.allSatisfy { $0.width > 0 && $0.x >= 0 && $0.x + $0.width <= 16 })
        #expect(Set(dashes.map(\.y)) == [rects("─", 16, 34)[0].y])
        #expect(rects("╏", 16, 34).count == 2)
    }

    @Test func powerlineHalfCirclesFillTheCellHeight() {
        // A solid cap runs from the top to the bottom of the flat edge and
        // reaches the other edge in the middle, at any line height.
        for height in [34.0, 38.0] {
            guard case .path(let steps) = BoxDrawing.pieces("\u{E0B4}", width: 16, height: height).first,
                case .move(let start) = steps.first, case .curve(_, _, let middle) = steps[1],
                case .curve(_, _, let end) = steps[2]
            else {
                Issue.record("a solid half circle is a filled path")
                return
            }
            #expect(start == .init(0, 0))
            #expect(middle == .init(16, height / 2))
            #expect(end == .init(0, height))
        }
        guard case .path(let left) = BoxDrawing.pieces("\u{E0B6}", width: 16, height: 34).first,
            case .curve(_, _, let tip) = left[1]
        else {
            Issue.record("a solid half circle is a filled path")
            return
        }
        #expect(tip == .init(0, 17))
        // The thin arc lies inside by half its width.
        let light = BoxDrawing.lightWidth(cellWidth: 16)
        guard case .stroke(let arc, let width) = BoxDrawing.pieces("\u{E0B5}", width: 16, height: 34).first,
            case .move(let top) = arc.first, case .curve(_, _, let edge) = arc[1]
        else {
            Issue.record("a thin half circle is a stroke")
            return
        }
        #expect(top == .init(0, light / 2))
        #expect(edge == .init(16 - light / 2, 17))
        #expect(width == light)
    }

    @Test func powerlineTrianglesFillTheCellHeight() {
        #expect(
            BoxDrawing.pieces("\u{E0B0}", width: 16, height: 34) == [.polygon([.init(0, 0), .init(16, 17), .init(0, 34)])])
        #expect(
            BoxDrawing.pieces("\u{E0B2}", width: 16, height: 34) == [.polygon([.init(16, 0), .init(0, 17), .init(16, 34)])])
        guard case .stroke(let steps, let width) = BoxDrawing.pieces("\u{E0B1}", width: 16, height: 34).first else {
            Issue.record("a chevron is a stroke")
            return
        }
        // The arms run on along their slope past the top and the bottom.
        let light = BoxDrawing.lightWidth(cellWidth: 16)
        let overX = -16 * light / 17
        #expect(steps == [.move(.init(overX, -light)), .line(.init(16, 17)), .line(.init(overX, 34 + light))])
        #expect(width == light)
    }

    @Test func aRoundedCornerStartsAndEndsOnTheLightLines() {
        let light = rects("─", 16, 34)[0]
        let vertical = rects("│", 16, 34)[0]
        guard case .stroke(let steps, _) = BoxDrawing.pieces("╭", width: 16, height: 34).first else {
            Issue.record("a rounded corner is a stroke")
            return
        }
        #expect(steps.first == .move(.init(16, light.y + light.height / 2)))
        #expect(steps.last == .line(.init(vertical.x + vertical.width / 2, 34)))
    }
}
