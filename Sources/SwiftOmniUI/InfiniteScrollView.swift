//
//  InfiniteScrollView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/11/30.
//

// For desktop hosts with native wheel/trackpad event delivery.
#if os(macOS) || os(Linux) || os(Windows)

import Foundation
import Observation
#if os(macOS)
import AppKit
#endif
#if canImport(SwiftUI)
import SwiftUI
#elseif os(Windows)
@_spi(Host) import SwiftOmniUICore
#else
import SwiftOmniUICore
#endif

/// A framework ScrollView with a sparse, recycled tiled document.
/// Supply the visible and overscan tiles in logical top-leading order.
public struct InfiniteScrollView<Content: View, Header: View, Ruler: View>: View {
    @Environment(\.layoutDirection) private var direction

    let axes: Axis.Set
    let tileWidth: Double
    let tileHeight: Double
    let position: Binding<InfiniteScrollPosition>
    let resetID: Int
    let snap: Axis.Set
    let columnBounds: Range<Int64>?
    let rowBounds: Range<Int64>?
    let headerHeight: Double
    let rulerWidth: Double
    let onVisibleRange: (InfiniteScrollViewport) -> Void
    let onSettled: (InfiniteScrollPosition) -> Void
    let headerCorner: ((InfiniteScrollViewport) -> AnyView)?
    let horizontalHeader: (InfiniteScrollViewport) -> Header
    let verticalRuler: (InfiniteScrollViewport) -> Ruler
    let content: (InfiniteScrollViewport) -> Content

    @State private var native = ScrollPosition()
    @State private var base = InfiniteScrollPosition()
    @State private var tile = InfiniteScrollPosition()
    @State private var lastVisibleColumn: Int64?
    @State private var pinned = InfinitePinnedOffset()
    @State private var requested: Request?
    #if os(macOS)
    @State private var clipAdjustment: InfiniteClipAdjustment?
    #endif
    @State private var initialized = false
    @State private var presented = false
    @State private var stagedLayout: Layout?
    @State private var appliedLayout: Layout?

    private struct Layout: Equatable {
        let width, height, tileWidth, tileHeight, headerHeight: Double
        let rtl: Bool
        let axes: Axis.Set
        let columns, rows: Range<Int64>?
    }

    private struct Navigation: Equatable {
        let layout: Layout
        let destination: InfiniteScrollPosition
        let resetID: Int
    }

    private struct Request: Equatable {
        let point: CGPoint
        let recentering: Bool
        let resizing: Bool
    }

    private let runway = 512

    /// A surface with a pinned header (moves only horizontally) and a pinned
    /// ruler (moves only vertically). Both reuse the same viewport coordinates.
    /// `headerCorner` fills the fixed intersection of the header and ruler,
    /// using the same viewport without participating in scroll layout.
    public init(
        axes: Axis.Set, tileWidth: Double, tileHeight: Double,
        position: Binding<InfiniteScrollPosition>, resetID: Int = 0, snap: Axis.Set = [],
        columnBounds: Range<Int64>? = nil, rowBounds: Range<Int64>? = nil,
        headerHeight: Double, rulerWidth: Double,
        headerCorner: ((InfiniteScrollViewport) -> AnyView)? = nil,
        onVisibleRange: @escaping (InfiniteScrollViewport) -> Void = { _ in },
        onSettled: @escaping (InfiniteScrollPosition) -> Void = { _ in },
        @ViewBuilder horizontalHeader: @escaping (InfiniteScrollViewport) -> Header,
        @ViewBuilder verticalRuler: @escaping (InfiniteScrollViewport) -> Ruler,
        @ViewBuilder content: @escaping (InfiniteScrollViewport) -> Content
    ) {
        self.axes = axes
        self.tileWidth = max(1, tileWidth.isFinite ? tileWidth : 1)
        self.tileHeight = max(1, tileHeight.isFinite ? tileHeight : 1)
        self.position = position
        self.resetID = resetID
        self.snap = snap
        self.columnBounds = columnBounds
        self.rowBounds = rowBounds
        self.headerHeight = max(0, headerHeight)
        self.rulerWidth = max(0, rulerWidth)
        self.headerCorner = headerCorner
        self.onVisibleRange = onVisibleRange
        self.onSettled = onSettled
        self.horizontalHeader = horizontalHeader
        self.verticalRuler = verticalRuler
        self.content = content
        _tile = State(wrappedValue: position.wrappedValue.tile)
    }

