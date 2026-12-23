//
//  WinUILayoutView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A SwiftOmniUI layout over the relay's panel: WinUI asks it to measure and arrange, and the core's arithmetic answers.
/// Design: docs/design/platforms/winui/layout.md#a-layout-is-a-panel
@MainActor
class WinUILayoutView: WinUIView {
    /// Native Measure must always return to WinUI. A streamed text update can
    /// change a descendant while this panel is preparing its plan, so waiting
    /// for the same pass to become perfectly stable can otherwise block the UI
    /// thread forever. The next native pass will retry with the latest result.
    private static let maximumPreparationPasses = 32

    /// Intrinsic answers by width; height-sensitive queries use proposedSizes.
    let measurements = MeasurementCache()

    /// The last subtree preparation, separate from this panel's own XAML
    /// Measure constraint. Arrange can prepare another allocation without
    /// changing the DesiredSize already returned to its native parent.
    private var lastSizingWidth: Double?
    private var lastSizingHeight: Double?
    private var hasSizing = false
    private var nativePreparationDepth = 0
    private var hadSwiftAllocation = false
    private var hasNativeMeasurement = false
    private(set) var hasNativeArrangement = false

    override var requiresNativeMeasureInvalidation: Bool {
        isLayoutOnly ? (nearestNativeHost?.requiresNativeMeasureInvalidation ?? false) : hasNativeMeasurement
    }

    override func beganNativeMeasure() {
        // Set this before arithmetic runs: a write made inside the first
        // MeasureOverride must still be able to request another native pass.
        hasNativeMeasurement = true
        super.beganNativeMeasure()
    }

    private var hasSwiftAllocation: Bool {
        placingLayout != nil && nativeContentOwner == nil && nativeSafeBarOwner == nil
            && nativeLayoutOwner == nil && rootSafeAreaContext == nil
    }

    override func nativeParentChanged() {
        super.nativeParentChanged()
        let allocated = hasSwiftAllocation
        guard allocated != hadSwiftAllocation else { return }
        hadSwiftAllocation = allocated
        // Ownership is part of XAML's Measure contract. A native owner can ask
        // the same proposal that a previous SOUI parent used, so switching
        // owners must invalidate that cached native answer as well.
        guard !WinUILayoutUpdates.enqueue(self, measure: true) else { return }
        requestNativeMeasure()
    }

    private enum Preparation: Equatable {
        case measure
        case allocation
    }

    struct NativeProposal {
        weak var view: WinUIView?
        let place: Rect
    }
    @MainActor
    private struct Dependency {
        weak var view: WinUIView?
        let revision: Int
        let hierarchy: Int
        let context: Int
        let attached: Bool

        init(_ view: WinUIView) {
            self.view = view
            revision = view.parentMeasurementRevision
            hierarchy = view.hierarchyRevision
            context = view.layoutContextRevision
            attached = view.isLayoutOnly ? true : view.isAttached
        }

        var isCurrent: Bool {
            guard let view, !view.isDetached, !view.isPooled else { return false }
            let nowAttached = view.isLayoutOnly ? true : view.isAttached
            return revision == view.parentMeasurementRevision && hierarchy == view.hierarchyRevision
                && context == view.layoutContextRevision && attached == nowAttached
        }
    }

    private struct LayoutPlan {
        let bounds: Rect
        let revision: Int
        let hierarchy: Int
        let values: LayoutValues
        let safeArea: SafeAreaContext
        let proposals: [NativeProposal]
        let dependencies: [Dependency]
    }
    private var layoutPlans: [LayoutPlan] = []
    private struct FlattenedRowSnapshot {
        let origin: Point
        let width: Double
        let height: Double
        let revision: Int
        let hierarchy: Int
        let paintGen: UInt64
        let items: [DisplayItem]
        let hits: [FlattenedHitTarget]
    }
    private var cachedFlattenedSnapshot: FlattenedRowSnapshot?
    private(set) var localPaintGeneration: UInt64 = 0
    static var flattenedSawNativeDescendant = false
    private var activeLayoutPlan: LayoutPlan?
    private var proposedSizes: [(proposal: ProposedViewSize, size: LayoutSize)] = []

