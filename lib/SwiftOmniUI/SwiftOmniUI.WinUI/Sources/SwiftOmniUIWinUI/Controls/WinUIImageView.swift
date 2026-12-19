//
//  WinUIImageView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// An Image: a WinUI `Image` showing a picture from the application's folder at its own size, filling the room
/// it is given as the aspect says.
/// Design: docs/design/platforms/winui/controls.md#pictures
@MainActor
final class WinUIImageView: WinUIView {
    override var cachesIntrinsicMeasurements: Bool { true }
    /// The picture shown, by file name, and whether it was found.
    private(set) var file = ""
    private(set) var found = false

    /// How the picture fills its room.
    private var aspect = ContentMode.center

    /// The synchronously decoded bitmap size or SVG's intrinsic size, in DIPs.
    private var declared: LayoutSize?

    /// The size last assigned to the native picture inside its room.
    private var picturePlace: LayoutSize?

    private struct Load: Equatable {
        var source: ImageSource?
        var aspect: ContentMode
        var fontSize: Double
        var fontWeight: Double
        var textStyle: Int32
        var folder: UInt64
    }
    private var loaded: Load?
    // The native FontIcon is reused across source changes and retains its tint.
    private var writtenTint: UInt32?
    private var measuresAsNativeContent = false
    private var hasPreparedCurrentSymbol = false

    init(gpuOnly: Bool = false) {
        if gpuOnly {
            super.init(gpuLeafReportsAllocationFromArrange: true) { swiftomniui_winui_image_make($0) }
        } else {
            super.init(reportsAllocationFromArrange: true) { swiftomniui_winui_image_make($0) }
        }
    }

    override var canRecycle: Bool {
        !hasNativeHandle && isLayoutOnly && canRecycleBase && !measuresAsNativeContent
    }

    override func prepareForRecycle() {
        picturePlace = nil
        hasPreparedCurrentSymbol = false
        symbolGlyph = ""
        resolvedRasterPath = ""
        releaseMemoryBitmap()
        file = ""
        found = false
        declared = nil
        loaded = nil
        symbol = false
        writtenTint = nil
        currentTint = nil
        lastAppliedSource = nil
        lastAppliedResizable = false
        lastAppliedFont = TextLook()
        aspect = .center
        if !hasNativeHandle { setLayoutOnly(true) } else { resetLayoutOnlyForPool() }
        super.prepareForRecycle()
    }

    override func detach() {
        releaseMemoryBitmap()
        super.detach()
    }

    isolated deinit {
        if memoryBitmapID > 0 {
            swiftomniui_winui_display_unregister_bitmap(memoryBitmapID)
            memoryBitmapID = 0
        }
    }

    private func releaseMemoryBitmap() {
        if memoryBitmapID > 0 {
            swiftomniui_winui_display_unregister_bitmap(memoryBitmapID)
            memoryBitmapID = 0
        }
    }

    override func nativeParentChanged() {
        super.nativeParentChanged()
        hasPreparedCurrentSymbol = false
        let nativeContent = nativeContentOwner != nil
        guard measuresAsNativeContent != nativeContent else { return }
        measuresAsNativeContent = nativeContent
        if !isLayoutOnly || hasNativeHandle {
            swiftomniui_winui_image_set_native_content(handle, nativeContent)
        }
    }

    /// A native button or menu measures a direct image label itself.
    func measureAsNativeContent(width: Double, height: Double) -> LayoutSize {
        withNativeMeasure {
            beganNativeMeasure()
            let proposal = WinUILayoutView.normalized(ProposedViewSize(
                width: width.isFinite ? width : nil, height: height.isFinite ? height : nil))
            return WinUILayoutView.querySize {
                let item = sourceElement?.winUI.layoutItem ?? WinUILayoutItem(view: self)
                let size = item.size(offered: proposal)
                return LayoutSize(width: min(size.width, width), height: min(size.height, height))
            }
        }
    }

