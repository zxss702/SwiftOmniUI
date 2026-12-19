//
//  WinUILabelView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A Text: a native `TextBlock`, or a `RichTextBlock` paragraph when it contains inline images/baseline offsets,
/// standing in a `Border` which supplies its background and vertical alignment.
/// Design: docs/design/platforms/winui/controls.md#runs-of-words
@MainActor
final class WinUILabelView: WinUITextView {
    override var cachesIntrinsicMeasurements: Bool { true }
    /// The label's own words, and the runs shown in their place; nil while it shows its own.
    private var ownText = ""
    private var runs: [TextRun]?
    private var runsLook: TextLook?
    private var runsAffectMetrics = false
    private var cachedRunsPlainText: String?
    private var hasEverUsedRichText = false
    private var hasStaleNativeText = false
    private var inlineBitmapIDs: [Int64] = []
    private var cachedDisplayRuns: [DisplayTextRun]?
    private var cachedDisplayRunsDecorations: (underline: Bool, strikethrough: Bool) = (false, false)
    private var cachedDisplayRunsLook = TextLook()
    /// Cached encoded payload for multi-run DirectWrite measure/selection queries
    /// (maxWidth/maxHeight are passed separately on the FFI call).
    private var cachedMeasureEncoded: EncodedDisplayList?
    /// Unwrapped inner size measured via DirectWrite (zero soft wrapping, untrimmed):
    /// invariant for any width >= unwrappedFit.width.
    private var unwrappedFit: (width: Double, height: Double, singleLine: Bool)?
    /// Last wrapped DirectWrite measurement cache with exact monotonic wrapping band
    /// `[rawWidth, width]` for `lineLimit <= 0`.
    private var lastWrappedMeasure: (width: Double, height: Double, rawWidth: Double, rawHeight: Double, size: LayoutSize)?
    /// Separate slot for zero-width minimum probes (e.g. WindowContentSizing / StackArithmetic)
    /// so probing at width 0 never evicts the active layout width measurement.
    private var lastZeroWidthMeasure: (height: Double, size: LayoutSize)?

    isolated deinit {
        for id in inlineBitmapIDs where id > 0 {
            swiftomniui_winui_display_unregister_bitmap(id)
        }
    }

    private func releaseInlineBitmaps() {
        if !inlineBitmapIDs.isEmpty {
            for id in inlineBitmapIDs where id > 0 {
                swiftomniui_winui_display_unregister_bitmap(id)
            }
            inlineBitmapIDs.removeAll(keepingCapacity: true)
        }
        cachedDisplayRuns = nil
    }

    override func detach() {
        releaseInlineBitmaps()
        super.detach()
    }

    override var widthInvariantGlyphMinimum: Double? {
        guard writtenHorizontalAlignment == .start, let fit = unwrappedFit else { return nil }
        return fit.width + writtenPaddingInsets.left + writtenPaddingInsets.right
    }

    override func discardMeasurementResults() {
        unwrappedFit = nil
        lastWrappedMeasure = nil
        lastZeroWidthMeasure = nil
        cachedMeasureEncoded = nil
        super.discardMeasurementResults()
    }

    var minimumLineHeight: Double {
        guard runs == nil, !ownText.isEmpty else { return 0 }
        return swiftomniui_winui_text_minimum_line_height(handle, look.lineHeight ?? 1)
    }

    // A newly installed rich paragraph can attach after its Border is already
    // loaded. Inline image/baseline metrics still need that paragraph's refresh.
    override var refreshesAttachedInlineMeasurements: Bool {
        runs?.contains { $0.image != nil || ($0.look.baselineOffset ?? 0) != 0 } == true
    }

    override var canRecycle: Bool {
        !hasNativeHandle && isLayoutOnly && canRecycleBase && !hasEverUsedRichText && writtenBackground == nil && !writtenSelectable
    }

    /// Whether this label can be measured and drawn directly via DirectWrite
    /// in the enclosing host panel's GPU `DisplayLayer` (zero XAML TextBlock COM objects).
    var canDrawInDisplayList: Bool {
        !writtenSelectable && !hasEverUsedRichText
    }

    override var drawsIntoHostDisplayList: Bool {
        isLayoutOnly && canDrawInDisplayList
    }

    private var syncingMaterializedHandle = false