    public var body: some View {
        GeometryReader { geometry in
            let width = max(0, Double(geometry.size.width) - rulerWidth)
            let height = max(0, Double(geometry.size.height) - headerHeight)
            let destination = position.wrappedValue
            #if os(Windows)
            // Publish the destination on the first layout. Until the native
            // origin reaches it, the compositor keeps this same window pinned.
            let initial = presented ? nil : clampedPosition(destination, width: width, height: height)
            let documentBase = initial.map { carrierBase(for: $0) } ?? base
            let bootstrap = initial.map { physicalPoint(of: $0, base: documentBase, width: width) }
            let viewport = makeViewport(width: width, height: height, startingAt: initial)
            #else
            let documentBase = base
            let viewport = makeViewport(width: width, height: height)
            #endif
            let carrierWidth = length(for: .horizontal, room: width)
            let carrierHeight = length(for: .vertical, room: height)
            let dx = Double(viewport.columns.lowerBound - documentBase.x.index) * tileWidth
            let dy = Double(viewport.rows.lowerBound - documentBase.y.index) * tileHeight
            let rtl = direction == .rightToLeft
            let cellWidth = axes.contains(.horizontal) ? Double(viewport.columns.count) * tileWidth : width
            let cellHeight = axes.contains(.vertical) ? Double(viewport.rows.count) * tileHeight : height
            let layout = Layout(width: width, height: height, tileWidth: tileWidth, tileHeight: tileHeight, headerHeight: headerHeight, rtl: rtl,
                                axes: axes, columns: columnBounds, rows: rowBounds)
            // Resize changes the stride before ScrollPosition can apply the new
            // origin. Keep the recycled surface attached to the current clip
            // until the native scroll view confirms that origin.
            let resizeOrigin = !presented ? nil : appliedLayout != layout
                ? physicalPoint(of: clampedPosition(resizeDestination(from: appliedLayout), width: width, height: height), base: base, width: width)
                : requested.flatMap { $0.resizing ? $0.point : nil }
            #if !os(macOS)
            let measured = resizeOrigin == nil ? nil : pinned.measuredOrigin
            let shift = originDifference(measured, resizeOrigin)
            #endif
            let header = HStack(spacing: 0) {
                if rulerWidth > 0 {
                    Color.clear.frame(width: rulerWidth, height: headerHeight)
                        .overlay {
                            if let headerCorner {
                                headerCorner(viewport)
                                    .frame(width: rulerWidth, height: headerHeight)
                                    .clipped()
                            }
                        }
                }
                #if os(macOS)
                InfiniteClipHeader(built: horizontalHeader(viewport), pin: pinned.nativeHeader, extent: cellWidth)
                    .frame(width: width, height: headerHeight)
                #elseif os(Windows)
                // Grid members written on a frame are forwarded to its content.
                Grid {
                    horizontalHeader(viewport)
                        .frame(width: cellWidth, height: headerHeight, alignment: .topLeading)
                }
                    .modified { if bootstrap == nil { $0.write(GridContract.scrollHeader, pinned.chromeID) } }
                    // The native Grid moves inside the fixed viewport clip.
                    .frame(width: cellWidth, height: headerHeight, alignment: .topLeading)
                    .offset(x: (rtl ? carrierWidth - width - dx : dx) + shift.x - (bootstrap?.x ?? 0))
                    .frame(width: width, height: headerHeight, alignment: .topLeading)
                    .clipped()
                #else
                InfinitePinnedHeader(built: horizontalHeader(viewport), position: pinned,
                                     x: dx, width: width, height: headerHeight, extent: cellWidth, rtl: rtl,
                                     measuredX: measured.map { Double($0.x) }, shiftX: Double(shift.x))
                #endif
            }
            VStack(spacing: 0) {
                let scroller = ScrollView(axes) {
                    let documentContent = content(viewport)
                        .frame(width: cellWidth, height: cellHeight, alignment: .topLeading)
                        .infiniteDocumentDirection(direction)
                    let x = rtl ? carrierWidth - cellWidth - dx : dx + rulerWidth
                    #if os(macOS)
                    let visible = presented
                    let grid = CGRect(x: x, y: dy, width: cellWidth, height: cellHeight)
                    let ruler = rulerWidth > 0 ? AnyView(makeRuler(viewport, height: cellHeight)) : nil
                    InfiniteClipDocument(built: documentContent, frame: grid, ruler: ruler,
                                         rulerWidth: rulerWidth, rtl: rtl, header: headerHeight > 0 ? pinned.nativeHeader : nil,
                                         adjustment: clipAdjustment, resizeOrigin: resizeOrigin,
                                         visible: visible)
                        .frame(width: carrierWidth + rulerWidth, height: carrierHeight)
                    #elseif os(Windows)
                    Grid {
                        Color.clear.frame(width: carrierWidth + rulerWidth, height: carrierHeight)
                            .overlay(alignment: .topLeading) {
                                documentContent.offset(x: x + shift.x - (bootstrap?.x ?? 0),
                                                       y: dy + shift.y - (bootstrap?.y ?? 0))
                            }
                            .overlay(alignment: .topLeading) {
                                if rulerWidth > 0 {
                                    Grid {
                                        makeRuler(viewport, height: cellHeight)
                                    }
                                        .modified { if bootstrap == nil { $0.write(GridContract.scrollRuler, pinned.chromeID) } }
                                        .frame(width: rulerWidth, height: cellHeight, alignment: .topLeading)
                                        .offset(x: rtl ? width : 0, y: dy + shift.y - (bootstrap?.y ?? 0))
                                }
                            }
                            .clipped()
                    }
                    .modified { if bootstrap != nil { $0.write(GridContract.scrollBootstrap, pinned.chromeID) } }
                    #else
                    let visible = presented
                    Color.clear.frame(width: carrierWidth + rulerWidth, height: carrierHeight)
                        .overlay(alignment: .topLeading) {
                            documentContent.offset(x: x + shift.x, y: dy + shift.y).opacity(visible ? 1 : 0)
                        }
                        .overlay(alignment: .topLeading) {
                            if rulerWidth > 0 {
                                InfiniteDocumentRuler(built: makeRuler(viewport, height: cellHeight), position: pinned,
                                                     y: dy + shift.y, rtl: rtl, carrierWidth: carrierWidth,
                                                     measuredX: measured.map { Double($0.x) }, visibleWidth: width)
                                    .opacity(visible ? 1 : 0)
                            }
                        }
                    #endif
                }
                .infiniteDocumentDirection(.leftToRight)
                .scrollIndicators(.hidden)
                .scrollPosition($native)
                .onScrollGeometryChange(for: CGPoint.self) { geometry in
                    infiniteContentOrigin(geometry)
                } action: { _, point in
                    pinned.measuredOrigin = point
                    if appliedLayout == layout { observe(point, width: width, height: height) }
                }
                .onScrollPhaseChange { _, phase, context in
                    guard appliedLayout == layout else { return }
                    let point = infiniteContentOrigin(context.geometry)
                    if phase == .interacting && presented && requested?.resizing == true {
                        // A new gesture takes precedence over a resize write.
                        requested = nil
                        observe(point, width: width, height: height)
                    } else if phase == .idle && requested == nil {
                        onSettled(logicalPoint(point, width: width, height: height))
                    }
                }
                #if canImport(SwiftUI)
                scroller.scrollTargetBehavior(InfiniteNativeAlignment(
                    x: snap.contains(.horizontal) ? tileWidth : nil,
                    y: snap.contains(.vertical) ? tileHeight : nil,
                    rtl: rtl))
                    .infiniteTopChrome(when: headerHeight > 0) { header }
                #elseif os(Windows)
                scroller.setValue(ScrollViewContract.scrollChrome, pinned.chromeID)
                    .setValue(ScrollViewContract.repeatedSnapStride, Point(
                        x: axes.contains(.horizontal) && snap.contains(.horizontal) ? (rtl ? -tileWidth : tileWidth) : 0,
                        y: axes.contains(.vertical) && snap.contains(.vertical) ? tileHeight : 0))
                    .scrollDisabled(bootstrap != nil)
                    .infiniteTopChrome(when: headerHeight > 0) { header }
                #else
                scroller.infiniteTopChrome(when: headerHeight > 0) { header }
                #endif
            }
            .onChange(of: Navigation(layout: layout, destination: destination, resetID: resetID), initial: true) { previous, next in
                guard width > 0, height > 0 else {
                    stagedLayout = nil
                    appliedLayout = nil
                    return
                }
                let explicit = previous.destination != next.destination || previous.resetID != next.resetID
                #if os(Windows)
                if appliedLayout != layout {
                    let destination = explicit || !presented ? next.destination : resizeDestination(from: appliedLayout)
                    appliedLayout = layout
                    // WinUI retains this point request until the native extent can honor it.
                    navigate(destination, width: width, height: height, force: true)
                } else if explicit {
                    navigate(next.destination, width: width, height: height)
                }
                #else
                if appliedLayout == next.layout, stagedLayout == nil {
                    if explicit { navigate(next.destination, width: width, height: height) }
                } else {
                    if explicit || !initialized {
                        pinned.layoutJump = next.destination
                    }
                    guard stagedLayout != next.layout else { return }
                    stagedLayout = next.layout
                    // A ScrollPosition set during the size-change transaction
                    // is adjusted by SwiftUI to preserve the old clip origin.
                    // Issue it after that transaction commits, using new sizes.
                    DispatchQueue.main.async {
                        guard stagedLayout == next.layout else { return }
                        stagedLayout = nil
                        let destination = pinned.layoutJump ?? resizeDestination(from: appliedLayout)
                        pinned.layoutJump = nil
                        navigate(destination, width: width, height: height, force: true)
                        appliedLayout = next.layout
                    }
                }
                #endif
            }
        }
    }

