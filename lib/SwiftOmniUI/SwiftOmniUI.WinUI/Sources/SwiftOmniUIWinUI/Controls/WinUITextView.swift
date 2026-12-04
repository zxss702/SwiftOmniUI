// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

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

    init() {
        super.init { _ in swiftomniui_winui_text_make() }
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
            if onTextLayout != nil { ensureLoadedSubscribed() }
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
        guard onTextLayout != nil else { return }
        swiftomniui_winui_text_prepare_geometry(handle)
    }

    override func commitGeometry(in bounds: Rect) {
        super.commitGeometry(in: bounds)
        let size = LayoutSize(width: bounds.width, height: bounds.height)
        if size != lastTextLayoutSize {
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

    static var hasPendingTextLayouts: Bool { !pendingTextLayouts.isEmpty }
    static var deferredFrameCommit = false

    /// Reads all pending dirty text layouts in one straight pass and publishes
    /// them in a single transaction so preference readers rebuild once per batch.
    private static func flushTextLayouts() {
        let labels = Self.pendingTextLayouts
        Self.pendingTextLayouts.removeAll(keepingCapacity: true)
        let hadDeferredFrame = Self.deferredFrameCommit
        Self.deferredFrameCommit = false
        var reports: [(WinUITextView, UInt64, TextLayoutReport)] = []
        reports.reserveCapacity(labels.count)
        for held in labels {
            guard let label = held.view else { continue }
            label.textLayoutPending = false
            guard !label.isDetached, label.isAttached, label.onTextLayout != nil else { continue }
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
    static var textWorkObserver: ((String, Double) -> Void)?

    private var cachedPlainText: String?

    func invalidateCachedPlainText() {
        cachedPlainText = nil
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
        var isNative = false
        guard swiftomniui_winui_text_selection_geometry(handle, &rectangles, Int32(count), &isNative) == count,
              stride(from: 3, to: rectangles.count, by: 4).contains(where: { rectangles[$0] > 0 }) else {
            awaitNativeTextLayout()
            return nil
        }
        if !isNative { awaitNativeTextLayout() }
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
    private var writtenSelectable = false
    private var writtenLines = (wraps: true, maxLines: Int32(0), trims: true)
    private var writtenHorizontalAlignment = TextAlignment.start
    private var writtenDecorations = (underline: false, strikethrough: false)

    func setSelectable(_ selectable: Bool) {
        guard selectable != writtenSelectable else { return }
        writtenSelectable = selectable
        swiftomniui_winui_text_set_selectable(handle, selectable)
        clearLastNativeMeasure()
    }

    /// The words shown.
    func setText(_ text: String) {
        cachedPlainText = text
        swiftomniui_winui_text_set_text(handle, text)
        discardMeasurementResults()
        invalidateTextLayout()
    }

    /// The words the element shows now, read back from WinUI.
    var text: String {
        WinUIView.words(of: handle)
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
        // The native setter already resolved the inherited/style defaults.
        // Keep that size without reading weight, lines, alignment and colour
        // back through a second native traversal for every realized label.
        let acceptedSize = setFont(size: font.size, attributes: font.attributes, family: font.winUIFontFamily,
                                   textStyle: font.textStyle, weight: font.weight)
        look.size = acceptedSize > 0 ? acceptedSize : wordsStyle.size
        look.attributes = font.attributes
        look.family = font.family
        look.textStyle = font.textStyle
        look.weight = font.weight
        look.design = font.design
        // Native font changes already reflow ordinary text. Recalculate only
        // authored spacing whose native values depend on that font's metrics.
        if look.letterSpacing != 0 || look.lineHeight != nil || look.lineSpacing != 0 { writeSpacing() }
        else { invalidateTextLayout() }
    }

    /// How the words break - wrapped, on one line, or cut short - and the most lines; nil for any
    /// (`LineBreak.lines`).
    func setLines(breaking: LineBreak, maximum: Int?) {
        let lines = breaking.lines(maximum: maximum)
        // A negative authored limit is the inherited .lineLimit(nil)
        // sentinel. MaxLines=0 alone removes the line cap, but does not
        // remove XAML's separate ellipsis policy for a constrained slot.
        // With no authored value, retain height-based trimming for ordinary
        // fixed-height text. An explicit truncating LineBreak still wins.
        let explicitlyUnlimited = maximum.map { $0 <= 0 } ?? false
        let trims = breaking.truncates || (breaking.wraps && !explicitlyUnlimited)
        wrapsWithoutLineLimit = breaking.wraps && explicitlyUnlimited && !trims
        let maxLines = Int32(lines ?? 0)
        guard breaking.wraps != writtenLines.wraps || maxLines != writtenLines.maxLines || trims != writtenLines.trims else { return }
        writtenLines = (breaking.wraps, maxLines, trims)
        swiftomniui_winui_text_set_lines(handle, breaking.wraps, maxLines, trims)
        discardMeasurementResults()
        invalidateTextLayout()
    }

    /// Where the words stand across the label.
    func setAlignment(horizontal: TextAlignment) {
        guard horizontal != writtenHorizontalAlignment else { return }
        writtenHorizontalAlignment = horizontal
        swiftomniui_winui_text_set_alignment(handle, horizontal.rawValue)
        invalidateTextLayout()
    }

    /// The space between the letters, in DIPs.
    func setLetterSpacing(_ points: Double) {
        guard look.letterSpacing != points else { return }
        look.letterSpacing = points
        writeSpacing()
    }

    /// The height of a line, as a multiple of the font's own; nil for the font's.
    func setLineHeight(_ multiple: Double?) {
        let next = multiple.flatMap { $0 > 0 ? $0 : nil }
        guard look.lineHeight != next else { return }
        look.lineHeight = next
        writeSpacing()
    }

    func setLineSpacing(_ spacing: Double) {
        guard look.lineSpacing != spacing else { return }
        look.lineSpacing = spacing
        writeSpacing()
    }

    /// A line under the words, or through them.
    func setDecorations(_ decorations: TextDecorations?) {
        let underline = decorations?.contains(.underline) == true
        let strikethrough = decorations?.contains(.strikethrough) == true
        guard underline != writtenDecorations.underline || strikethrough != writtenDecorations.strikethrough else { return }
        writtenDecorations = (underline, strikethrough)
        swiftomniui_winui_text_set_decorations(handle, underline, strikethrough)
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