    override func didMaterializeNativeHandle() {
        let wasSyncing = syncingMaterializedHandle
        syncingMaterializedHandle = true
        defer { syncingMaterializedHandle = wasSyncing }
        syncBaseTextPropertiesToNative()
        if let bg = writtenBackground {
            writtenBackground = nil
            setBackground(bg)
        }
        if writtenVerticalAlignment != .start {
            swiftomniui_winui_text_set_vertical(handle, writtenVerticalAlignment.rawValue)
        }
        if let currentRuns = runs {
            runs = nil
            setRuns(currentRuns)
        } else {
            super.setText(ownText)
        }
        let frame = laidOutFrame
        if frame.width > 0 || frame.height > 0 {
            var measuredSize = [Double](repeating: 0, count: 2)
            swiftomniui_winui_measure(handle, frame.width, frame.height, &measuredSize)
            swiftomniui_winui_arrange(handle, frame.x, frame.y, frame.width, frame.height)
        }
    }

    override func commitGeometry(in place: Rect) {
        super.commitGeometry(in: place)
        if isLayoutOnly, hasNativeHandle, (place.width > 0 || place.height > 0) {
            var measuredSize = [Double](repeating: 0, count: 2)
            swiftomniui_winui_measure(handle, place.width, place.height, &measuredSize)
            swiftomniui_winui_arrange(handle, place.x, place.y, place.width, place.height)
        }
    }

    override func layoutOnlyChanged() {
        if !isLayoutOnly {
            didMaterializeNativeHandle()
        }
    }

    override func measure(width: Double?, height: Double?) -> LayoutSize {
        guard isLayoutOnly, canDrawInDisplayList else {
            return super.measure(width: width, height: height)
        }
        let pad = writtenPaddingInsets
        let padH = pad.left + pad.right
        let padV = pad.top + pad.bottom
        let innerW = width.map { max(0, $0 - padH) } ?? .infinity
        let innerH = height.map { max(0, $0 - padV) } ?? .infinity
        let lineLimit: Int32 = writtenLines.wraps ? writtenLines.maxLines : 1
        let singleLine = lineLimit == 1
        if let fit = unwrappedFit, height == nil || innerH >= fit.height {
            if innerW >= fit.width {
                return LayoutSize(width: fit.width + padH, height: fit.height + padV)
            }
            if singleLine && fit.singleLine {
                return LayoutSize(width: innerW + padH, height: fit.height + padV)
            }
        }
        if innerW == 0 {
            if let cached = lastZeroWidthMeasure, cached.height == innerH {
                return cached.size
            }
        } else if let cached = lastWrappedMeasure,
                  (cached.width == innerW
                   || (lineLimit <= 0 && cached.width.isFinite
                       && cached.rawWidth <= cached.width
                       && innerW >= cached.rawWidth && innerW <= cached.width)),
                  (cached.height == innerH
                   || (cached.height >= innerH && cached.rawHeight <= innerH + 0.5)) {
            return cached.size
        }
        let hasRuns = runs.map { !$0.isEmpty } ?? false
        let useEncodedRuns = hasRuns && runsAffectMetrics
        let measurePlainText = hasRuns ? (cachedRunsPlainText ?? text) : ownText
        let hasNewline = useEncodedRuns
            ? runs!.contains { $0.image == nil && $0.text.contains("\n") }
            : measurePlainText.contains("\n")
        let family = look.winUIFontFamily ?? ""
        let fontSize = look.size ?? Self.platformFontSize
        let weight = Int32(look.weight ?? (look.attributes.contains(.bold) ? 700 : 400))
        let italic = look.attributes.contains(.italic)
        let resolvedLineHeight = look.lineHeight.map { fontSize * Self.lineHeightOfFont * $0 } ?? 0
        let queryW = (singleLine && !hasNewline) ? Double.infinity : innerW
        let observe = WinUIElement.workObserver
        let measureStart = observe == nil ? 0 : WinUIFrameClock.monotonic()
        var size = [0.0, 0.0]
        var unwrapped = false
        if useEncodedRuns {
            let encoded = cachedMeasureEncoded ?? {
                let built = makeEncodedTextDisplayItem(
                    rect: Rect(x: 0, y: 0, width: 1_000_000, height: 1_000_000),
                    opacity: 1)
                cachedMeasureEncoded = built
                return built
            }()
            if let encoded {
                WinUIStrings.withCStrings(encoded.strings) { strings in
                    encoded.ints.withUnsafeBufferPointer { ints in
                        encoded.doubles.withUnsafeBufferPointer { doubles in
                            swiftomniui_winui_dwrite_measure_encoded(
                                ints.baseAddress, Int32(ints.count),
                                doubles.baseAddress, Int32(doubles.count),
                                strings, Int32(encoded.strings.count),
                                queryW, innerH, &size, &unwrapped)
                        }
                    }
                }
            }
        } else {
            measurePlainText.withCString { utf8 in
                family.withCString { fam in
                    swiftomniui_winui_dwrite_measure(
                        utf8, fam, fontSize, weight, italic,
                        lineLimit, look.lineSpacing, resolvedLineHeight,
                        queryW, innerH, &size, &unwrapped)
                }
            }
        }
        if let observe {
            observe("dwrite-measure", .text, WinUIFrameClock.monotonic() - measureStart)
        }
        if unwrapped && (!innerH.isFinite || size[1] <= innerH) {
            unwrappedFit = (size[0], size[1], !hasNewline)
        }
        let clampedW = (innerW.isFinite && size[0] > innerW) ? innerW : size[0]
        let result = LayoutSize(width: clampedW + padH, height: size[1] + padV)
        if innerW == 0 {
            lastZeroWidthMeasure = (innerH, result)
        } else {
            lastWrappedMeasure = (innerW, innerH, size[0], size[1], result)
        }
        return result
    }