    private func makeRuler(_ viewport: InfiniteScrollViewport, height: Double) -> some View {
        verticalRuler(viewport)
            .frame(width: rulerWidth, height: height, alignment: .topLeading)
            #if canImport(SwiftUI)
            .background(.background, ignoresSafeAreaEdges: [])
            #else
            .background(Color.background)
            #endif
            .clipped()
            .infiniteDocumentDirection(direction)
    }


    private func length(for axis: Axis.Set, room: Double) -> Double {
        let horizontal = axis == .horizontal
        let bounds = horizontal ? columnBounds : rowBounds
        let extent = horizontal ? tileWidth : tileHeight
        return axes.contains(axis) ? max(room, Double(bounds?.count ?? runway) * extent) : room
    }

    private func makeViewport(width: Double, height: Double, startingAt position: InfiniteScrollPosition? = nil) -> InfiniteScrollViewport {
        func range(_ index: Int64, stride: Double, room: Double, bounds: Range<Int64>?, axis: Axis.Set) -> Range<Int64> {
            guard axes.contains(axis) else { return 0..<1 }
            #if os(Windows)
            let before: Int64 = 2
            let after: Int64 = 4
            #else
            let before: Int64 = 1
            let after: Int64 = 2
            #endif
            let start = max(bounds?.lowerBound ?? Int64.min, index <= Int64.min + before ? Int64.min : index - before)
            let count = Int64((max(0, room) / stride).rounded(.up)) + after
            let (end, overflow) = index.addingReportingOverflow(count)
            return start..<max(start, min(bounds?.upperBound ?? Int64.max, overflow ? Int64.max : end))
        }
        let first = position?.tile ?? tile
        let last = position.flatMap { axes.contains(.horizontal) ? lastColumn(at: $0, width: width) : nil }
            ?? lastVisibleColumn ?? first.x.index
        return InfiniteScrollViewport(columns: range(first.x.index, stride: tileWidth, room: width, bounds: columnBounds, axis: .horizontal),
                                      rows: range(first.y.index, stride: tileHeight, room: height, bounds: rowBounds, axis: .vertical),
                                      firstVisibleColumn: first.x.index, lastVisibleColumn: last,
                                      firstVisibleRow: first.y.index, width: width, height: height)
    }

