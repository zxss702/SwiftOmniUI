//
//  WinUIGridView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A Grid: the core's grid arithmetic over the relay's panel.
@MainActor
final class WinUIGridView: WinUITravellingLayout {
    var contentSizedTracks = false {
        didSet { if contentSizedTracks != oldValue { invalidateMeasurements() } }
    }
    private var implicitRows: [GridLength] {
        guard contentSizedTracks, rows.isEmpty else { return rows }
        let count = max(1, items.map { $0.values.row + $0.values.rowSpan }.max() ?? 1)
        return Array(repeating: .auto, count: count)
    }
    private var implicitColumns: [GridLength] {
        guard contentSizedTracks, columns.isEmpty else { return columns }
        let count = max(1, items.map { $0.values.column + $0.values.columnSpan }.max() ?? 1)
        return Array(repeating: .auto, count: count)
    }

    var rows: [GridLength] = [] {
        didSet { if rows != oldValue { invalidateMeasurements() } }
    }

    var columns: [GridLength] = [] {
        didSet { if columns != oldValue { invalidateMeasurements() } }
    }

    /// The room between two rows, and between two columns, in DIPs.
    var rowSpacing = 0.0 {
        didSet { if rowSpacing != oldValue { invalidateMeasurements() } }
    }

    var columnSpacing = 0.0 {
        didSet { if columnSpacing != oldValue { invalidateMeasurements() } }
    }

    /// A `LazyVGrid`'s columns: a flow fills them row first, an adaptive one
    /// as many times as the room fits.
    var flowColumns: [GridItem] = [] {
        didSet { if flowColumns != oldValue { invalidateMeasurements() } }
    }

    /// The room inside the grid's own edge, in DIPs.
    var padding = EdgeInsets(0) {
        didSet { if padding != oldValue { invalidateMeasurements() } }
    }

    override var canRecycle: Bool {
        canRecycleFlattenedLayout && places.layoutMotion == nil
    }

    override func prepareForRecycle() {
        contentSizedTracks = false
        rows = []
        columns = []
        rowSpacing = 0
        columnSpacing = 0
        flowColumns = []
        padding = EdgeInsets(0)
        onConsumeTransition = nil
        super.prepareForRecycle()
    }

    /// Draws the shade a placed layout lays over its card - the grid's second child - `opacity` opaque.
    /// Design: docs/design/platforms/winui/drawing.md#a-placed-child
    func setShadeOpacity(_ opacity: Double) {
        guard items.count > 1 else { return }
        items[1].view.setOpacity(opacity)
    }

    override func contentSize(width: Double?) -> LayoutSize {
        contentSize(proposal: ProposedViewSize(width: width))
    }

    override var contentSizeDependsOnHeight: Bool {
        items.count == 1 && items[0].values.isFrameContent
    }