    private func resolvedDisplayRuns() -> [DisplayTextRun] {
        guard let runs, !runs.isEmpty else {
            guard !ownText.isEmpty else { return [] }
            return [DisplayTextRun(
                text: ownText,
                underline: writtenDecorations.underline,
                strikethrough: writtenDecorations.strikethrough)]
        }
        if let cached = cachedDisplayRuns,
           cachedDisplayRunsDecorations == writtenDecorations,
           cachedDisplayRunsLook == look {
            return cached
        }
        releaseInlineBitmaps()
        var built: [DisplayTextRun] = []
        built.reserveCapacity(runs.count)
        for run in runs {
            let runWeight = run.look.weight.map { Int32($0) } ?? (run.look.attributes.contains(.bold) ? 700 : nil)
            let runItalic: Bool? = run.look.attributes.contains(.italic) ? true : nil
            let runUnderline = run.look.decorations.contains(.underline) || writtenDecorations.underline
            let runStrike = run.look.decorations.contains(.strikethrough) || writtenDecorations.strikethrough
            let baseline = run.look.baselineOffset ?? 0
            if let source = run.image {
                if let sym = source.symbol, !sym.isEmpty {
                    let symSize = swiftomniui_winui_symbol_size(
                        run.look.size ?? look.size ?? 0,
                        run.look.textStyle?.rawValue ?? look.textStyle?.rawValue ?? -1)
                    built.append(DisplayTextRun(
                        text: "\u{FFFC}",
                        color: run.look.color?.argb,
                        background: run.look.background?.argb,
                        fontSize: run.look.size,
                        fontWeight: runWeight,
                        italic: runItalic,
                        underline: runUnderline,
                        strikethrough: runStrike,
                        baselineOffset: baseline,
                        inlineSymbolGlyph: sym,
                        inlineWidth: symSize,
                        inlineHeight: symSize))
                } else if let bitmap = source.bitmap,
                          bitmap.pixels.width > 0, bitmap.pixels.height > 0,
                          bitmap.size.width > 0, bitmap.size.height > 0 {
                    let id = bitmap.pixels.rgba.withUnsafeBufferPointer { buf in
                        swiftomniui_winui_display_register_bitmap(
                            buf.baseAddress, Int32(bitmap.pixels.width), Int32(bitmap.pixels.height))
                    }
                    if id > 0 {
                        inlineBitmapIDs.append(id)
                        built.append(DisplayTextRun(
                            text: "\u{FFFC}",
                            color: run.look.color?.argb,
                            background: run.look.background?.argb,
                            baselineOffset: baseline,
                            inlineImagePath: "mem:\(id)",
                            inlineWidth: bitmap.size.width,
                            inlineHeight: bitmap.size.height))
                    }
                } else {
                    let files = PictureArithmetic.files(for: source.file)
                    var probedSize = [0.0, 0.0]
                    var probedLen: Int32 = 0
                    let probedPath = WinUIStrings.withCStrings(files) { names in
                        WinUIStrings.read { buffer, capacity in
                            probedLen = swiftomniui_winui_picture_probe(
                                names, Int32(files.count), &probedSize, buffer, capacity)
                            return max(0, probedLen)
                        }
                    }
                    if probedLen > 0, probedSize[0] > 0, probedSize[1] > 0 {
                        built.append(DisplayTextRun(
                            text: "\u{FFFC}",
                            color: run.look.color?.argb,
                            background: run.look.background?.argb,
                            baselineOffset: baseline,
                            inlineImagePath: probedPath,
                            inlineWidth: probedSize[0],
                            inlineHeight: probedSize[1]))
                    }
                }
            } else {
                built.append(DisplayTextRun(
                    text: run.text,
                    color: run.look.color?.argb,
                    background: run.look.background?.argb,
                    fontSize: run.look.size,
                    fontWeight: runWeight,
                    italic: runItalic,
                    fontFamily: run.look.winUIFontFamily,
                    underline: runUnderline,
                    strikethrough: runStrike,
                    baselineOffset: baseline))
            }
        }
        cachedDisplayRuns = built
        cachedDisplayRunsDecorations = writtenDecorations
        cachedDisplayRunsLook = look
        return built
    }