    private func lastColumn(at position: InfiniteScrollPosition, width: Double) -> Int64 {
        // A half-open viewport ends before the next column on an exact boundary.
        // Match snapping's half-point tolerance for rounded clip coordinates.
        let tolerance = snap.contains(.horizontal) ? 0.5 : 0
        let end = position.x.advanced(by: max(0, width - tolerance), extent: tileWidth)
        let last = end.offset == 0 && end.index > position.x.index ? end.index - 1 : end.index
        return columnBounds?.last.map { min(last, $0) } ?? last
    }

    @discardableResult
    private func updateVisibleTiles(_ position: InfiniteScrollPosition, width: Double) -> Bool {
        let nextTile = position.tile
        let tileChanged = tile != nextTile
        if tileChanged { tile = nextTile }
        guard axes.contains(.horizontal) else { return tileChanged }
        let last = lastColumn(at: position, width: width)
        let lastChanged = lastVisibleColumn != last
        if lastChanged { lastVisibleColumn = last }
        return tileChanged || lastChanged
    }

    private func logicalPoint(_ physical: CGPoint, width: Double, height: Double) -> InfiniteScrollPosition {
        let maxX = max(0, length(for: .horizontal, room: width) - width)
        let x = direction == .rightToLeft ? maxX - physical.x : physical.x
        let maxY = max(0, length(for: .vertical, room: height) - height)
        // AppKit quantizes clip origins to display pixels. Avoid interpreting
        // a settled boundary rounded just downward as the preceding tile.
        func offset(_ value: Double, extent: Double, limit: Double, axis: Axis.Set) -> Double {
            let aligned = (value / extent).rounded() * extent
            let coordinate = snap.contains(axis) && abs(aligned - value) <= 0.5 ? aligned : value
            return min(limit, max(0, coordinate))
        }
        return InfiniteScrollPosition(
            x: base.x.advanced(by: offset(x, extent: tileWidth, limit: maxX, axis: .horizontal), extent: tileWidth),
            y: base.y.advanced(by: offset(physical.y, extent: tileHeight, limit: maxY, axis: .vertical), extent: tileHeight))
    }