    /// Whether the current content is a platform symbol rather than a file.
    private var symbol = false
    private var symbolGlyph = ""
    private var symbolSize = 16.0
    private var resolvedRasterPath = ""
    private var memoryBitmapID: Int64 = 0
    private var currentTint: UInt32?
    private var lastAppliedSource: ImageSource?
    private var lastAppliedResizable = false
    private var lastAppliedFont = TextLook()

    var canDrawInDisplayList: Bool {
        found && ((symbol && !symbolGlyph.isEmpty) || (!symbol && !resolvedRasterPath.isEmpty))
    }

    override var drawsIntoHostDisplayList: Bool {
        isLayoutOnly && canDrawInDisplayList
    }

    override func layoutOnlyChanged() {
        if !isLayoutOnly {
            if opacity < 1 { swiftomniui_winui_set_opacity(presentationHandle, effectiveOpacity) }
            if !isShown { swiftomniui_winui_set_shown(presentationHandle, false) }
            if measuresAsNativeContent { swiftomniui_winui_image_set_native_content(handle, true) }
            if let source = lastAppliedSource {
                loaded = nil
                writtenTint = nil
                apply(source: source, aspect: aspect, resizable: lastAppliedResizable, font: lastAppliedFont)
            }
        }
    }

    override func emitDisplayItems(into list: inout DisplayList, origin: Point, size: LayoutSize) {
        guard found, size.width > 0, size.height > 0 else { return }
        let alpha = effectiveOpacity
        guard alpha > 0 else { return }
        let rect = Rect(x: origin.x, y: origin.y, width: size.width, height: size.height)
        if symbol {
            guard !symbolGlyph.isEmpty else { return }
            let drawnSize = aspect == .center ? symbolSize : min(size.width, size.height)
            list.append(.symbol(
                rect: rect, glyph: symbolGlyph, fontSize: max(1, drawnSize),
                weight: 400, tint: currentTint ?? 0, opacity: alpha))
        } else if !resolvedRasterPath.isEmpty {
            list.append(.image(
                rect: rect, filePath: resolvedRasterPath, aspect: aspect.rawValue,
                tint: nil, opacity: alpha))
        }
    }

