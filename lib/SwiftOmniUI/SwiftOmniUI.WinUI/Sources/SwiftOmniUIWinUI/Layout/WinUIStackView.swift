//
//  WinUIStackView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A VStack or an HStack: the core's stack arithmetic over the relay's panel.
@MainActor
final class WinUIStackView: WinUITravellingLayout {
    /// The axis the stack runs along.
    let axis: StackArithmetic.Axis

    /// The room between two children, in DIPs.
    var spacing: Double? {
        didSet { if spacing != oldValue { invalidateMeasurements() } }
    }

    /// The room inside the stack's own edge, in DIPs.
    var padding = EdgeInsets(0) {
        didSet { if padding != oldValue { invalidateMeasurements() } }
    }

    init(axis: StackArithmetic.Axis, flattened: Bool = false) {
        self.axis = axis
        super.init(flattened: flattened)
    }

    override var canRecycle: Bool {
        canRecycleFlattenedLayout && places.layoutMotion == nil
    }

    override func prepareForRecycle() {
        spacing = nil
        padding = EdgeInsets(0)
        onConsumeTransition = nil
        super.prepareForRecycle()
    }

    @discardableResult
    override func setItems(_ items: [WinUILayoutItem]) -> Bool {
        // A stack inside a lazy row can insert several children in one patch.
        // Install their blur hosts before Arrange, while reparenting is legal.
        if !self.items.isEmpty, places.willAnimate(arrivalMotion: arrivalMotion) {
            for item in items where !item.isFlatSlot && !item.departing {
                guard item.element?.transition?.insertion.blur != nil,
                      places.layoutMotion?.hasSeat(for: item.mount) == false else { continue }
                item.view.prepareBlur(forLazyRow: true)
            }
        }
        return super.setItems(items)
    }

    override func heldViews() -> [WinUIView] {
        let views = super.heldViews()
        guard !attachedChildren.isEmpty, items.contains(where: \.departing) else { return views }
        let departing = Set(items.lazy.filter(\.departing).map { $0.view.number })
        var unplacedDepartures = departing
        var current = views.lazy.filter { !departing.contains($0.number) }.makeIterator()
        var drawing: [WinUIView] = []
        drawing.reserveCapacity(views.count)
        // The host lists outgoing items after the active layout items. Keep
        // their previous native slots so removing one doesn't unload its label.
        for previous in attachedChildren {
            if unplacedDepartures.remove(previous.number) != nil {
                drawing.append(previous)
            } else if let next = current.next() {
                drawing.append(next)
            }
        }
        while let next = current.next() { drawing.append(next) }
        drawing.append(contentsOf: views.filter { unplacedDepartures.contains($0.number) })
        return drawing
    }

    override func contentSize(width: Double?) -> LayoutSize {
        contentSize(proposal: ProposedViewSize(width: width))
    }

    override var keepsDestinationWidth: Bool { true }

    /// A departing child leaves the stack's arithmetic at once, so the
    /// remaining children already take the destination size. Laying them out
    /// in the still-tall presented height would centre that leftover room and
    /// shove every surviving row down until the height lands.
    override var shouldArrangeInDestinationRoom: Bool {
        arrangementRoom != nil || super.shouldArrangeInDestinationRoom
    }

    override var contentSizeDependsOnHeight: Bool {
        // Cross-axis fill (including a Spacer) consumes the finite
        // height StackArithmetic offers. That answer is not intrinsic.
        axis == .horizontal && items.contains {
            $0.isShown && !$0.departing && ($0.values.scalesToFit || $0.values.isFrameContent
                || ($0.values.height == nil && ($0.values.expandingAxes == .vertical || $0.values.expandingAxes == .both)))
        }
    }