    private func observe(_ actual: CGPoint, width: Double, height: Double) {
        var point = actual
        var finishedRebase = false
        if let requested {
            let expected = requested.point
            let tolerance: Double = requested.recentering ? 32 : 1
            guard abs(actual.x - expected.x) < tolerance, abs(actual.y - expected.y) < tolerance else { return }
            self.requested = nil
            presented = true
            finishedRebase = requested.recentering
            if !requested.recentering { point = expected }
        }
        let position = logicalPoint(point, width: width, height: height)
        pinned.logical = position
        #if os(Linux)
        if headerHeight > 0 || rulerWidth > 0 {
            let maxX = length(for: .horizontal, room: width) - width
            pinned.x = direction == .rightToLeft ? maxX - actual.x : actual.x
        }
        #endif
        let changed = updateVisibleTiles(position, width: width)
        let xCarrierTile = position.x.index - base.x.index
        let yCarrierTile = position.y.index - base.y.index
        let nearX = axes.contains(.horizontal) && columnBounds == nil && !(96..<Int64(runway - 96)).contains(xCarrierTile)
        let nearY = axes.contains(.vertical) && rowBounds == nil && !(96..<Int64(runway - 96)).contains(yCarrierTile)
        if nearX || nearY { navigate(position, width: width, height: height, recentering: true) }
        // Publish the consumed logical geometry, never an intermediate
        // viewport while the native clip is still moving to its new origin.
        if requested == nil && (changed || finishedRebase) {
            onVisibleRange(makeViewport(width: width, height: height))
        }
    }

    private func resizeDestination(from previous: Layout?) -> InfiniteScrollPosition {
        let position = pinned.logical
        guard let previous else { return position }
        // A tile keeps its index and fractional position when its stride changes.
        return InfiniteScrollPosition(
            x: .init(index: position.x.index, offset: position.x.offset / previous.tileWidth * tileWidth),
            y: .init(index: position.y.index, offset: position.y.offset / previous.tileHeight * tileHeight))
    }

    private func clampedPosition(_ destination: InfiniteScrollPosition, width: Double, height: Double) -> InfiniteScrollPosition {
        let x = axes.contains(.horizontal) ? destination.x.advanced(by: 0, extent: tileWidth).clamped(to: columnBounds, extent: tileWidth, viewport: width) : .init()
        let y = axes.contains(.vertical) ? destination.y.advanced(by: 0, extent: tileHeight).clamped(to: rowBounds, extent: tileHeight, viewport: height) : .init()
        return InfiniteScrollPosition(x: x, y: y)
    }

    private func carrierBase(for position: InfiniteScrollPosition) -> InfiniteScrollPosition {
        InfiniteScrollPosition(
            x: .init(index: axes.contains(.horizontal) ? columnBounds?.lowerBound ?? max(Int64.min + Int64(runway / 2), position.x.index) - Int64(runway / 2) : 0),
            y: .init(index: axes.contains(.vertical) ? rowBounds?.lowerBound ?? max(Int64.min + Int64(runway / 2), position.y.index) - Int64(runway / 2) : 0))
    }

    private func physicalPoint(of position: InfiniteScrollPosition, base: InfiniteScrollPosition, width: Double) -> CGPoint {
        let x = Double(position.x.index - base.x.index) * tileWidth + position.x.offset
        let y = Double(position.y.index - base.y.index) * tileHeight + position.y.offset
        let maxX = max(0, length(for: .horizontal, room: width) - width)
        return CGPoint(x: direction == .rightToLeft ? maxX - x : x, y: y)
    }