    private func makeTextDisplayItem(rect: Rect, opacity: Double) -> DisplayItem? {
        let displayRuns = resolvedDisplayRuns()
        guard !displayRuns.isEmpty else { return nil }
        let family = look.winUIFontFamily ?? ""
        let fontSize = look.size ?? Self.platformFontSize
        let weight = Int32(look.weight ?? (look.attributes.contains(.bold) ? 700 : 400))
        let italic = look.attributes.contains(.italic)
        let lineLimit: Int32 = writtenLines.wraps ? writtenLines.maxLines : 1
        let resolvedLineHeight = look.lineHeight.map { fontSize * Self.lineHeightOfFont * $0 } ?? 0
        return .text(
            rect: rect,
            runs: displayRuns,
            alignment: writtenHorizontalAlignment.rawValue | (writtenVerticalAlignment.rawValue << 4) | (writtenTruncation << 8),
            lineLimit: lineLimit,
            lineSpacing: look.lineSpacing,
            lineHeight: resolvedLineHeight,
            characterSpacing: look.letterSpacing,
            defaultColor: writtenForegroundArgb ?? 0,
            defaultFontSize: fontSize,
            defaultFontWeight: weight,
            defaultItalic: italic,
            defaultFontFamily: family,
            opacity: opacity)
    }

    private func makeEncodedTextDisplayItem(rect: Rect, opacity: Double) -> EncodedDisplayList? {
        guard let item = makeTextDisplayItem(rect: rect, opacity: opacity) else { return nil }
        return DisplayList([item]).encode()
    }

    override func fillZeroComSelectionRectangles(
        text: String, innerWidth: Double, innerHeight: Double, count: Int, into rectangles: inout [Double]
    ) -> Int32 {
        if let runs, !runs.isEmpty, runsAffectMetrics {
            let encoded = cachedMeasureEncoded ?? {
                let built = makeEncodedTextDisplayItem(
                    rect: Rect(x: 0, y: 0, width: 1_000_000, height: 1_000_000),
                    opacity: 1)
                cachedMeasureEncoded = built
                return built
            }()
            guard let encoded else { return 0 }
            return WinUIStrings.withCStrings(encoded.strings) { strings in
                encoded.ints.withUnsafeBufferPointer { ints in
                    encoded.doubles.withUnsafeBufferPointer { doubles in
                        swiftomniui_winui_dwrite_selection_geometry_encoded(
                            ints.baseAddress, Int32(ints.count),
                            doubles.baseAddress, Int32(doubles.count),
                            strings, Int32(encoded.strings.count),
                            innerWidth, innerHeight, &rectangles, Int32(count))
                    }
                }
            }
        }
        return super.fillZeroComSelectionRectangles(
            text: text, innerWidth: innerWidth, innerHeight: innerHeight, count: count, into: &rectangles)
    }