    /// Shows the picture `source` names, filling its room as `aspect` says.
    func apply(source: ImageSource?, aspect: ContentMode, resizable: Bool = false, font: TextLook = TextLook()) {
        lastAppliedSource = source
        lastAppliedResizable = resizable
        lastAppliedFont = font
        let aspect = resizable ? aspect : .center
        let symbol = source?.symbol != nil
        let load = Load(source: source, aspect: aspect,
                        fontSize: symbol ? font.size ?? 0 : 0,
                        fontWeight: symbol ? font.weight ?? (font.attributes.contains(.bold) ? 700 : 0) : 0,
                        textStyle: symbol ? font.textStyle?.rawValue ?? -1 : -1,
                        folder: symbol ? 0 : swiftomniui_winui_pictures_revision())
        if load == loaded && found {
            writeTint(font.color?.argb)
            return
        }
        loaded = load
        self.symbol = symbol
        file = source?.file ?? ""
        self.aspect = aspect
        symbolGlyph = ""
        resolvedRasterPath = ""
        var size = [0.0, 0.0]

        // Zero-COM GPU path: resolve symbols, rasters, SVGs, and in-memory bitmaps without allocating a XAML PicturePanel.
        if isLayoutOnly, !hasNativeHandle {
            releaseMemoryBitmap()
            if let bitmap = source?.bitmap {
                let id = bitmap.pixels.rgba.withUnsafeBufferPointer { buf in
                    swiftomniui_winui_display_register_bitmap(
                        buf.baseAddress, Int32(bitmap.pixels.width), Int32(bitmap.pixels.height))
                }
                if id > 0 {
                    memoryBitmapID = id
                    resolvedRasterPath = "mem:\(id)"
                    found = true
                    declared = bitmap.size.width > 0 && bitmap.size.height > 0
                        ? LayoutSize(width: bitmap.size.width, height: bitmap.size.height) : nil
                } else {
                    found = false
                    declared = nil
                }
                writeTint(font.color?.argb)
                picturePlace = nil
                hasPreparedCurrentSymbol = false
                discardMeasurementResults()
                invalidateHostDisplayList()
                placingLayout?.invalidateMeasurements()
                return
            } else if let name = source?.symbol {
                symbolGlyph = name
                let resolved = swiftomniui_winui_symbol_size(font.size ?? 0, font.textStyle?.rawValue ?? -1)
                symbolSize = resolved
                found = !name.isEmpty
                size = [resolved, resolved]
                declared = LayoutSize(width: resolved, height: resolved)
                writeTint(font.color?.argb)
                picturePlace = nil
                hasPreparedCurrentSymbol = false
                discardMeasurementResults()
                invalidateHostDisplayList()
                placingLayout?.invalidateMeasurements()
                return
            } else {
                let files = PictureArithmetic.files(for: file)
                var probedLen: Int32 = 0
                let probedPath = WinUIStrings.withCStrings(files) { names in
                    WinUIStrings.read { buffer, capacity in
                        probedLen = swiftomniui_winui_picture_probe(names, Int32(files.count), &size, buffer, capacity)
                        return max(0, probedLen)
                    }
                }
                if probedLen > 0 {
                    found = true
                    resolvedRasterPath = probedPath
                    declared = size[0] > 0 && size[1] > 0 ? LayoutSize(width: size[0], height: size[1]) : nil
                } else {
                    found = false
                    declared = nil
                    if !file.isEmpty { WinUIRenderer.log.error("no picture \(file) among the application's pictures") }
                }
                writeTint(font.color?.argb)
                picturePlace = nil
                hasPreparedCurrentSymbol = false
                discardMeasurementResults()
                invalidateHostDisplayList()
                placingLayout?.invalidateMeasurements()
                return
            }
        }

        if let bitmap = source?.bitmap {
            found = swiftomniui_winui_image_set_pixels(handle, bitmap.pixels.rgba, Int32(bitmap.pixels.width),
                Int32(bitmap.pixels.height), bitmap.size.width, bitmap.size.height)
            size = [bitmap.size.width, bitmap.size.height]
        } else if let name = source?.symbol {
            symbolGlyph = name
            found = swiftomniui_winui_image_set_symbol(handle, name, aspect.rawValue, font.size ?? 0,
                font.weight ?? (font.attributes.contains(.bold) ? 700 : 0), font.textStyle?.rawValue ?? -1, &size)
            symbolSize = size[0] > 0 ? size[0] : (font.size ?? 16)
        } else {
            let files = PictureArithmetic.files(for: file)
            found = WinUIStrings.withCStrings(files) { names in
                swiftomniui_winui_image_set(handle, names, Int32(files.count), aspect.rawValue, &size)
            }
            if !found { WinUIRenderer.log.error("no picture \(file) among the application's pictures") }
        }
        declared = size[0] > 0 && size[1] > 0 ? LayoutSize(width: size[0], height: size[1]) : nil
        writeTint(font.color?.argb)
        picturePlace = nil
        hasPreparedCurrentSymbol = false
        discardMeasurementResults()
        if isLayoutOnly {
            invalidateHostDisplayList()
        } else if let committedFrame {
            draw(in: committedFrame)
        }
        placingLayout?.invalidateMeasurements()
    }

    private func writeTint(_ tint: UInt32?) {
        let changed = currentTint != tint
        currentTint = tint
        if isLayoutOnly {
            if changed { invalidateHostDisplayList() }
            return
        }
        guard symbol, found, tint != writtenTint else { return }
        swiftomniui_winui_image_set_tint(handle, tint != nil, tint ?? 0)
        writtenTint = tint
    }

