// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore

/// Native character geometry shared by Pango and XAML. Rectangles come from
/// the actual allocated label, never from a second approximate typesetter.
@_spi(Host) public enum NativeTextLayout {
    public struct Glyph {
        public let text: String
        public let rect: Rect
        public let line: Int
        public let direction: LayoutDirection
        public init(text: String, rect: Rect, line: Int, direction: LayoutDirection = .leftToRight) {
            self.text = text; self.rect = rect; self.line = line; self.direction = direction
        }
    }

    public static func report(_ glyphs: [Glyph]) -> TextLayoutReport {
        guard !glyphs.isEmpty else { return TextLayoutReport(lines: []) }
        var monotonic = true
        var previousLine = glyphs[0].line
        for index in 1..<glyphs.count {
            let line = glyphs[index].line
            if line < previousLine {
                monotonic = false
                break
            }
            previousLine = line
        }
        if monotonic {
            var lines: [TextLayoutReport.Line] = []
            var start = 0
            while start < glyphs.count {
                let lineKey = glyphs[start].line
                var end = start + 1
                var lineRect = glyphs[start].rect
                while end < glyphs.count && glyphs[end].line == lineKey {
                    lineRect = union(lineRect, glyphs[end].rect)
                    end += 1
                }
                var runs: [TextLayoutReport.Run] = []
                var runStart = start
                while runStart < end {
                    let direction = glyphs[runStart].direction
                    var runEnd = runStart + 1
                    var runRect = glyphs[runStart].rect
                    while runEnd < end && glyphs[runEnd].direction == direction {
                        runRect = union(runRect, glyphs[runEnd].rect)
                        runEnd += 1
                    }
                    var slices: [Rect] = []
                    var sliceTexts: [String] = []
                    slices.reserveCapacity(runEnd - runStart)
                    sliceTexts.reserveCapacity(runEnd - runStart)
                    for index in runStart..<runEnd {
                        let glyph = glyphs[index]
                        if !glyph.text.allSatisfy(\.isNewline) {
                            slices.append(glyph.rect)
                            sliceTexts.append(glyph.text)
                        }
                    }
                    runs.append(TextLayoutReport.Run(rect: runRect, direction: direction, span: -1,
                                                     slices: slices, sliceTexts: sliceTexts))
                    runStart = runEnd
                }
                lines.append(TextLayoutReport.Line(rect: lineRect, runs: runs))
                start = end
            }
            return TextLayoutReport(lines: lines)
        }
        let groups = Dictionary(grouping: glyphs, by: \.line)
        return TextLayoutReport(lines: groups.keys.sorted().compactMap { key in
            guard let glyphs = groups[key], let first = glyphs.first else { return nil }
            let rect = glyphs.dropFirst().reduce(first.rect) { union($0, $1.rect) }
            var runs: [TextLayoutReport.Run] = []
            var current: [Glyph] = []
            func flush() {
                guard let first = current.first else { return }
                let bounds = current.dropFirst().reduce(first.rect) { union($0, $1.rect) }
                let visible = current.filter { !$0.text.allSatisfy(\.isNewline) }
                runs.append(TextLayoutReport.Run(rect: bounds, direction: first.direction, span: -1,
                                                 slices: visible.map(\.rect), sliceTexts: visible.map(\.text)))
                current.removeAll(keepingCapacity: true)
            }
            for glyph in glyphs {
                if let previous = current.last, previous.direction != glyph.direction { flush() }
                current.append(glyph)
            }
            flush()
            return TextLayoutReport.Line(rect: rect, runs: runs)
        })
    }

    public static func union(_ lhs: Rect, _ rhs: Rect) -> Rect {
        let x = min(lhs.x, rhs.x), y = min(lhs.y, rhs.y)
        return Rect(x, y, max(lhs.x + lhs.width, rhs.x + rhs.width) - x,
                    max(lhs.y + lhs.height, rhs.y + rhs.height) - y)
    }
}