    override func emitDisplayItems(into list: inout DisplayList, origin: Point, size: LayoutSize) {
        guard size.width > 0, size.height > 0 else { return }
        let alpha = effectiveOpacity
        guard alpha > 0 else { return }
        if let bg = writtenBackground {
            let brush = WinUIBrush(bg)
            if brush.drawsInk {
                list.append(.roundedRect(
                    rect: Rect(x: origin.x, y: origin.y, width: size.width, height: size.height),
                    topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
                    fill: brush.displayBrush(over: size), stroke: .none, strokeWidth: 0, opacity: alpha))
            }
        }
        let pad = writtenPaddingInsets
        let textRect = Rect(
            x: origin.x + pad.left,
            y: origin.y + pad.top,
            width: max(0, size.width - pad.left - pad.right),
            height: max(0, size.height - pad.top - pad.bottom))
        guard textRect.width > 0, textRect.height > 0 else { return }
        if let item = makeTextDisplayItem(rect: textRect, opacity: alpha) {
            list.append(item)
        }
    }

    override func prepareForRecycle() {
        releaseInlineBitmaps()
        invalidateCachedPlainText()
        hasStaleNativeText = hasNativeHandle && (hasStaleNativeText || runs != nil || !ownText.isEmpty)
        ownText = ""
        runs = nil
        runsLook = nil
        runsAffectMetrics = false
        cachedRunsPlainText = nil
        if !hasNativeHandle { setLayoutOnly(true) } else { resetLayoutOnlyForPool() }
        super.prepareForRecycle()
    }

    override func finishReclaim(applied: Set<Prop>, hasRuns: Bool) {
        guard needsRecycleReset else { return }
        if !applied.contains(VisualElementContract.background.token) { setBackground(nil) }
        if !applied.contains(TextAlignmentElementContract.verticalTextAlignment.token),
           !applied.contains(ViewContract.verticalContentAlignment.token) {
            setVerticalAlignment(.start)
        }
        if hasStaleNativeText {
            hasStaleNativeText = false
            super.setText("")
        }
        super.finishReclaim(applied: applied, hasRuns: hasRuns)
    }

    override func setText(_ text: String) {
        if runs == nil, !hasStaleNativeText, text == ownText { return }
        ownText = text
        hasStaleNativeText = false
        if runs == nil { super.setText(text) }
    }

    override var text: String {
        if let cachedRunsPlainText { return cachedRunsPlainText }
        return runs.map { $0.map { $0.image == nil ? $0.text : "\u{FFFC}" }.joined() } ?? ownText
    }

    private var writtenBackground: HostValue?
    private var writtenVerticalAlignment = TextAlignment.start

    /// What the label is drawn over: a colour, a gradient, or nothing.
    func setBackground(_ value: HostValue?) {
        guard value != writtenBackground else { return }
        writtenBackground = value
        if isLayoutOnly {
            if canDrawInDisplayList {
                invalidateHostDisplayList()
                return
            }
            setLayoutOnly(false)
        }
        guard !isLayoutOnly || hasNativeHandle else { return }
        let brush = WinUIBrush(value)
        paint("background", followsSize: brush.followsSize) { [handle] size in
            brush.withRelayBrush(over: size) { swiftomniui_winui_text_set_background(handle, $0) }
        }
    }