    private func navigate(_ destination: InfiniteScrollPosition, width: Double, height: Double, recentering: Bool = false, force: Bool = false) {
        guard width > 0, height > 0 else { return }
        let position = clampedPosition(destination, width: width, height: height)
        let newBase = carrierBase(for: position)
        let point = physicalPoint(of: position, base: newBase, width: width)
        pinned.logical = position
        initialized = true
        withAnimation(nil) {
            #if os(macOS)
            let previousBase = base
            #endif
            if base != newBase { base = newBase }
            updateVisibleTiles(position, width: width)
            let measured = pinned.measuredOrigin
            #if os(macOS)
            if recentering, let measured {
                // Translate only the document origin. Deriving the delta from
                // the snapped logical point would also move the real residual
                // and could perturb the leading date or the bounded other axis.
                let dx = Double(previousBase.x.index - newBase.x.index) * tileWidth
                    * (direction == .rightToLeft ? -1 : 1)
                let dy = Double(previousBase.y.index - newBase.y.index) * tileHeight
                guard dx != 0 || dy != 0 else { return }
                requested = Request(point: CGPoint(x: measured.x + dx, y: measured.y + dy), recentering: true, resizing: false)
                clipAdjustment = InfiniteClipAdjustment(dx: dx, dy: dy)
                return
            }
            #endif
            let alreadyThere = measured.map { abs($0.x - point.x) < 0.5 && abs($0.y - point.y) < 0.5 } ?? false
            if alreadyThere {
                requested = nil
                presented = true
            } else {
                requested = Request(point: point, recentering: recentering, resizing: force)
                #if os(macOS)
                clipAdjustment = nil
                #endif
                if force { native = ScrollPosition() }
                native.scrollTo(point: point)
            }
            #if os(Linux)
            if headerHeight > 0 || rulerWidth > 0 {
                let physicalX = alreadyThere ? measured?.x ?? point.x : point.x
                let maxX = max(0, length(for: .horizontal, room: width) - width)
                pinned.x = direction == .rightToLeft ? maxX - physicalX : physicalX
            }
            #endif
        }
        // Explicit jumps may replace the caller's anchor while keeping the
        // same logical viewport (for example a calendar's Today button).
        if !recentering { onVisibleRange(makeViewport(width: width, height: height)) }
    }
}

extension InfiniteScrollView where Header == EmptyView, Ruler == EmptyView {
    public init(
        axes: Axis.Set, tileWidth: Double, tileHeight: Double,
        position: Binding<InfiniteScrollPosition>, resetID: Int = 0, snap: Axis.Set = [],
        columnBounds: Range<Int64>? = nil, rowBounds: Range<Int64>? = nil,
        onVisibleRange: @escaping (InfiniteScrollViewport) -> Void = { _ in },
        onSettled: @escaping (InfiniteScrollPosition) -> Void = { _ in },
        @ViewBuilder content: @escaping (InfiniteScrollViewport) -> Content
    ) {
        self.init(axes: axes, tileWidth: tileWidth, tileHeight: tileHeight, position: position,
                  resetID: resetID, snap: snap, columnBounds: columnBounds, rowBounds: rowBounds,
                  headerHeight: 0, rulerWidth: 0,
                  onVisibleRange: onVisibleRange, onSettled: onSettled,
                  horizontalHeader: { _ in EmptyView() }, verticalRuler: { _ in EmptyView() }, content: content)
    }
}

private extension View {
    func infiniteDocumentDirection(_ direction: LayoutDirection) -> some View {
        #if canImport(SwiftUI)
        environment(\.layoutDirection, direction)
        #else
        layoutDirection(direction)
        #endif
    }
}

// ScrollPosition coordinates start at the unobscured leading/top edge,
// whereas scroll geometry describes the clip (including native bars/margins).
private func infiniteContentOrigin(_ geometry: ScrollGeometry) -> CGPoint {
    #if canImport(SwiftUI)
    let leading = geometry.contentInsets.leading
    #else
    let leading = geometry.contentInsets.left
    #endif
    return CGPoint(x: geometry.contentOffset.x + leading,
                   y: geometry.contentOffset.y + geometry.contentInsets.top)
}

@Observable private final class InfinitePinnedOffset {
    #if os(macOS)
    @ObservationIgnored let nativeHeader = InfiniteClipHeaderPin()
    #elseif os(Windows)
    @ObservationIgnored let chromeID = UUID().uuidString
    #else
    var x = 0.0
    #endif
    @ObservationIgnored var logical = InfiniteScrollPosition()
    #if os(macOS)
    @ObservationIgnored var measuredOrigin: CGPoint?
    #else
    // Observed by the body only while handing off a resized layout.
    var measuredOrigin: CGPoint?
    #endif
    @ObservationIgnored var layoutJump: InfiniteScrollPosition?
}

#if !os(macOS)
private func originDifference(_ measured: CGPoint?, _ target: CGPoint?) -> CGPoint {
    guard let measured, let target else { return .zero }
    return CGPoint(x: measured.x - target.x, y: measured.y - target.y)
}
#endif

#if os(Linux)
private struct InfinitePinnedHeader<Built: View>: View {
    let built: Built
    let position: InfinitePinnedOffset
    let x: Double
    let width: Double
    let height: Double
    let extent: Double
    let rtl: Bool
    let measuredX: Double?
    let shiftX: Double