    /// Layouts with placement arithmetic can prepare XAML directly from those
    /// proposals. Specialized layouts with measurement side effects keep their
    /// contentSize pass until they provide this contract explicitly.
    var hasNativeProposals: Bool { false }
    /// Opt in only when all arithmetic inputs invalidate this layout or are
    /// represented by its plan's child dependencies. Native/custom layouts
    /// may discover independent content changes inside MeasureOverride.
    var retainsArithmeticOnNativeMeasure: Bool { false }
    func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] { [] }

    /// Only height-sensitive arithmetic needs distinct intrinsic answers for
    /// each height. Every native allocation and placement still uses both axes.
    var contentSizeDependsOnHeight: Bool { false }

    /// Both axes reach author-defined layouts; existing arithmetic uses width.
    func contentSize(proposal: ProposedViewSize) -> LayoutSize {
        contentSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil })
    }

    func makeLayoutPlan(in bounds: Rect) -> [NativeProposal] {
        nativeProposals(width: bounds.width, size: LayoutSize(width: bounds.width, height: bounds.height))
    }

    /// Placement consumes the completed plan selected by the native callback.
    func preparedLayoutPlan(in bounds: Rect) -> [NativeProposal] {
        precondition(activeLayoutPlan?.bounds == bounds, "placement requires a plan for its actual bounds")
        return activeLayoutPlan!.proposals
    }

    /// Specialized safe-area layouts restore context when reusing a plan.
    func restoreLayoutContext(in bounds: Rect, proposals: [NativeProposal]) {}

    /// Lazy containers resolve their mounted rows before selecting a plan.
    /// Allocation prepares logical geometry without restoring native Measure
    /// constraints on controls whose native parent is already arranging.
    func prepareLayoutContent(in bounds: Rect, measuringNative: Bool) {}

    func forgetLayoutPlans() {
        layoutPlans.removeAll(keepingCapacity: true)
    }

    var canRecycleFlattenedLayout: Bool {
        !hasNativeHandle && isLayoutOnly && canRecycleBase && rootSafeAreaContext == nil
            && !hasPathClip && boxView == nil && heldBox == nil
            && box.fill == nil && box.stroke == nil && !box.clips
            && attachedChildren.isEmpty && !hasNativeMeasurement && !hasNativeArrangement
    }

    var canRecycleLayout: Bool {
        canRecycleBase && rootSafeAreaContext == nil
            && !hasPathClip && heldBox == nil
    }

    override func detach() {
        flattenedHitTargets.removeAll(keepingCapacity: false)
        hoveredFlattenedTargets.removeAll(keepingCapacity: false)
        pressedFlattenedTarget = nil
        pressedFlattenedTapTarget = nil
        lastFlattenedPointerPoint = nil
        flattenedTargetsHearing = []
        flattenedTargetsHasContextMenu = false
        cachedFlattenedSnapshot = nil
        if hasNativeDisplayList, !isLayoutOnly {
            hasNativeDisplayList = false
            lastDisplayList = nil
            lastDisplayViewport = nil
            swiftomniui_winui_panel_clear_display_list(handle)
        }
        super.detach()
    }

    override func prepareForRecycle() {
        destinationOrigin = nil
        resetLayoutForRecycle()
        super.prepareForRecycle()
    }

    func resetLayoutForRecycle() {
        if !attachedChildren.isEmpty {
            attachedChildren.removeAll(keepingCapacity: true)
            if hasNativeHandle { swiftomniui_winui_panel_set_children(handle, nil, 0) }
        }
        if boxView != nil || box.fill != nil || box.stroke != nil || box.clips {
            setBackground(nil)
            setOutline(stroke: nil, width: nil, shape: nil, clips: false)
        }
        // Clear the C++ DisplayLayer and its SurfaceImageSource on recycle so a
        // reused panel never flashes a stale surface (e.g. a small icon stretched
        // across a wide row) before its new display list paints.
        if hasNativeDisplayList {
            hasNativeDisplayList = false
            lastDisplayList = nil
            lastDisplayViewport = nil
            if hasNativeHandle { swiftomniui_winui_panel_clear_display_list(handle) }
        } else {
            lastDisplayList = nil
            lastDisplayViewport = nil
        }
        // Keep `hasNativeMeasurement` intact: XAML still retains the previous
        // DesiredSize on this recycled SwiftOmniUIPanel, so future changes must
        // still invalidate its native measure.
        hasNativeArrangement = false
        items.removeAll(keepingCapacity: true)
        itemMeasurementRevisions.removeAll(keepingCapacity: true)
        measurements.invalidate()
        layoutPlans.removeAll(keepingCapacity: true)
        activeLayoutPlan = nil
        cachedFlattenedSnapshot = nil
        proposedSizes.removeAll(keepingCapacity: true)
        lastSizingWidth = nil
        lastSizingHeight = nil
        hasSizing = false
        hadSwiftAllocation = false
        allocatedBounds = Rect(0, 0, 0, 0)
        preparingBounds = nil
        measurementHeight = nil
        pendingChildren = nil
        hasNativeChildInSubtree = false
        nativeArrangePending = false
        hasDetachedRecycledChild = false
        direction = .leftToRight
        resetLayoutOnlyForPool()
    }

    /// Arithmetic probes do not select the native subtree's layout proposal.
    static var queryingSize = 0

    static func querySize<Result>(_ query: @MainActor () -> Result) -> Result {
        queryingSize += 1
        defer { queryingSize -= 1 }
        return query()
    }

    /// The children, in order.
    private(set) var items: [WinUILayoutItem] = []
    private var itemMeasurementRevisions: [Int] = []

    /// The direction the children are laid out in, the element's; a turn lays them out again.
    var direction = LayoutDirection.leftToRight {
        didSet { if direction != oldValue { invalidateMeasurements() } }
    }

    /// The layout's own box: what fills it, its outline, its shape and whether it cuts what it shows.
    struct Box: Equatable {
        var fill: HostValue?
        var stroke: HostValue?
        var width: Double?
        var shape: HostValue?
        var clips = false
    }

    /// The box as the element says it.
    private(set) var box = Box()
    var boxHasInk: Bool {
        WinUIBrush(box.fill).drawsInk || (WinUIBrush(box.stroke).drawsInk && BoxArithmetic.outlineWidth(stroke: box.stroke, width: box.width) > 0)
    }
    private var clipCommands: [Double]?
    private var clipEvenOdd = false
    private var pathClip: SwiftOmniUIObjectRef?
    var hasPathClip: Bool { clipCommands != nil || pathClip != nil }

    isolated deinit { if let pathClip { swiftomniui_winui_release(pathClip) } }

    func setPathClip(_ commands: [Double]?, evenOdd: Bool) {
        guard commands != clipCommands || evenOdd != clipEvenOdd else { return }
        clipCommands = commands
        clipEvenOdd = evenOdd
        if isLayoutOnly {
            if commands != nil && hasNativeChildInSubtree
                && WinUIView.arranging == 0 && WinUIView.measuring == 0 {
                setLayoutOnly(false)
            } else {
                invalidateDisplayList()
            }
            return
        }
        syncNativePathClip()
    }

    private func syncNativePathClip() {
        if let commands = clipCommands {
            if pathClip == nil { pathClip = swiftomniui_winui_path_clip_make(handle) }
            if let pathClip {
                swiftomniui_winui_path_clip_update(pathClip, commands, Int32(commands.count), clipEvenOdd)
                swiftomniui_winui_path_clip_attach(handle, pathClip)
            }
        } else {
            swiftomniui_winui_path_clip_attach(handle, nil)
            if let pathClip { swiftomniui_winui_release(pathClip) }
            pathClip = nil
            cut = nil
            if let placed { writeCut(width: placed.width, height: placed.height) }
        }
    }

    /// The shape drawn behind the children; nil while the box paints nothing or uses GPU DisplayLayer.
    private(set) var boxView: WinUIShapeView?

    /// Whether this panel may host a local GPU `DisplayLayer`. Scroll-document
    /// containers (`WinUIScrollDocument`) override this to `false` as a static
    /// invariant so it never flips after child creation.
    var canHostDisplayList: Bool { true }

    /// Whether this panel hosts a viewport-tiled GPU `DisplayLayer` (for tall
    /// virtualized containers like `WinUILazyView`) rather than a full-bounds background.
    var usesViewportDisplayList: Bool { false }

    /// Returns the viewport tile rectangle (in this panel's coordinates) to paint
    /// when `usesViewportDisplayList == true`.
    func displayListViewport(in bounds: Rect) -> Rect? { nil }

    /// Collects all enclosing `WinUIScrollView`s (innermost to outermost) so a panel
    /// inside nested scrollers (e.g. a horizontal Markdown table inside a vertical
    /// document ScrollView) clips its tiled GPU viewport along every scrollable axis.
    private var enclosingScrollViews: [WinUIScrollView] {
        var result: [WinUIScrollView] = []
        var cursor: WinUIView? = placingLayout
        while let current = cursor {
            if let doc = current as? WinUIScrollDocument, let scroll = doc.scrollView {
                result.append(scroll)
                cursor = scroll.placingLayout
            } else {
                cursor = current.placingLayout
            }
        }
        return result
    }

    /// Computes this panel's origin in an enclosing `WinUIScrollDocument`'s coordinate space,
    /// accounting for any intermediate nested scrollers' offsets.
    private func originInScrollDocument(of targetScroll: WinUIScrollView) -> Point {
        var ox = 0.0, oy = 0.0
        var cursor: WinUIView? = self
        while let v = cursor, v !== targetScroll.document {
            if let doc = v as? WinUIScrollDocument, let inner = doc.scrollView {
                let innerOffset = inner.scroller.standing.offset
                ox -= innerOffset.x
                oy -= innerOffset.y
                if let p = inner.placed {
                    ox += p.x
                    oy += p.y
                }
                // `.offset` moves drawing without changing `placed`. Infinite
                // documents park their tiles with that translation, so the
                // GPU viewport must follow the same origin as the pixels.
                ox += inner.drawing.translationX
                oy += inner.drawing.translationY
                cursor = inner.placingLayout
            } else {
                if let p = v.placed {
                    ox += p.x
                    oy += p.y
                }
                ox += v.drawing.translationX
                oy += v.drawing.translationY
                cursor = v.placingLayout
            }
        }
        return Point(x: ox, y: oy)
    }

    /// Computes the visible viewport window (in local coordinates, with overscan)
    /// across all enclosing `WinUIScrollView`s, enabling viewport-tiled GPU painting
    /// so offscreen rows and tall nested tables are neither allocated nor repainted
    /// (and never hit the 4096px single-surface cap).
    func scrollDisplayViewport(in bounds: Rect, scrolls: [WinUIScrollView]) -> Rect? {
        guard bounds.width > 0, bounds.height > 0, !scrolls.isEmpty else { return nil }
        var anyOverflow = lastDisplayViewport != nil
        var minX = 0.0, minY = 0.0
        var maxX = bounds.width, maxY = bounds.height
        var left = 0.0, top = 0.0, right = bounds.width, bottom = bounds.height
        var validCount = 0
        for scroll in scrolls {
            let vp = scroll.laidOutFrame.width > 0 && scroll.laidOutFrame.height > 0
                ? scroll.laidOutFrame
                : (scroll.scroller.placed ?? scroll.laidOutFrame)
            guard vp.width > 0, vp.height > 0 else { continue }
            validCount += 1
            let overflowsY = bounds.height > max(vp.height + 128, 768)
            let overflowsX = bounds.width > max(vp.width + 128, 1024)
            if overflowsY || overflowsX { anyOverflow = true }
            let origin = originInScrollDocument(of: scroll)
            let offset = scroll.scroller.standing.offset
            left = max(left, offset.x - origin.x)
            top = max(top, offset.y - origin.y)
            right = min(right, offset.x - origin.x + vp.width)
            bottom = min(bottom, offset.y - origin.y + vp.height)
            let overscanX: Double = overflowsX ? (scroll.held ? max(768.0, vp.width * 1.5) : max(384.0, vp.width * 0.6)) : 0
            let overscanY: Double = overflowsY ? (scroll.held ? max(768.0, vp.height * 1.5) : max(384.0, vp.height * 0.6)) : 0
            if overflowsX {
                let rawMinX = (offset.x - origin.x - overscanX).rounded(.down)
                let rawMaxX = (offset.x - origin.x + vp.width + overscanX).rounded(.up)
                if rawMaxX <= 0 {
                    // Pre-mounted ahead of viewport: pre-paint the leading edge so entering never flashes blank.
                    maxX = min(maxX, min(bounds.width, (vp.width + overscanX).rounded(.up)))
                } else if rawMinX >= bounds.width {
                    // Pre-mounted behind viewport: pre-paint the trailing edge.
                    minX = max(minX, max(0, (bounds.width - vp.width - overscanX).rounded(.down)))
                } else {
                    minX = max(minX, rawMinX)
                    maxX = min(maxX, rawMaxX)
                }
            }
            if overflowsY {
                let rawMinY = (offset.y - origin.y - overscanY).rounded(.down)
                let rawMaxY = (offset.y - origin.y + vp.height + overscanY).rounded(.up)
                if rawMaxY <= 0 {
                    // Pre-mounted below viewport: pre-paint the top edge so scrolling down into a tall table never flashes inkless.
                    maxY = min(maxY, min(bounds.height, (vp.height + overscanY).rounded(.up)))
                } else if rawMinY >= bounds.height {
                    // Pre-mounted above viewport: pre-paint the bottom edge so scrolling up into a tall table never flashes inkless.
                    minY = max(minY, max(0, (bounds.height - vp.height - overscanY).rounded(.down)))
                } else {
                    minY = max(minY, rawMinY)
                    maxY = min(maxY, rawMaxY)
                }
            }
        }
        guard validCount > 0, anyOverflow else { return nil }
        visibleDisplayRect = Rect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
        let clampedMinX = max(0, min(bounds.width - 1, minX))
        let clampedMinY = max(0, min(bounds.height - 1, minY))
        let clampedMaxX = max(clampedMinX + 1, min(bounds.width, maxX))
        let clampedMaxY = max(clampedMinY + 1, min(bounds.height, maxY))
        return Rect(x: clampedMinX, y: clampedMinY,
                    width: clampedMaxX - clampedMinX, height: clampedMaxY - clampedMinY)
    }

    /// Updates the tiled GPU viewport window on scroll without re-arranging or re-encoding the DisplayList.
    func updateScrollDisplayViewport(in scroll: WinUIScrollView) {
        guard !isLayoutOnly, hasNativeDisplayList, lastDisplayViewport != nil, !usesViewportDisplayList else { return }
        let scrolls = enclosingScrollViews
        if let viewport = scrollDisplayViewport(in: allocatedBounds, scrolls: scrolls) {
            updateViewportDisplayWindow(viewport)
        }
    }

    var visibleDisplayRect: Rect?
    private var lastVisibleDisplayRect: Rect?

    /// Active GPU DisplayList being collected by the currently arranging host panel.
    static var activeDisplayList: DisplayList?
    private var lastDisplayList: DisplayList?
    private(set) var lastDisplayViewport: Rect?
    private(set) var hasNativeDisplayList = false

    /// A flattened (`isLayoutOnly`) interactive descendant's hit rect in this host
    /// panel's coordinates, collected in paint (back-to-front) order during Arrange.
    struct FlattenedHitTarget {
        weak var view: WinUIView?
        let rect: Rect
        let hearing: Hearing
        var hasContextMenu: Bool = false

        func contains(_ point: Point) -> Bool {
            point.x >= rect.x && point.x <= rect.x + rect.width
                && point.y >= rect.y && point.y <= rect.y + rect.height
        }
    }

    static var activeHitTargets: [FlattenedHitTarget]?
    private(set) var flattenedHitTargets: [FlattenedHitTarget] = []
    private var flattenedTargetsHearing: Hearing = []
    private var flattenedTargetsHasContextMenu = false
    private var hoveredFlattenedTargets: [ObjectIdentifier: WinUIView] = [:]
    private weak var pressedFlattenedTarget: WinUIView?
    private weak var pressedFlattenedTapTarget: WinUIView?
    private var lastFlattenedPointerPoint: Point?

    override var effectiveNativeHearing: Hearing {
        hearing.union(flattenedTargetsHearing)
    }

    override var effectiveNativeContextMenuHearing: Bool {
        flattenedTargetsHasContextMenu
    }

    /// A layout container listening ONLY for `.pointer` (e.g. `.onHover`) without
    /// explicit `.contentShape`, painted box, GPU display list, or flattened hit targets
    /// stays hit-test-transparent over empty space (matching SwiftUI's mental model),
    /// letting clicks and scroll-wheel events pass through to views underneath while
    /// `PointerEntered`/`PointerExited` still bubble from hit-testable descendants.
    override var isPassivePointerHost: Bool {
        !(self is WinUILazyView)
            && effectiveNativeHearing == .pointer
            && !effectiveNativeContextMenuHearing
            && flattenedHitTargets.isEmpty
            && !hasNativeDisplayList
            && !boxHasInk
            && boxView == nil
            && sourceElement?.value(LayoutContract.hitShape.token) == nil
    }

    override func heardContextRequested(at point: Point) {
        for target in flattenedHitTargets.reversed() {
            guard let view = target.view, !view.isDetached, !view.isPooled,
                  target.hasContextMenu,
                  target.contains(point) else { continue }
            view.showFlattenedContextMenu(on: self, at: point)
            return
        }
        super.heardContextRequested(at: point)
    }

    override func heardTap(run: Int, at point: Point) {
        if !flattenedHitTargets.isEmpty {
            lastFlattenedPointerPoint = point
        }
        super.heardTap(run: run, at: point)
    }

    override func heard(_ heard: HeardInput) {
        if !flattenedHitTargets.isEmpty {
            if routeFlattenedInput(heard) {
                return
            }
        }
        super.heard(heard)
    }

    // A pointer can be inside several nested panels at once. Only a panel's own
    // exit or a change to its hit geometry ends hover on its flattened children.
    private struct WeakHoverHost { weak var panel: WinUILayoutView? }
    private static var hoverHosts: [WeakHoverHost] = []

    static func scrollFlattenedHover(in document: WinUIScrollDocument, by delta: Point) {
        hoverHosts.removeAll { $0.panel?.hoveredFlattenedTargets.isEmpty != false }
        for entry in hoverHosts {
            guard let panel = entry.panel, let point = panel.lastFlattenedPointerPoint else { continue }
            var ancestor: WinUILayoutView? = panel
            while let layout = ancestor {
                if layout === document {
                    // Reconcile membership without synthesizing continuous pointer motion.
                    panel.routeFlattenedInput(.pointer(.pointerEntered, Point(point.x + delta.x, point.y + delta.y)))
                    break
                }
                ancestor = (layout as? WinUIScrollDocument)?.scrollView ?? layout.placingLayout
            }
        }
    }

    @discardableResult
    private func routeFlattenedInput(_ heard: HeardInput) -> Bool {
        switch heard {
        case .pointer(let event, let point):
            if event != .pointerExited { lastFlattenedPointerPoint = point }
            switch event {
            case .pointerEntered, .pointerMoved:
                var nowInside: [ObjectIdentifier: (WinUIView, Rect)] = [:]
                for target in flattenedHitTargets {
                    guard let view = target.view, !view.isDetached, !view.isPooled,
                          target.hearing.contains(.pointer),
                          target.contains(point) else { continue }
                    nowInside[ObjectIdentifier(view)] = (view, target.rect)
                }
                if hoveredFlattenedTargets.isEmpty && !nowInside.isEmpty {
                    Self.hoverHosts.removeAll { $0.panel?.hoveredFlattenedTargets.isEmpty != false }
                    Self.hoverHosts.append(WeakHoverHost(panel: self))
                }
                for (id, prev) in hoveredFlattenedTargets where nowInside[id] == nil {
                    hoveredFlattenedTargets.removeValue(forKey: id)
                    if !prev.isDetached, !prev.isPooled, prev.isLayoutOnly {
                        prev.heard(.pointer(.pointerExited, point))
                    }
                }
                for (id, entry) in nowInside {
                    let local = Point(point.x - entry.1.x, point.y - entry.1.y)
                    if hoveredFlattenedTargets[id] == nil {
                        hoveredFlattenedTargets[id] = entry.0
                        entry.0.heard(.pointer(.pointerEntered, local))
                    } else if event == .pointerMoved {
                        entry.0.heard(.pointer(.pointerMoved, local))
                    }
                }
            case .pointerExited:
                let prev = hoveredFlattenedTargets
                hoveredFlattenedTargets.removeAll(keepingCapacity: true)
                for view in prev.values where !view.isDetached && !view.isPooled && view.isLayoutOnly {
                    view.heard(.pointer(.pointerExited, point))
                }
                pressedFlattenedTarget = nil
                pressedFlattenedTapTarget = nil
            case .pointerPressed:
                pressedFlattenedTarget = nil
                pressedFlattenedTapTarget = nil
                for target in flattenedHitTargets.reversed() {
                    guard let view = target.view, !view.isDetached, !view.isPooled,
                          target.contains(point) else { continue }
                    if pressedFlattenedTapTarget == nil, target.hearing.contains(.taps) {
                        pressedFlattenedTapTarget = view
                    }
                    if pressedFlattenedTarget == nil, target.hearing.contains(.pointer) {
                        pressedFlattenedTarget = view
                        let local = Point(point.x - target.rect.x, point.y - target.rect.y)
                        view.heard(.pointer(.pointerPressed, local))
                    }
                    if pressedFlattenedTarget != nil && pressedFlattenedTapTarget != nil { break }
                }
            case .pointerReleased:
                if let pressed = pressedFlattenedTarget, !pressed.isDetached, !pressed.isPooled {
                    let rect = flattenedHitTargets.last(where: { $0.view === pressed })?.rect ?? Rect(0, 0, 0, 0)
                    let local = Point(point.x - rect.x, point.y - rect.y)
                    pressed.heard(.pointer(.pointerReleased, local))
                }
                pressedFlattenedTarget = nil
            default:
                break
            }
        case .tap(let run):
            if let point = lastFlattenedPointerPoint {
                for target in flattenedHitTargets.reversed() {
                    guard let view = target.view, !view.isDetached, !view.isPooled,
                          target.hearing.contains(.taps),
                          target.contains(point) else { continue }
                    view.heard(.tap(run: run))
                    pressedFlattenedTapTarget = nil
                    return true
                }
            }
            if let tapTarget = pressedFlattenedTapTarget, !tapTarget.isDetached, !tapTarget.isPooled {
                tapTarget.heard(.tap(run: run))
                pressedFlattenedTapTarget = nil
                return true
            }
            pressedFlattenedTapTarget = nil
            return false
        default:
            break
        }
        return false
    }

    /// Marks this host panel's GPU `DisplayLayer` dirty so the next Arrange pass repaints it.
    /// Increments `localPaintGeneration` along the flattened ancestor chain so only the
    /// affected row invalidates its `cachedFlattenedSnapshot` rather than every sibling row.
    func invalidateDisplayList() {
        localPaintGeneration &+= 1
        if isLayoutOnly {
            if let parent = placingLayout {
                parent.invalidateDisplayList()
            } else {
                nearestNativeHost?.invalidateDisplayList()
            }
            return
        }
        if lastDisplayList == nil && nativeArrangePending { return }
        lastDisplayList = nil
        lastDisplayViewport = nil
        invalidateArrange()
    }

    /// Commits a host panel's GPU `DisplayList` to its C++ `DisplayLayer` (Direct2D + DirectWrite).
    func commitDisplayList(_ list: DisplayList) {
        if list.isEmpty {
            guard hasNativeDisplayList else { return }
            hasNativeDisplayList = false
            lastDisplayList = nil
            lastDisplayViewport = nil
            swiftomniui_winui_panel_clear_display_list(handle)
            syncNativeHearing()
            return
        }
        guard lastDisplayViewport != nil || list != lastDisplayList else { return }
        let wasNative = hasNativeDisplayList
        lastDisplayList = list
        lastDisplayViewport = nil
        hasNativeDisplayList = true
        if !wasNative { syncNativeHearing() }
        let observe = WinUIElement.workObserver
        let encodeStart = observe == nil ? 0 : WinUIFrameClock.monotonic()
        let encoded = list.encode()
        if let observe, let sourceElement {
            observe("displaylist-encode", sourceElement.type, WinUIFrameClock.monotonic() - encodeStart)
        }
        let commitStart = observe == nil ? 0 : WinUIFrameClock.monotonic()
        WinUIStrings.withCStrings(encoded.strings) { strings in
            encoded.ints.withUnsafeBufferPointer { ints in
                encoded.doubles.withUnsafeBufferPointer { doubles in
                    swiftomniui_winui_panel_set_display_list(
                        handle,
                        ints.baseAddress, Int32(ints.count),
                        doubles.baseAddress, Int32(doubles.count),
                        strings, Int32(encoded.strings.count))
                }
            }
        }
        if let observe, let sourceElement {
            observe("displaylist-commit", sourceElement.type, WinUIFrameClock.monotonic() - commitStart)
        }
    }

    /// Commits a virtualized container's batched GPU `DisplayList` to a fixed-coordinate
    /// tiled `DisplayLayer` pool, rendering only dirty/incoming GPU strips.
    func commitViewportDisplayList(_ list: DisplayList, viewport: Rect?) {
        guard !list.isEmpty, let viewport, viewport.width > 0, viewport.height > 0 else {
            guard hasNativeDisplayList else { return }
            hasNativeDisplayList = false
            lastDisplayList = nil
            lastDisplayViewport = nil
            swiftomniui_winui_panel_clear_display_list(handle)
            syncNativeHearing()
            return
        }
        if hasNativeDisplayList, lastDisplayViewport != nil, list == lastDisplayList {
            updateViewportDisplayWindow(viewport)
            return
        }
        let visible = visibleDisplayRect ?? viewport
        lastVisibleDisplayRect = visible
        let wasNative = hasNativeDisplayList
        lastDisplayList = list
        lastDisplayViewport = viewport
        hasNativeDisplayList = true
        if !wasNative { syncNativeHearing() }
        let observe = WinUIElement.workObserver
        let encodeStart = observe == nil ? 0 : WinUIFrameClock.monotonic()
        let encoded = list.encode()
        if let observe, let sourceElement {
            observe("displaylist-encode", sourceElement.type, WinUIFrameClock.monotonic() - encodeStart)
        }
        let commitStart = observe == nil ? 0 : WinUIFrameClock.monotonic()
        WinUIStrings.withCStrings(encoded.strings) { strings in
            encoded.ints.withUnsafeBufferPointer { ints in
                encoded.doubles.withUnsafeBufferPointer { doubles in
                    swiftomniui_winui_panel_set_viewport_display_list(
                        handle,
                        viewport.x, viewport.y, viewport.width, viewport.height,
                        visible.x, visible.y, visible.width, visible.height,
                        ints.baseAddress, Int32(ints.count),
                        doubles.baseAddress, Int32(doubles.count),
                        strings, Int32(encoded.strings.count))
                }
            }
        }
        if let observe, let sourceElement {
            observe("displaylist-commit", sourceElement.type, WinUIFrameClock.monotonic() - commitStart)
        }
    }

    /// Slides the active tile coverage window for an already-committed `DisplayList`
    /// without re-running layout or re-encoding commands (used when scrolling across
    /// an oversized mounted span > 12,288 DIP).
    func updateViewportDisplayWindow(_ viewport: Rect) {
        let visible = visibleDisplayRect ?? viewport
        guard hasNativeDisplayList, viewport.width > 0, viewport.height > 0,
              viewport != lastDisplayViewport || visible != lastVisibleDisplayRect else { return }
        lastDisplayViewport = viewport
        lastVisibleDisplayRect = visible
        swiftomniui_winui_panel_update_viewport_display_window(
            handle, viewport.x, viewport.y, viewport.width, viewport.height,
            visible.x, visible.y, visible.width, visible.height)
    }

    private func emitBoxIntoDisplayList(_ list: inout DisplayList, bounds: Rect) {
        let outline = BoxArithmetic.outline(box.shape)
        let fill = WinUIBrush(box.fill)
        let stroke = WinUIBrush(box.stroke)
        let width = BoxArithmetic.outlineWidth(stroke: box.stroke, width: box.width)
        guard fill.drawsInk || (stroke.drawsInk && width > 0) else { return }
        let size = LayoutSize(width: bounds.width, height: bounds.height)
        let fillBrush = fill.displayBrush(over: size)
        let strokeBrush = stroke.displayBrush(over: size)
        if outline == .ellipse {
            list.append(.ellipse(rect: bounds, fill: fillBrush, stroke: strokeBrush, strokeWidth: width, opacity: 1))
        } else {
            let r = outline.relay.radius
            list.append(.roundedRect(
                rect: bounds, topLeft: r, topRight: r, bottomRight: r, bottomLeft: r,
                fill: fillBrush, stroke: strokeBrush, strokeWidth: width, opacity: 1))
        }
    }

    /// The cut last written, over the size it was written at.
    private var cut: (outline: ContainerShape, width: Double, height: Double)?

    /// The elements the panel holds, in the order it draws them, back to front.
    private(set) var attachedChildren: [WinUIView] = []
    private var heldBox: WinUIShapeView?
    private var hasDetachedRecycledChild = false

    func noteRecycledChildDetached() {
        hasDetachedRecycledChild = true
    }
    private(set) var nativeArrangePending = false
    private(set) var allocatedBounds = Rect(0, 0, 0, 0)
    private var preparingBounds: Rect?
    private(set) var measurementHeight: Double?
    var contextBounds: Rect { preparingBounds ?? allocatedBounds }
    private var pendingChildren: [WinUIView]?
    private var childrenCommitPending = false

    init() {
        super.init(reportsAllocationFromArrange: true) { number in swiftomniui_winui_panel_make(number) }
    }

    init(flattened: Bool) {
        if flattened {
            super.init(gpuLeafReportsAllocationFromArrange: true) { number in swiftomniui_winui_panel_make(number) }
        } else {
            super.init(reportsAllocationFromArrange: true) { number in swiftomniui_winui_panel_make(number) }
        }
    }

    init(_ make: (_ number: Int64) -> SwiftOmniUIObjectRef?) {
        super.init(make)
        // A custom native factory need not use our MeasureOverride callback.
        hasNativeMeasurement = true
    }

    /// Puts `items` in the panel, in order, where they differ from the children it holds; whether they did.
    @discardableResult
    func setItems(_ items: [WinUILayoutItem]) -> Bool {
        let sameArrangement = !hasDetachedRecycledChild
            && items.count == self.items.count
            && zip(items, self.items).allSatisfy { $0.arranges(like: $1) }
        if sameArrangement,
           items.count == itemMeasurementRevisions.count,
           zip(items, itemMeasurementRevisions).allSatisfy({
               ($0.isFlatSlot ? Int($0.flatRevision) : $0.view.parentMeasurementRevision) == $1
           }) {
            return false
        }

        if !sameArrangement, !self.items.isEmpty {
            let surviving = Set(items.compactMap { $0.isFlatSlot ? nil : ObjectIdentifier($0.view) })
            for previous in self.items where !previous.isFlatSlot
                && !surviving.contains(ObjectIdentifier(previous.view))
                && previous.view.placingLayout === self {
                previous.view.placingLayout = nil
            }
        }
        self.items = items
        for item in items where !item.isFlatSlot && item.view.placingLayout !== self {
            item.view.placingLayout = self
        }
        if isLayoutOnly, items.contains(where: \.departing) { setLayoutOnly(false) }
        if !sameArrangement {
            let hadNative = hasNativeChildInSubtree
            refreshHasNativeChildInSubtree()
            if !isLayoutOnly || hadNative || hasNativeChildInSubtree {
                holdChildren()
            }
        }
        itemMeasurementRevisions = items.map { $0.isFlatSlot ? Int($0.flatRevision) : $0.view.parentMeasurementRevision }
        invalidateMeasurements()
        return true
    }

    /// Accepts a lazy child's measured extent publication and invalidates its place.
    func childExtentDidChange(_ child: WinUILazyView, skipNativeMeasureIfMeasuring: Bool = false) {
        // This exact retained child already invalidates the parent explicitly.
        // An unrelated item refresh must not rediscover its old revision.
        if let index = items.firstIndex(where: { $0.view === child }),
           itemMeasurementRevisions.indices.contains(index) {
            itemMeasurementRevisions[index] = child.parentMeasurementRevision
        }
        let ancestorIsMeasuring = isNativeMeasuring
            || (isLayoutOnly && (nearestNativeHost?.isNativeMeasuring == true || skipNativeMeasureIfMeasuring))
        if skipNativeMeasureIfMeasuring && ancestorIsMeasuring {
            measurementRevision &+= 1
            forgetMeasurements()
            if let parent = placingLayout, !(parent is WinUIScrollView) {
                parent.childExtentDidChange(child, skipNativeMeasureIfMeasuring: true)
            }
            return
        }
        invalidateMeasurements()
    }

    /// Whether this layout is a plain Swift-arranged panel that can host
    /// flattened (`isLayoutOnly`) descendant containers by lifting their native
    /// children into its own XAML Panel at accumulated coordinates.
    var canHostFlattenedChildren: Bool { false }

    /// The views the panel holds, in the order it draws them: every child's, unless a layout shows fewer.
    func heldViews() -> [WinUIView] {
        items.compactMap { $0.isFlatSlot ? nil : $0.view }
    }

    override func layoutOnlyChanged() {
        if isLayoutOnly {
            if hasNativeDisplayList, hasNativeHandle {
                hasNativeDisplayList = false
                lastDisplayList = nil
                lastDisplayViewport = nil
                swiftomniui_winui_panel_clear_display_list(handle)
            }
            if !attachedChildren.isEmpty || heldBox != nil {
                if WinUIView.arranging == 0, WinUIView.measuring == 0 {
                    holdNativeChildren([])
                    let previous = attachedChildren
                    attachedChildren = []
                    heldBox = nil
                    for view in previous { view.nativeParentChanged() }
                } else {
                    setChildren([])
                }
            }
        } else {
            hasNativeArrangement = false
            lastDisplayList = nil
            lastDisplayViewport = nil
            holdChildren()
            if clipCommands != nil {
                syncNativePathClip()
            } else if box.clips {
                cut = nil
                if allocatedBounds.width > 0 || allocatedBounds.height > 0 {
                    writeCut(width: allocatedBounds.width, height: allocatedBounds.height)
                }
            }
            if hasNativeHandle {
                swiftomniui_winui_invalidate_measure(layoutHandle)
                swiftomniui_winui_invalidate_arrange(layoutHandle)
            }
        }
    }

    private(set) var hasNativeChildInSubtree = false

    func refreshHasNativeChildInSubtree() {
        let next = items.contains { item in
            guard !item.isFlatSlot else { return false }
            let v = item.view
            guard !v.isDetached, !v.isPooled else { return false }
            if !v.isLayoutOnly { return true }
            return (v as? WinUILayoutView)?.hasNativeChildInSubtree == true
        }
        if next != hasNativeChildInSubtree {
            hasNativeChildInSubtree = next
            placingLayout?.refreshHasNativeChildInSubtree()
        }
        // A GPU DisplayLayer sits behind native XAML children, so a clipped,
        // dimmed, or 2D-transformed container that holds native descendants
        // must materialize natively so Composition applies those effects to them.
        if next, isLayoutOnly, (box.clips || hasPathClip || needsPureGpuSubtreeForFlattening),
           WinUIView.arranging == 0, WinUIView.measuring == 0 {
            setLayoutOnly(false)
        }
    }

    /// Collects real native views directly in drawing order, lifting children
    /// of layout-only containers into the same native host.
    func collectNativeViews(from proposed: [WinUIView], owner: WinUILayoutView, into result: inout [WinUIView]) {
        for view in proposed {
            guard !view.isDetached, !view.isPooled, !view.isHostedInRootOverlay else { continue }
            guard allowsNativeSafeBars || view.nativeSafeBarOwner == nil else { continue }
            if !view.isLayoutOnly {
                if !(owner.allowsNativeSafeBars && view.nativeSafeBarOwner === owner),
                   let host = view.nearestNativeHost, host !== owner, !host.isDetached, !host.isPooled {
                    continue
                }
                result.append(view)
            } else if let layout = view as? WinUILayoutView {
                layout.collectNativeViewsFromItems(owner: owner, into: &result)
            }
        }
    }

    /// Allocation-free walk over `items` for flattened layouts (avoids allocating
    /// a temporary `[WinUIView]` via `heldViews()` on every nested HStack/VStack/Grid).
    func collectNativeViewsFromItems(owner: WinUILayoutView, into result: inout [WinUIView]) {
        for item in items where !item.isFlatSlot {
            let view = item.view
            guard !view.isDetached, !view.isPooled, !view.isHostedInRootOverlay else { continue }
            guard allowsNativeSafeBars || view.nativeSafeBarOwner == nil else { continue }
            if !view.isLayoutOnly {
                if !(owner.allowsNativeSafeBars && view.nativeSafeBarOwner === owner),
                   let host = view.nearestNativeHost, host !== owner, !host.isDetached, !host.isPooled {
                    continue
                }
                result.append(view)
            } else if let layout = view as? WinUILayoutView {
                layout.collectNativeViewsFromItems(owner: owner, into: &result)
            }
        }
    }

    /// Holds the views this layout shows now.
    func holdChildren() {
        if isLayoutOnly {
            placingLayout?.holdChildren()
            return
        }
        setChildren(heldViews())
    }

    /// Holds `views` in the panel in this order, the one it draws them in, over the box.
    var allowsNativeSafeBars = false

    func setChildren(_ proposed: [WinUIView]) {
        var views: [WinUIView] = []
        if !isLayoutOnly {
            views.reserveCapacity(proposed.count)
            collectNativeViews(from: proposed, owner: self, into: &views)
        }
        let childrenChanged = views.count != attachedChildren.count || !zip(views, attachedChildren).allSatisfy({ $0 === $1 })
        let needsNativeSync = hasDetachedRecycledChild
        // Compare before deferring: an unchanged proposal completes no work,
        // and a return to the mounted list cancels an older pending replacement.
        guard boxView !== heldBox || childrenChanged || needsNativeSync else {
            pendingChildren = nil
            return
        }
        if WinUIView.arranging > 0 || WinUIView.measuring > 0 {
            pendingChildren = proposed
            guard !childrenCommitPending else { return }
            childrenCommitPending = true
            WinUIDoorbell.afterPass { [weak self] in
                guard let self else { return }
                self.childrenCommitPending = false
                let children = self.pendingChildren
                self.pendingChildren = nil
                guard !self.isDetached, !self.isPooled, let children else { return }
                self.setChildren(children)
            }
            return
        }
        pendingChildren = nil
        hasDetachedRecycledChild = false

        let handles: [SwiftOmniUIObjectRef?] = (boxView.map { [$0.presentationHandle] } ?? []) + views.map(\.presentationHandle)
        let previous = attachedChildren
        let attachmentObserver = self is WinUILazyView ? WinUIElement.workObserver : nil
        let attachmentStarted = attachmentObserver == nil ? 0 : WinUIFrameClock.monotonic()
        holdNativeChildren(handles)
        if let attachmentObserver, let sourceElement {
            attachmentObserver("rows-native-attach", sourceElement.type,
                               WinUIFrameClock.monotonic() - attachmentStarted)
        }
        // A dense lazy window can retain hundreds of seats. Membership checks
        // must not compare every old seat with every incoming seat per patch.
        if previous.isEmpty {
            for view in views { view.nativeParentChanged() }
        } else if views.isEmpty {
            for view in previous { view.nativeParentChanged() }
        } else if previous.count == 1, views.count == 1 {
            if previous[0] !== views[0] {
                previous[0].nativeParentChanged()
                views[0].nativeParentChanged()
            } else if needsNativeSync {
                views[0].nativeParentChanged()
            }
        } else {
            var prefix = 0
            let limit = min(previous.count, views.count)
            while prefix < limit && previous[prefix] === views[prefix] { prefix += 1 }
            var oldEnd = previous.count
            var newEnd = views.count
            while oldEnd > prefix && newEnd > prefix && previous[oldEnd - 1] === views[newEnd - 1] {
                oldEnd -= 1
                newEnd -= 1
            }
            if prefix == oldEnd && prefix == newEnd {
                if needsNativeSync {
                    for view in views { view.nativeParentChanged() }
                }
            } else if prefix == oldEnd {
                for index in prefix..<newEnd { views[index].nativeParentChanged() }
            } else if prefix == newEnd {
                for index in prefix..<oldEnd { previous[index].nativeParentChanged() }
            } else {
                var previousNumbers = Set<Int64>(minimumCapacity: oldEnd - prefix)
                for index in prefix..<oldEnd { previousNumbers.insert(previous[index].number) }
                var nextNumbers = Set<Int64>(minimumCapacity: newEnd - prefix)
                for index in prefix..<newEnd { nextNumbers.insert(views[index].number) }
                for index in prefix..<oldEnd where !nextNumbers.contains(previous[index].number) {
                    previous[index].nativeParentChanged()
                }
                for index in prefix..<newEnd where !previousNumbers.contains(views[index].number) {
                    views[index].nativeParentChanged()
                }
            }
        }
        attachedChildren = views
        heldBox = boxView
        // Native content must be attached before its size is queried again.
        // Invalidate on an actual child change, never on a deferred no-op.
        if childrenChanged || needsNativeSync { invalidateMeasurements() }
        invalidateArrange()
    }

    /// Commits a native child list after the normal identity and pass checks.
    /// Specialized compositing containers retain the same layout bookkeeping.
    func holdNativeChildren(_ handles: [SwiftOmniUIObjectRef?]) {
        swiftomniui_winui_panel_set_children(handle, handles, Int32(handles.count))
    }

    /// Updates background, outline, shape, and clip together so `paintBox()`
    /// and native child synchronization run at most once per patch.
    func setBox(fill: HostValue?, fillChanged: Bool,
                stroke: HostValue?, width: Double?, shape: HostValue?, clips: Bool, outlineChanged: Bool) {
        let actualFillChanged = fillChanged && box.fill != fill
        let actualOutlineChanged = outlineChanged
            && (box.stroke != stroke || box.width != width || box.shape != shape || box.clips != clips)
        guard actualFillChanged || actualOutlineChanged else { return }
        if actualFillChanged { box.fill = fill }
        let clipsChanged = actualOutlineChanged && box.clips != clips
        if actualOutlineChanged {
            box.stroke = stroke
            box.width = width
            box.shape = shape
            box.clips = clips
        }
        paintBox()
        if actualOutlineChanged,
           allocatedBounds.width > 0 || allocatedBounds.height > 0 || (clipsChanged && !clips) {
            writeCut(width: allocatedBounds.width, height: allocatedBounds.height)
        }
    }

    /// What fills the box: a colour or a brush; nil for nothing.
    func setBackground(_ value: HostValue?) {
        guard box.fill != value else { return }
        box.fill = value
        paintBox()
    }

    /// The box's outline, its shape, and whether it cuts what the layout shows to that shape.
    func setOutline(stroke: HostValue?, width: Double?, shape: HostValue?, clips: Bool) {
        guard box.stroke != stroke || box.width != width || box.shape != shape || box.clips != clips else { return }
        let clipsChanged = box.clips != clips
        box.stroke = stroke
        box.width = width
        box.shape = shape
        box.clips = clips
        paintBox()
        if allocatedBounds.width > 0 || allocatedBounds.height > 0 || (clipsChanged && !clips) {
            writeCut(width: allocatedBounds.width, height: allocatedBounds.height)
        }
    }

    /// Paint-only changes update the GPU DisplayLayer (or native boxView for
    /// unshaped safe-area-bleeding backgrounds) without allocating a child XAML shape.
    /// Design: docs/design/platforms/winui/drawing.md#a-box-and-its-brush
    private func paintBox() {
        let outline = BoxArithmetic.outline(box.shape)
        let fill = WinUIBrush(box.fill)
        let stroke = WinUIBrush(box.stroke)
        let width = BoxArithmetic.outlineWidth(stroke: box.stroke, width: box.width)

        let previousBoxView = boxView
        let wasLayoutOnly = isLayoutOnly
        let hasInk = fill.drawsInk || (stroke.drawsInk && width > 0)
        // Shaped, stroked, clipped, or non-bleeding inner boxes draw directly on
        // this panel's GPU DisplayLayer with zero WinUIShapeView COM controls.
        let safeArea = layoutSafeArea(in: safeAreaContext?.layout ?? allocatedBounds)
        let isRootOrSafeAreaPage = sourceElement?.parent == nil
            || nativeLayoutOwner != nil
            || rootSafeAreaContext != nil
            || safeArea.bounds != safeArea.layout
        let canBleedSafeArea = !canHostDisplayList
            || (!box.clips && clipCommands == nil && box.shape == nil && box.stroke == nil && isRootOrSafeAreaPage)
        if !hasInk || !canBleedSafeArea {
            boxView = nil
        } else {
            let ellipse = outline == .ellipse
            if boxView?.isEllipse != ellipse { boxView = WinUIShapeView(ellipse: ellipse) }
            boxView?.paint(radius: outline.relay.radius, fill: fill, stroke: stroke, width: width)
        }
        if (boxView != nil || (box.clips && hasNativeChildInSubtree)), isLayoutOnly,
           WinUIView.arranging == 0, WinUIView.measuring == 0 {
            setLayoutOnly(false)
        }
        if boxView != nil, previousBoxView == nil, WinUIView.arranging == 0, WinUIView.measuring == 0 {
            if hasNativeDisplayList, hasNativeHandle {
                hasNativeDisplayList = false
                lastDisplayList = nil
                lastDisplayViewport = nil
                swiftomniui_winui_panel_clear_display_list(handle)
            }
            for item in items where !item.isFlatSlot && item.view.isLayoutOnly {
                item.view.setLayoutOnly(false)
            }
        }
        if !isLayoutOnly, (boxView !== previousBoxView || wasLayoutOnly) {
            if wasLayoutOnly {
                holdChildren()
                placingLayout?.holdChildren()
                placingLayout?.invalidateArrange()
            } else if boxView != nil, previousBoxView == nil {
                holdChildren()
            } else {
                setChildren(pendingChildren ?? attachedChildren)
            }
        }
        if boxView == nil {
            invalidateDisplayList()
        }
        if !isLayoutOnly && !hearing.isEmpty {
            syncNativeHearing()
        }
    }

    /// Notifies any enclosing `WinUIScrollView` that a descendant layout was
    /// invalidated, so `safeAreaInset` clean-base checks never skip a dirty scroll subtree.
    func notifyEnclosingScrollViewSubtreeInvalidated() {
        if let scroll = self as? WinUIScrollView {
            scroll.subtreeInvalidationGen &+= 1
            return
        }
        var cursor: WinUILayoutView? = self
        while let current = cursor {
            if let doc = current as? WinUIScrollDocument {
                doc.scrollView?.subtreeInvalidationGen &+= 1
                return
            }
            if let scroll = current as? WinUIScrollView {
                scroll.subtreeInvalidationGen &+= 1
                return
            }
            cursor = current.placingLayout
        }
    }

    /// Resolves the window's root `WinUILayoutView` when it is live and driven by `WinUILayoutEngine`.
    private var enclosingEngineRoot: WinUILayoutView? {
        var cursor: WinUILayoutView? = self
        while let current = cursor {
            if let next = (current as? WinUIScrollDocument)?.scrollView
                ?? current.placingLayout
                ?? current.nativeLayoutOwner {
                cursor = next
                continue
            }
            if current.nativeContentOwner != nil { return nil }
            guard current.hasNativeArrangement,
                  current.allocatedBounds.width > 0, current.allocatedBounds.height > 0,
                  let win = current.sourceElement?.winUI.owningWindow,
                  win.content === current else {
                return nil
            }
            return current
        }
        return nil
    }

    /// Asks WinUI to arrange the children again: a place in the air lands in the pass it asks for.
    /// Once the window root is driven by `WinUILayoutEngine`, routes directly to pure-memory layout
    /// instead of waking XAML's `InvalidateArrange` / `UpdateLayout` loop.
    func invalidateArrange() {
        if isLayoutOnly {
            localPaintGeneration &+= 1
            if let parent = placingLayout {
                parent.invalidateArrange()
            } else {
                nearestNativeHost?.invalidateArrange()
            }
            return
        }
        notifyEnclosingScrollViewSubtreeInvalidated()
        // A new panel already owes XAML its first Arrange. Initial properties
        // and child attachment need no extra queued native invalidation per
        // wrapper in a lazy row. Once Arrange begins, writes can request the
        // next pass normally, including writes made inside that first pass.
        guard hasNativeArrangement else { return }
        guard !WinUILayoutUpdates.enqueue(self, measure: false) else { return }
        guard WinUIView.arranging == 0, WinUIView.measuring == 0 else {
            guard !nativeArrangePending else { return }
            nativeArrangePending = true
            WinUIDoorbell.afterPass { [weak self] in
                guard let self, !self.isDetached, self.nativeArrangePending else { return }
                self.nativeArrangePending = false
                self.invalidateArrange()
            }
            return
        }
        nativeArrangePending = false
        if !(self is WinUIScrollDocument), isBoundedSubtreeRoot, !hasNativeChildInSubtree {
            WinUILayoutEngine.shared.markDirty(self)
            return
        }
        swiftomniui_winui_invalidate_arrange(layoutHandle)
    }

    /// Whether this native layout has fixed outer dimensions so descendant measurement
    /// changes cannot alter its own outer size (allowing dirty-bit boundary pruning).
    private var isBoundedSubtreeRoot: Bool {
        guard !isLayoutOnly, hasNativeArrangement,
              allocatedBounds.width > 0, allocatedBounds.height > 0,
              !(self is WinUIScrollDocument),
              let element = sourceElement else {
            return false
        }
        let lv = element.layoutValues
        return lv.width != nil && lv.height != nil
    }

    /// Forgets the kept sizes and queues a pure-memory `WinUILayoutEngine` pass at fixed-bounds
    /// pure-GPU roots (bypassing upward XAML `InvalidateMeasure` cascades).
    func invalidateMeasurements(fromDescendant: Bool = false, allowEnginePrune: Bool = true) {
        guard WinUILayoutUpdates.visitNativeAncestors(self) else { return }
        if allowEnginePrune, fromDescendant && isBoundedSubtreeRoot && !hasNativeChildInSubtree {
            forgetMeasurements()
            measured = nil
            WinUILayoutEngine.shared.markDirty(self)
            return
        }
        invalidateOwnMeasurements()
        if self is WinUILazyView { return }
        if let parent = (self as? WinUIScrollDocument)?.scrollView ?? placingLayout {
            parent.invalidateMeasurements(fromDescendant: true, allowEnginePrune: allowEnginePrune)
        } else if let owner = nativeContentOwner {
            owner.invalidateMeasure()
            owner.placingLayout?.invalidateMeasurements(fromDescendant: true, allowEnginePrune: allowEnginePrune)
        }
    }

    /// One layout's caches and native pass, without revisiting a shared
    /// ancestor. A batch of independently loaded labels uses this once per
    /// affected layout while ordinary changes still recurse as above.
    func invalidateOwnMeasurements() {
        invalidateMeasure()
        // A panel whose DesiredSize stays unchanged (notably every SOUI-allocated
        // panel returning .zero from MeasureOverride) does not get IsArrangeDirty
        // set by XAML's Measure pass. Request Arrange explicitly so child frames
        // still update when this panel's own bounds do not move.
        invalidateArrange()
        // A promoted bar keeps its logical placingLayout, but its actual XAML
        // parent has an independent size cache. Invalidate both ownership paths
        // when descendants change, even before a new logical place is reported.
        (nativeSafeBarOwner as? WinUISafeAreaBarHost)?.invalidateOwnMeasurements()
        // Native page owners do not appear in placingLayout. Their placement
        // arithmetic must also refresh when a page's intrinsic size changes.
        // SplitView pane widths never depend on an inner column's content.
        if let owner = nativeLayoutOwner, !(owner is WinUISplitView) {
            owner.invalidateArrange()
        }
    }

    /// Native TextBlock.Loaded may arrive for many labels in the same pass.
    /// Refresh only the distinct layouts above labels whose measured sizes
    /// actually moved; a shared ancestor is invalidated exactly once.
    static func commitAttachedTextMeasurements(_ starting: [WinUIView]) {
        var visited: Set<ObjectIdentifier> = []
        for layout in starting {
            var next: WinUIView? = layout
            while let current = next {
                guard visited.insert(ObjectIdentifier(current)).inserted else { break }
                let parent: WinUIView? = (current as? WinUIScrollDocument)?.scrollView
                    ?? current.placingLayout ?? current.nativeContentOwner
                if !current.isDetached {
                    if let layout = current as? WinUILayoutView { layout.invalidateOwnMeasurements() }
                    else { current.invalidateMeasure() }
                }
                if current is WinUILazyView { break }
                next = parent
            }
        }
    }

    /// Forgets the sizes this layout keeps.
    func forgetMeasurements() {
        measurements.invalidate()
        layoutPlans.removeAll(keepingCapacity: true)
        proposedSizes.removeAll(keepingCapacity: true)
        forgetNativePreparation()
    }

    override func discardMeasurementResults() {
        super.discardMeasurementResults()
        forgetMeasurements()
    }

    private var nativeProbeGeneration: UInt64 = 0

    func intrinsicNativeProbeChangedPreparation() {
        nativeProbeGeneration &+= 1
        forgetNativePreparation()
    }

    func forgetNativePreparation() {
        hasSizing = false
    }

    /// Restore the real allocation without discarding other intrinsic proposals.
    override func prepareMeasure(width: Double, height: Double? = nil) {
        guard !isDetached, !isPooled else { return }
        precondition(!isNativeArranging, "an arranging panel cannot measure itself")
        let proposal = Self.normalized(ProposedViewSize(
            width: width.isFinite ? width : nil, height: height.flatMap { $0.isFinite ? $0 : nil }))
        // Measure already observes new constraints and native dirtiness. A
        // proposal change is not content invalidation: explicitly invalidating
        // here also dirties an ancestor that may currently be arranging us.
        nativePreparationDepth += 1
        defer { nativePreparationDepth -= 1 }
        if !isLayoutOnly {
            super.prepareMeasure(width: width, height: height)
        }
        if hasNativeProposals {
            let needsPrepare: Bool
            if !hasSizing || lastSizingWidth != proposal.width || lastSizingHeight != proposal.height {
                needsPrepare = true
            } else if let w = proposal.width, let h = proposal.height, w.isFinite, h.isFinite {
                // Both axes are finite: planBounds is Rect(0, 0, w, h) directly
                // without computing naturalSize across the subtree.
                needsPrepare = cachedLayoutPlan(in: Rect(0, 0, w, h)) == nil
            } else {
                needsPrepare = cachedLayoutPlan(in: planBounds(proposal: proposal, natural: naturalSize(proposal: proposal))) == nil
            }
            if needsPrepare {
                // An intrinsic probe can change a descendant's last native
                // proposal without changing this panel's own cached Measure.
                // Restore its child plan directly instead of forcing another
                // MeasureOverride and invalidating the native ancestor chain.
                let previousHeight = measurementHeight
                measurementHeight = proposal.height
                defer { measurementHeight = previousHeight }
                _ = prepareNaturalLayout(proposal: proposal)
                lastSizingWidth = proposal.width
                lastSizingHeight = proposal.height
                hasSizing = true
            }
        }
    }

    /// A new Arrange slot changes the child plan, not this panel's native
    /// measure contract. Remeasuring the panel here changes DesiredSize and
    /// dirties the parent whose Arrange is still in progress. At fractional
    /// display scales the parent then measures at its original constraint and
    /// repeats that change indefinitely.
    override func prepareAllocation(in bounds: Rect) {
        precondition(!isNativeArranging, "an arranging panel prepares its plan within its own phase")
        guard hasNativeProposals else { return }
        let bounds = Self.nativeRect(bounds)
        let room = arrangementRoom != nil && keepsDestinationWidth && !usesPresentedRoom
            ? activeArrangementRoom(in: bounds) : bounds
        if hasSizing, lastSizingWidth == room.width, lastSizingHeight == room.height,
           cachedLayoutPlan(in: room) != nil { return }
        let previousHeight = measurementHeight
        measurementHeight = bounds.height
        defer { measurementHeight = previousHeight }
        _ = prepareLayoutPlan(in: room, for: .allocation)
        lastSizingWidth = room.width
        lastSizingHeight = room.height
        hasSizing = true
    }

    /// A genuine native Measure owns this view's phase, even beneath an
    /// ancestor's Arrange. Global depths continue to protect tree mutations.
    func measure(width: Double, height: Double) -> LayoutSize {
        guard !isDetached, !isPooled else {
            return Self.nativeDesiredSize(LayoutSize(width: allocatedBounds.width, height: allocatedBounds.height))
        }
        return withNativeMeasure {
            let proposal = Self.normalized(ProposedViewSize(
                width: width.isFinite ? width : nil, height: height.isFinite ? height : nil))
            // An intrinsic probe from a native control (such as SplitView during
            // WindowContentSizing) must never prepare descendant native layouts
            // at an unconstrained or zero probe width, nor discard real plans.
            if Self.queryingSize > 0 {
                // Returning from MeasureOverride clears XAML's dirty flag. If
                // this attached panel still needs a real preparation pass,
                // re-request it so a probe cannot swallow pending layout work.
                if !hasSizing, isAttached { requestNativeMeasure() }
                let size = Self.nativeDesiredSize(naturalSize(proposal: proposal))
                let values = sourceElement?.winUI.resolvedLayoutValues ?? LayoutValues()
                let framed = values.sized(size, offered: proposal.width)
                let answer: LayoutSize
                if nativeLayoutOwner != nil || rootSafeAreaContext != nil {
                    answer = LayoutSize(width: proposal.width ?? framed.width, height: proposal.height ?? framed.height)
                } else if hasSwiftAllocation {
                    answer = .zero
                } else {
                    answer = framed
                }
                return Self.nativeDesiredSize(answer)
            }
            WinUILayoutUpdates.beganNativeMeasure(self)
            let previousHeight = measurementHeight
            measurementHeight = proposal.height
            defer {
                measurementHeight = previousHeight
            }

            let previous = (measured?.proposal == proposal ? measured?.size : nil)
                ?? (proposal.height == nil ? measurements.cachedSize(offering: proposal.width)
                    : proposedSizes.first(where: { $0.proposal == proposal })?.size)
            // XAML can enter Measure because a descendant became dirty, even
            // when this panel's arithmetic inputs did not change. A complete
            // plan measures those descendants and checks their revisions below;
            // throwing it away here repeats the whole retained lazy window.
            // Layouts without that dependency/preparation contract still need
            // to recompute when entered directly by their native owner.
            if nativePreparationDepth == 0 && !retainsArithmeticOnNativeMeasure { forgetMeasurements() }
            var size: LayoutSize?
            if hasNativeProposals {
                size = prepareNaturalLayout(proposal: proposal, needsNaturalSize: previous != nil)
            } else {
                // Lazy/native containers commit their own measurement geometry.
                let querying = Self.queryingSize
                Self.queryingSize = 0
                size = contentSize(proposal: proposal)
                Self.queryingSize = querying
            }
            lastSizingWidth = proposal.width
            lastSizingHeight = proposal.height
            hasSizing = true
            if let computed = size.map(Self.nativeDesiredSize) {
                if !contentSizeDependsOnHeight || proposal.height == nil {
                    measurements.store(computed, offering: proposal.width)
                }
                if let previous, previous != computed {
                    WinUIView.nativeSizeRevision &+= 1
                    // Native content can change outside a Swift property patch.
                    // Its new answer must reach cached parent arithmetic too;
                    // a global preparation counter alone leaves naturalSize stale
                    // until an unrelated write happens to invalidate that parent.
                    measurementRevision &+= 1
                    placingLayout?.invalidateMeasurements()
                }
                measured = (proposal, computed)
                let values = sourceElement?.winUI.resolvedLayoutValues ?? LayoutValues()
                let framed = values.sized(computed, offered: proposal.width)
                let answer: LayoutSize
                if nativeLayoutOwner != nil || rootSafeAreaContext != nil {
                    // A native page/window has already allocated these finite
                    // axes. Its DesiredSize must describe that allocation, just
                    // as its plan does. SOUI parents query naturalSize separately.
                    // Returning intrinsic extent here lets XAML choose another
                    // slot and then remeasure the page during its own Arrange.
                    answer = LayoutSize(width: proposal.width ?? framed.width, height: proposal.height ?? framed.height)
                } else if hasSwiftAllocation {
                    // The SOUI parent queries naturalSize itself and owns this
                    // panel's allocation, including animation samples. Publishing
                    // its destination as XAML DesiredSize would make ArrangeCore
                    // enlarge a smaller sample to that destination and clip it.
                    // Native-owned labels, pages and scroll documents still report
                    // the size that their actual native owner needs above/below.
                    answer = .zero
                } else {
                    answer = LayoutSize(width: min(framed.width, width), height: min(framed.height, height))
                }
                return Self.nativeDesiredSize(answer)
            }
            if nativeLayoutOwner != nil || rootSafeAreaContext != nil {
                return Self.nativeDesiredSize(LayoutSize(width: proposal.width ?? 0, height: proposal.height ?? 0))
            }
            return .zero
        }
    }

    static func normalized(_ proposal: ProposedViewSize) -> ProposedViewSize {
        func axis(_ value: Double?) -> Double? {
            value.map {
                precondition(!$0.isNaN, "a layout proposal cannot contain NaN")
                return Double(Float(max(0, $0)))
            }
        }
        return ProposedViewSize(width: axis(proposal.width), height: axis(proposal.height))
    }

    /// A native plan describes the rectangles XAML will actually receive.
    /// Computing descendants at a Double extent and then arranging their panel
    /// at its Float conversion can select different compression/wrapping and
    /// change a leaf's DesiredSize during every parent Arrange.
    static func nativeRect(_ rect: Rect) -> Rect {
        Rect(Double(Float(rect.x)), Double(Float(rect.y)),
             Double(Float(max(0, rect.width))), Double(Float(max(0, rect.height))))
    }

    /// An intrinsic extent is a requirement, rather than an offered slot.
    /// XAML consumes Float sizes: rounding a Double sum down can make a
    /// native button narrower than its own label, so TextBlock's Arrange
    /// toggles CharacterEllipsis at what should be a fully fitting width.
    /// Publish the smallest representable size that contains the requirement,
    /// and use that same answer in Swift arithmetic and native Measure.
    /// Proposals/positions keep their ordinary conversion in nativeRect.
    private static func nativeDesiredSize(_ size: LayoutSize) -> LayoutSize {
        func extent(_ value: Double) -> Double {
            let native = Float(value)
            return Double(native) < value ? Double(native.nextUp) : Double(native)
        }
        return LayoutSize(width: extent(size.width), height: extent(size.height))
    }

    private func planBounds(proposal: ProposedViewSize, natural: @autoclosure () -> LayoutSize) -> Rect {
        if let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite {
            return Self.nativeRect(Rect(0, 0, width, height))
        }
        let values = sourceElement?.winUI.resolvedLayoutValues ?? LayoutValues()
        let framed = values.sized(natural(), offered: proposal.width)
        return Self.nativeRect(Rect(0, 0, proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? framed.width,
                                    proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? framed.height))
    }

    /// A real finite slot can provide its own measurement answer after the
    /// existing native preparation. Other layouts size through their ideals.
    func readingPreparedNativeContentSize(in bounds: Rect) -> (() -> LayoutSize)? { nil }

    /// Unspecified axes follow the corrected intrinsic extent. Both a real
    /// MeasureOverride and a cached Measure restore the same completed plan.
    private func prepareNaturalLayout(proposal: ProposedViewSize, needsNaturalSize: Bool = false) -> LayoutSize? {
        if let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite {
            let slot = Rect(0, 0, width, height)
            if let read = readingPreparedNativeContentSize(in: slot) {
                _ = prepareLayoutPlan(in: slot)
                return read()
            }
            // A finite proposal already fixes the preparation slot. Prepare
            // children first (with queryingSize == 0) so an intrinsic probe
            // through a native container like SplitView cannot consume dirty
            // Measure flags on its detail pages before preparation runs.
            _ = prepareLayoutPlan(in: slot)
            // When the MeasureOverride return value does not depend on an
            // intrinsic size (root/native-owned pages or SOUI-allocated panels
            // without a prior cached size or wrapping a non-retaining native
            // template like SplitView), skip the post-preparation naturalSize
            // probe so we do not re-probe and double-prepare the subtree.
            if nativeLayoutOwner != nil || rootSafeAreaContext != nil {
                return nil
            }
            if hasSwiftAllocation && (!needsNaturalSize || items.contains(where: { !$0.view.retainsIntrinsicSizeAnswers })) {
                return nil
            }
            let generation = nativeProbeGeneration
            let current = naturalSize(proposal: proposal)
            if generation != nativeProbeGeneration {
                _ = prepareLayoutPlan(in: slot)
            }
            return current
        }
        // GeometryReader's ideal size (10x10) is independent of its content;
        // preparing a subtree (such as ScrollViewReader -> LazyVStack) at an
        // invented 10px width during an unconstrained measure crushes wrapped
        // text to zero width and explodes line layout.
        if sourceElement?.isGeometryReader == true, proposal.width == nil {
            return naturalSize(proposal: proposal)
        }
        for _ in 0..<Self.maximumPreparationPasses {
            let size = naturalSize(proposal: proposal)
            let bounds = planBounds(proposal: proposal, natural: size)
            _ = prepareLayoutPlan(in: bounds)
            let generation = nativeProbeGeneration
            let current = naturalSize(proposal: proposal)
            if planBounds(proposal: proposal, natural: current) == bounds {
                // A missing intrinsic answer measured the live XAML child.
                // Restore the chosen constraints before returning Measure.
                if generation == nativeProbeGeneration { return current }
            }
        }
        let generation = nativeProbeGeneration
        let current = naturalSize(proposal: proposal)
        if generation != nativeProbeGeneration {
            _ = prepareLayoutPlan(in: planBounds(proposal: proposal, natural: current))
        }
        return current
    }

    private func keepLayoutPlan(in bounds: Rect, proposals: [NativeProposal]) {
        WinUILayoutUpdates.readLayoutCache(self)
        layoutPlans.removeAll { $0.bounds == bounds }
        if layoutPlans.count == 4 { layoutPlans.removeFirst() }
        let safeArea = usesSafeAreaForLayout ? layoutSafeArea(in: bounds) : SafeAreaContext(bounds: Rect(0, 0, 0, 0))
        layoutPlans.append(LayoutPlan(
            bounds: bounds, revision: measurementRevision, hierarchy: hierarchyRevision,
            values: sourceElement?.winUI.resolvedLayoutValues ?? LayoutValues(),
            safeArea: safeArea, proposals: proposals,
            dependencies: proposals.compactMap { $0.view.map { Dependency($0) } }))
    }

    private func cachedLayoutPlan(in bounds: Rect) -> LayoutPlan? {
        WinUILayoutUpdates.readLayoutCache(self)
        // There is at most one plan per rectangle. A fresh drag position is
        // usually a miss, so avoid resolving the native page's safe area twice.
        guard let plan = layoutPlans.first(where: { $0.bounds == bounds }),
              plan.revision == measurementRevision, plan.hierarchy == hierarchyRevision,
              plan.values == (sourceElement?.winUI.resolvedLayoutValues ?? LayoutValues()),
              (!usesSafeAreaForLayout || plan.safeArea == layoutSafeArea(in: bounds)),
              plan.dependencies.allSatisfy({ $0.isCurrent })
        else { return nil }
        return plan
    }

    private func completedLayoutPlan(in bounds: Rect) -> LayoutPlan {
        if let plan = cachedLayoutPlan(in: bounds) { return plan }
        let previousBounds = preparingBounds
        preparingBounds = bounds
        let proposals = Self.querySize { makeLayoutPlan(in: bounds) }.map {
            NativeProposal(view: $0.view, place: Self.nativeRect($0.place))
        }
        preparingBounds = previousBounds
        keepLayoutPlan(in: bounds, proposals: proposals)
        return layoutPlans.last!
    }

    private func prepareLayoutPlan(in bounds: Rect, for preparation: Preparation = .measure) -> LayoutPlan {
        prepareLayoutContent(in: bounds, measuringNative: preparation == .measure)
        var plan = completedLayoutPlan(in: bounds)
        guard preparation == .measure else {
            restoreLayoutContext(in: plan.bounds, proposals: plan.proposals)
            return plan
        }
        for _ in 0..<Self.maximumPreparationPasses {
            let before = WinUIView.nativeSizeRevision
            let revision = measurementRevision
            prepareChildren(plan, for: preparation)
            if before == WinUIView.nativeSizeRevision && revision == measurementRevision
                && plan.dependencies.allSatisfy({ $0.isCurrent }) {
                // completedLayoutPlan already cached this exact plan. Preparing
                // unchanged children does not require recreating every weak
                // dependency (including native attachment queries) again.
                // Dense lazy rows reach this path in both Measure and Arrange.
                return plan
            }
            // A detached or pooled dependency cannot become current on retry.
            // Retrying across nested layouts multiplies passes exponentially.
            if plan.dependencies.contains(where: { $0.view == nil || $0.view?.isDetached == true || $0.view?.isPooled == true }) {
                return plan
            }
            // Preparation may resolve an attached template or inherited font.
            // Recompute before giving those child rectangles to Arrange.
            forgetMeasurements()
            prepareLayoutContent(in: bounds, measuringNative: preparation == .measure)
            let nextPlan = completedLayoutPlan(in: bounds)
            if before == WinUIView.nativeSizeRevision,
               nextPlan.proposals.count == plan.proposals.count,
               zip(nextPlan.proposals, plan.proposals).allSatisfy({ $0.view === $1.view && $0.place == $1.place }) {
                return nextPlan
            }
            plan = nextPlan
        }
        return plan
    }

    /// Whether `prepareChildren` can skip measuring an already-clean child at `place`.
    func shouldSkipPreparedChild(_ view: WinUIView, at place: Rect) -> Bool { false }

    private func prepareChildren(_ plan: LayoutPlan, for preparation: Preparation) {
        let querying = Self.queryingSize
        let previousBounds = preparingBounds
        Self.queryingSize = 0
        preparingBounds = plan.bounds
        restoreLayoutContext(in: plan.bounds, proposals: plan.proposals)
        defer { Self.queryingSize = querying; preparingBounds = previousBounds }
        // These rectangles are layout destinations. TravellingPlaces may
        // select a different presentation slot when the child is placed.
        // Recursing into that destination here, then preparing the actual
        // slot in WinUIView.layout, alternates a TextBox's native Measure
        // constraint on every Arrange and keeps XAML's ancestors dirty.
        // Allocation prepares this panel's plan and context only; each child
        // prepares its actual slot immediately before its own native Arrange.
        guard preparation == .measure else { return }
        for proposal in plan.proposals {
            guard let view = proposal.view else { continue }
            // A promoted bar remains an arithmetic dependency of its logical
            // page. Its actual XAML owner alone selects the native proposal.
            guard view.nativeSafeBarOwner == nil || view.nativeSafeBarOwner === self else { continue }
            // Pure flattened subtrees have zero native XAML UIElements to prepare;
            // `WinUIView.layout(_:)` sets their context and `arrangeFlattened`
            // prepares their exact allocation plan directly during Arrange.
            if view.isLayoutOnly {
                guard let layout = view as? WinUILayoutView, layout.hasNativeChildInSubtree else { continue }
            }
            if shouldSkipPreparedChild(view, at: proposal.place) { continue }
            if view.nativeSafeBarOwner == nil {
                view.setLayoutContext(context(for: view, at: proposal.place).ignoring(view.sourceElement?.ignoresSafeArea))
            }
            let room = view.wordsRoom ?? proposal.place
            view.prepareMeasure(width: room.width, height: room.height)
        }
    }

    /// The width of the place this layout was last put in; nil before its first.
    var standsAt: Double?

    /// The natural size last measured and its complete native proposal.
    private var measured: (proposal: ProposedViewSize, size: LayoutSize)?
    /// Intrinsic answers and native allocation are separate. Cache both axes
    /// for Custom Layout without changing width-based shared arithmetic.
    func naturalSize(width: Double?) -> LayoutSize {
        naturalSize(proposal: ProposedViewSize(width: width))
    }

    func naturalSize(proposal: ProposedViewSize) -> LayoutSize {
        WinUILayoutUpdates.measured(self)
        let proposal = Self.normalized(proposal)
        func compute() -> LayoutSize {
            Self.sizings += 1
            return Self.nativeDesiredSize(Self.querySize { contentSize(proposal: proposal) })
        }
        guard retainsIntrinsicSizeAnswers else { return compute() }
        if !contentSizeDependsOnHeight || proposal.height == nil {
            return measurements.size(offering: proposal.width, measure: compute)
        }
        if let kept = proposedSizes.first(where: { $0.proposal == proposal }) { return kept.size }
        let revision = measurementRevision
        let size = compute()
        if revision == measurementRevision {
            if proposedSizes.count == 4 { proposedSizes.removeFirst() }
            proposedSizes.append((proposal, size))
        }
        return size
    }

    /// How many times a layout has sized its children - what a test counts.
    static var sizings = 0

    /// Descendant arrangements in this pass receive the parent's geometry sample.
    var isArrangingPresentation = false

    /// Answers WinUI's arrange: places the box and every child in `width` by `height` DIPs, inside the pass.
    func arrange(width: Double, height: Double) {
        guard !isDetached, !isPooled else { return }
        if WinUIView.arranging == 0, !WinUILayoutEngine.shared.runningPass {
            WinUILayoutEngine.shared.beginPass()
        }
        hasNativeArrangement = true
        let bounds = Self.nativeRect(Rect(0, 0, width, height))
        let nativeRoomChanged = !isNativeArranging && placingLayout == nil
            && allocatedBounds.width > 0 && allocatedBounds.height > 0
            && (allocatedBounds.width != bounds.width || allocatedBounds.height != bounds.height)
        if nativeRoomChanged { WinUIView.allocatingNativeRoom += 1 }
        defer { if nativeRoomChanged { WinUIView.allocatingNativeRoom -= 1 } }
        commitNativeAllocation(width: width, height: height)
        withNativeArrange {
            nativeArrangePending = false
            WinUILayoutUpdates.beganNativeArrange(self)
            allocatedBounds = bounds
            let room = activeArrangementRoom(in: bounds)
            let previousHeight = measurementHeight
            measurementHeight = bounds.height
            let previousPlan = activeLayoutPlan
            defer {
                measurementHeight = previousHeight
                activeLayoutPlan = previousPlan
                isArrangingPresentation = false
            }
            if hasNativeProposals {
                // Final bounds can differ from Measure, including one physical
                // pixel of native Grid rounding. Prepare descendants' slots
                // without replacing any SOUI panel's native measure result.
                activeLayoutPlan = prepareLayoutPlan(in: room, for: .allocation)
                lastSizingWidth = room.width
                lastSizingHeight = room.height
                hasSizing = true
            }
            let previousDisplayList = Self.activeDisplayList
            Self.activeDisplayList = canHostDisplayList ? DisplayList() : nil
            defer { Self.activeDisplayList = previousDisplayList }
            let previousHitTargets = Self.activeHitTargets
            Self.activeHitTargets = canHostFlattenedChildren ? [] : nil
            defer { Self.activeHitTargets = previousHitTargets }
            if let boxView {
                boxView.layout(backgroundBounds(in: bounds))
            } else if Self.activeDisplayList != nil {
                emitBoxIntoDisplayList(&Self.activeDisplayList!, bounds: bounds)
            }
            writeCut(width: width, height: height)
            arrange(in: room)
            holdDeparting()
            if let targets = Self.activeHitTargets {
                flattenedHitTargets = targets
                if !hoveredFlattenedTargets.isEmpty {
                    let pt = lastFlattenedPointerPoint
                    var stillInside: Set<ObjectIdentifier> = []
                    if let pt {
                        for target in targets where target.hearing.contains(.pointer) && target.contains(pt) {
                            if let v = target.view, !v.isDetached, !v.isPooled, v.isLayoutOnly {
                                stillInside.insert(ObjectIdentifier(v))
                            }
                        }
                    }
                    let exitPt = pt ?? Point(x: -1, y: -1)
                    for (id, prev) in hoveredFlattenedTargets where !stillInside.contains(id) {
                        hoveredFlattenedTargets.removeValue(forKey: id)
                        if !prev.isDetached, !prev.isPooled, prev.isLayoutOnly {
                            prev.heard(.pointer(.pointerExited, exitPt))
                        }
                    }
                }
                var needed: Hearing = []
                var needsContextMenu = false
                for target in targets {
                    if target.hearing.contains(.taps) {
                        needed.formUnion([.taps, .pointer])
                    } else if target.hearing.contains(.pointer) {
                        needed.insert(.pointer)
                    }
                    if target.hasContextMenu {
                        needsContextMenu = true
                    }
                }
                if needed != flattenedTargetsHearing || needsContextMenu != flattenedTargetsHasContextMenu {
                    flattenedTargetsHearing = needed
                    flattenedTargetsHasContextMenu = needsContextMenu
                    syncNativeHearing()
                }
            }
            if let list = Self.activeDisplayList {
                if usesViewportDisplayList {
                    commitViewportDisplayList(list, viewport: displayListViewport(in: bounds))
                } else {
                    let scrolls = enclosingScrollViews
                    if !scrolls.isEmpty, let viewport = scrollDisplayViewport(in: bounds, scrolls: scrolls) {
                        for scroll in scrolls { scroll.registerViewportTiledPanel(self) }
                        commitViewportDisplayList(list, viewport: viewport)
                    } else {
                        commitDisplayList(list)
                    }
                }
            }
        }
    }

    /// Whether this flattened (`isLayoutOnly`, no native descendants) layout can
    /// place its children directly in `bounds` without allocating a `LayoutPlan`,
    /// `[NativeProposal]`, or `[Dependency]` snapshot.
    func canArrangeFlattenedDirectly(in bounds: Rect) -> Bool { false }

    /// Direct placement for pure flattened containers when `canArrangeFlattenedDirectly` returns true.
    func arrangeFlattenedDirect(in bounds: Rect) {}

    /// Arranges a flattened (`isLayoutOnly`) container directly inside its
    /// nearest native host's Arrange pass, without any XAML ArrangeOverride.
    func arrangeFlattened(in bounds: Rect) {
        let bounds = Self.nativeRect(bounds)
        allocatedBounds = bounds
        let origin = flattenedOriginInHost
        let canUseRowSnapshot = placingLayout is WinUILazyView && Self.activeDisplayList != nil
        if canUseRowSnapshot, let snap = cachedFlattenedSnapshot,
           snap.origin == origin, snap.width == bounds.width, snap.height == bounds.height,
           snap.revision == measurementRevision, snap.hierarchy == hierarchyRevision,
           snap.paintGen == localPaintGeneration {
            allocatedBounds = bounds
            Self.activeDisplayList!.items.append(contentsOf: snap.items)
            if !snap.hits.isEmpty {
                Self.activeHitTargets?.append(contentsOf: snap.hits)
            }
            return
        }
        let itemStart = canUseRowSnapshot ? Self.activeDisplayList!.items.count : 0
        let hitStart = canUseRowSnapshot ? (Self.activeHitTargets?.count ?? 0) : 0
        let previousSawNative = Self.flattenedSawNativeDescendant
        if canUseRowSnapshot { Self.flattenedSawNativeDescendant = false }
        withNativeArrange {
            allocatedBounds = bounds
            let room = activeArrangementRoom(in: bounds)
            let previousHeight = measurementHeight
            measurementHeight = room.height
            let previousPlan = activeLayoutPlan
            defer {
                measurementHeight = previousHeight
                activeLayoutPlan = previousPlan
                isArrangingPresentation = false
            }
            let direct = !hasNativeChildInSubtree && canArrangeFlattenedDirectly(in: room)
            if hasNativeProposals && !direct {
                activeLayoutPlan = prepareLayoutPlan(in: room, for: .allocation)
                lastSizingWidth = room.width
                lastSizingHeight = room.height
                hasSizing = true
            }
            let hostBounds = Rect(x: origin.x, y: origin.y, width: bounds.width, height: bounds.height)
            let hasList = Self.activeDisplayList != nil
            let effectiveAlpha = effectiveOpacity
            let suppressedList: DisplayList?
            if hasList && effectiveAlpha <= 0 {
                suppressedList = Self.activeDisplayList
                Self.activeDisplayList = nil
            } else {
                suppressedList = nil
            }
            let emitToList = Self.activeDisplayList != nil
            let pushedTransform = emitToList && hasNonIdentity2DTransform
            if pushedTransform {
                let cx = hostBounds.x + drawing.pivotX * hostBounds.width
                let cy = hostBounds.y + drawing.pivotY * hostBounds.height
                Self.activeDisplayList!.append(
                    .pushTransform(centerX: cx, centerY: cy, scaleX: drawing.scaleX, scaleY: drawing.scaleY, rotation: drawing.rotation))
            }
            let pushedOpacity = emitToList && effectiveAlpha < 1
            if pushedOpacity {
                Self.activeDisplayList!.append(.pushOpacity(rect: hostBounds, opacity: effectiveAlpha))
            }
            // Emit the container's own box BEFORE pushing its clip: the box itself is
            // already drawn with its own rounded-rect outline, so it must not trigger
            // a redundant D2D PushLayer on its own corners.
            if boxHasInk, Self.activeDisplayList != nil {
                emitBoxIntoDisplayList(&Self.activeDisplayList!, bounds: hostBounds)
            }
            let clipShape = Self.activeDisplayList != nil ? displayClipShape(in: hostBounds) : nil
            if let clipShape {
                Self.activeDisplayList!.append(.pushClip(clipShape))
            }
            let engine = WinUILayoutEngine.shared
            let prevClip = engine.currentWindowClip
            let prevOpacity = engine.currentOpacity
            if engine.runningPass {
                if box.clips {
                    let ownClip = Rect(
                        x: engine.currentWindowOrigin.x + hostBounds.x,
                        y: engine.currentWindowOrigin.y + hostBounds.y,
                        width: hostBounds.width,
                        height: hostBounds.height)
                    engine.currentWindowClip = prevClip.map { a in
                        let x0 = max(a.x, ownClip.x), y0 = max(a.y, ownClip.y)
                        let x1 = min(a.x + a.width, ownClip.x + ownClip.width)
                        let y1 = min(a.y + a.height, ownClip.y + ownClip.height)
                        return Rect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
                    } ?? ownClip
                }
                engine.currentOpacity = prevOpacity * opacity * placedOpacity
            }
            if direct {
                arrangeFlattenedDirect(in: room)
            } else {
                arrange(in: room)
            }
            if engine.runningPass {
                engine.currentWindowClip = prevClip
                engine.currentOpacity = prevOpacity
            }
            holdDeparting()
            if clipShape != nil {
                Self.activeDisplayList!.append(.popClip)
            }
            if pushedOpacity {
                Self.activeDisplayList!.append(.popOpacity)
            }
            if pushedTransform {
                Self.activeDisplayList!.append(.popTransform)
            }
            if let suppressedList {
                Self.activeDisplayList = suppressedList
            }
        }
        if canUseRowSnapshot {
            let sawNative = Self.flattenedSawNativeDescendant
            Self.flattenedSawNativeDescendant = previousSawNative || sawNative
            if !sawNative {
                let items = Array(Self.activeDisplayList!.items[itemStart...])
                let hits = Self.activeHitTargets.map { Array($0[hitStart...]) } ?? []
                cachedFlattenedSnapshot = FlattenedRowSnapshot(
                    origin: origin, width: bounds.width, height: bounds.height,
                    revision: measurementRevision, hierarchy: hierarchyRevision,
                    paintGen: localPaintGeneration,
                    items: items, hits: hits)
            } else {
                cachedFlattenedSnapshot = nil
            }
        }
    }

    /// The size this layout is bound for while its own place travels.
    private(set) var arrangementRoom: LayoutSize?

    /// A GeometryReader in the layout flow needs the room currently on screen.
    var usesPresentedRoom = false

    var isSamplingAllocatedRoom: Bool {
        guard usesPresentedRoom, let destination = arrangementRoom else { return false }
        return destination.width != allocatedBounds.width || destination.height != allocatedBounds.height
    }

    var receivesPresentedRoom: Bool {
        guard WinUIScrollView.travellingViewportCount > 0 else { return false }
        return placingLayout?.passesPresentedRoom == true || placingLayout?.receivesPresentedRoom == true
    }

    var passesPresentedRoom: Bool { false }

    /// Whether children stay laid out at the destination width for the entire
    /// placement animation, including when their own animations have ended.
    var keepsDestinationWidth: Bool { false }
    var shouldArrangeInDestinationRoom: Bool { false }

    var followsBottomPlacement: Bool {
        guard WinUIView.activePlacementBottomCount > 0 else { return false }
        var view: WinUIView? = self
        while let current = view {
            if current.placementBottom != nil { return true }
            view = current.placingLayout
        }
        return false
    }

    func activeArrangementRoom(in bounds: Rect) -> Rect {
        guard arrangementRoom != nil || (keepsDestinationWidth && nativeContentOwner is WinUIButtonView) else {
            return bounds
        }
        // A reader's closure lays out content from its allocated frame.
        // Giving its wrappers the destination first can clip the old content
        // before that frame arrives and updates the reader's drawing.
        guard !usesPresentedRoom, !receivesPresentedRoom else { return bounds }
        if keepsDestinationWidth, arrangementRoom == nil,
           let change = (nativeContentOwner as? WinUIButtonView)?.remainingLabelWidthChange {
            return Rect(0, 0, max(0, bounds.width + change), bounds.height)
        }
        guard let destination = arrangementRoom else { return bounds }
        // A caption can finish its own transition before the enclosing stack
        // lands. Keep the width that fits the caption for the stack's whole
        // journey, including when the spring passes through that width.
        let keepsWidth = keepsDestinationWidth
        let heightDiffers = abs(destination.height - bounds.height) > 0.5
        let widthDiffers = abs(destination.width - bounds.width) > 0.5
        if (heightDiffers || (!keepsWidth && widthDiffers)) && shouldArrangeInDestinationRoom {
            // A bottom-aligned branch grows upward as its actual room grows.
            let height = followsBottomPlacement ? min(bounds.height, destination.height) : destination.height
            return Rect(x: 0, y: 0, width: destination.width, height: height)
        }
        if keepsWidth {
            return Rect(x: 0, y: 0, width: destination.width, height: bounds.height)
        }
        if widthDiffers || heightDiffers { arrangementRoom = nil }
        return bounds
    }

    private(set) var destinationOrigin: Point?

    override func travels(to destination: Rect?) {
        destinationOrigin = destination.map { Point(x: $0.x, y: $0.y) }
        arrangementRoom = destination.map {
            let room = Self.nativeRect($0)
            return LayoutSize(width: room.width, height: room.height)
        }
    }

    /// Stands every child riding its removal transition where it last stood: it takes no room, but WinUI
    /// arranges each child it draws in every pass, and its transition draws over that place.
    func holdDeparting() {
        for item in items where item.departing { item.view.layout(item.view.placedFrame) }
    }

    /// A layout skipped with its children hides from assistive technology all that stands in it.
    override func setAccessibility(_ words: AccessibilityWords) {
        super.setAccessibility(words)
        swiftomniui_winui_panel_hide_children(handle, words.presence == .hiddenWithChildren)
    }

    /// Builds the GPU `DisplayClipShape` for this flattened container in host
    /// coordinates, supporting rectangles, rounded rectangles (uniform or uneven),
    /// capsules, circles, ellipses, and custom `Path` clips.
    private func displayClipShape(in hostBounds: Rect) -> DisplayClipShape? {
        if let commands = clipCommands {
            return .path(rect: hostBounds, commands: commands, evenOdd: clipEvenOdd)
        }
        guard box.clips else { return nil }
        switch BoxArithmetic.outline(box.shape) {
        case .rectangle:
            return .rect(hostBounds)
        case .roundedRectangle(let r):
            let fitted = BoxArithmetic.fitted(r, width: hostBounds.width, height: hostBounds.height).width
            return fitted > 0
                ? .roundedRect(rect: hostBounds, topLeft: fitted, topRight: fitted, bottomRight: fitted, bottomLeft: fitted)
                : .rect(hostBounds)
        case .capsule:
            let r = min(hostBounds.width, hostBounds.height) * 0.5
            return r > 0
                ? .roundedRect(rect: hostBounds, topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
                : .rect(hostBounds)
        case .unevenRoundedRectangle(let corners):
            let radii = BoxArithmetic.clockwise(corners)
            if radii.allSatisfy({ $0 <= 0 }) {
                return .rect(hostBounds)
            }
            return .roundedRect(rect: hostBounds, topLeft: radii[0], topRight: radii[1], bottomRight: radii[2], bottomLeft: radii[3])
        case .ellipse:
            return .ellipse(hostBounds)
        case .circle:
            let diameter = min(hostBounds.width, hostBounds.height)
            let cx = hostBounds.x + (hostBounds.width - diameter) * 0.5
            let cy = hostBounds.y + (hostBounds.height - diameter) * 0.5
            return .ellipse(Rect(x: cx, y: cy, width: diameter, height: diameter))
        }
    }

    /// Cuts what the layout shows to its outline at its size, written only where it differs.
    func writeCut(width: Double, height: Double) {
        guard clipCommands == nil, !isLayoutOnly else { return }
        let outline = box.clips ? BoxArithmetic.outline(box.shape) : .rectangle
        let clipping = box.clips
        let wanted = clipping ? (outline, width, height) : nil
        guard wanted?.0 != cut?.outline || wanted?.1 != cut?.width || wanted?.2 != cut?.height else { return }

        cut = wanted
        swiftomniui_winui_set_clip(handle, clipping, outline.relay.outline, outline.relay.radius, width, height)
    }

    /// The room the children take for the width offered, in DIPs.
    func contentSize(width: Double?) -> LayoutSize {
        .zero
    }

    func backgroundBounds(in bounds: Rect) -> Rect {
        guard !box.clips, clipCommands == nil, box.shape == nil, box.stroke == nil else { return bounds }
        // An unshaped background fills the adjacent safe-area strips while the
        // layout and its children keep their original allocation.
        return layoutSafeArea(in: bounds).bounds
    }

    private struct SafeAreaInput: Equatable {
        let bounds: EdgeInsets
        let container: EdgeInsets
        let keyboard: EdgeInsets
        let consumed: EdgeInsets
    }
    private var lastSafeAreaInput: SafeAreaInput?

    /// Whether this layout's intrinsic size or child placement arithmetic
    /// depends on `safeAreaContext`. Pure stacks and grids only forward safe
    /// area to descendants during Arrange (or extend an unshaped background).
    var usesSafeAreaForLayout: Bool { true }

    override func safeAreaChanged() {
        if let ctx = safeAreaContext,
           ctx.bounds == ctx.layout, ctx.container == ctx.layout, ctx.keyboard == ctx.layout,
           let last = lastSafeAreaInput,
           last.bounds == EdgeInsets(0), last.container == EdgeInsets(0), last.keyboard == EdgeInsets(0),
           last.consumed == ctx.consumed {
            return
        }
        // Safe-area context is Swift layout input, invisible to XAML's cached
        // Arrange rectangle. A page swap can change it at the same size. Ask
        // this panel to propagate the new region even when no resize occurs.
        // Do not invalidate ancestors: the parent has already supplied it.
        // The inherited context describes the incoming allocation, whereas
        // allocatedBounds still describes the previous Arrange. Allocation size
        // is already a measurement proposal; only changed insets invalidate it.
        let context = layoutSafeArea(in: safeAreaContext?.layout ?? allocatedBounds)
        func edges(_ region: Rect) -> EdgeInsets {
            let layout = context.layout
            return EdgeInsets(top: region.y - layout.y, leading: region.x - layout.x,
                              bottom: (region.y + region.height) - (layout.y + layout.height),
                              trailing: (region.x + region.width) - (layout.x + layout.width))
        }
        // Keep outside strips and the two independent regions as inputs too.
        // A native title bar can change its contribution while the local safe
        // rectangle and its remaining insets are unchanged.
        let input = SafeAreaInput(bounds: edges(context.bounds), container: edges(context.container),
                                  keyboard: edges(context.keyboard), consumed: context.consumed)
        guard input != lastSafeAreaInput else { return }
        let initialUnrestrictedProposal = lastSafeAreaInput == nil && isReceivingLayoutContext
            && rootSafeAreaContext == nil
            && input.bounds == EdgeInsets(0) && input.container == EdgeInsets(0)
            && input.keyboard == EdgeInsets(0)
        lastSafeAreaInput = input
        // Before receiving context, an ordinary child already queries against
        // an unrestricted local proposal. Already-consumed ancestor strips
        // remain bookkeeping, not new local insets. Selecting this environment
        // in its parent's preparation changes no intrinsic input. Invalidating it
        // here makes every new text/icon row repeat its entire child plan.
        // External assignment must still request the first native layout;
        // nonzero insets and root-provided contexts keep normal invalidation.
        if initialUnrestrictedProposal { return }
        if boxView == nil, boxHasInk, !box.clips, clipCommands == nil, box.shape == nil, box.stroke == nil,
           context.bounds != context.layout {
            if WinUIView.arranging == 0, WinUIView.measuring == 0 {
                paintBox()
            } else {
                WinUIDoorbell.afterPass { [weak self] in
                    guard let self, self.boxView == nil, self.boxHasInk,
                          !self.box.clips, self.clipCommands == nil,
                          self.box.shape == nil, self.box.stroke == nil else { return }
                    let current = self.layoutSafeArea(in: self.safeAreaContext?.layout ?? self.allocatedBounds)
                    guard current.bounds != current.layout else { return }
                    self.paintBox()
                    self.invalidateArrange()
                }
            }
        }
        // A parent placing its children is about to call Arrange with a possibly
        // unchanged rectangle. Invalidate that child's cached slot now, not after
        // the pass, so nested insets reach the viewport in this presentation frame.
        let placing = isReceivingLayoutContext && placingLayout?.isNativeArranging == true
            && !isNativeArranging && !isLayoutOnly && hasNativeArrangement && WinUIView.measuring == 0
        if placing { swiftomniui_winui_invalidate_arrange(layoutHandle) }
        if !usesSafeAreaForLayout, hasNativeArrangement,
           allocatedBounds.width > 0 || allocatedBounds.height > 0 {
            // Intrinsic sizes and stack/grid child plans do not depend on safe
            // area insets, but XAML caches Arrange by rectangle and will skip
            // ArrangeOverride when the parent reuses the same bounds. Mark this
            // panel arrange-dirty so the updated safeAreaContext propagates to
            // descendants (e.g. ScrollView) without wiping measurement caches.
            if !placing, !isNativeArranging {
                invalidateArrange()
            }
            return
        }
        layoutContextChanged()
        // Different native proposals can project the same environment to
        // different insets (a closed SplitView pane is measured at width 0).
        // The selecting parent consumes this input synchronously. Re-requesting
        // native Measure here would alternate with its actual Arrange slot.
        if isReceivingLayoutContext {
            forgetMeasurements()
            measured = nil
            // The native parent can reuse this exact Arrange rectangle after
            // the inherited safe region changes. Its cache cannot see Swift's
            // new child plan, so request placement without changing Measure.
            if !placing, allocatedBounds.width > 0 || allocatedBounds.height > 0 { invalidateArrange() }
            return
        }
        invalidateMeasure()
        invalidateArrange()
    }

    /// Context inherited by a placed child. Special modifiers override this;
    /// ordinary overlays only inherit the region and reserve no space.
    func context(for child: WinUIView, at place: Rect) -> SafeAreaContext {
        if let ctx = safeAreaContext,
           ctx.bounds == ctx.layout, ctx.container == ctx.layout, ctx.keyboard == ctx.layout,
           place.width > 0, place.height > 0 {
            return SafeAreaContext(bounds: Rect(0, 0, place.width, place.height), consumed: ctx.consumed)
        }
        return layoutSafeArea(in: contextBounds).child(
            in: place, preservingOutsets: child.carriesSafeAreaOutsets)
    }

    /// Places the children in `bounds`, in DIPs.
    func arrange(in bounds: Rect) {}
}
