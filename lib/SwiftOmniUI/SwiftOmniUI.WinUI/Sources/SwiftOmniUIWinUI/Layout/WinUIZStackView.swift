//
//  WinUIZStackView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A ZStack: its children one over another, each in its area, or where an engine's placement run puts it.
/// Design: docs/design/platforms/winui/drawing.md#a-placed-child
@MainActor
class WinUIZStackView: WinUITravellingLayout {
    override var canHostFlattenedChildren: Bool {
        isLayoutOnly || (sourceElement?.safeAreaInsetEdge == nil && !hasCustomZIndex && boxView == nil)
    }

    override var canRecycle: Bool {
        canRecycleFlattenedLayout && places.layoutMotion == nil && safeAreaBackground == nil
    }

    override func prepareForRecycle() {
        padding = EdgeInsets(0)
        insetContext = nil
        insetBase = nil
        lastArrangedInsetBase = nil
        hasCustomZIndex = false
        onConsumeTransition = nil
        super.prepareForRecycle()
    }

    override func layoutOnlyChanged() {
        super.layoutOnlyChanged()
        if !canHostFlattenedChildren {
            for item in items where !item.isFlatSlot && item.view.isLayoutOnly && item.view is WinUILayoutView {
                item.view.setLayoutOnly(false)
            }
        }
        holdInDrawingOrder()
    }

    /// Local insets on every edge own a material behind the bar, above the
    /// scrolling base. Window markers join the shared native material region.
    private var safeAreaBackground: WinUIView?

