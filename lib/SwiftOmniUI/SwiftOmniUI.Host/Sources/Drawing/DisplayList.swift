//
//  DisplayList.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore

/// Platform-agnostic GPU display list shared by WinUI (Direct2D + DirectWrite)
/// and Linux GTK4 (GtkSnapshot / GskRenderNode). Pure visual leaves emit value-type
/// items here instead of allocating native platform control objects.
@_spi(Host) public struct DisplayList: Equatable, Sendable {
    public var items: [DisplayItem] = []

    public init(_ items: [DisplayItem] = []) {
        self.items = items
    }

    public var isEmpty: Bool { items.isEmpty }

    public mutating func append(_ item: DisplayItem) {
        items.append(item)
    }

    public mutating func append(contentsOf other: DisplayList) {
        items.append(contentsOf: other.items)
    }
}

@_spi(Host) public struct DisplayGradientStop: Equatable, Sendable {
    public var offset: Double
    public var argb: UInt32

    public init(offset: Double, argb: UInt32) {
        self.offset = offset
        self.argb = argb
    }
}

@_spi(Host) public enum DisplayBrush: Equatable, Sendable {
    case none
    case solid(UInt32)
    case linear(startX: Double, startY: Double, endX: Double, endY: Double, stops: [DisplayGradientStop])
    case radial(centerX: Double, centerY: Double, radiusX: Double, radiusY: Double, stops: [DisplayGradientStop])

    public var drawsInk: Bool {
        switch self {
        case .none: false
        case .solid(let argb): (argb >> 24) != 0
        case .linear(_, _, _, _, let stops), .radial(_, _, _, _, let stops):
            stops.contains { ($0.argb >> 24) != 0 }
        }
    }
}

@_spi(Host) public struct DisplayTextRun: Equatable, Sendable {
    public var text: String
    public var color: UInt32?
    public var background: UInt32?
    public var fontSize: Double?
    public var fontWeight: Int32?
    public var italic: Bool?
    public var fontFamily: String?
    public var underline: Bool
    public var strikethrough: Bool
    public var baselineOffset: Double
    public var inlineImagePath: String?
    public var inlineSymbolGlyph: String?
    public var inlineWidth: Double
    public var inlineHeight: Double

    public init(
        text: String,
        color: UInt32? = nil,
        background: UInt32? = nil,
        fontSize: Double? = nil,
        fontWeight: Int32? = nil,
        italic: Bool? = nil,
        fontFamily: String? = nil,
        underline: Bool = false,
        strikethrough: Bool = false,
        baselineOffset: Double = 0,
        inlineImagePath: String? = nil,
        inlineSymbolGlyph: String? = nil,
        inlineWidth: Double = 0,
        inlineHeight: Double = 0
    ) {
        self.text = text
        self.color = color
        self.background = background
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.italic = italic
        self.fontFamily = fontFamily
        self.underline = underline
        self.strikethrough = strikethrough
        self.baselineOffset = baselineOffset
        self.inlineImagePath = inlineImagePath
        self.inlineSymbolGlyph = inlineSymbolGlyph
        self.inlineWidth = inlineWidth
        self.inlineHeight = inlineHeight
    }
}

@_spi(Host) public enum DisplayClipShape: Equatable, Sendable {
    case rect(Rect)
    case roundedRect(rect: Rect, topLeft: Double, topRight: Double, bottomRight: Double, bottomLeft: Double)
    case ellipse(Rect)
    case path(rect: Rect, commands: [Double], evenOdd: Bool)
}

@_spi(Host) public enum DisplayItem: Equatable, Sendable {
    case roundedRect(
        rect: Rect,
        topLeft: Double,
        topRight: Double,
        bottomRight: Double,
        bottomLeft: Double,
        fill: DisplayBrush,
        stroke: DisplayBrush,
        strokeWidth: Double,
        opacity: Double
    )
    case ellipse(
        rect: Rect,
        fill: DisplayBrush,
        stroke: DisplayBrush,
        strokeWidth: Double,
        opacity: Double
    )
    case path(
        rect: Rect,
        commands: [Double],
        evenOdd: Bool,
        fill: DisplayBrush,
        stroke: DisplayBrush,
        strokeWidth: Double,
        dashes: [Double],
        dashOffset: Double,
        cap: Int32,
        join: Int32,
        miter: Double,
        opacity: Double
    )
    case image(
        rect: Rect,
        filePath: String,
        aspect: Int32,
        tint: UInt32?,
        opacity: Double
    )
    case symbol(
        rect: Rect,
        glyph: String,
        fontSize: Double,
        weight: Int32,
        tint: UInt32,
        opacity: Double
    )
    case text(
        rect: Rect,
        runs: [DisplayTextRun],
        alignment: Int32,
        lineLimit: Int32,
        lineSpacing: Double,
        lineHeight: Double,
        characterSpacing: Double,
        defaultColor: UInt32,
        defaultFontSize: Double,
        defaultFontWeight: Int32,
        defaultItalic: Bool,
        defaultFontFamily: String,
        opacity: Double
    )
    case pushClip(DisplayClipShape)
    case popClip
    case pushOpacity(rect: Rect, opacity: Double)
    case popOpacity
    case pushTransform(centerX: Double, centerY: Double, scaleX: Double, scaleY: Double, rotation: Double)
    case popTransform
}