    /// Where the words stand across the label's height.
    func setVerticalAlignment(_ alignment: TextAlignment) {
        guard alignment != writtenVerticalAlignment else { return }
        writtenVerticalAlignment = alignment
        if isLayoutOnly && !hasNativeHandle {
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_text_set_vertical(handle, alignment.rawValue)
    }

    /// Runs of words shown in place of the label's own (`MountedElement.textRuns`), each in its own look over the
    /// label's; nil shows its own words again. Returns `true` when the change may affect measured size.
    @discardableResult
    func setRuns(_ runs: [TextRun]?) -> Bool {
        if !isLayoutOnly, let runs, runs.contains(where: { $0.image != nil || ($0.look.baselineOffset ?? 0) != 0 }) {
            hasEverUsedRichText = true
        }
        invalidateCachedPlainText()
        let lookChanged = runsLook != look
        guard self.runs != runs || (runs != nil && lookChanged) else { return false }
        releaseInlineBitmaps()
        let paintOnly = !lookChanged && Self.onlyRunPaintChanged(from: self.runs, to: runs)
        self.runs = runs
        if let runs, !runs.isEmpty {
            var affects = false
            var plain = ""
            plain.reserveCapacity(runs.reduce(0) { $0 + $1.text.utf8.count })
            for run in runs {
                if run.image != nil {
                    affects = true
                    plain.append("\u{FFFC}")
                } else {
                    plain.append(run.text)
                    if !affects {
                        let rl = run.look
                        let isMonospaced = look.design == .monospaced
                        let sameSize = rl.size == nil || rl.size == look.size
                        let sameDesign = rl.design == nil || rl.design == look.design
                        let attrsAffect = isMonospaced
                            ? !rl.attributes.isSubset(of: [.bold, .italic])
                            : !rl.attributes.isEmpty
                        if !sameSize || (!isMonospaced && rl.weight != nil) || attrsAffect
                            || rl.family != nil || rl.textStyle != nil || !sameDesign
                            || rl.letterSpacing != 0 || (rl.baselineOffset ?? 0) != 0 {
                            affects = true
                        }
                    }
                }
            }
            runsAffectMetrics = affects
            cachedRunsPlainText = plain
        } else {
            runsAffectMetrics = false
            cachedRunsPlainText = nil
        }
        invalidateTextLayout()
        runsLook = look
        hasStaleNativeText = false
        if !syncingMaterializedHandle, isLayoutOnly, canDrawInDisplayList {
            if !hasNativeHandle {
                if paintOnly {
                    invalidateHostDisplayList()
                    return false
                }
                discardMeasurementResults()
                invalidateMeasure()
                invalidateHostDisplayList()
                return true
            }
            invalidateHostDisplayList()
        }
        if !syncingMaterializedHandle, isLayoutOnly, !canDrawInDisplayList { setLayoutOnly(false) }
        guard let runs else {
            super.setText(ownText)
            invalidateMeasure()
            return true
        }
        if runs.isEmpty {
            super.setText("")
            invalidateMeasure()
            return true
        }
        if runs.count == 1, let single = runs.first,
           single.image == nil,
           single.look.color == nil,
           single.look.background == nil,
           single.look.size == nil,
           single.look.attributes.isEmpty,
           single.look.decorations.isEmpty,
           single.look.family == nil,
           single.look.textStyle == nil,
           single.look.weight == nil,
           single.look.design == nil,
           single.look.baselineOffset == nil,
           single.look.letterSpacing == 0 {
            super.setText(single.text)
            invalidateMeasure()
            return !paintOnly
        }

        var repainted = false
        let plainTextRuns = !runs.contains { $0.image != nil || $0.look.winUIFontFamily != nil }
        if plainTextRuns {
            let baseLook = self.look
            let baseSpacing = Int32((baseLook.letterSpacing(inEmsOf: baseLook.size ?? Self.platformFontSize) * 1000).rounded())
            WinUIStrings.withCStrings(runs.map(\.text)) { texts in
                var words: [SwiftOmniUIWordsRun] = []
                words.reserveCapacity(runs.count)
                for index in runs.indices {
                    let run = runs[index]
                    let look = run.look
                    let color = look.color?.argb
                    let background = look.background?.argb
                    let spacing: Int32
                    if look.letterSpacing == 0 && look.size == nil {
                        spacing = baseSpacing
                    } else {
                        let shown = look.over(baseLook)
                        spacing = Int32((shown.letterSpacing(inEmsOf: shown.size ?? Self.platformFontSize) * 1000).rounded())
                    }
                    words.append(SwiftOmniUIWordsRun(
                        text: texts[index], color: color ?? 0, background: background ?? 0, size: look.size ?? 0,
                        hasColor: color != nil, hasBackground: background != nil,
                        bold: look.attributes.contains(.bold), italic: look.attributes.contains(.italic),
                        underline: look.decorations.contains(.underline),
                        strikethrough: look.decorations.contains(.strikethrough), family: nil,
                        spacing: spacing, baseline: look.baselineOffset ?? 0,
                        image: nil, glyph: nil, imageRGBA: nil,
                        imagePixelWidth: 0, imagePixelHeight: 0, imageWidth: 0, imageHeight: 0))
                }
                if paintOnly {
                    repainted = swiftomniui_winui_text_recolor_runs(handle, words, Int32(words.count))
                }
                if !repainted {
                    swiftomniui_winui_text_set_runs(handle, words, Int32(words.count))
                }
            }
        } else {
            WinUIStrings.withCStrings(runs.map(\.text)) { texts in
                WinUIStrings.withCStrings(runs.map { $0.look.winUIFontFamily ?? "" }) { families in
                    WinUIStrings.withCStrings(runs.map { run in
                        guard let source = run.image, source.symbol == nil else { return "" }
                        if source.bitmap != nil { return "" }
                        return PictureArithmetic.files(for: source.file).joined(separator: "\n")
                    }) { images in
                        WinUIStrings.withCStrings(runs.map { $0.image?.symbol ?? "" }) { glyphs in
                        var words = runs.indices.map { index in
                            let run = runs[index]
                            let look = run.look
                            let color = look.color?.argb
                            let background = look.background?.argb
                            // The space between the letters in ems of the run's own size, its label's where it says none.
                            let shown = look.over(self.look)
                            let spacing = shown.letterSpacing(inEmsOf: shown.size ?? Self.platformFontSize)
                            return SwiftOmniUIWordsRun(
                                text: texts[index], color: color ?? 0, background: background ?? 0, size: look.size ?? 0,
                                hasColor: color != nil, hasBackground: background != nil,
                                bold: look.attributes.contains(.bold), italic: look.attributes.contains(.italic),
                                underline: look.decorations.contains(.underline),
                                strikethrough: look.decorations.contains(.strikethrough), family: families[index],
                                spacing: Int32((spacing * 1000).rounded()),
                                baseline: look.baselineOffset ?? 0, image: images[index],
                                glyph: glyphs[index], imageRGBA: nil,
                                imagePixelWidth: Int32(run.image?.bitmap?.pixels.width ?? 0),
                                imagePixelHeight: Int32(run.image?.bitmap?.pixels.height ?? 0),
                                imageWidth: run.image?.bitmap?.size.width ?? 0,
                                imageHeight: run.image?.bitmap?.size.height ?? 0)
                        }
                        if paintOnly {
                            repainted = swiftomniui_winui_text_recolor_runs(handle, words, Int32(words.count))
                        }
                        if !repainted {
                            // Give XAML complete inline objects before it measures
                            // the paragraph. Updating a source-less image after
                            // insertion crosses the InlineUIContainer layout boundary.
                            var pixels: [UInt8] = []
                            pixels.reserveCapacity(runs.reduce(0) { $0 + ($1.image?.bitmap?.pixels.rgba.count ?? 0) })
                            var offsets = [Int](repeating: 0, count: runs.count)
                            for (index, run) in runs.enumerated() {
                                offsets[index] = pixels.count
                                if let bitmap = run.image?.bitmap { pixels.append(contentsOf: bitmap.pixels.rgba) }
                            }
                            pixels.withUnsafeBufferPointer { bytes in
                                for index in words.indices where words[index].imagePixelWidth > 0 {
                                    words[index].imageRGBA = bytes.baseAddress?.advanced(by: offsets[index])
                                }
                                swiftomniui_winui_text_set_runs(handle, words, Int32(words.count))
                            }
                        }
                        }
                    }
                }
            }
        }
        if !repainted {
            if refreshesAttachedInlineMeasurements { ensureLoadedSubscribed() }
            prepareTextLayout()
            invalidateMeasure()
        }
        return !repainted
    }

    /// Native Run objects can retain their text layout when just their paint
    /// changes. A different image, baseline, font or spacing takes the full path.
    private static func onlyRunPaintChanged(from previous: [TextRun]?, to next: [TextRun]?) -> Bool {
        guard let previous, let next, previous.count == next.count else { return false }
        return zip(previous, next).allSatisfy { before, after in
            guard before.text == after.text,
                  before.image == nil,
                  after.image == nil,
                  (before.look.baselineOffset ?? 0) == 0,
                  (after.look.baselineOffset ?? 0) == 0 else { return false }
            var old = before.look, new = after.look
            old.color = nil; new.color = nil
            old.background = nil; new.background = nil
            return old == new
        }
    }
}