    var body: some View {
        let normal = (x - position.x) * (rtl ? -1 : 1)
        let resizing = (rtl ? width - extent - x : x) + shiftX - (measuredX ?? 0)
        built.frame(width: extent, height: height, alignment: .topLeading)
            .offset(x: measuredX == nil ? normal : resizing)
            .frame(width: width, height: height, alignment: .topLeading)
            .clipped()
    }
}

private struct InfiniteDocumentRuler<Built: View>: View {
    let built: Built
    let position: InfinitePinnedOffset
    let y: Double
    let rtl: Bool
    let carrierWidth: Double
    let measuredX: Double?
    let visibleWidth: Double

    var body: some View {
        // Like the native bridge, cancel X only inside the same document.
        let x = measuredX.map { $0 + (rtl ? visibleWidth : 0) }
            ?? (rtl ? carrierWidth - position.x : position.x)
        built.offset(x: x, y: y)
    }
}
#endif

#if os(macOS)
/// Positions the top bar's recycled dates from the document's native clip,
/// without rebuilding SwiftUI on each horizontal or vertical scroll tick.
private final class InfiniteClipHeaderPin {
    private weak var slot: InfiniteClipHeaderSlot?
    private var x = 0.0
    private var visible = false

    @MainActor func attach(_ slot: InfiniteClipHeaderSlot) {
        self.slot = slot
        slot.align(x: x, visible: visible)
    }

    @MainActor func align(x: Double, visible: Bool) {
        guard self.x != x || self.visible != visible else { return }
        self.x = x
        self.visible = visible
        slot?.align(x: x, visible: visible)
    }
}

private final class InfiniteClipHeaderSlot: NSView {
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    var extent = 0.0
    private var x = 0.0

    func align(x: Double, visible: Bool) {
        self.x = x
        host.isHidden = !visible
        layoutHost()
    }

    override func layout() {
        super.layout()
        layoutHost()
    }

    private func layoutHost() {
        let frame = CGRect(x: x, y: 0, width: extent, height: bounds.height)
        guard host.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.frame = frame
        CATransaction.commit()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        host.sizingOptions = []
        addSubview(host)
    }
    required init?(coder: NSCoder) { nil }
}

private struct InfiniteClipHeader<Built: View>: NSViewRepresentable {
    @Environment(\.self) private var environment
    let built: Built
    let pin: InfiniteClipHeaderPin
    let extent: Double

    func makeNSView(context: Context) -> InfiniteClipHeaderSlot { InfiniteClipHeaderSlot() }

    func updateNSView(_ slot: InfiniteClipHeaderSlot, context: Context) {
        slot.host.rootView = AnyView(built.environment(\.self, environment))
        slot.extent = extent
        pin.attach(slot)
    }
}

private struct InfiniteClipAdjustment: Equatable {
    let id = UUID()
    let dx: Double
    let dy: Double
}

/// Inside the existing SwiftUI scroll document, update the visible stack's frame
/// and clip bias in one Core Animation transaction. No input is intercepted.
private struct InfiniteClipDocument<Built: View>: NSViewRepresentable {
    @Environment(\.self) private var environment
    let built: Built
    let frame: CGRect
    let ruler: AnyView?
    let rulerWidth: Double
    let rtl: Bool
    let header: InfiniteClipHeaderPin?
    let adjustment: InfiniteClipAdjustment?
    let resizeOrigin: CGPoint?
    let visible: Bool

    func makeNSView(context: Context) -> Document { Document() }

