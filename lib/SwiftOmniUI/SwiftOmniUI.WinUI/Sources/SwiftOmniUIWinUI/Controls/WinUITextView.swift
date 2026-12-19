//
//  WinUITextView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A WinUI `TextBlock`: its words, how they break and stand, and the space between the letters and the lines.
/// Design: docs/design/platforms/winui/controls.md#words
@MainActor
class WinUITextView: WinUIView {
    override func measure(width: Double?, height: Double?) -> LayoutSize {
        if !isAttached && (look.size == nil || refreshesAttachedInlineMeasurements) {
            ensureLoadedSubscribed()
        }
        var measured = super.measure(width: width, height: height)
        if measured.width == 0 {
            let whitespace = swiftomniui_winui_text_whitespace_width(handle)
            if whitespace > 0 { measured.width = min(whitespace, width ?? .infinity) }
        }
        return measured
    }

    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        let contentHeight = measure(width: size.width, height: nil).height
        let base = swiftomniui_winui_text_baseline(handle, 0)
        guard base >= 0 else { return nil }
        let extra = max(0, size.height - contentHeight)
        guard extra > 0.001 else { return base }
        let shiftUnit = swiftomniui_winui_text_baseline(handle, 1_000_000) - swiftomniui_winui_text_baseline(handle, 999_998)
        return base + extra * max(0, min(1, shiftUnit / 2))
    }

    override var takesDirection: Bool { true }

    /// The font's size, the space between the letters and the height of a line - what the spacing is measured
    /// against, and what it is.
    private(set) var look = TextLook()

    /// Where the view's place is bound while it travels; nil where it stands.
    private var bound: Rect?
    private var wrapsWithoutLineLimit = false
    var refreshesAttachedInlineMeasurements: Bool { false }
    override var supportsMonotonicWidthCache: Bool { cachesIntrinsicMeasurements && !refreshesAttachedInlineMeasurements }
    private var loadedSubscribed = false
    private var loadedMeasurePending = false
    private var attachmentGeneration = 0
    private var measuredAttachmentGeneration = -1
    private static var loadedMeasurements: [WinUITextView] = []
    private static var loadedMeasurementsPending = false

    /// The size WinUI draws body text at, in DIPs.
    static let platformFontSize = 14.0

    /// How much taller than its size a line of Segoe UI stands.
    static let lineHeightOfFont = 4.0 / 3.0

    init(gpuOnly: Bool = false) {
        if gpuOnly {
            super.init(gpuLeafReportsAllocationFromArrange: false) { _ in swiftomniui_winui_text_make() }
        } else {
            super.init { _ in swiftomniui_winui_text_make() }
        }
    }

    func ensureLoadedSubscribed() {
        guard !loadedSubscribed else { return }
        loadedSubscribed = true
        swiftomniui_winui_text_on_loaded(handle, number) { number in
            MainActor.assumeIsolated {
                guard let text = WinUIView.find(number) as? WinUITextView else { return }
                text.nativeTextLoaded()
            }
        }
    }

    /// The pre-attachment measurement can differ once XAML has its root's
    /// resources. Loaded callbacks for one attachment share a pass, while a
    /// later attachment gets a fresh comparison against its current proposals.
    func nativeTextLoaded() {
        attachmentGeneration &+= 1
        guard !loadedMeasurePending else { return }
        loadedMeasurePending = true
        Self.loadedMeasurements.append(self)
        guard !Self.loadedMeasurementsPending else { return }
        Self.loadedMeasurementsPending = true
        WinUIDoorbell.afterPass {
            let labels = Self.loadedMeasurements
            Self.loadedMeasurements = []
            Self.loadedMeasurementsPending = false
            var changedLayouts: [WinUIView] = []
            for label in labels {
                label.loadedMeasurePending = false
                guard !label.isDetached, label.isAttached,
                      label.sourceElement?.isDeparting != true,
                      label.measuredAttachmentGeneration != label.attachmentGeneration else { continue }
                label.measuredAttachmentGeneration = label.attachmentGeneration
                let changed = label.refreshMeasurementsAfterAttachment(includingAttached: label.refreshesAttachedInlineMeasurements)
                if changed {
                    label.invalidateTextLayout()
                    if let layout: WinUIView = label.placingLayout ?? label.nativeContentOwner {
                        changedLayouts.append(layout)
                    }
                } else if label.onTextLayout != nil, label.textLayoutDirty || label.lastTextLayoutSize == nil {
                    label.requestTextLayout()
                }
            }
            if !changedLayouts.isEmpty {
                WinUILayoutView.commitAttachedTextMeasurements(changedLayouts)
            }
        }
    }

    var onTextLayout: ((TextLayoutReport) -> Void)? {
        didSet {
            if onTextLayout != nil, !isLayoutOnly || hasNativeHandle { ensureLoadedSubscribed() }
            requestTextLayout()
        }
    }
    private var textLayoutPending = false
    private var lastTextLayoutSize: LayoutSize?
    private var textLayoutDirty = true
    private var textLayoutAwaitingNative = false
    private var textLayoutRevision: UInt64 = 0

    func invalidateTextLayout() {
        textLayoutRevision &+= 1
        textLayoutDirty = true
        requestTextLayout()
    }

    private(set) var needsRecycleReset = false

    private static let fontProps: Set<Prop> = [
        FontElementContract.fontSize.token,
        FontElementContract.fontAttributes.token,
        FontElementContract.fontFamily.token,
        FontElementContract.fontTextStyle.token,
        FontElementContract.fontWeight.token,
        FontElementContract.fontDesign.token,
    ]

    override func prepareForRecycle() {
        onTextLayout = nil
        textLayoutPending = false
        lastTextLayoutSize = nil
        textLayoutDirty = true
        textLayoutAwaitingNative = false
        textLayoutRevision &+= 1
        loadedMeasurePending = false
        measuredAttachmentGeneration = -1
        bound = nil
        needsRecycleReset = true
        super.prepareForRecycle()
    }

    /// Resets only the native text properties not written by the reclaiming
    /// element, avoiding redundant COM round-trips when scrolling homogeneous
    /// rows (e.g. Diff View / chat lists) with identical font, spacing, and padding.
    func finishReclaim(applied: Set<Prop>, hasRuns: Bool) {
        guard needsRecycleReset else { return }
        needsRecycleReset = false
        if !applied.contains(TextContract.selectable.token) { setSelectable(false) }
        if !applied.contains(TextContract.lineBreak.token),
           !applied.contains(TextContract.lineLimit.token) {
            setLines(breaking: .wordWrap, maximum: nil)
        }
        if !applied.contains(TextAlignmentElementContract.multilineTextAlignment.token),
           !applied.contains(ViewContract.horizontalContentAlignment.token) {
            setAlignment(horizontal: .start)
        }
        if !applied.contains(DecorableTextElementContract.textDecorations.token) {
            setDecorations([])
        }
        if !applied.contains(LineHeightElementContract.lineHeight.token) { setLineHeight(nil) }
        if !applied.contains(LineHeightElementContract.lineSpacing.token) { setLineSpacing(0) }
        if !applied.contains(TextStyleElementContract.characterSpacing.token) { setLetterSpacing(0) }
        if applied.isDisjoint(with: Self.fontProps) { setTextFont(TextLook()) }
        if !applied.contains(TextStyleElementContract.foregroundStyle.token) { setForeground(nil) }
        if !applied.contains(PaddingElementContract.contentPadding.token) { setPadding(nil) }
    }

    func prepareTextLayout() {
        guard onTextLayout != nil, !isLayoutOnly || hasNativeHandle else { return }
        swiftomniui_winui_text_prepare_geometry(handle)
    }

    /// Minimum box width at which a leading-aligned, single-line label's glyph
    /// geometry is invariant across wider box widths (nil when unknown or wrapped).
    var widthInvariantGlyphMinimum: Double? { nil }

    override func commitGeometry(in bounds: Rect) {
        super.commitGeometry(in: bounds)
        let size = LayoutSize(width: bounds.width, height: bounds.height)
        if size != lastTextLayoutSize {
            if let last = lastTextLayoutSize,
               abs(size.height - last.height) < 0.01,
               let minW = widthInvariantGlyphMinimum,
               size.width >= minW, last.width >= minW {
                lastTextLayoutSize = size
                return
            }
            textLayoutRevision &+= 1
            textLayoutDirty = true
        }
        requestTextLayout()
    }

    private struct PendingTextLayout {
        weak var view: WinUITextView?
    }

    func requestTextLayout() {
        guard onTextLayout != nil else { return }
        guard textLayoutDirty, !textLayoutPending else { return }
        textLayoutPending = true
        Self.pendingTextLayouts.append(PendingTextLayout(view: self))
        guard Self.pendingTextLayouts.count == 1 else { return }
        WinUIDoorbell.afterMetadata {
            Self.flushTextLayouts()
        }
    }

    static var hasPendingTextLayouts: Bool { !pendingTextLayouts.isEmpty || !deferredScrollTextLayouts.isEmpty }
    static var deferredFrameCommit = false

    static func flushDeferredScrollTextLayouts(force: Bool = false) {
        guard !deferredScrollTextLayouts.isEmpty || (force && !pendingTextLayouts.isEmpty) else { return }
        if !deferredScrollTextLayouts.isEmpty {
            pendingTextLayouts.append(contentsOf: deferredScrollTextLayouts)
            deferredScrollTextLayouts.removeAll(keepingCapacity: true)
        }
        flushTextLayouts(force: force)
    }

    /// Reads all pending dirty text layouts in one straight pass and publishes
    /// them in a single transaction so preference readers rebuild once per batch.
    private static func flushTextLayouts(force: Bool = false) {
        let labels = Self.pendingTextLayouts
        Self.pendingTextLayouts.removeAll(keepingCapacity: true)
        let hadDeferredFrame = Self.deferredFrameCommit
        Self.deferredFrameCommit = false
        var reports: [(WinUITextView, UInt64, TextLayoutReport)] = []
        reports.reserveCapacity(labels.count)
        for held in labels {
            guard let label = held.view else { continue }
            guard !label.isDetached, label.isAttached, label.onTextLayout != nil else {
                label.textLayoutPending = false
                continue
            }
            if !force && label.isInsideMovingScroller {
                Self.deferredScrollTextLayouts.append(held)
                continue
            }
            label.textLayoutPending = false
            if let report = label.readTextLayout() {
                reports.append((label, label.textLayoutRevision, report))
            }
        }
        guard !reports.isEmpty else {
            if hadDeferredFrame, let host = WinUIRenderer.shared {
                host.runtime.frames.laidOut()
                host.commitSettledLayout()
            }
            return
        }
        let publish = {
            if let frames = WinUIRenderer.shared?.runtime.frames {
                if hadDeferredFrame { frames.laidOut() }
                if frames.hasPendingReports { frames.commitLayout() }
            }
            let start = WinUITextView.textWorkObserver == nil ? 0 : WinUIFrameClock.monotonic()
            for (label, revision, report) in reports {
                guard !label.isDetached, label.isAttached,
                      revision == label.textLayoutRevision else { continue }
                if let element = label.sourceElement?.winUI, element.readsFrame {
                    element.reportFrame()
                }
                label.onTextLayout?(report)
            }
            WinUITextView.textWorkObserver?("batch-publish", WinUIFrameClock.monotonic() - start)
        }
        if let runtime = WinUIRenderer.shared?.runtime { runtime.performUserTransaction(publish) }
        else { publish() }
    }

    private static var pendingTextLayouts: [PendingTextLayout] = []
    private static var deferredScrollTextLayouts: [PendingTextLayout] = []
    static var textWorkObserver: ((String, Double) -> Void)?

    private var cachedPlainText: String?

    func invalidateCachedPlainText() {
        cachedPlainText = nil
    }

    func fillZeroComSelectionRectangles(
        text: String, innerWidth: Double, innerHeight: Double, count: Int, into rectangles: inout [Double]
    ) -> Int32 {
        let family = look.winUIFontFamily ?? ""
        let fontSize = look.size ?? Self.platformFontSize
        let weight = Int32(look.weight ?? (look.attributes.contains(.bold) ? 700 : 400))
        let italic = look.attributes.contains(.italic)
        let lineLimit: Int32 = writtenLines.wraps ? writtenLines.maxLines : 1
        let resolvedLineHeight = look.lineHeight.map { fontSize * Self.lineHeightOfFont * $0 } ?? 0
        return text.withCString { utf8 in
            family.withCString { fam in
                swiftomniui_winui_dwrite_selection_geometry(
                    utf8, fam, fontSize, weight, italic,
                    writtenHorizontalAlignment.rawValue, lineLimit,
                    look.lineSpacing, resolvedLineHeight,
                    innerWidth, innerHeight,
                    &rectangles, Int32(count))
            }
        }
    }

    private func readTextLayout() -> TextLayoutReport? {
        guard textLayoutDirty, !isDetached, isAttached, onTextLayout != nil else { return nil }
        let text = cachedPlainText ?? self.text
        let count = text.utf16.count
        let currentSize = committedFrame.map { LayoutSize(width: $0.width, height: $0.height) }
            ?? LayoutSize(width: laidOutFrame.width, height: laidOutFrame.height)
        guard count > 0 else {
            textLayoutDirty = false
            lastTextLayoutSize = currentSize
            return TextLayoutReport(lines: [])
        }
        var rectangles = [Double](repeating: 0, count: count * 4)
        let nativeStart = Self.textWorkObserver == nil ? 0 : WinUIFrameClock.monotonic()
        if isLayoutOnly && !hasNativeHandle {
            let pad = writtenPaddingInsets
            let innerW = currentSize.width > 0 ? max(0, currentSize.width - pad.left - pad.right) : .infinity
            let innerH = currentSize.height > 0 ? max(0, currentSize.height - pad.top - pad.bottom) : .infinity
            let filled = fillZeroComSelectionRectangles(
                text: text, innerWidth: innerW, innerHeight: innerH, count: count, into: &rectangles)
            guard filled == count,
                  stride(from: 3, to: rectangles.count, by: 4).contains(where: { rectangles[$0] > 0 }) else {
                return nil
            }
            if pad.left != 0 || pad.top != 0 {
                for i in 0..<count {
                    rectangles[i * 4 + 0] += pad.left
                    rectangles[i * 4 + 1] += pad.top
                }
            }
        } else {
            var isNative = false
            guard swiftomniui_winui_text_selection_geometry(handle, &rectangles, Int32(count), &isNative) == count,
                  stride(from: 3, to: rectangles.count, by: 4).contains(where: { rectangles[$0] > 0 }) else {
                awaitNativeTextLayout()
                return nil
            }
            if !isNative { awaitNativeTextLayout() }
        }
        Self.textWorkObserver?("native-geometry", WinUIFrameClock.monotonic() - nativeStart)
        let swiftStart = Self.textWorkObserver == nil ? 0 : WinUIFrameClock.monotonic()
        // A delayed batch must not replace a newer native report with its estimate.
        textLayoutRevision &+= 1
        textLayoutDirty = false
        lastTextLayoutSize = currentSize
        var offset = 0, line = 0
        var last: Rect?
        var glyphs: [NativeTextLayout.Glyph] = []
        glyphs.reserveCapacity(count)
        for character in text {
            let string = String(character)
            let start = offset
            let n = string.utf16.count
            offset += n
            var rect = Rect(rectangles[start * 4], rectangles[start * 4 + 1],
                            rectangles[start * 4 + 2], rectangles[start * 4 + 3])
            for index in (start + 1)..<offset {
                let r = Rect(rectangles[index * 4], rectangles[index * 4 + 1],
                             rectangles[index * 4 + 2], rectangles[index * 4 + 3])
                if r.height > 0 { rect = NativeTextLayout.union(rect, r) }
            }
            guard rect.height > 0 else { continue }
            if let previous = last,
               rect.y >= previous.y + previous.height - 0.5 || rect.y + rect.height <= previous.y + 0.5 { line += 1 }
            glyphs.append(.init(text: string, rect: rect, line: line))
            last = rect
        }
        let report = NativeTextLayout.report(glyphs)
        Self.textWorkObserver?("swift-geometry", WinUIFrameClock.monotonic() - swiftStart)
        return report
    }

    private func awaitNativeTextLayout() {
        guard !textLayoutAwaitingNative else { return }
        textLayoutAwaitingNative = true
        swiftomniui_winui_text_after_layout(handle, number) { number in
            MainActor.assumeIsolated {
                guard let text = WinUIView.find(number) as? WinUITextView else { return }
                text.textLayoutAwaitingNative = false
                text.textLayoutDirty = true
                text.requestTextLayout()
            }
        }
    }

    /// The words shown.
    private(set) var writtenSelectable = false
    private(set) var writtenLines = (wraps: true, maxLines: Int32(0), trims: true)
    private(set) var writtenTruncation: Int32 = 0
    private(set) var writtenHorizontalAlignment = TextAlignment.start
    private(set) var writtenDecorations = (underline: false, strikethrough: false)

    func setSelectable(_ selectable: Bool) {
        guard selectable != writtenSelectable else { return }
        writtenSelectable = selectable
        if selectable, isLayoutOnly { setLayoutOnly(false) }
        if !isLayoutOnly || hasNativeHandle {
            swiftomniui_winui_text_set_selectable(handle, selectable)
            clearLastNativeMeasure()
        }
    }

    /// The words shown.
    func setText(_ text: String) {
        cachedPlainText = text
        if isLayoutOnly && !hasNativeHandle {
            discardMeasurementResults()
            invalidateTextLayout()
            if WinUIView.arranging == 0 && WinUIView.measuring == 0 {
                invalidateMeasure()
            }
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_text_set_text(handle, text)
        discardMeasurementResults()
        invalidateTextLayout()
    }

    /// The words the element shows now, read back from WinUI.
    var text: String {
        if let cachedPlainText { return cachedPlainText }
        if !hasNativeHandle { return "" }
        return WinUIView.words(of: handle)
    }

    /// The font, remembering its size for the spacing measured against it.
    func setTextFont(size: Double?, attributes: FontAttributes?, family: String?) {
        var font = TextLook()
        font.size = size
        font.attributes = attributes ?? .none
        font.family = family
        setTextFont(font)
    }

    func setTextFont(_ font: TextLook) {
        if isLayoutOnly && !hasNativeHandle {
            let resolvedSize = font.size ?? (font.textStyle.map { swiftomniui_winui_symbol_size(0, $0.rawValue) } ?? Self.platformFontSize)
            look.size = resolvedSize
            look.attributes = font.attributes
            look.family = font.family
            look.textStyle = font.textStyle
            look.weight = font.weight
            look.design = font.design
            discardMeasurementResults()
            invalidateTextLayout()
            invalidateHostDisplayList()
            return
        }
        let acceptedSize = setFont(size: font.size, attributes: font.attributes, family: font.winUIFontFamily,
                                   textStyle: font.textStyle, weight: font.weight)
        look.size = acceptedSize > 0 ? acceptedSize : wordsStyle.size
        look.attributes = font.attributes
        look.family = font.family
        look.textStyle = font.textStyle
        look.weight = font.weight
        look.design = font.design
        if look.letterSpacing != 0 || look.lineHeight != nil || look.lineSpacing != 0 { writeSpacing() }
        else { invalidateTextLayout() }
    }

    /// How the words break - wrapped, on one line, or cut short - and the most lines; nil for any
    /// (`LineBreak.lines`).
    func setLines(breaking: LineBreak, maximum: Int?) {
        let lines = breaking.lines(maximum: maximum)
        let explicitlyUnlimited = maximum.map { $0 <= 0 } ?? false
        let trims = breaking.truncates || (breaking.wraps && !explicitlyUnlimited)
        wrapsWithoutLineLimit = breaking.wraps && explicitlyUnlimited && !trims
        let maxLines = Int32(lines ?? 0)
        let truncation: Int32
        switch breaking {
        case .headTruncation: truncation = 1
        case .middleTruncation: truncation = 2
        case .tailTruncation: truncation = 0
        case .noWrap: truncation = trims ? 0 : 3
        case .wordWrap, .characterWrap: truncation = 0
        }
        guard breaking.wraps != writtenLines.wraps || maxLines != writtenLines.maxLines
                || trims != writtenLines.trims || truncation != writtenTruncation else { return }
        writtenLines = (breaking.wraps, maxLines, trims)
        writtenTruncation = truncation
        discardMeasurementResults()
        if isLayoutOnly && !hasNativeHandle {
            invalidateTextLayout()
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_text_set_lines(handle, breaking.wraps, maxLines, trims)
        invalidateTextLayout()
    }

    /// Where the words stand across the label.
    func setAlignment(horizontal: TextAlignment) {
        guard horizontal != writtenHorizontalAlignment else { return }
        writtenHorizontalAlignment = horizontal
        if isLayoutOnly && !hasNativeHandle {
            invalidateTextLayout()
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_text_set_alignment(handle, horizontal.rawValue)
        invalidateTextLayout()
    }

    /// The space between the letters, in DIPs.
    func setLetterSpacing(_ points: Double) {
        guard look.letterSpacing != points else { return }
        look.letterSpacing = points
        if isLayoutOnly && !hasNativeHandle {
            discardMeasurementResults()
            invalidateTextLayout()
            if WinUIView.arranging == 0 && WinUIView.measuring == 0 {
                invalidateMeasure()
            }
            invalidateHostDisplayList()
            return
        }
        writeSpacing()
    }

    /// The height of a line, as a multiple of the font's own; nil for the font's.
    func setLineHeight(_ multiple: Double?) {
        let next = multiple.flatMap { $0 > 0 ? $0 : nil }
        guard look.lineHeight != next else { return }
        look.lineHeight = next
        if isLayoutOnly && !hasNativeHandle {
            discardMeasurementResults()
            invalidateTextLayout()
            if WinUIView.arranging == 0 && WinUIView.measuring == 0 {
                invalidateMeasure()
            }
            invalidateHostDisplayList()
            return
        }
        writeSpacing()
    }

    func setLineSpacing(_ spacing: Double) {
        guard look.lineSpacing != spacing else { return }
        look.lineSpacing = spacing
        if isLayoutOnly && !hasNativeHandle {
            discardMeasurementResults()
            invalidateTextLayout()
            if WinUIView.arranging == 0 && WinUIView.measuring == 0 {
                invalidateMeasure()
            }
            invalidateHostDisplayList()
            return
        }
        writeSpacing()
    }

    /// A line under the words, or through them.
    func setDecorations(_ decorations: TextDecorations?) {
        let underline = decorations?.contains(.underline) == true
        let strikethrough = decorations?.contains(.strikethrough) == true
        guard underline != writtenDecorations.underline || strikethrough != writtenDecorations.strikethrough else { return }
        writtenDecorations = (underline, strikethrough)
        if isLayoutOnly && !hasNativeHandle {
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_text_set_decorations(handle, underline, strikethrough)
    }

    /// Syncs all stored Swift text properties onto the native XAML handle when
    /// promoting from zero-COM GPU mode to a native XAML TextBlock.
    func syncBaseTextPropertiesToNative() {
        if opacity < 1 { swiftomniui_winui_set_opacity(presentationHandle, effectiveOpacity) }
        if !isShown { swiftomniui_winui_set_shown(presentationHandle, false) }
        if writtenSelectable { swiftomniui_winui_text_set_selectable(handle, true) }
        _ = setFont(size: look.size, attributes: look.attributes, family: look.winUIFontFamily,
                    textStyle: look.textStyle, weight: look.weight)
        swiftomniui_winui_set_foreground(handle, writtenForegroundArgb != nil, writtenForegroundArgb ?? 0)
        if writtenPaddingInsets != EdgeInsets(0) {
            swiftomniui_winui_set_padding(handle, writtenPaddingInsets.left, writtenPaddingInsets.top,
                                          writtenPaddingInsets.right, writtenPaddingInsets.bottom)
        }
        swiftomniui_winui_text_set_lines(handle, writtenLines.wraps, writtenLines.maxLines, writtenLines.trims)
        swiftomniui_winui_text_set_alignment(handle, writtenHorizontalAlignment.rawValue)
        if writtenDecorations.underline || writtenDecorations.strikethrough {
            swiftomniui_winui_text_set_decorations(handle, writtenDecorations.underline, writtenDecorations.strikethrough)
        }
        if look.letterSpacing != 0 || look.lineHeight != nil || look.lineSpacing != 0 {
            writeSpacing()
        }
    }

    /// The words stand at the size the place is bound for, whole, while the place travels.
    /// Design: docs/design/host/animation.md#words-at-their-destination
    override func travels(to destination: Rect?) {
        bound = destination
    }

    override var wordsRoom: Rect? { bound }

    override func prepareMeasure(width: Double, height: Double? = nil) {
        // Unlimited wrapping is determined by width. During a transition,
        // the finite destination slot is for Arrange, not a second line
        // constraint: alternating it with the row's natural-height proposal
        // changes TextBlock.DesiredSize and invalidates the parent each pass.
        let nativeHeight = bound != nil && wrapsWithoutLineLimit ? nil : height
        super.prepareMeasure(width: width, height: nativeHeight)
    }

    /// Animated text wraps at its destination throughout the motion. That is
    /// a text-content proposal, independent of the parent's presentation slot;
    /// native containers do not use this exception to remeasure their subtree.
    override func prepareAllocation(in bounds: Rect) {
        guard let bound else { return }
        prepareMeasure(width: bound.width, height: bound.height)
    }

    /// XAML owns continuous text, wrapping and baseline spacing. The native
    /// measurement adapter resolves the single-line case before returning a
    /// DesiredSize, independently of selection geometry and scroll callbacks.
    private func writeSpacing() {
        discardMeasurementResults()
        let size = look.size ?? Self.platformFontSize
        let thousandths = Int32((look.letterSpacing(inEmsOf: size) * 1000).rounded())
        let natural = look.lineHeight != nil || look.lineSpacing != 0
            ? swiftomniui_winui_text_natural_line_height(handle) : 0
        let baselineAdvance = natural > 0 ? max(0, natural * (look.lineHeight ?? 1) + look.lineSpacing) : 0
        // The separate lineHeight multiplier remains an explicit line-box
        // request. Additive lineSpacing never enlarges a single-line Text.
        let singleLineHeight = look.lineHeight.map { natural * $0 } ?? 0
        swiftomniui_winui_text_set_spacing(handle, thousandths, baselineAdvance, singleLineHeight)
        invalidateTextLayout()
    }
}

extension WinUIView {
    /// The words a text block or a button's caption shows now, read back from WinUI.
    static func words(of handle: SwiftOmniUIObjectRef) -> String {
        let length = Int(swiftomniui_winui_text(handle, nil, 0))
        var bytes = [CChar](repeating: 0, count: length + 1)
        _ = swiftomniui_winui_text(handle, &bytes, Int32(bytes.count))
        return String(decoding: bytes.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