    override func heldViews() -> [WinUIView] {
        var views = super.heldViews()
        guard let edge = sourceElement?.safeAreaInsetEdge else {
            // Keep the native order of survivors. The logical draw order is
            // written separately, so restacking never unloads their controls.
            guard !attachedChildren.isEmpty,
                  attachedChildren.count != views.count || !zip(attachedChildren, views).allSatisfy({ $0 === $1 }) else { return views }
            var wanted = Set(views.map(ObjectIdentifier.init))
            var attached = attachedChildren.filter { wanted.remove(ObjectIdentifier($0)) != nil }
            attached.append(contentsOf: views.filter { wanted.contains(ObjectIdentifier($0)) })
            return attached
        }
        let current = items.filter { !$0.departing }
        guard current.count == 2,
              current[1].view.nativeSafeBarOwner == nil,
              current[1].element?.safeBarBackgroundHidden != true,
              let index = views.firstIndex(where: { $0 === current[1].view }) else { return views }
        if safeAreaBackground == nil {
            let background = WinUIView { _ in swiftomniui_winui_safe_area_background_make() }
            background.placingLayout = self
            safeAreaBackground = background
        }
        // Source identity belongs to mounting, independently of whether a
        // cached native placement plan needs to be rebuilt on this pass.
        swiftomniui_winui_safe_area_background_source(safeAreaBackground!.handle, current[0].view.presentationHandle)
        swiftomniui_winui_safe_area_register(
            handle, current[1].view.presentationHandle, safeAreaBackground?.presentationHandle,
            edge == .top ? 1 : edge == .bottom ? 2 : 0, true)
        views.insert(safeAreaBackground!, at: index)
        holdInDrawingOrder()
        return views
    }

    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        let places = childPlaces(in: Rect(0, 0, size.width, size.height))
        return zip(items, places).compactMap { item, place -> Double? in
            guard let place, item.isShown, !item.departing else { return nil }
            let baseline = item.values.verticalGuide.flatMap { $0.slot == 4 ? $0.offset : nil }
                ?? item.firstBaseline(in: LayoutSize(width: place.width, height: place.height))
            return baseline.map { place.y + $0 }
        }.min()
    }

    /// Computed during arrangement; shared by placement and child reports.
    private var insetContext: SafeAreaContext?
    private weak var insetBase: WinUIView?
    private var lastArrangedInsetBase: (
        view: ObjectIdentifier,
        place: Rect,
        safeArea: SafeAreaContext,
        rev: Int,
        hier: Int,
        subGen: Int,
        docRev: Int
    )?

    private func canSkipCleanInsetScrollBase(_ scroll: WinUIScrollView, at place: Rect) -> Bool {
        guard sourceElement?.safeAreaInsetEdge != nil,
              scroll === insetBase,
              scroll.hasNativeArrangement,
              scroll.document.hasNativeArrangement,
              !scroll.nativeMeasurePending,
              !scroll.nativeArrangePending,
              !scroll.document.nativeMeasurePending,
              !scroll.document.nativeArrangePending,
              !scroll.isTravellingViewport,
              scroll.placed == place,
              let last = lastArrangedInsetBase,
              last.view == ObjectIdentifier(scroll),
              last.place == place,
              last.rev == scroll.measurementRevision,
              last.hier == scroll.hierarchyRevision,
              last.subGen == scroll.subtreeInvalidationGen,
              last.docRev == scroll.document.measurementRevision else { return false }
        let nextContext = context(for: scroll, at: place).ignoring(scroll.sourceElement?.ignoresSafeArea)
        return last.safeArea == nextContext
    }

    override func shouldSkipPreparedChild(_ view: WinUIView, at place: Rect) -> Bool {
        guard let scroll = view as? WinUIScrollView else { return false }
        return canSkipCleanInsetScrollBase(scroll, at: place)
    }

    /// The room inside the ZStack's own edge, in DIPs.
    var padding = EdgeInsets(0) {
        didSet { if padding != oldValue { invalidateMeasurements() } }
    }

    private var hasCustomZIndex = false

    @discardableResult
    override func setItems(_ items: [WinUILayoutItem]) -> Bool {
        let changed = super.setItems(items)
        if changed { lastArrangedInsetBase = nil }
        if !changed, safeAreaBackground != nil { holdChildren() }
        if !canHostFlattenedChildren {
            for item in items where !item.isFlatSlot && item.view.isLayoutOnly && item.view is WinUILayoutView {
                item.view.setLayoutOnly(false)
            }
        }
        if items.count > 1 {
            var sawNative = false
            for item in items {
                if sawNative, item.view.isLayoutOnly {
                    item.view.setLayoutOnly(false)
                }
                if !item.view.isLayoutOnly { sawNative = true }
            }
        }
        holdInDrawingOrder()
        return changed
    }

    override func contentSize(width: Double?) -> LayoutSize {
        Self.querySize {
            if let edge = sourceElement?.safeAreaInsetEdge {
                let current = items.filter { !$0.departing }
                if current.count == 2 {
                    return SafeAreaArithmetic.size(base: current[0], bar: current[1], edge: edge,
                                                   spacing: sourceElement?.number(.spacing) ?? 0, width: width)
                }
            }
            return ZStackArithmetic.size(of: items, padding: padding, width: width)
        }
    }

    override var hasNativeProposals: Bool { true }
    override var retainsArithmeticOnNativeMeasure: Bool { true }

    override var keepsDestinationWidth: Bool {
        // Fixed text may wrap for the final width throughout the placement.
        // A live native editor owns selection and input in its current room.
        sourceElement?.type == .zStack && sourceElement?.safeAreaInsetEdge == nil
            && !items.contains { !$0.departing && $0.view is WinUITextEditorView }
    }

    override func prepareLayoutContent(in bounds: Rect, measuringNative: Bool) {
        super.prepareLayoutContent(in: bounds, measuringNative: measuringNative)
        guard sourceElement?.safeAreaInsetEdge != nil else { return }
        let current = items.filter { !$0.departing }
        guard current.count == 2, current[1].view.nativeSafeBarOwner == nil,
              current[1].element?.safeBarBackgroundHidden != true else { return }
        // Native ownership/background visibility can settle after setItems.
        // Ensure the decoration exists before selecting a cached first plan.
        if safeAreaBackground == nil || (isAttached && safeAreaBackground?.isAttached == false) {
            let previous = safeAreaBackground
            holdChildren()
            if previous !== safeAreaBackground || safeAreaBackground?.isAttached == false { forgetLayoutPlans() }
        }
    }
    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let places = childPlaces(in: Rect(0, 0, width ?? size.width, size.height))
        var proposals = zip(items, places).compactMap { item, place in
            place.map { NativeProposal(view: item.view, place: $0) }
        }
        appendSafeAreaBackground(to: &proposals, in: Rect(0, 0, width ?? size.width, size.height))
        return proposals
    }

    private func decorationRoom(for item: WinUILayoutItem, in room: Rect, context: SafeAreaContext? = nil) -> Rect? {
        if item.element?.bool(.backgroundExtendsSafeArea) == true {
            return (context ?? layoutSafeArea(in: room)).bounds
        }
        guard item.values.isLayoutDecoration else { return nil }
        let context = context ?? layoutSafeArea(in: room)
        // A decoration that names no safe-area edge stands within the safe
        // allocation, as SwiftUI layers it: content it scrolls never reaches
        // under a bar it does not ignore.
        guard let ignores = item.element?.ignoresSafeArea else { return context.safe }
        // The base can be placed in the safe allocation while this layer opts
        // into an inherited strip. Resolve that edge before aligning the layer.
        let safe = context.safe
        let extended = context.ignoring(ignores).safe
        let x = extended.x < safe.x ? min(room.x, extended.x) : room.x
        let y = extended.y < safe.y ? min(room.y, extended.y) : room.y
        let right = extended.x + extended.width
        let bottom = extended.y + extended.height
        let maxX = right > safe.x + safe.width ? max(room.x + room.width, right) : room.x + room.width
        let maxY = bottom > safe.y + safe.height ? max(room.y + room.height, bottom) : room.y + room.height
        return Rect(x, y, maxX - x, maxY - y)
    }

    private func placesWithDecorationSafeArea(in bounds: Rect) -> [Rect?] {
        let hasDecorations = items.contains {
            $0.values.isLayoutDecoration || $0.element?.bool(.backgroundExtendsSafeArea) == true
        }
        guard hasDecorations else {
            return ZStackArithmetic.places(of: items, in: bounds, padding: padding, direction: direction)
        }
        let safeContext = layoutSafeArea(in: bounds)
        if safeContext.safe == bounds && safeContext.bounds == bounds {
            return ZStackArithmetic.places(of: items, in: bounds, padding: padding, direction: direction)
        }
        var places: [Rect?] = []
        places.reserveCapacity(items.count)
        for item in items {
            if let room = decorationRoom(for: item, in: bounds, context: safeContext), room != bounds {
                places.append(ZStackArithmetic.place(
                    of: item, in: bounds, decorationRoom: room, padding: padding, direction: direction))
            } else {
                places.append(ZStackArithmetic.place(
                    of: item, in: bounds, decorationRoom: nil, padding: padding, direction: direction))
            }
        }
        return places
    }

    override func canArrangeFlattenedDirectly(in bounds: Rect) -> Bool {
        sourceElement?.safeAreaInsetEdge == nil && safeAreaBackground == nil
    }

    override func arrangeFlattenedDirect(in bounds: Rect) {
        beginArrangement(in: bounds)
        for item in items where !item.isFlatSlot && item.view.nativeSafeBarOwner == nil { item.view.setPlacedDrawing(nil, opacity: 1) }
        let useAllocatedDecorations = bounds.width != allocatedBounds.width
            || bounds.height != allocatedBounds.height
        let computed = Self.querySize { placesWithDecorationSafeArea(in: bounds) }
        for index in items.indices {
            guard let raw = computed[index] else { continue }
            let item = items[index]
            let proposedPlace = Self.nativeRect(raw)
            if item.isFlatSlot {
                if WinUILayoutView.activeDisplayList != nil {
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    item.emitFlatSlot(at: proposedPlace, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                }
                continue
            }
            let view = item.view
            let place: Rect
            let room = useAllocatedDecorations ? allocatedBounds : bounds
            if item.element?.bool(.backgroundExtendsSafeArea) == true
                || (useAllocatedDecorations && item.values.isLayoutDecoration) {
                place = ZStackArithmetic.place(
                    of: item, in: room, decorationRoom: decorationRoom(for: item, in: room),
                    padding: padding, direction: direction).map(Self.nativeRect) ?? proposedPlace
            } else {
                place = proposedPlace
            }
            let isAllocatedDecoration = useAllocatedDecorations && item.values.isLayoutDecoration
            var targetPlace = place
            var immediate: AnimationLanes = []
            if followsBottomPlacement, !isAllocatedDecoration,
               item.matchedGeometry == nil,
               item.values.vertical != AxisAlignment.start.rawValue {
                let roomBottom = bounds.height - padding.bottom - item.values.margin.bottom
                if item.values.vertical == AxisAlignment.end.rawValue
                    || (place.y + place.height) >= roomBottom - 0.5 {
                    let top = padding.top + item.values.margin.top
                    let bottom = max(top, allocatedBounds.height - padding.bottom - item.values.margin.bottom)
                    view.placementBottom = bottom
                    targetPlace.y = bottom - targetPlace.height
                    immediate.insert(.y)
                } else {
                    view.placementBottom = nil
                }
            } else {
                view.placementBottom = nil
                if isAllocatedDecoration {
                    immediate.formUnion([.x, .y])
                }
            }
            self.place(item, at: targetPlace, immediateLanes: immediate)
        }
    }

    override func arrange(in bounds: Rect) {
        beginArrangement(in: bounds)
        for item in items where !item.isFlatSlot && item.view.nativeSafeBarOwner == nil { item.view.setPlacedDrawing(nil, opacity: 1) }
        // Decorations draw over the current allocation, even through the
        // fractional tail of a spring after content has its destination room.
        let useAllocatedDecorations = bounds.width != allocatedBounds.width
            || bounds.height != allocatedBounds.height
        let insetEdge = sourceElement?.safeAreaInsetEdge
        var bottomBarChange: (origin: Double, height: Double)?
        var proposals = preparedLayoutPlan(in: bounds)
        // When a local safeAreaInset bar is animating, place the bar before the base
        // so the base (e.g. ScrollView) receives the bar's presented safe-area extent
        // on every frame rather than snapping to the destination extent on frame 0.
        if insetEdge != nil, let base = insetBase,
           let baseIndex = proposals.firstIndex(where: { $0.view === base }),
           let barIndex = proposals.firstIndex(where: { $0.view !== base && $0.view !== safeAreaBackground }),
           baseIndex < barIndex {
            proposals.swapAt(baseIndex, barIndex)
        }
        var nextFlatCursor = items.startIndex
        for proposal in proposals {
            if let background = safeAreaBackground, proposal.view === background {
                background.setPlacedDrawing(nil, opacity: 1)
                var frame = proposal.place
                if let bottomBarChange {
                    frame.y += bottomBarChange.origin
                    frame.height = max(0, frame.height + bottomBarChange.height)
                }
                background.layout(frame)
                continue
            }
            guard let view = proposal.view else { continue }
            let item: WinUILayoutItem
            if view === WinUIFlatSlotSentinel.shared {
                while nextFlatCursor < items.endIndex, !items[nextFlatCursor].isFlatSlot { nextFlatCursor += 1 }
                guard nextFlatCursor < items.endIndex else { continue }
                item = items[nextFlatCursor]
                nextFlatCursor += 1
                if WinUILayoutView.activeDisplayList != nil {
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    item.emitFlatSlot(at: proposal.place, hostOffset: hostOffset, into: &WinUILayoutView.activeDisplayList!)
                }
                continue
            }
            guard let matched = items.first(where: { !$0.isFlatSlot && $0.view === view }) else { continue }
            item = matched
            let place: Rect
            let room = useAllocatedDecorations ? allocatedBounds : bounds
            if item.element?.bool(.backgroundExtendsSafeArea) == true
                || (insetEdge == nil && useAllocatedDecorations && item.values.isLayoutDecoration) {
                place = ZStackArithmetic.place(
                    of: item, in: room, decorationRoom: decorationRoom(for: item, in: room),
                    padding: padding, direction: direction) ?? proposal.place
            } else {
                // An inset bar's proposal already accounts for the inherited safe edge.
                place = proposal.place
            }
            if item.view.nativeSafeBarOwner != nil, item.view !== insetBase, insetEdge != nil {
                item.view.recordSafeBarPlace(place, context: SafeAreaContext(bounds: Rect(0, 0, place.width, place.height)))
            } else {
                let pinsBottom = insetEdge == .bottom && insetBase != nil && view !== insetBase && item.matchedGeometry == nil
                let isAllocatedDecoration = insetEdge == nil && useAllocatedDecorations && item.values.isLayoutDecoration
                var targetPlace = place
                var immediate: AnimationLanes = []
                if pinsBottom {
                    let safe = layoutSafeArea(in: allocatedBounds).safe
                    let bottom = safe.y + safe.height - item.values.margin.bottom
                    view.placementBottom = bottom
                    targetPlace.y = bottom - targetPlace.height
                    immediate.insert(.y)
                } else if insetEdge == nil, followsBottomPlacement, !isAllocatedDecoration,
                          item.matchedGeometry == nil,
                          item.values.vertical != AxisAlignment.start.rawValue {
                    let roomBottom = bounds.height - padding.bottom - item.values.margin.bottom
                    if item.values.vertical == AxisAlignment.end.rawValue
                        || (place.y + place.height) >= roomBottom - 0.5 {
                        let top = padding.top + item.values.margin.top
                        let bottom = max(top, allocatedBounds.height - padding.bottom - item.values.margin.bottom)
                        view.placementBottom = bottom
                        targetPlace.y = bottom - targetPlace.height
                        immediate.insert(.y)
                    } else {
                        view.placementBottom = nil
                    }
                } else {
                    view.placementBottom = nil
                    if isAllocatedDecoration {
                        immediate.formUnion([.x, .y])
                    }
                }
                if let scroll = view as? WinUIScrollView, insetEdge != nil, view === insetBase,
                   !(item.mount != 0 && places.layoutMotion?.isTravelling(mount: item.mount) == true),
                   canSkipCleanInsetScrollBase(scroll, at: targetPlace) {
                    // Always forward the unchanged slot to XAML's Arrange: it is an O(1)
                    // no-op when the scroll subtree is natively clean, while ensuring any
                    // XAML-internally-dirtied descendant (such as ScrollPresenter) still
                    // completes its arrange pass.
                    let hostOffset = isLayoutOnly ? flattenedOriginInHost : Point(x: 0, y: 0)
                    scroll.withNativeArrange {
                        swiftomniui_winui_arrange(
                            scroll.presentationHandle,
                            targetPlace.x + hostOffset.x, targetPlace.y + hostOffset.y,
                            targetPlace.width, targetPlace.height)
                    }
                    continue
                }
                self.place(item, at: targetPlace, immediateLanes: immediate)
                if let scroll = view as? WinUIScrollView, insetEdge != nil, view === insetBase {
                    let nextContext = context(for: scroll, at: targetPlace).ignoring(scroll.sourceElement?.ignoresSafeArea)
                    lastArrangedInsetBase = (
                        ObjectIdentifier(scroll),
                        targetPlace,
                        nextContext,
                        scroll.measurementRevision,
                        scroll.hierarchyRevision,
                        scroll.subtreeInvalidationGen,
                        scroll.document.measurementRevision)
                }
                if let edge = insetEdge, insetBase != nil, view !== insetBase, item.isShown {
                    let presented = view.placedFrame
                    let context = layoutSafeArea(in: bounds)
                    let physicalEdge = SafeAreaArithmetic.physicalEdge(edge, direction: direction)
                    let extent = edge == .top || edge == .bottom
                        ? presented.height + item.values.margin.top + item.values.margin.bottom
                        : presented.width + item.values.margin.left + item.values.margin.right
                    insetContext = context.inset(
                        edge: physicalEdge, extent: extent, spacing: sourceElement?.number(.spacing) ?? 0)
                    if pinsBottom, safeAreaBackground != nil {
                        bottomBarChange = (presented.y - proposal.place.y, presented.height - proposal.place.height)
                    }
                }
            }
        }
    }

    /// Native preparation and placement must use the same safe-area widths.
    override func restoreLayoutContext(in bounds: Rect, proposals: [NativeProposal]) {
        insetContext = nil
        insetBase = nil
        let current = items.filter { !$0.departing }
        guard let edge = sourceElement?.safeAreaInsetEdge, current.count == 2 else { return }
        let base = current[0], bar = current[1]
        swiftomniui_winui_safe_area_register(
            handle, bar.view.presentationHandle, safeAreaBackground?.presentationHandle,
            edge == .top ? 1 : edge == .bottom ? 2 : 0,
            bar.isShown && bar.view.nativeSafeBarOwner == nil && bar.element?.safeBarBackgroundHidden != true)
        let context = layoutSafeArea(in: bounds)
        let physicalEdge = SafeAreaArithmetic.physicalEdge(edge, direction: direction)
        let barPlace = proposals.first(where: { $0.view === bar.view })?.place ?? Rect(0, 0, 0, 0)
        let extent = insetBarExtent(for: bar, edge: edge, destination: barPlace)
        insetBase = base.view
        insetContext = bar.isShown
            ? context.inset(edge: physicalEdge, extent: extent, spacing: sourceElement?.number(.spacing) ?? 0)
            : context
    }

    /// Uses the bar's currently presented extent while its placement is
    /// travelling so `prepareLayoutPlan` and `arrange(in:)` feed the exact
    /// same safe-area insets to `insetBase` instead of alternating between
    /// destination and presented values and triggering a XAML layout cycle.
    private func insetBarExtent(for bar: WinUILayoutItem, edge: Edge, destination: Rect) -> Double {
        let frame: Rect
        if bar.mount != 0, places.layoutMotion?.isTravelling(mount: bar.mount) == true {
            frame = bar.view.placedFrame
        } else {
            frame = destination
        }
        return edge == .top || edge == .bottom
            ? frame.height + bar.values.margin.top + bar.values.margin.bottom
            : frame.width + bar.values.margin.left + bar.values.margin.right
    }

    private func childPlaces(in bounds: Rect) -> [Rect?] {
        insetContext = nil
        insetBase = nil
        if sourceElement?.safeAreaInsetEdge != nil {
            let current = items.filter { !$0.departing }
            if let (base, bar, barPlace, next) = resolveInset(in: bounds, items: current) {
                let basePlace = SafeAreaArithmetic.base(of: base, boundary: base.element?.preservesSafeAreaProposal == true,
                                                       ignores: base.element?.ignoresSafeArea,
                                                       in: next, direction: direction)
                return items.map { item in
                    if item.view === base.view { return basePlace }
                    if item.view === bar.view, bar.isShown { return barPlace }
                    return nil
                }
            }
        }
        return placesWithDecorationSafeArea(in: bounds)
    }

    /// An animated placement still needs the current inset as layout input.
    /// Its frames come from the animation, while descendants read this context.
    private func resolveInset(in bounds: Rect, items current: [WinUILayoutItem])
        -> (WinUILayoutItem, WinUILayoutItem, Rect, SafeAreaContext)? {
        guard let edge = sourceElement?.safeAreaInsetEdge, current.count == 2 else { return nil }
        let context = layoutSafeArea(in: bounds)
        let physicalEdge = SafeAreaArithmetic.physicalEdge(edge, direction: direction)
        let base = current[0], bar = current[1]
        let barPlace = bar.isShown
            ? SafeAreaArithmetic.bar(of: bar, edge: physicalEdge, in: context, direction: direction)
            : Rect(0, 0, 0, 0)
        let extent = insetBarExtent(for: bar, edge: edge, destination: barPlace)
        let next = bar.isShown
            ? context.inset(edge: physicalEdge, extent: extent, spacing: sourceElement?.number(.spacing) ?? 0)
            : context
        insetBase = base.view
        insetContext = next
        return (base, bar, barPlace, next)
    }

    /// Draws the children back to front as the run ranks them, or in their order without one - the order a click
    /// reaches them in too, with nothing moved and nothing laid out again.
    private func holdInDrawingOrder() {
        if isLayoutOnly {
            if hasCustomZIndex {
                for item in items { item.view.setZIndex(0) }
                hasCustomZIndex = false
            }
            return
        }
        if sourceElement?.safeAreaInsetEdge != nil {
            // Fixed inset chrome must stay above the scrolling branch even
            // when a lazy file list installs/reorders transition presenters.
            // Give the material its own rank instead of tying it with the bar
            // and relying on child insertion order after deferred attachment.
            hasCustomZIndex = true
            let top = Int32(items.count + 1)
            let bar = items.last(where: { !$0.departing })?.view
            for (index, item) in items.enumerated() {
                let decoration = item.view === bar || item.element?.value(.isLayoutDecoration)?.bool == true
                item.view.setZIndex(decoration ? top + 1 : Int32(index))
            }
            safeAreaBackground?.setZIndex(top)
            return
        }
        if !hasCustomZIndex {
            // Native `heldViews()` keeps surviving children ahead of newly inserted
            // ones (e.g. a `.background` pill inserted before an existing icon).
            // Skip `Canvas::SetZIndex` only when native child order already matches
            // logical `items` order (ignoring GPU-flattened `isLayoutOnly` items).
            var expectedNative: [WinUIView] = []
            collectNativeViews(from: items.map(\.view), owner: self, into: &expectedNative)
            let nativeChildren = attachedChildren
            let offset = boxView != nil ? 1 : 0
            if nativeChildren.count - offset == expectedNative.count,
               zip(nativeChildren.dropFirst(offset), expectedNative).allSatisfy({ $0 === $1 }) {
                return
            }
        }
        if !hasCustomZIndex {
            hasCustomZIndex = true
            if !isLayoutOnly, WinUIView.arranging == 0, WinUIView.measuring == 0 {
                for item in items where item.view.isLayoutOnly && item.view is WinUILayoutView {
                    item.view.setLayoutOnly(false)
                }
            }
        }
        for (rank, item) in items.enumerated() {
            let view = item.view
            if !view.isLayoutOnly {
                view.setZIndex(Int32(rank + 1))
            } else if let layout = view as? WinUILayoutView {
                var lifted: [WinUIView] = []
                layout.collectNativeViews(from: layout.heldViews(), owner: self, into: &lifted)
                for child in lifted {
                    child.setZIndex(Int32(rank + 1))
                }
            }
        }
    }

    /// The backdrop paints the complete reserved strip, including margins and
    /// positive spacing. It never contributes to intrinsic size or safe insets.
    private func appendSafeAreaBackground(to proposals: inout [NativeProposal], in bounds: Rect) {
        guard let background = safeAreaBackground, let edge = sourceElement?.safeAreaInsetEdge else { return }
        let current = items.filter { !$0.departing }
        guard current.count == 2, current[1].view.nativeSafeBarOwner == nil,
              current[1].element?.safeBarBackgroundHidden != true else { return }
        let bar = current[1]
        guard bar.isShown, let place = proposals.first(where: { $0.view === bar.view })?.place else {
            proposals.append(NativeProposal(view: background, place: Rect(0, 0, 0, 0)))
            return
        }
        let room = layoutSafeArea(in: bounds).safe
        let margin = bar.values.margin
        let spacing = max(0, sourceElement?.number(.spacing) ?? 0)
        let frame: Rect
        switch SafeAreaArithmetic.physicalEdge(edge, direction: direction) {
        case .top:
            frame = Rect(room.x, place.y - margin.top, room.width,
                         max(0, place.height + margin.top + margin.bottom + spacing))
        case .bottom:
            frame = Rect(room.x, place.y - margin.top - spacing, room.width,
                         max(0, place.height + margin.top + margin.bottom + spacing))
        case .leading:
            frame = Rect(place.x - margin.left, room.y,
                         max(0, place.width + margin.left + margin.right + spacing), room.height)
        case .trailing:
            frame = Rect(place.x - margin.left - spacing, room.y,
                         max(0, place.width + margin.left + margin.right + spacing), room.height)
        }
        proposals.append(NativeProposal(view: background, place: frame))
    }

    override func context(for child: WinUIView, at place: Rect) -> SafeAreaContext {
        if let edge = sourceElement?.safeAreaInsetEdge {
            if insetBase === child, let insetContext {
                let room = insetContext.layout
                let followsWidth = (edge == .top || edge == .bottom)
                    && (child as? WinUILayoutView)?.arrangementRoom?.width == room.width
                    && place.width != room.width
                let current = followsWidth
                    ? insetContext.resizedLayout(to: Rect(room.x, room.y, place.width, room.height)) : insetContext
                return current.child(in: place, preservingOutsets: child.carriesSafeAreaOutsets)
            }
            // The inset's content receives the incoming edge proposal, not its
            // own contribution, so GeometryReader inside a bar cannot loop.
            return SafeAreaContext(bounds: Rect(0, 0, place.width, place.height))
        }
        // An overlay or background that names no safe-area edge must not
        // inherit the enclosing bar's strip into its own context, or a scroller
        // inside it lays its background under that bar and joins its blur.
        // Truncate it to the safe allocation instead - SwiftUI's layering -
        // while `.ignoresSafeArea` decorations and extending backgrounds keep
        // the inherited strip through the ordinary path below.
        if let item = items.first(where: { $0.view === child }),
           item.values.isLayoutDecoration,
           item.element?.ignoresSafeArea == nil,
           item.element?.bool(.backgroundExtendsSafeArea) != true {
            return layoutSafeArea(in: contextBounds).child(in: place, preservingOutsets: false)
        }
        return super.context(for: child, at: place)
    }

    override func detach() {
        swiftomniui_winui_safe_area_register(handle, nil, nil, 0, false)
        safeAreaBackground?.detach()
        safeAreaBackground = nil
        super.detach()
    }

}
