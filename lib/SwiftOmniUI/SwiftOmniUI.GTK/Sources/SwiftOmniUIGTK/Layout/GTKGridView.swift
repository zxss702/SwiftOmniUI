//
//  GTKGridView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/3.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A Grid: the core's grid arithmetic over a panel.
@MainActor
final class GTKGridView: GTKTravellingLayout {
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

    /// The room between two rows, and between two columns.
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

    /// The room inside the grid's own edge.
    var padding = EdgeInsets(0) {
        didSet { if padding != oldValue { invalidateMeasurements() } }
    }

    /// Draws the shade a placed layout lays over its card - the grid's second child - `opacity` opaque.
    /// Design: docs/design/platforms/gtk/drawing.md#a-placed-child
    func setShadeOpacity(_ opacity: Double) {
        guard items.count > 1 else { return }
        items[1].view.setOpacity(min(max(opacity, 0), 1))
    }

    override func contentSize(width: Double?) -> LayoutSize {
        gridSize(width: width, height: nil)
    }

    override func contentSize(width: Double?, offeredHeight: Double) -> LayoutSize? {
        guard items.count == 1, items[0].values.isFrameContent else { return nil }
        return gridSize(width: width, height: offeredHeight)
    }

    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        let bounds = Rect(0, 0, size.width, size.height)
        let places = GridArithmetic.places(
            of: items, rows: implicitRows, columns: implicitColumns,
            rowSpacing: rowSpacing, columnSpacing: columnSpacing, padding: padding, in: bounds,
            direction: direction, flow: flowColumns)
        for (item, place) in zip(items, places) {
            guard let place, item.isShown, !item.departing else { continue }
            if let explicit = item.values.verticalGuide, explicit.slot == 4 { return place.y + explicit.offset }
            if let baseline = item.view.firstTextBaseline(in: LayoutSize(width: place.width, height: place.height)) {
                return place.y + baseline
            }
        }
        return nil
    }

    private func gridSize(width: Double?, height: Double?) -> LayoutSize {
        if sourceElement?.isGeometryReader == true { return GeometryReaderArithmetic.size(width: width) }
        let barPadding = sourceElement?.safeAreaPadding != nil && sourceElement?.safeBarSizingAxes != .neither
            ? sourceElement?.safeAreaPadding ?? EdgeInsets(0) : EdgeInsets(0)
        return GridArithmetic.size(
            of: items, rows: implicitRows, columns: implicitColumns,
            rowSpacing: rowSpacing, columnSpacing: columnSpacing, padding: padding + barPadding, width: width, height: height,
            flow: flowColumns)
    }

    override func arrange(in bounds: Rect) {
        beginArrangement(in: bounds)
        let context = layoutSafeArea(in: bounds)
        if let element = sourceElement, element.isSafeAreaBoundary, let item = items.first(where: { !$0.departing }) {
            let next = context.padding(SafeAreaArithmetic.physicalInsets(element.safeAreaPadding ?? EdgeInsets(0), direction: direction))
            let place = SafeAreaArithmetic.base(of: item, boundary: item.element?.preservesSafeAreaProposal == true,
                                               ignores: item.element?.ignoresSafeArea,
                                               in: next, direction: direction)
            self.place(item, at: place)
            return
        }
        if let element = sourceElement, element.isGeometryReader {
            let readerBounds = geometryReaderDestinationBounds(for: element, in: bounds)
            let readerContext = readerBounds == bounds ? context : layoutSafeArea(in: readerBounds)
            let places = GeometryReaderArithmetic.places(of: items, in: readerBounds, direction: direction, safeArea: readerContext) {
                $0.element?.preservesSafeAreaProposal == true
            }
            for (item, place) in zip(items, places) {
                if let place { self.place(item, at: place) }
            }
            return
        }
        let places = GridArithmetic.places(
            of: items, rows: implicitRows, columns: implicitColumns,
            rowSpacing: rowSpacing, columnSpacing: columnSpacing, padding: padding, in: bounds,
            direction: direction, flow: flowColumns)
        for (item, place) in zip(items, places) {
            if let place { self.place(item, at: place) }
        }
    }
    private func geometryReaderDestinationBounds(for element: MountedElement, in bounds: Rect) -> Rect {
        guard items.contains(where: { !$0.departing && $0.element?.transition != nil }) else { return bounds }
        var current: GTKLayoutView? = self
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

    override func context(for child: GTKView, at place: Rect) -> SafeAreaContext {
        let context = layoutSafeArea(in: contextBounds)
            .padding(SafeAreaArithmetic.physicalInsets(sourceElement?.safeAreaPadding ?? EdgeInsets(0), direction: direction))
        return context.child(in: place, preservingOutsets: child.sourceElement?.observesSafeArea == true)
    }

}