@_spi(Host) public enum DisplayOp: Int32 {
    case roundedRect = 1
    case ellipse = 2
    case path = 3
    case image = 4
    case symbol = 5
    case text = 6
    case pushClip = 7
    case popClip = 8
    case pushOpacity = 9
    case popOpacity = 10
    case pushTransform = 11
    case popTransform = 12
}

@_spi(Host) public struct EncodedDisplayList: Equatable, Sendable {
    public var ints: [Int32] = []
    public var doubles: [Double] = []
    public var strings: [String] = []
}

extension DisplayList {
    @_spi(Host) public func encode() -> EncodedDisplayList {
        var out = EncodedDisplayList()
        out.ints.reserveCapacity(items.count * 12)
        out.doubles.reserveCapacity(items.count * 12)
        out.strings.reserveCapacity(items.count)
        var stringIndices: [String: Int32] = Dictionary(minimumCapacity: items.count)

        func intern(_ s: String) -> Int32 {
            if let existing = stringIndices[s] { return existing }
            let idx = Int32(out.strings.count)
            out.strings.append(s)
            stringIndices[s] = idx
            return idx
        }

        func writeRect(_ r: Rect) {
            out.doubles.append(r.x)
            out.doubles.append(r.y)
            out.doubles.append(r.width)
            out.doubles.append(r.height)
        }

        func writeBrush(_ brush: DisplayBrush) {
            switch brush {
            case .none:
                out.ints.append(0)
            case .solid(let argb):
                out.ints.append(1)
                out.ints.append(Int32(bitPattern: argb))
            case .linear(let sx, let sy, let ex, let ey, let stops):
                out.ints.append(2)
                out.ints.append(Int32(stops.count))
                out.doubles.append(sx)
                out.doubles.append(sy)
                out.doubles.append(ex)
                out.doubles.append(ey)
                for stop in stops {
                    out.ints.append(Int32(bitPattern: stop.argb))
                    out.doubles.append(stop.offset)
                }
            case .radial(let cx, let cy, let rx, let ry, let stops):
                out.ints.append(3)
                out.ints.append(Int32(stops.count))
                out.doubles.append(cx)
                out.doubles.append(cy)
                out.doubles.append(rx)
                out.doubles.append(ry)
                for stop in stops {
                    out.ints.append(Int32(bitPattern: stop.argb))
                    out.doubles.append(stop.offset)
                }
            }
        }

        for item in items {
            switch item {
            case .roundedRect(let rect, let tl, let tr, let br, let bl, let fill, let stroke, let strokeWidth, let opacity):
                out.ints.append(DisplayOp.roundedRect.rawValue)
                writeRect(rect)
                out.doubles.append(tl)
                out.doubles.append(tr)
                out.doubles.append(br)
                out.doubles.append(bl)
                out.doubles.append(strokeWidth)
                out.doubles.append(opacity)
                writeBrush(fill)
                writeBrush(stroke)

            case .ellipse(let rect, let fill, let stroke, let strokeWidth, let opacity):
                out.ints.append(DisplayOp.ellipse.rawValue)
                writeRect(rect)
                out.doubles.append(strokeWidth)
                out.doubles.append(opacity)
                writeBrush(fill)
                writeBrush(stroke)

            case .path(let rect, let commands, let evenOdd, let fill, let stroke, let strokeWidth,
                       let dashes, let dashOffset, let cap, let join, let miter, let opacity):
                out.ints.append(DisplayOp.path.rawValue)
                out.ints.append(evenOdd ? 1 : 0)
                out.ints.append(Int32(commands.count))
                out.ints.append(Int32(dashes.count))
                out.ints.append(cap)
                out.ints.append(join)
                writeRect(rect)
                out.doubles.append(strokeWidth)
                out.doubles.append(dashOffset)
                out.doubles.append(miter)
                out.doubles.append(opacity)
                out.doubles.append(contentsOf: commands)
                out.doubles.append(contentsOf: dashes)
                writeBrush(fill)
                writeBrush(stroke)

            case .image(let rect, let filePath, let aspect, let tint, let opacity):
                out.ints.append(DisplayOp.image.rawValue)
                out.ints.append(intern(filePath))
                out.ints.append(aspect)
                out.ints.append(tint != nil ? 1 : 0)
                out.ints.append(Int32(bitPattern: tint ?? 0))
                writeRect(rect)
                out.doubles.append(opacity)

            case .symbol(let rect, let glyph, let fontSize, let weight, let tint, let opacity):
                out.ints.append(DisplayOp.symbol.rawValue)
                out.ints.append(intern(glyph))
                out.ints.append(weight)
                out.ints.append(Int32(bitPattern: tint))
                writeRect(rect)
                out.doubles.append(fontSize)
                out.doubles.append(opacity)

            case .text(let rect, let runs, let alignment, let lineLimit, let lineSpacing, let lineHeight,
                       let characterSpacing, let defaultColor, let defaultFontSize, let defaultFontWeight,
                       let defaultItalic, let defaultFontFamily, let opacity):
                out.ints.append(DisplayOp.text.rawValue)
                out.ints.append(Int32(runs.count))
                out.ints.append(alignment)
                out.ints.append(lineLimit)
                out.ints.append(Int32(bitPattern: defaultColor))
                out.ints.append(defaultFontWeight)
                out.ints.append(defaultItalic ? 1 : 0)
                out.ints.append(intern(defaultFontFamily))
                writeRect(rect)
                out.doubles.append(lineSpacing)
                out.doubles.append(lineHeight)
                out.doubles.append(characterSpacing)
                out.doubles.append(defaultFontSize)
                out.doubles.append(opacity)
                for run in runs {
                    out.ints.append(intern(run.text))
                    var flags: Int32 = 0
                    if run.color != nil { flags |= 1 }
                    if run.background != nil { flags |= 2 }
                    if run.fontSize != nil { flags |= 4 }
                    if run.fontWeight != nil { flags |= 8 }
                    if run.italic != nil { flags |= 16 }
                    if run.fontFamily != nil { flags |= 32 }
                    if run.underline { flags |= 64 }
                    if run.strikethrough { flags |= 128 }
                    if run.baselineOffset != 0 { flags |= 256 }
                    if run.inlineImagePath != nil { flags |= 512 }
                    if run.inlineSymbolGlyph != nil { flags |= 1024 }
                    out.ints.append(flags)
                    if let c = run.color { out.ints.append(Int32(bitPattern: c)) }
                    if let bg = run.background { out.ints.append(Int32(bitPattern: bg)) }
                    if let fs = run.fontSize { out.doubles.append(fs) }
                    if let fw = run.fontWeight { out.ints.append(fw) }
                    if let it = run.italic { out.ints.append(it ? 1 : 0) }
                    if let ff = run.fontFamily { out.ints.append(intern(ff)) }
                    if run.baselineOffset != 0 { out.doubles.append(run.baselineOffset) }
                    if let imgPath = run.inlineImagePath {
                        out.ints.append(intern(imgPath))
                        out.doubles.append(run.inlineWidth)
                        out.doubles.append(run.inlineHeight)
                    }
                    if let symGlyph = run.inlineSymbolGlyph {
                        out.ints.append(intern(symGlyph))
                        out.doubles.append(run.inlineWidth)
                        out.doubles.append(run.inlineHeight)
                    }
                }

            case .pushClip(let shape):
                out.ints.append(DisplayOp.pushClip.rawValue)
                switch shape {
                case .rect(let rect):
                    out.ints.append(0)
                    writeRect(rect)
                case .roundedRect(let rect, let tl, let tr, let br, let bl):
                    out.ints.append(1)
                    writeRect(rect)
                    out.doubles.append(tl)
                    out.doubles.append(tr)
                    out.doubles.append(br)
                    out.doubles.append(bl)
                case .ellipse(let rect):
                    out.ints.append(2)
                    writeRect(rect)
                case .path(let rect, let commands, let evenOdd):
                    out.ints.append(3)
                    out.ints.append(evenOdd ? 1 : 0)
                    out.ints.append(Int32(commands.count))
                    writeRect(rect)
                    out.doubles.append(contentsOf: commands)
                }

            case .popClip:
                out.ints.append(DisplayOp.popClip.rawValue)

            case .pushOpacity(let rect, let opacity):
                out.ints.append(DisplayOp.pushOpacity.rawValue)
                writeRect(rect)
                out.doubles.append(opacity)

            case .popOpacity:
                out.ints.append(DisplayOp.popOpacity.rawValue)

            case .pushTransform(let cx, let cy, let sx, let sy, let rotation):
                out.ints.append(DisplayOp.pushTransform.rawValue)
                out.doubles.append(cx)
                out.doubles.append(cy)
                out.doubles.append(sx)
                out.doubles.append(sy)
                out.doubles.append(rotation)

            case .popTransform:
                out.ints.append(DisplayOp.popTransform.rawValue)
            }
        }

        return out
    }
}