    override func contentSize(proposal: ProposedViewSize) -> LayoutSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil }
        return Self.querySize {
            StackArithmetic.size(of: items, axis: axis, spacing: spacing, padding: padding, width: width, height: height)
        }
    }

    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        let places = Self.querySize {
            StackArithmetic.places(of: items, axis: axis, spacing: spacing, padding: padding,
                                   in: Rect(x: 0, y: 0, width: size.width, height: size.height), direction: direction)
        }
        for (item, place) in zip(items, places) {
            guard let place, item.isShown, !item.departing else { continue }
            if let explicit = item.values.verticalGuide, explicit.slot == 4 { return place.y + explicit.offset }
            if let baseline = item.view.firstTextBaseline(in: LayoutSize(width: place.width, height: place.height)) {
                return place.y + baseline
            }
        }
        return nil
    }

    override var hasNativeProposals: Bool { true }
    override var retainsArithmeticOnNativeMeasure: Bool { true }
    override var usesSafeAreaForLayout: Bool { false }

    override func prepareAllocation(in bounds: Rect) {
        // For an attached stack the native Arrange callback owns the child
        // plan. It receives the actual rectangle and prepares it before
        // placing children. Preparing here too visits the same children and
        // their measurement dependencies twice at each new animated width.
        // Layout-only views have no native Arrange callback.
        if isLayoutOnly { super.prepareAllocation(in: bounds) }
    }

    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let room = Rect(x: 0, y: 0, width: width ?? size.width, height: size.height)
        let places = StackArithmetic.places(of: items, axis: axis, spacing: spacing, padding: padding,
                                           in: room, direction: direction)
        return zip(items, places).compactMap { item, place in
            place.map { NativeProposal(view: item.view, place: $0) }
        }
    }

    override func canArrangeFlattenedDirectly(in bounds: Rect) -> Bool { true }

    override func arrangeFlattenedDirect(in bounds: Rect) {
        beginArrangement(in: bounds)
        let computed = Self.querySize {
            StackArithmetic.places(of: items, axis: axis, spacing: spacing, padding: padding,
                                   in: bounds, direction: direction)
        }
        for index in items.indices {
            guard let raw = computed[index] else { continue }
            let item = items[index]
            var place = Self.nativeRect(raw)
            if item.isFlatSlot {
                if WinUILayoutView.activeDisplayList != nil {
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    item.emitFlatSlot(at: place, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                }
                continue
            }
            var immediate: AnimationLanes = []
            if axis == .horizontal, item.values.vertical == AxisAlignment.end.rawValue,
               item.values.verticalGuide == nil, item.matchedGeometry == nil {
                let top = padding.top + item.values.margin.top
                let bottom = max(top, allocatedBounds.height - padding.bottom - item.values.margin.bottom)
                place.y = bottom - place.height
                item.view.placementBottom = bottom
                immediate.insert(.y)
            } else if axis == .vertical, followsBottomPlacement, item.matchedGeometry == nil,
                      abs((place.y + place.height) - (bounds.height - padding.bottom - item.values.margin.bottom)) <= 0.5 {
                let top = padding.top + item.values.margin.top
                let bottom = max(top, allocatedBounds.height - padding.bottom - item.values.margin.bottom)
                place.y = bottom - place.height
                item.view.placementBottom = bottom
                immediate.insert(.y)
            } else {
                item.view.placementBottom = nil
            }
            self.place(item, at: place, immediateLanes: immediate)
        }
    }

    override func arrange(in bounds: Rect) {
        beginArrangement(in: bounds)
        // nativeProposals preserves item order and only omits unplaced items.
        // Walk that subsequence instead of allocating a lookup table for every
        // HStack/VStack in every newly arranged lazy row.
        var index = items.startIndex
        for proposal in preparedLayoutPlan(in: bounds) {
            guard let view = proposal.view else { continue }
            while index < items.endIndex, items[index].view !== view { index += 1 }
            guard index < items.endIndex else { break }
            let item = items[index]
            var place = proposal.place
            if item.isFlatSlot {
                if WinUILayoutView.activeDisplayList != nil {
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    item.emitFlatSlot(at: place, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                }
                index += 1
                continue
            }
            var immediate: AnimationLanes = []
            if axis == .horizontal, item.values.vertical == AxisAlignment.end.rawValue,
               item.values.verticalGuide == nil, item.matchedGeometry == nil {
                let top = padding.top + item.values.margin.top
                let bottom = max(top, allocatedBounds.height - padding.bottom - item.values.margin.bottom)
                place.y = bottom - place.height
                // Keep the bottom anchor while the parent is presenting a
                // different height. The corrected target prevents the child
                // from following the old destination slot, while the anchor
                // keeps the layout room growing upward.
                view.placementBottom = bottom
                immediate.insert(.y)
            } else if axis == .vertical, followsBottomPlacement, item.matchedGeometry == nil,
                      abs((place.y + place.height) - (bounds.height - padding.bottom - item.values.margin.bottom)) <= 0.5 {
                let top = padding.top + item.values.margin.top
                let bottom = max(top, allocatedBounds.height - padding.bottom - item.values.margin.bottom)
                place.y = bottom - place.height
                view.placementBottom = bottom
                immediate.insert(.y)
            } else {
                view.placementBottom = nil
            }
            self.place(item, at: place, immediateLanes: immediate)
            index += 1
        }
    }
}