    override var keepsDestinationWidth: Bool { contentSizeDependsOnHeight }

    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        let places = Self.querySize { childPlaces(in: Rect(0, 0, size.width, size.height)) }
        for (item, place) in zip(items, places) {
            guard let place, item.isShown, !item.departing else { continue }
            if let explicit = item.values.verticalGuide, explicit.slot == 4 { return place.y + explicit.offset }
            if let baseline = item.view.firstTextBaseline(in: LayoutSize(width: place.width, height: place.height)) {
                return place.y + baseline
            }
        }
        return nil
    }

    override func contentSize(proposal: ProposedViewSize) -> LayoutSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil }
        return Self.querySize { queriedSize(width: width, height: height) }
    }

    override var hasNativeProposals: Bool { true }
    override var retainsArithmeticOnNativeMeasure: Bool { true }
    override var usesSafeAreaForLayout: Bool {
        sourceElement?.isSafeAreaBoundary == true || sourceElement?.isGeometryReader == true
    }
    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let bounds = Rect(0, 0, width ?? size.width, size.height)
        let places = childPlaces(in: bounds)
        return zip(items, places).compactMap { item, place in
            place.map { NativeProposal(view: item.view, place: $0) }
        }
    }

    private func queriedSize(width: Double?, height: Double?) -> LayoutSize {
        if sourceElement?.isGeometryReader == true { return GeometryReaderArithmetic.size(width: width) }
        let barPadding = sourceElement?.safeAreaPadding != nil && sourceElement?.safeBarSizingAxes != .neither
            ? sourceElement?.safeAreaPadding ?? EdgeInsets(0) : EdgeInsets(0)
        return GridArithmetic.size(of: items, rows: implicitRows, columns: implicitColumns,
                                   rowSpacing: rowSpacing, columnSpacing: columnSpacing,
                                   padding: padding + barPadding, width: width, height: height, flow: flowColumns)
    }

    /// A static safe-area inset maps the owning frame's height onto a
    /// single unconstrained fill child. A child stating its own size, a
    /// safe-area bar, or a general grid still owns its own layout motion.
    private var presentedHeightChild: WinUILayoutItem? {
        guard let element = sourceElement, element.safeAreaPadding != nil,
              element.safeAreaInsetEdge == nil, element.ignoresSafeArea == nil,
              items.count == 1, let item = items.first, !item.departing, item.isShown,
              item.element?.ignoresSafeArea == nil,
              item.values.vertical == 3 || item.values.expandingAxes == .vertical || item.values.expandingAxes == .both,
              item.values.height == nil,
              item.values.minimumHeight == nil, item.values.maximumHeight == nil else { return nil }
        return item
    }

    override func canArrangeFlattenedDirectly(in bounds: Rect) -> Bool {
        !usesSafeAreaForLayout
    }

    override func arrangeFlattenedDirect(in bounds: Rect) {
        beginArrangement(in: bounds, dependentHeightOf: presentedHeightChild)
        if items.count == 1, let item = items.first {
            guard item.isShown else { return }
            let rawPlace: Rect
            if rows.isEmpty, columns.isEmpty, flowColumns.isEmpty,
               item.values.row == 0, item.values.column == 0,
               item.values.rowSpan == 1, item.values.columnSpan == 1 {
                rawPlace = Self.querySize {
                    SingleChildArithmetic.place(of: item, in: bounds, padding: padding, direction: direction)
                }
            } else {
                guard let first = Self.querySize({ childPlaces(in: bounds) }).first, let rect = first else { return }
                rawPlace = rect
            }
            var targetPlace = Self.nativeRect(rawPlace)
            if item.isFlatSlot {
                if WinUILayoutView.activeDisplayList != nil {
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    item.emitFlatSlot(at: targetPlace, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                }
                return
            }
            var immediate: AnimationLanes = []
            if followsBottomPlacement, item.matchedGeometry == nil,
               item.values.vertical != AxisAlignment.start.rawValue {
                let extraBottom = sourceElement?.safeAreaPadding?.bottom ?? 0
                let bottomInset = padding.bottom + extraBottom + item.values.margin.bottom
                let roomBottom = bounds.height - bottomInset
                if item.values.vertical == AxisAlignment.end.rawValue
                    || (targetPlace.y + targetPlace.height) >= roomBottom - 0.5 {
                    let top = padding.top + (sourceElement?.safeAreaPadding?.top ?? 0) + item.values.margin.top
                    let bottom = max(top, allocatedBounds.height - bottomInset)
                    item.view.placementBottom = bottom
                    targetPlace.y = bottom - targetPlace.height
                    immediate.insert(.y)
                } else {
                    item.view.placementBottom = nil
                }
            } else {
                item.view.placementBottom = nil
            }
            place(item, at: targetPlace, immediateLanes: immediate)
            return
        }
        let computed = Self.querySize { childPlaces(in: bounds) }
        for index in items.indices {
            guard let raw = computed[index] else { continue }
            let item = items[index]
            let target = Self.nativeRect(raw)
            if item.isFlatSlot {
                if WinUILayoutView.activeDisplayList != nil {
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    item.emitFlatSlot(at: target, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                }
                continue
            }
            place(item, at: target)
        }
    }

    override func arrange(in bounds: Rect) {
        beginArrangement(in: bounds, dependentHeightOf: presentedHeightChild)
        if items.count == 1, let item = items.first {
            for proposal in preparedLayoutPlan(in: bounds) where proposal.view === item.view {
                var targetPlace = proposal.place
                if item.isFlatSlot {
                    if WinUILayoutView.activeDisplayList != nil {
                        let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                        item.emitFlatSlot(at: targetPlace, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                    }
                    return
                }
                var immediate: AnimationLanes = []
                if followsBottomPlacement, item.matchedGeometry == nil,
                   item.values.vertical != AxisAlignment.start.rawValue {
                    let extraBottom = sourceElement?.safeAreaPadding?.bottom ?? 0
                    let bottomInset = padding.bottom + extraBottom + item.values.margin.bottom
                    let roomBottom = bounds.height - bottomInset
                    if item.values.vertical == AxisAlignment.end.rawValue
                        || (targetPlace.y + targetPlace.height) >= roomBottom - 0.5 {
                        let top = padding.top + (sourceElement?.safeAreaPadding?.top ?? 0) + item.values.margin.top
                        let bottom = max(top, allocatedBounds.height - bottomInset)
                        item.view.placementBottom = bottom
                        targetPlace.y = bottom - targetPlace.height
                        immediate.insert(.y)
                    } else {
                        item.view.placementBottom = nil
                    }
                } else {
                    item.view.placementBottom = nil
                }
                place(item, at: targetPlace, immediateLanes: immediate)
            }
            return
        }
        // The plan is an ordered subsequence of items, including when hidden
        // cells have no rectangle. Do not rebuild a hash table on each pass.
        var index = items.startIndex
        for proposal in preparedLayoutPlan(in: bounds) {
            guard let view = proposal.view else { continue }
            while index < items.endIndex, items[index].view !== view { index += 1 }
            guard index < items.endIndex else { break }
            let item = items[index]
            if item.isFlatSlot {
                if WinUILayoutView.activeDisplayList != nil {
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    item.emitFlatSlot(at: proposal.place, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                }
            } else {
                place(item, at: proposal.place)
            }
            index += 1
        }
    }

    /// Preparation and arrangement must select the same native child proposals,
    /// including children of a reader whose size is independent of its content.
    private func childPlaces(in bounds: Rect) -> [Rect?] {
        if let element = sourceElement {
            if element.isSafeAreaBoundary, let item = items.first(where: { !$0.departing }) {
                let context = layoutSafeArea(in: bounds)
                let next = context.padding(SafeAreaArithmetic.physicalInsets(element.safeAreaPadding ?? EdgeInsets(0), direction: direction))
                let place = SafeAreaArithmetic.base(of: item, boundary: item.element?.preservesSafeAreaProposal == true,
                                                   ignores: item.element?.ignoresSafeArea,
                                                   in: next, direction: direction)
                return items.map { $0.view === item.view ? place : nil }
            }
            if element.isGeometryReader {
                let readerBounds = geometryReaderDestinationBounds(for: element, in: bounds)
                let readerContext = layoutSafeArea(in: readerBounds)
                return GeometryReaderArithmetic.places(of: items, in: readerBounds, direction: direction, safeArea: readerContext) {
                    $0.element?.preservesSafeAreaProposal == true
                }
            }
        }
        return GridArithmetic.places(
            of: items, rows: implicitRows, columns: implicitColumns,
            rowSpacing: rowSpacing, columnSpacing: columnSpacing, padding: padding, in: bounds,
            direction: direction, flow: flowColumns)
    }

    /// When a `GeometryReader` (or its enclosing `.frame(...)` wrapper) is
    /// animating its size, lay out a transitioning child at the destination
    /// extent so its transition slides in at full size rather than being
    /// crushed through every intermediate width.
    private func geometryReaderDestinationBounds(for element: MountedElement, in bounds: Rect) -> Rect {
        guard items.contains(where: { !$0.departing && $0.element?.transition != nil }) else { return bounds }
        var current: WinUILayoutView? = self
        while let layout = current {
            if let room = layout.arrangementRoom {
                return Rect(x: bounds.x, y: bounds.y, width: room.width, height: room.height)
            }
            guard let parent = layout.placingLayout else { break }
            let contentChildren = parent.items.reduce(0) { count, item in
                count + (!item.departing && !item.values.isLayoutDecoration ? 1 : 0)
            }
            guard contentChildren == 1 else { break }
            current = parent
        }
        return element.transitionDestinationBounds(in: bounds)
    }

    override func context(for child: WinUIView, at place: Rect) -> SafeAreaContext {
        if let ctx = safeAreaContext,
           ctx.bounds == ctx.layout, ctx.container == ctx.layout, ctx.keyboard == ctx.layout,
           place.width > 0, place.height > 0,
           sourceElement?.safeAreaPadding == nil {
            return SafeAreaContext(bounds: Rect(0, 0, place.width, place.height), consumed: ctx.consumed)
        }
        let context = layoutSafeArea(in: contextBounds)
            .padding(SafeAreaArithmetic.physicalInsets(sourceElement?.safeAreaPadding ?? EdgeInsets(0), direction: direction))
        return context.child(in: place, preservingOutsets: child.carriesSafeAreaOutsets)
    }

}
