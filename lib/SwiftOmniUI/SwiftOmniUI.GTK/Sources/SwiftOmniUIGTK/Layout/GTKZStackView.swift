//
//  GTKZStackView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A ZStack: its children one over another, each in its area, or where an engine's placement run puts it.
/// Design: docs/design/platforms/gtk/drawing.md#a-placed-child
@MainActor
class GTKZStackView: GTKTravellingLayout {
    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        let places = ZStackArithmetic.places(of: items, in: Rect(0, 0, size.width, size.height),
                                            padding: padding, direction: direction)
        return zip(items, places).compactMap { item, place -> Double? in
            guard let place, item.isShown, !item.departing else { return nil }
            let baseline = item.values.verticalGuide.flatMap { $0.slot == 4 ? $0.offset : nil }
                ?? item.view.firstTextBaseline(in: LayoutSize(width: place.width, height: place.height))
            return baseline.map { place.y + $0 }
        }.min()
    }

    /// Computed during arrangement; shared by placement and child reports.
    private var insetContext: SafeAreaContext?
    private weak var insetBase: GTKView?

    /// The room inside the ZStack's own edge.
    var padding = EdgeInsets(0) {
        didSet { if padding != oldValue { invalidateMeasurements() } }
    }

    /// The children in their order: GTK draws a panel's children in that order and a click reaches the last first.
    override func heldViews() -> [GTKView] {
        items.map(\.view)
    }

    override func contentSize(width: Double?) -> LayoutSize {
        let current = items.filter { !$0.departing }
        if let edge = sourceElement?.safeAreaInsetEdge, current.count == 2 {
            return SafeAreaArithmetic.size(base: current[0], bar: current[1], edge: edge,
                                           spacing: sourceElement?.number(.spacing) ?? 0, width: width)
        }
        return ZStackArithmetic.size(of: items, padding: padding, width: width)
    }

    override func arrange(in bounds: Rect) {
        beginArrangement(in: bounds)
        for item in items where item.view.nativeSafeBarOwner == nil { item.view.setPlacedDrawing(nil, opacity: 1) }
        insetContext = nil
        insetBase = nil
        let current = items.filter { !$0.departing }
        if let edge = sourceElement?.safeAreaInsetEdge, current.count == 2 {
            let context = layoutSafeArea(in: bounds)
            let physicalEdge = SafeAreaArithmetic.physicalEdge(edge, direction: direction)
            let bar = current[1]
            let barPlace = bar.isShown
                ? SafeAreaArithmetic.bar(of: bar, edge: physicalEdge, in: context, direction: direction) : Rect(0, 0, 0, 0)
            let extent = edge == .top || edge == .bottom
                ? barPlace.height + bar.values.margin.top + bar.values.margin.bottom
                : barPlace.width + bar.values.margin.left + bar.values.margin.right
            let next = bar.isShown
                ? context.inset(edge: physicalEdge, extent: extent, spacing: sourceElement?.number(.spacing) ?? 0) : context
            insetContext = next
            let base = current[0]
            insetBase = base.view
            base.view.placementBottom = nil
            let basePlace = SafeAreaArithmetic.base(of: base, boundary: base.element?.preservesSafeAreaProposal == true,
                                                   ignores: base.element?.ignoresSafeArea,
                                                   in: next, direction: direction)
            self.place(base, at: basePlace)
            if bar.isShown {
                bar.view.placementBottom = nil
                if bar.view.nativeSafeBarOwner != nil {
                    bar.view.recordSafeBarPlace(barPlace, context: SafeAreaContext(bounds: Rect(0, 0, barPlace.width, barPlace.height)))
                } else {
                    if edge == .bottom {
                        let safe = layoutSafeArea(in: allocatedBounds).safe
                        bar.view.placementBottom = safe.y + safe.height - bar.values.margin.bottom
                    }
                    self.place(bar, at: barPlace)
                }
            }
            return
        }
        let room = Rect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        let decorationRoom: Rect? =
            abs(bounds.width - allocatedBounds.width) > 0.5 || abs(bounds.height - allocatedBounds.height) > 0.5
            ? allocatedBounds : nil
        let places = ZStackArithmetic.places(
            of: items, in: room, decorationRoom: decorationRoom, padding: padding, direction: direction)
        for (item, place) in zip(items, places) {
            item.view.placementBottom = nil
            if let place { self.place(item, at: place) }
        }
    }

    override func context(for child: GTKView, at place: Rect) -> SafeAreaContext {
        if sourceElement?.safeAreaInsetEdge != nil {
            if insetBase === child, let insetContext {
                return insetContext.resizedLayout(to: contextBounds).child(
                    in: place, preservingOutsets: child.sourceElement?.observesSafeArea == true)
            }
            // The inset's content receives the incoming edge proposal, not its
            // own contribution, so GeometryReader inside a bar cannot loop.
            return SafeAreaContext(bounds: Rect(0, 0, place.width, place.height))
        }
        return super.context(for: child, at: place)
    }

}
