//
//  SlotDirectRenderer.swift
//  SwiftOmniUI
//
//  Zero-object flat-graph leaf renderer & measurer: reads contiguous `SlotArena`
//  SoA arrays directly into `DisplayList` and DirectWrite without allocating
//  `MountedElement`, `WinUIElement`, or `WinUIView` instances.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// Shared zero-allocation sentinel view placed in `WinUILayoutItem.view` for pure-arena
/// flat leaf slots (`flatSlot != .none`). Never attached to XAML; never mutated per-leaf.
@MainActor
final class WinUIFlatSlotSentinel: WinUIView {
    static let shared = WinUIFlatSlotSentinel()

    private init() {
        super.init(gpuLeafReportsAllocationFromArrange: true) { _ in
            swiftomniui_winui_divider_make()
        }
    }

    override var drawsIntoHostDisplayList: Bool { true }
    override func measure(width: Double?, height: Double?) -> LayoutSize { .zero }
    override func prepareMeasure(width: Double, height: Double? = nil) {}
}

@MainActor
enum SlotDirectRenderer {
    private static let themeDividerColorSentinel: UInt32 = 0x0100_0001
    private static let themeTextColorSentinel: UInt32 = 0x0100_0002
    private static let platformFontSize: Double = 14.0
    private static let lineHeightOfFont: Double = 1.35

    /// Computes exact `LayoutValues` for a bypassed flat-leaf slot directly from `SlotArena.layout[i]`.
    static func layoutValues(
        for slot: SlotId,
        in arena: SlotArena,
        parentType: NodeType
    ) -> LayoutValues {
        let i = Int(slot)
        let type = arena.headers[i].type
        let ls = arena.layout[i]
        let pm = ls.presenceMask
        var values = LayoutValues()

        var hAlign: Int32?
        var hAlignDefault: Int32?
        var vAlign: Int32?
        var vAlignDefault: Int32?
        var rawMinW: Double?
        var rawMinH: Double?
        var rawMaxW: Double?
        var rawMaxH: Double?

        if pm != 0 {
            if (pm & CompactLayoutSlot.bitPadding) != 0 {
                values.margin = EdgeInsets(ls.paddingLeft, ls.paddingTop, ls.paddingRight, ls.paddingBottom)
            }
            if (pm & CompactLayoutSlot.bitFlex) != 0 { values.flex = ls.flex }
            if (pm & CompactLayoutSlot.bitFrameContent) != 0 { values.isFrameContent = ls.isFrameContent }
            if (pm & CompactLayoutSlot.bitLayoutDecoration) != 0 { values.isLayoutDecoration = ls.isLayoutDecoration }
            if (pm & CompactLayoutSlot.bitHAlign) != 0 { hAlign = ls.hAlign }
            if (pm & CompactLayoutSlot.bitHAlignDefault) != 0 { hAlignDefault = ls.hAlignDefault }
            if (pm & CompactLayoutSlot.bitVAlign) != 0 { vAlign = ls.vAlign }
            if (pm & CompactLayoutSlot.bitVAlignDefault) != 0 { vAlignDefault = ls.vAlignDefault }
            if (pm & CompactLayoutSlot.bitWidth) != 0 { values.width = ls.width }
            if (pm & CompactLayoutSlot.bitHeight) != 0 { values.height = ls.height }
            if (pm & CompactLayoutSlot.bitMinWidth) != 0 { rawMinW = ls.minWidth }
            if (pm & CompactLayoutSlot.bitMinHeight) != 0 { rawMinH = ls.minHeight }
            if (pm & CompactLayoutSlot.bitMaxWidth) != 0 { rawMaxW = ls.maxWidth }
            if (pm & CompactLayoutSlot.bitMaxHeight) != 0 { rawMaxH = ls.maxHeight }
            if (pm & CompactLayoutSlot.bitPriority) != 0 { values.priority = ls.priority }
            if (pm & CompactLayoutSlot.bitHGuide) != 0 {
                values.horizontalGuide = AlignmentGuide(slot: ls.hGuideSlot, offset: ls.hGuideOffset)
            }
            if (pm & CompactLayoutSlot.bitVGuide) != 0 {
                values.verticalGuide = AlignmentGuide(slot: ls.vGuideSlot, offset: ls.vGuideOffset)
            }
        }

        switch type {
        case .rectangle, .ellipse:
            values.expandingAxes = .both
        case .divider:
            let dividerAxis: Axis = parentType == .hStack ? .vertical : .horizontal
            values.expandingAxes = dividerAxis
            if dividerAxis == .vertical { values.width = values.width ?? 1 }
            else { values.height = values.height ?? 1 }
        default:
            break
        }

        values.horizontal = hAlign ?? hAlignDefault ?? 3
        values.vertical = vAlign ?? vAlignDefault ?? 3
        let across = values.margin.left + values.margin.right
        let down = values.margin.top + values.margin.bottom
        values.minimumWidth = rawMinW.map { max(0, $0 - across) }
        values.minimumHeight = rawMinH.map { max(0, $0 - down) }
        values.maximumWidth = rawMaxW.map { max(0, $0 - across) }
        values.maximumHeight = rawMaxH.map { max(0, $0 - down) }
        let expandsAcross = values.width == nil && (values.maximumWidth == .infinity
            || hAlign == AxisAlignment.fill.rawValue
            || values.expandingAxes == .horizontal || values.expandingAxes == .both)
        let expandsDown = values.height == nil && (values.maximumHeight == .infinity
            || vAlign == AxisAlignment.fill.rawValue
            || values.expandingAxes == .vertical || values.expandingAxes == .both)
        values.expandingAxes = expandsAcross && expandsDown ? .both : expandsAcross ? .horizontal
            : expandsDown ? .vertical : .neither
        return values
    }