    func updateNSView(_ view: Document, context: Context) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        view.host.rootView = AnyView(built.environment(\.self, environment))
        view.gridFrame = frame
        view.resizeOrigin = resizeOrigin
        view.host.isHidden = !visible
        view.header = header
        view.updateRuler(ruler.map { AnyView($0.environment(\.self, environment)) },
                         width: rulerWidth, rtl: rtl, visible: visible)
        if let adjustment, view.applied != adjustment.id,
           let scroll = view.enclosingScrollView, let document = scroll.documentView {
            let clip = scroll.contentView
            let old = clip.bounds
            let origin = CGPoint(x: old.origin.x + adjustment.dx,
                                 y: old.origin.y + (document.isFlipped ? adjustment.dy : -adjustment.dy))
            let next = clip.constrainBoundsRect(CGRect(origin: origin, size: old.size))
            view.applied = adjustment.id
            clip.setBoundsOrigin(next.origin)
            scroll.reflectScrolledClipView(clip)
        }
    }

    final class Document: NSView {
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        var applied: UUID?
        var header: InfiniteClipHeaderPin?
        var gridFrame = CGRect.zero
        var resizeOrigin: CGPoint?
        private var ruler: NSHostingView<AnyView>?
        private var rulerWidth = 0.0
        private var rtl = false
        private weak var clip: NSClipView?

        func updateRuler(_ root: AnyView?, width: Double, rtl: Bool, visible: Bool) {
            self.rulerWidth = width
            self.rtl = rtl
            if let root {
                if let ruler {
                    ruler.rootView = root
                } else {
                    let ruler = NSHostingView(rootView: root)
                    ruler.sizingOptions = []
                    ruler.safeAreaRegions = []
                    addSubview(ruler, positioned: .above, relativeTo: host)
                    self.ruler = ruler
                }
                ruler?.isHidden = !visible
            } else {
                ruler?.removeFromSuperview()
                ruler = nil
            }
            trackClip()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            trackClip()
        }

        override func layout() {
            super.layout()
            trackClip()
        }

        private func trackClip() {
            let next = (ruler != nil || header != nil || resizeOrigin != nil) && window != nil ? enclosingScrollView?.contentView : nil
            if clip !== next {
                let center = NotificationCenter.default
                if let clip { center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip) }
                clip = next
                if let next {
                    next.postsBoundsChangedNotifications = true
                    center.addObserver(self, selector: #selector(clipDidScroll), name: NSView.boundsDidChangeNotification, object: next)
                }
            }
            alignPinnedViews()
        }

        @objc private func clipDidScroll() { alignPinnedViews() }

        private func alignPinnedViews() {
            guard let clip else {
                if host.frame != gridFrame { host.frame = gridFrame }
                return
            }
            let visible = convert(clip.bounds, from: clip)
            let frame: CGRect
            if let resizeOrigin, let scroll = enclosingScrollView {
                let insets = scroll.contentInsets
                frame = gridFrame.offsetBy(dx: visible.minX + insets.left - resizeOrigin.x,
                                           dy: visible.minY + insets.top - resizeOrigin.y)
            } else {
                frame = gridFrame
            }
            // The shims share the document's exact clip transform; only
            // cancel horizontal motion for the ruler and top bar.
            let rulerFrame = CGRect(x: rtl ? visible.maxX - rulerWidth : visible.minX,
                                    y: frame.minY, width: rulerWidth, height: frame.height)
            if host.frame != frame || (ruler.map { $0.frame != rulerFrame } ?? false) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if host.frame != frame { host.frame = frame }
                if let ruler, ruler.frame != rulerFrame { ruler.frame = rulerFrame }
                CATransaction.commit()
            }
            // Convert to the adjoining bar's grid-only coordinate space.
            header?.align(x: frame.minX - visible.minX - (rtl ? 0 : rulerWidth),
                          visible: !host.isHidden)
        }
        override var isFlipped: Bool { true }
        override init(frame: CGRect) {
            super.init(frame: frame)
            host.sizingOptions = []
            // The outer ScrollView already accounts for the window's safe area.
            // Grid and ruler are positioned in document coordinates, not inset again.
            host.safeAreaRegions = []
            addSubview(host)
        }
        required init?(coder: NSCoder) { nil }
    }
}
#endif

private extension View {
    @ViewBuilder func infiniteTopChrome<Bar: View>(when enabled: Bool, @ViewBuilder content: () -> Bar) -> some View {
        if enabled { safeAreaChrome(edge: .top, spacing: 0, content: content) }
        else { self }
    }
}

#if canImport(SwiftUI)
/// The framework chooses the target and runs the motion; only align its proposed destination.
private struct InfiniteNativeAlignment: ScrollTargetBehavior {
    let x: Double?
    let y: Double?
    let rtl: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        // Resize and programmatic positioning also call this behavior: their
        // original and proposed targets coincide, with no velocity. They are
        // exact positions, not a gesture's projected destination.
        if let x, context.velocity.dx != 0 || target.rect.minX != context.originalTarget.rect.minX {
            let maxX = max(0, context.contentSize.width - context.containerSize.width)
            let projected = rtl ? maxX - target.rect.minX : target.rect.minX
            let aligned = (projected / x).rounded() * x
            target.rect.origin.x = max(0, min(maxX, rtl ? maxX - aligned : aligned))
        }
        if let y, context.velocity.dy != 0 || target.rect.minY != context.originalTarget.rect.minY {
            let maxY = max(0, context.contentSize.height - context.containerSize.height)
            target.rect.origin.y = min(maxY, max(0, (target.rect.minY / y).rounded() * y))
        }
    }
}
#endif

#endif