    /// A fitted picture uses the proposal and its intrinsic aspect ratio.
    override func measure(width: Double?, height: Double?) -> LayoutSize {
        let intrinsic: LayoutSize
        if let declared { intrinsic = declared }
        else if symbol { intrinsic = LayoutSize(width: 16, height: 16) }
        else if isLayoutOnly { intrinsic = LayoutSize(width: 0, height: 0) }
        else {
            var size = [0.0, 0.0]
            swiftomniui_winui_image_size(handle, &size)
            intrinsic = LayoutSize(width: size[0], height: size[1])
        }
        if !isLayoutOnly, WinUILayoutView.queryingSize == 0 {
            _ = super.measure(width: intrinsic.width, height: intrinsic.height)
        }
        return aspect == .fit
            ? PictureArithmetic.fittedSize(intrinsic, in: ProposedViewSize(width: width, height: height))
            : intrinsic
    }

    private static let systemCapHeightPerEm = WinUISystemFontMetrics.read(
        .init(family: nil, size: 1, style: -1, weight: nil, design: 0, attributes: 0))?.capHeight

    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        guard symbol, aspect == .center, let declared, let capHeight = Self.systemCapHeightPerEm else { return nil }
        // Fluent icons are centered in an em square. Its font's baseline is the square's bottom,
        // so use the baseline of capital letters centered on the same axis instead.
        return (size.height + declared.height * capHeight) / 2
    }

    override func commitGeometry(in place: Rect) {
        guard !isLayoutOnly || hasNativeHandle else { return }
        draw(in: place)
    }

    override func didMaterializeNativeHandle() {
        if measuresAsNativeContent { swiftomniui_winui_image_set_native_content(handle, true) }
        if let source = lastAppliedSource {
            loaded = nil
            writtenTint = nil
            apply(source: source, aspect: aspect, resizable: lastAppliedResizable, font: lastAppliedFont)
        }
        let size = laidOutFrame
        if size.width > 0, size.height > 0 {
            draw(in: Rect(0, 0, size.width, size.height))
            var measured = [0.0, 0.0]
            swiftomniui_winui_measure(handle, size.width, size.height, &measured)
            swiftomniui_winui_arrange(handle, size.x, size.y, size.width, size.height)
        } else if let declared, declared.width > 0, declared.height > 0 {
            draw(in: Rect(0, 0, declared.width, declared.height))
        }
    }

    override func prepareMeasure(width: Double, height: Double? = nil) {
        guard !isLayoutOnly || hasNativeHandle else { return }
        if width.isFinite, let height, height.isFinite {
            // Supply final-size SVG pixels before native Measure. Replacing
            // Image.Source during Arrange dirties layout just like writing
            // a glyph's Width/Height there.
            draw(in: Rect(0, 0, width, height))
        }
        // A centered FontIcon's MeasureOverride ignores available size and
        // measures the glyph at {em, em}, returning {0, 0}. Once prepared for
        // the current symbol and attachment, repeating native Measure is a no-op.
        if symbol, aspect == .center, !measuresAsNativeContent, hasPreparedCurrentSymbol {
            return
        }
        super.prepareMeasure(width: width, height: height)
        if symbol, aspect == .center, !measuresAsNativeContent {
            hasPreparedCurrentSymbol = true
        }
    }

    /// Places the picture and synchronously supplies any additional SVG pixels
    /// this size and the native DPI need. Ready rasters are shared across rows.
    private func draw(in room: Rect) {
        guard room.width > 0, room.height > 0 else { return }
        guard let declared else { return }

        let shown = PictureArithmetic.place(declared, in: LayoutSize(width: room.width, height: room.height), aspect: aspect)
        let size = LayoutSize(width: shown.width, height: shown.height)
        guard size.width > 0, size.height > 0 else { return }
        if picturePlace != size {
            swiftomniui_winui_image_place(handle, size.width, size.height)
            picturePlace = size
        }
        if isLayoutOnly, hasNativeHandle {
            var measured = [0.0, 0.0]
            swiftomniui_winui_measure(handle, room.width, room.height, &measured)
            swiftomniui_winui_arrange(handle, room.x, room.y, room.width, room.height)
        }
        guard !symbol else { return }
        swiftomniui_winui_image_draw(handle, size.width, size.height)
    }
}