    /// Measures a flat-leaf slot directly from `SlotArena` without allocating any view object.
    static func measure(
        slot: SlotId,
        in arena: SlotArena,
        proposal: ProposedViewSize
    ) -> LayoutSize {
        let i = Int(slot)
        guard i < arena.headers.count, arena.headers[i].alive else { return .zero }
        switch arena.headers[i].type {
        case .divider, .rectangle, .ellipse:
            return .zero
        case .text:
            let ts = arena.text[i]
            let textStr = ts.text ?? ""
            let ls = arena.layout[i]
            let padH = ls.has(CompactLayoutSlot.bitContentPadding) ? (ls.contentPaddingLeft + ls.contentPaddingRight) : 0
            let padV = ls.has(CompactLayoutSlot.bitContentPadding) ? (ls.contentPaddingTop + ls.contentPaddingBottom) : 0
            let innerW = proposal.width.map { max(0, $0 - padH) } ?? .infinity
            let innerH = proposal.height.map { max(0, $0 - padV) } ?? .infinity
            let fontSize = ts.has(CompactTextSlot.bitFontSize) && ts.fontSize.isFinite && ts.fontSize > 0
                ? ts.fontSize : platformFontSize
            let attrRaw: Int32 = ts.has(CompactTextSlot.bitFontAttributes) ? ts.fontAttributes : 0
            let weight: Int32 = ts.has(CompactTextSlot.bitFontWeight) && ts.fontWeight > 0
                ? ts.fontWeight : ((attrRaw & 1) != 0 ? 700 : 400)
            let italic = (attrRaw & 2) != 0
            let family = resolvedFontFamily(ts)
            let lineLimit: Int32 = ts.has(CompactTextSlot.bitLineLimit) ? ts.lineLimit : 0
            let singleLine = lineLimit == 1
            let lineSpacing = ts.has(CompactTextSlot.bitLineSpacing) && ts.lineSpacing.isFinite ? ts.lineSpacing : 0
            let lineHeight = ts.has(CompactTextSlot.bitLineHeight) && ts.lineHeight.isFinite && ts.lineHeight > 0
                ? (fontSize * lineHeightOfFont * ts.lineHeight) : 0
            let hasNewline = textStr.contains("\n")
            let queryW = (singleLine && !hasNewline) ? Double.infinity : innerW
            var size = [0.0, 0.0]
            var unwrapped = false
            textStr.withCString { utf8 in
                family.withCString { fam in
                    swiftomniui_winui_dwrite_measure(
                        utf8, fam, fontSize, weight, italic,
                        lineLimit, lineSpacing, lineHeight,
                        queryW, innerH, &size, &unwrapped)
                }
            }
            let clampedW = (innerW.isFinite && size[0] > innerW) ? innerW : size[0]
            return LayoutSize(width: clampedW + padH, height: size[1] + padV)
        default:
            return .zero
        }
    }

    static func firstBaseline(slot: SlotId, in arena: SlotArena, in size: LayoutSize) -> Double? {
        let i = Int(slot)
        guard i < arena.headers.count, arena.headers[i].alive, arena.headers[i].type == .text else { return nil }
        let ts = arena.text[i]
        let ls = arena.layout[i]
        let padTop = ls.has(CompactLayoutSlot.bitContentPadding) ? ls.contentPaddingTop : 0
        let fontSize = ts.has(CompactTextSlot.bitFontSize) && ts.fontSize.isFinite && ts.fontSize > 0
            ? ts.fontSize : platformFontSize
        return padTop + fontSize * 0.8
    }

    /// Emits GPU `DisplayItem`s directly from `SlotArena` into the active `DisplayList`.
    static func emit(
        slot: SlotId,
        in arena: SlotArena,
        origin: Point,
        size: LayoutSize,
        into list: inout DisplayList
    ) {
        let i = Int(slot)
        guard i < arena.headers.count, arena.headers[i].alive else { return }
        guard size.width > 0, size.height > 0 else { return }
        let vs = arena.visual[i]
        if vs.has(CompactVisualSlot.bitIsVisible) && !vs.isVisible { return }
        let alpha = vs.has(CompactVisualSlot.bitOpacity) ? vs.opacity : 1.0
        guard alpha > 0 else { return }

        let tf = arena.transform[i]
        let hasTransform = !tf.isIdentity
        let drawOrigin = hasTransform
            ? Point(x: origin.x + (tf.has(CompactTransformSlot.bitTranslationX) ? tf.translationX : 0),
                    y: origin.y + (tf.has(CompactTransformSlot.bitTranslationY) ? tf.translationY : 0))
            : origin
        let sx = tf.has(CompactTransformSlot.bitScaleX) ? tf.scaleX : (tf.has(CompactTransformSlot.bitScale) ? tf.scale : 1.0)
        let sy = tf.has(CompactTransformSlot.bitScaleY) ? tf.scaleY : (tf.has(CompactTransformSlot.bitScale) ? tf.scale : 1.0)
        let rot = tf.has(CompactTransformSlot.bitRotation) ? tf.rotation : 0.0
        let has2D = sx != 1.0 || sy != 1.0 || rot != 0.0
        if has2D {
            let px = tf.has(CompactTransformSlot.bitPivotX) ? tf.pivotX : 0.5
            let py = tf.has(CompactTransformSlot.bitPivotY) ? tf.pivotY : 0.5
            list.append(.pushTransform(
                centerX: drawOrigin.x + px * size.width,
                centerY: drawOrigin.y + py * size.height,
                scaleX: sx, scaleY: sy, rotation: rot))
        }
        defer {
            if has2D { list.append(.popTransform) }
        }

        let rect = Rect(x: drawOrigin.x, y: drawOrigin.y, width: size.width, height: size.height)
        switch arena.headers[i].type {
        case .divider:
            list.append(.roundedRect(
                rect: rect,
                topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
                fill: .solid(themeDividerColorSentinel),
                stroke: .none, strokeWidth: 0, opacity: alpha))
        case .rectangle:
            let fillVal = vs.fill ?? vs.foregroundStyle ?? vs.background
            let fillBrush = fillVal.map { WinUIBrush($0).displayBrush(over: size) } ?? .none
            let strokeBrush = vs.stroke.map { WinUIBrush($0).displayBrush(over: size) } ?? .none
            let strokeW = vs.has(CompactVisualSlot.bitStrokeWidth) && vs.strokeWidth.isFinite ? vs.strokeWidth : 0
            let radii = BoxArithmetic.clockwise(vs.cornerRadius.flatMap(CornerRadius.init(propValue:)))
            if fillBrush.drawsInk || (strokeBrush.drawsInk && strokeW > 0) {
                list.append(.roundedRect(
                    rect: rect,
                    topLeft: radii[0], topRight: radii[1], bottomRight: radii[2], bottomLeft: radii[3],
                    fill: fillBrush, stroke: strokeBrush, strokeWidth: strokeW, opacity: alpha))
            }
        case .ellipse:
            let fillVal = vs.fill ?? vs.foregroundStyle ?? vs.background
            let fillBrush = fillVal.map { WinUIBrush($0).displayBrush(over: size) } ?? .none
            let strokeBrush = vs.stroke.map { WinUIBrush($0).displayBrush(over: size) } ?? .none
            let strokeW = vs.has(CompactVisualSlot.bitStrokeWidth) && vs.strokeWidth.isFinite ? vs.strokeWidth : 0
            if fillBrush.drawsInk || (strokeBrush.drawsInk && strokeW > 0) {
                list.append(.ellipse(
                    rect: rect, fill: fillBrush, stroke: strokeBrush, strokeWidth: strokeW, opacity: alpha))
            }
        case .text:
            if vs.has(CompactVisualSlot.bitBackground), let bg = vs.background {
                let brush = WinUIBrush(bg)
                if brush.drawsInk {
                    list.append(.roundedRect(
                        rect: rect,
                        topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
                        fill: brush.displayBrush(over: size), stroke: .none, strokeWidth: 0, opacity: alpha))
                }
            }
            let ts = arena.text[i]
            let rawText = ts.text ?? ""
            guard !rawText.isEmpty else { return }
            let ls = arena.layout[i]
            let padL = ls.has(CompactLayoutSlot.bitContentPadding) ? ls.contentPaddingLeft : 0
            let padT = ls.has(CompactLayoutSlot.bitContentPadding) ? ls.contentPaddingTop : 0
            let padR = ls.has(CompactLayoutSlot.bitContentPadding) ? ls.contentPaddingRight : 0
            let padB = ls.has(CompactLayoutSlot.bitContentPadding) ? ls.contentPaddingBottom : 0
            let textRect = Rect(
                x: drawOrigin.x + padL,
                y: drawOrigin.y + padT,
                width: max(0, size.width - padL - padR),
                height: max(0, size.height - padT - padB))
            guard textRect.width > 0, textRect.height > 0 else { return }
            let fontSize = ts.has(CompactTextSlot.bitFontSize) && ts.fontSize.isFinite && ts.fontSize > 0
                ? ts.fontSize : platformFontSize
            let attrRaw: Int32 = ts.has(CompactTextSlot.bitFontAttributes) ? ts.fontAttributes : 0
            let weight: Int32 = ts.has(CompactTextSlot.bitFontWeight) && ts.fontWeight > 0
                ? ts.fontWeight : ((attrRaw & 1) != 0 ? 700 : 400)
            let italic = (attrRaw & 2) != 0
            let decos = ts.has(CompactTextSlot.bitTextDecorations) ? ts.textDecorations : 0
            let underline = (decos & 1) != 0
            let strikethrough = (decos & 2) != 0
            let fgArgb: UInt32 = vs.foregroundStyle?.argb ?? themeTextColorSentinel
            let lineLimit: Int32 = ts.has(CompactTextSlot.bitLineLimit) ? ts.lineLimit : 0
            let lineSpacing = ts.has(CompactTextSlot.bitLineSpacing) && ts.lineSpacing.isFinite ? ts.lineSpacing : 0
            let lineHeight = ts.has(CompactTextSlot.bitLineHeight) && ts.lineHeight.isFinite && ts.lineHeight > 0
                ? (fontSize * lineHeightOfFont * ts.lineHeight) : 0
            let charSpacing = ts.has(CompactTextSlot.bitCharSpacing) && ts.characterSpacing.isFinite ? ts.characterSpacing : 0
            let alignment: Int32 = ts.has(CompactTextSlot.bitTextAlignment) ? ts.multilineTextAlignment : 0
            list.append(.text(
                rect: textRect,
                runs: [DisplayTextRun(text: rawText, underline: underline, strikethrough: strikethrough)],
                alignment: alignment,
                lineLimit: lineLimit,
                lineSpacing: lineSpacing,
                lineHeight: lineHeight,
                characterSpacing: charSpacing,
                defaultColor: fgArgb,
                defaultFontSize: fontSize,
                defaultFontWeight: weight,
                defaultItalic: italic,
                defaultFontFamily: resolvedFontFamily(ts),
                opacity: alpha))
        default:
            break
        }
    }

    private static func resolvedFontFamily(_ ts: CompactTextSlot) -> String {
        if ts.has(CompactTextSlot.bitFontFamily), let fam = ts.fontFamily, !fam.isEmpty {
            return fam
        }
        if ts.has(CompactTextSlot.bitFontDesign) {
            switch ts.fontDesign {
            case 2: return "Cascadia Mono"
            case 3: return "Georgia"
            default: break
            }
        }
        return ""
    }
}
