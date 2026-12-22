//
//  WinUIView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A WinUI element Swift holds, and the number the relay calls back with.
/// Design: docs/design/platforms/winui/relay.md#a-view-and-its-number
@MainActor
class WinUIView {
    /// A native text baseline for the measured allocation, when this view has one.
    func firstTextBaseline(in size: LayoutSize) -> Double? { nil }

    /// The element, held until this is released. Pure GPU leaves defer allocating
    /// a WinRT COM object until/unless native XAML hosting is actually required.
    private var _handle: SwiftOmniUIObjectRef?
    private var nativeFactory: ((Int64) -> SwiftOmniUIObjectRef?)?
    var hasNativeHandle: Bool { _handle != nil }
    var handle: SwiftOmniUIObjectRef {
        if let _handle { return _handle }
        guard let factory = nativeFactory, let created = factory(number) else {
            fatalError("the relay made no element - its log says why")
        }
        _handle = created
        nativeFactory = nil
        swiftomniui_winui_fill_place(created)
        didMaterializeNativeHandle()
        return created
    }

    /// Hook for zero-COM subclasses to push cached properties to a freshly
    /// materialized native handle when `.handle` is accessed while `isLayoutOnly`.
    func didMaterializeNativeHandle() {
        let frame = laidOutFrame
        if frame.width > 0 || frame.height > 0 {
            var measured = [0.0, 0.0]
            swiftomniui_winui_measure(handle, frame.width, frame.height, &measured)
            swiftomniui_winui_arrange(handle, frame.x, frame.y, frame.width, frame.height)
        }
    }

    /// Parents attach the drawing boundary when one is needed; control APIs
    /// continue to use `handle`, preserving the actual native control identity.
    var presentationHandle: SwiftOmniUIObjectRef { blurPresenter ?? layoutHandle }
    /// Layout invalidation belongs to the element that consumes the allocation,
    /// beneath any drawing-only presenter. Dirtying only a blur presenter lets
    /// its clean source Grid skip this element at an unchanged rectangle.
    var layoutHandle: SwiftOmniUIObjectRef { nativeAllocation ?? handle }
    /// A native control can consume SOUI allocation through its own boundary
    /// while its control handle, editing state and event identity stay intact.
    private let nativeAllocation: SwiftOmniUIObjectRef?
    /// Native viewport controls can update their registered content without
    /// invalidating the size of their enclosing SOUI layout.
    var registeredPropertiesAffectSize: Bool { true }
    /// Registered properties that change native child allocation even when
    /// the enclosing control's requested size is independent of its content.
    var registeredLayoutProperties: Set<Prop> = []
    private var blurPresenter: SwiftOmniUIObjectRef?
    private(set) var blur = 0.0
    private var inheritedBlur = 0.0
    private var writtenBlur = 0.0
    private var multiplyBlend = false
    private var writtenMultiplyBlend = false
    var transitionBlurReserve = 0.0
    private var blurCommitPending = false
    private var pendingBlurPresenter = false
    private var cachedInsideScroller: Bool?

    /// The number the relay's callbacks name this view by.
    let number: Int64

    /// The layout that places this view, which a place written between passes asks to arrange again.
    weak var placingLayout: WinUILayoutView? {
        didSet {
            if placingLayout !== oldValue {
                if oldValue is WinUIZStackView { setZIndex(0) }
                placementBottom = nil
                nativeParentChanged()
            }
        }
    }
    /// Number of views currently holding a non-nil `placementBottom`.
    static var activePlacementBottomCount = 0

    /// A bottom-aligned placement derives its origin from its presented height.
    var placementBottom: Double? {
        didSet {
            if oldValue == nil && placementBottom != nil {
                Self.activePlacementBottomCount += 1
            } else if oldValue != nil && placementBottom == nil {
                Self.activePlacementBottomCount -= 1
            }
        }
    }
    /// Native controls own arbitrary SwiftUI label roots without placing them
    /// through a SOUI stack. Size corrections must cross that ownership edge.
    weak var nativeContentOwner: WinUIView? {
        didSet { if nativeContentOwner !== oldValue { nativeParentChanged() } }
    }
    /// A native container such as SplitView places a page without a Swift
    /// placingLayout. Structural changes inside that page still need a fresh
    /// native arrangement at the same window size.
    weak var nativeLayoutOwner: WinUILayoutView? {
        didSet { if nativeLayoutOwner !== oldValue { nativeParentChanged() } }
    }

    /// Logical ancestry survives native toolbar hosting.
    weak var sourceElement: MountedElement? {
        didSet {
            if sourceElement?.readsOwnFrame == true {
                ensureSizeChangedSubscribed()
            }
        }
    }
    /// Empty layout seats or flattened pure containers need no XAML attachment.
    /// A later drawing/input change restores the same native handle, so the mounted identity stays.
    private(set) var isLayoutOnly = false
    /// Origin of this view inside its nearest non-flattened native host panel.
    private(set) var flattenedOriginInHost = Point(x: 0, y: 0)

    /// Nearest enclosing layout that owns a real attached native XAML panel.
    var nearestNativeHost: WinUILayoutView? {
        var parent = placingLayout
        while let current = parent {
            if !current.isLayoutOnly { return current }
            parent = current.placingLayout
        }
        return nil
    }

    /// Whether this view sits inside a `WinUIScrollDocument` that is itself nested
    /// inside an outer `WinUIScrollDocument` (e.g. a horizontal Markdown table inside
    /// a vertical document scroll view).
    var isInsideNestedScrollDocument: Bool {
        var docCount = 0
        var cursor: WinUILayoutView? = placingLayout
        while let current = cursor {
            if current is WinUIScrollDocument {
                docCount += 1
                if docCount >= 2 { return true }
            }
            cursor = current.placingLayout ?? (current.sourceElement?.parent?.winUI.nearestView as? WinUILayoutView)
        }
        return false
    }

    /// Whether this view sits inside a `WinUIScrollView` that is currently actively scrolling.
    var isInsideMovingScroller: Bool {
        var cursor: WinUILayoutView? = placingLayout
        while let current = cursor {
            if let doc = current as? WinUIScrollDocument,
               let scroll = doc.scrollView,
               (scroll.held || scroll.wantsFrames) {
                return true
            }
            cursor = current.placingLayout ?? (current.sourceElement?.parent?.winUI.nearestView as? WinUILayoutView)
        }
        return false
    }

    var writtenForegroundArgb: UInt32?
    var writtenPaddingInsets = EdgeInsets(0)

    /// Whether this view draws directly into its nearest native host's GPU `DisplayList`
    /// instead of attaching a XAML UIElement child.
    var drawsIntoHostDisplayList: Bool { false }

    /// Emits GPU drawing commands for this view at `origin` inside the enclosing host panel.
    func emitDisplayItems(into list: inout DisplayList, origin: Point, size: LayoutSize) {}

    func layoutOnlyChanged() {}

    /// Invalidates GPU display-list painting along the flattened ancestor chain so
    /// only the enclosing row invalidates its snapshot (instead of every row in the host).
    func invalidateHostDisplayList() {
        if let layout = self as? WinUILayoutView {
            layout.invalidateDisplayList()
        } else if let parent = placingLayout {
            parent.invalidateDisplayList()
        } else {
            nearestNativeHost?.invalidateDisplayList()
        }
    }

    private var needsNativeArrangeAfterMaterialize = false

    func setLayoutOnly(_ layoutOnly: Bool) {
        guard isLayoutOnly != layoutOnly else { return }
        let previousHost = nearestNativeHost
        isLayoutOnly = layoutOnly
        if !layoutOnly {
            flattenedOriginInHost = Point(x: 0, y: 0)
            needsNativeArrangeAfterMaterialize = true
        } else {
            needsNativeArrangeAfterMaterialize = false
        }
        discardMeasurementResults()
        layoutOnlyChanged()
        if layoutOnly {
            WinUIHover.setPassive(false, for: self)
            if hasNativeHandle && (!writtenNativeHearing.isEmpty || writtenNativeContextMenuHearing || writtenNativePassivePointer) {
                writtenNativeHearing = []
                writtenNativeContextMenuHearing = false
                writtenNativePassivePointer = false
                swiftomniui_winui_hear(handle, number, 0)
            }
        } else {
            if let pendingMenu = flattenedContextMenu {
                flattenedContextMenu = nil
                setContextMenu(pendingMenu)
            }
            updateHitTesting()
            swiftomniui_winui_set_opacity(presentationHandle, writtenOpacity)
            if writtenTransform != nil || !transform.isIdentity || placedDrawing != nil {
                writtenTransform = nil
                writeTransform()
            }
            syncNativeHearing()
            invalidateNativeMeasure()
            if let layout = self as? WinUILayoutView {
                layout.invalidateArrange()
            }
        }
        previousHost?.invalidateDisplayList()
        if !layoutOnly {
            previousHost?.invalidateArrange()
        }
        invalidateHostDisplayList()
        placingLayout?.refreshHasNativeChildInSubtree()
        placingLayout?.holdChildren()
        if let nativeHost = nearestNativeHost, nativeHost !== placingLayout {
            nativeHost.holdChildren()
            if !layoutOnly {
                nativeHost.invalidateArrange()
            }
        }
        if let previousHost, previousHost !== placingLayout, previousHost !== nearestNativeHost {
            previousHost.holdChildren()
        }
        if !layoutOnly {
            placingLayout?.invalidateArrange()
        }
    }

    func resetLayoutOnlyForPool() {
        isLayoutOnly = !hasNativeHandle
        flattenedOriginInHost = Point(x: 0, y: 0)
    }
    var safeAreaContext: SafeAreaContext? {
        didSet { if safeAreaContext != oldValue { safeAreaChanged() } }
    }
    private(set) var isReceivingLayoutContext = false
    private(set) var layoutContextRevision = 0

    /// A parent supplies proposal-dependent regions as part of its current
    /// plan. This is layout input, not another content/environment mutation.
    func setLayoutContext(_ context: SafeAreaContext?) {
        withLayoutContext { safeAreaContext = context }
    }

    func withLayoutContext<Result>(_ body: () -> Result) -> Result {
        let previous = isReceivingLayoutContext
        isReceivingLayoutContext = true
        defer { isReceivingLayoutContext = previous }
        return body()
    }

    func layoutContextChanged() {
        layoutContextRevision &+= 1
        (placingLayout as? WinUILazyView)?.rowMeasurementChanged(self)
    }
    var rootSafeAreaContext: ((Rect) -> SafeAreaContext)?
    /// A native toolbar owns the widget, while the source modifier still owns
    /// its layout contribution, animation ancestry and parent-space report.
    weak var nativeSafeBarOwner: AnyObject? {
        didSet { if nativeSafeBarOwner !== oldValue { nativeParentChanged() } }
    }
    private struct PromotedBar {
        weak var view: WinUIView?
    }
    private var promotedBars: [Int64: PromotedBar] = [:]

    func followPromotedBar(_ bar: WinUIView) {
        promotedBars[bar.number] = PromotedBar(view: bar)
    }

    func unfollowPromotedBar(_ bar: WinUIView) {
        promotedBars.removeValue(forKey: bar.number)
    }
    private(set) var safeBarDrawing: HostMatrix?

    func recordSafeBarPlace(_ place: Rect, context: SafeAreaContext) {
        placed = place
        setLayoutContext(context)
        (nativeSafeBarOwner as? WinUISafeAreaBarHost)?.sourcePlaced(place)
        updateSafeBarDrawing()
    }

    func clearSafeBarDrawing() {
        safeBarDrawing = nil
        inheritedBlur = 0
        writeDrawingEffects()
        setPlacedDrawing(nil, opacity: 1)
        writeTransform()
    }

    func updateSafeBarDrawing() {
        guard nativeSafeBarOwner != nil else { return }
        (nativeSafeBarOwner as? WinUIView)?.setIgnoresInput(sourceElement?.safeBarAllowsInput == false)
        var matrix = HostMatrix.identity
        var opacity = 1.0
        var blurVariance = 0.0
        var x = placedFrame.x, y = placedFrame.y
        var totalX = 0.0, totalY = 0.0
        var next = sourceElement?.parent
        while let element = next {
            if let view = (element.native as? WinUIElement)?.view {
                let frame = view.placedFrame
                var moved = HostMatrix.identity
                moved.m41 = x
                moved.m42 = y
                totalX += x
                totalY += y
                matrix = matrix * moved * view.drawing.matrix(width: frame.width, height: frame.height)
                opacity *= view.opacity * view.placedOpacity
                blurVariance += view.blur * view.blur
                x = frame.x
                y = frame.y
            }
            next = element.parent
        }
        var unmoved = HostMatrix.identity
        unmoved.m41 = -totalX
        unmoved.m42 = -totalY
        safeBarDrawing = matrix * unmoved
        inheritedBlur = blurVariance.squareRoot()
        writeDrawingEffects()
        setPlacedDrawing(placedDrawing, opacity: opacity)
        writeTransform()
    }

    /// An ancestor opacity/offset animation need not cause layout. Mirror it
    /// to promoted descendants when drawing changes as well as when arranging.
    func refreshNativeSafeBarDrawing() {
        // Promotion registers its actual drawing dependencies. Most animated
        // rows have none; they must not search their entire subtree per frame.
        guard !promotedBars.isEmpty else { return }
        for (number, entry) in promotedBars {
            if let bar = entry.view, bar.nativeSafeBarOwner != nil { bar.updateSafeBarDrawing() }
            else { promotedBars.removeValue(forKey: number) }
        }
    }

    func layoutSafeArea(in bounds: Rect) -> SafeAreaContext {
        let context = safeAreaContext ?? rootSafeAreaContext?(bounds) ?? SafeAreaContext(bounds: bounds)
        // The inherited regions belong to the last allocation. Measurement
        // probes and animation frames may already use a different proposal.
        // Keep each edge's distance from the allocation, not its old size.
        return context.resizedLayout(to: bounds).ignoring(sourceElement?.ignoresSafeArea)
    }

    /// Layout containers carry the outside strips to whichever descendant
    /// actually touches that edge. Their number of children must not consume
    /// a window inset before a nested ScrollView can see it. Explicit clips
    /// remain boundaries, and ordinary leaf controls still use safe placement.
    var carriesSafeAreaOutsets: Bool {
        if let layout = self as? WinUILayoutView { return !layout.box.clips }
        return sourceElement?.observesSafeArea == true
    }

    /// Update document arithmetic before its presenter measures; native
    /// invalidations and margins are committed outside the layout pass.
    func safeAreaChanged() {}

    private var nativeHeightChanged: (() -> Void)?
    private var watchingNativeHeight = false

    func watchNativeHeight(_ changed: @escaping () -> Void) {
        nativeHeightChanged = changed
        guard !watchingNativeHeight else { return }
        watchingNativeHeight = true
        swiftomniui_winui_on_height_changed(handle, number) { number in
            MainActor.assumeIsolated { WinUIView.find(number)?.nativeHeightChanged?() }
        }
    }

    /// Toolbar controls share the title bar's transparent trigger appearance.
    var isToolbarControl = false

    /// How deep the layout passes under way stand: a place written inside one lands at once.
    static var arranging = 0
    static var measuring = 0
    /// 原生布局期间复用挂接状态，父子关系改变后失效。
    private static var attachmentPass: UInt64 = 0
    private var attachmentInPass: (pass: UInt64, attached: Bool)?
    /// A native owner changed its allocated room, independently of the Swift
    /// animation sample. Descendants follow that proposal immediately.
    static var allocatingNativeRoom = 0

    private var nativeMeasureDepth = 0
    private var nativeArrangeDepth = 0
    private(set) var hierarchyRevision = 0
    var isNativeMeasuring: Bool { nativeMeasureDepth > 0 }
    var isNativeArranging: Bool { nativeArrangeDepth > 0 }

    /// Global depth protects native tree mutations; per-view depth permits a
    /// parent in Arrange to measure a child before that child enters Arrange.
    func withNativeMeasure<Result>(_ body: () -> Result) -> Result {
        if Self.measuring == 0, Self.arranging == 0 { Self.attachmentPass &+= 1 }
        nativeMeasureDepth += 1
        Self.measuring += 1
        defer { nativeMeasureDepth -= 1; Self.measuring -= 1 }
        return body()
    }

    func withNativeArrange<Result>(_ body: () -> Result) -> Result {
        if Self.measuring == 0, Self.arranging == 0 { Self.attachmentPass &+= 1 }
        nativeArrangeDepth += 1
        Self.arranging += 1
        defer { nativeArrangeDepth -= 1; Self.arranging -= 1 }
        return body()
    }

    func nativeParentChanged() {
        // A child-list mutation can change descendants' XamlRoot as well.
        Self.attachmentPass &+= 1
        WinUILayoutUpdates.rearmAncestorWalks()
        hierarchyRevision &+= 1
        cachedInsideScroller = nil
        if nativeContentOwner != nil || nativeLayoutOwner != nil || nativeSafeBarOwner != nil {
            ensureSizeChangedSubscribed()
        }
        if !isLayoutOnly, isAttached, !isStrictlyInsideScroller {
            swiftomniui_winui_material_mark_dirty()
        }
        discardMeasurementResults()
    }

    private var isStrictlyInsideScroller: Bool {
        if nativeSafeBarOwner != nil || !promotedBars.isEmpty { return false }
        if let cachedInsideScroller { return cachedInsideScroller }
        var current: WinUIView? = placingLayout ?? nativeContentOwner ?? nativeLayoutOwner
        if current == nil, var parentElement = sourceElement?.parent {
            while current == nil {
                current = parentElement.winUI.view
                guard let next = parentElement.parent else { break }
                parentElement = next
            }
        }
        var found = false
        var visited = 0
        while let view = current, visited < 64 {
            if view is WinUIScrollView || view is WinUIScrollDocument || view is WinUIItemsView {
                found = true
                break
            }
            if view.nativeSafeBarOwner != nil {
                found = false
                break
            }
            let next = view.placingLayout ?? view.nativeContentOwner ?? view.nativeLayoutOwner
            if let next {
                current = next
            } else if var parentElement = view.sourceElement?.parent {
                current = nil
                while current == nil {
                    current = parentElement.winUI.view
                    guard let upper = parentElement.parent else { break }
                    parentElement = upper
                }
            } else {
                current = nil
            }
            visited += 1
        }
        cachedInsideScroller = found
        return found
    }

    @inline(__always)
    private func markMaterialDirtyIfNeeded() {
        if !isStrictlyInsideScroller || swiftomniui_winui_material_has_scroller_insets() {
            swiftomniui_winui_material_mark_dirty()
        }
    }

    private struct WrittenCompositeTransform {
        var handle: SwiftOmniUIObjectRef
        var translationX: Double
        var translationY: Double
        var rotation: Double
        var scaleX: Double
        var scaleY: Double
        var centerX: Double
        var centerY: Double
    }
    private var writtenTransform: WrittenCompositeTransform?

    /// Where the view was last placed, in DIPs of its parent; nil before its first place.
    private(set) var placed: Rect?
    var arrivingAtDestination = false
    var departureFrame: Rect?
    var departureSeat: WinUILazyView.DepartureSeat?

    /// Geometry committed with the native allocation, distinct from the next
    /// presentation sample waiting for its parent's Arrange.
    private(set) var committedFrame: Rect?

    /// How opaque the view's own property draws it, and whether it shows, as the host last wrote them.
    private(set) var opacity = 1.0
    private(set) var isShown = true
    private(set) var isDetached = false
    private(set) var isPooled = false
    weak var owningRecyclePool: WinUIRecyclePool?

    /// How the view's own properties move, turn and scale it.
    private var transform = HostDrawingTransform.identity

    /// How a placing layout draws the view over the place it gave, and how opaque; nil and 1 for as the view says.
    private var placedDrawing: HostDrawingTransform?
    private(set) var placedOpacity = 1.0

    /// The tip last laid on the element; nil for none.
    private var writtenTip: HostMatrix?

    /// The opacity, the drawing order and the direction last written.
    private var writtenOpacity = 1.0
    private var writtenZIndex: Int32 = 0
    private var writtenRightToLeft = false

    /// What the view paints with brushes that follow its size, by what they paint.
    private var paintsBySize: [String: (LayoutSize) -> Void] = [:]

    /// Native sizes by proposal. DesiredSize alone belongs only to the last Measure call: a grid can ask for
    /// both an unconstrained size and a wrapped size before arranging either one.
    /// Only changed dependencies discard these answers; entering another
    /// native layout pass must not force an intrinsic probe to replace a
    /// descendant's prepared allocation again.
    private var measuredSizes: [(width: Double?, height: Double?, size: LayoutSize, attached: Bool)] = []
    private(set) var nativeMeasurePending = false
    /// Changes when properties or a native size change invalidate this view, not on a repeated Measure query.
    var measurementRevision = 0 {
        didSet { (placingLayout as? WinUILazyView)?.rowMeasurementChanged(self) }
    }
    /// The size revision visible to a placing parent. A virtualizing layout
    /// can change its internal rows without changing the size it returns.
    var parentMeasurementRevision: Int { measurementRevision }
    /// Native preparation can discover a changed answer to a previously queried
    /// proposal. Enclosing arithmetic must then discard that answer as well.
    static var nativeSizeRevision = 0

    private static let live = LiveViews<WinUIView>()

    private let reportsAllocationFromArrange: Bool
    private var sizeChangedSubscribed = false

    /// Takes the next number and holds the element `make` makes, handed that number.
    init(allocation: ((SwiftOmniUIObjectRef) -> SwiftOmniUIObjectRef?)? = nil,
         reportsAllocationFromArrange: Bool = false,
         _ make: (_ number: Int64) -> SwiftOmniUIObjectRef?) {
        self.reportsAllocationFromArrange = reportsAllocationFromArrange
        number = Self.live.reserve()
        guard let created = make(number) else { fatalError("the relay made no element - its log says why") }
        self._handle = created
        if let allocation {
            guard let boundary = allocation(created) else { fatalError("the relay made no allocation boundary") }
            nativeAllocation = boundary
        } else { nativeAllocation = nil }
        Self.live.hold(self, as: number)
        // A control's style aligns it inside its place; a SwiftOmniUI layout decides the place, so it fills it.
        // Design: docs/design/platforms/winui/layout.md#a-place-filled
        swiftomniui_winui_fill_place(created)
        if let nativeAllocation { swiftomniui_winui_fill_place(nativeAllocation) }
        // System controls do not expose ArrangeOverride to Swift. Subscribe lazily
        // only when owned outside a SOUI layout or reading their own frame so
        // hundreds of SOUI-arranged leaves skip WinRT SizeChanged registration.
        if nativeAllocation != nil {
            ensureSizeChangedSubscribed()
        }
    }

    /// Zero-COM initializer for pure visual GPU leaves (shapes, images, symbols, text).
    /// Allocates no WinRT COM object unless native XAML hosting is actually required.
    init(gpuLeafReportsAllocationFromArrange: Bool,
         makeNative: @escaping (_ number: Int64) -> SwiftOmniUIObjectRef?) {
        self.reportsAllocationFromArrange = gpuLeafReportsAllocationFromArrange
        self.number = Self.live.reserve()
        self._handle = nil
        self.nativeFactory = makeNative
        self.nativeAllocation = nil
        self.isLayoutOnly = true
        Self.live.hold(self, as: number)
    }

    func ensureSizeChangedSubscribed() {
        guard !reportsAllocationFromArrange, !sizeChangedSubscribed, !isLayoutOnly || hasNativeHandle else { return }
        sizeChangedSubscribed = true
        swiftomniui_winui_on_size_changed(nativeAllocation ?? handle, number) { number, width, height in
            MainActor.assumeIsolated {
                guard let view = WinUIView.find(number) else { return }
                if view.placingLayout == nil { view.commitNativeAllocation(width: width, height: height) }
                view.nativeFrameChanged()
            }
        }
    }

    private static var nativeFrameReportQueued = false

    /// System controls can be arranged by XAML without entering SOUI's panel
    /// Arrange callback. SizeChanged is their native allocation notification.
    /// Coalesce globally across all views in one pass so mounting a batch of
    /// controls (e.g. a Markdown table or LazyStack row) commits layout once
    /// instead of repeating full frame settlement per control.
    private func nativeFrameChanged() {
        guard !Self.nativeFrameReportQueued, sourceElement?.readsOwnFrame == true else { return }
        Self.nativeFrameReportQueued = true
        WinUIDoorbell.afterPass {
            Self.nativeFrameReportQueued = false
            if WinUITextView.hasPendingTextLayouts {
                WinUITextView.deferredFrameCommit = true
                return
            }
            guard let host = WinUIRenderer.shared else { return }
            host.runtime.frames.laidOut()
            host.commitSettledLayout()
        }
    }

    isolated deinit {
        if placementBottom != nil {
            Self.activePlacementBottomCount -= 1
        }
        Self.live.release(number)
        if let blurPresenter {
            swiftomniui_winui_blur_clear(blurPresenter)
            swiftomniui_winui_release(blurPresenter)
        }
        if let nativeAllocation { swiftomniui_winui_release(nativeAllocation) }
        if let _handle { swiftomniui_winui_release(_handle) }
    }

    /// The live view a callback names; nil once it has left or is parked in the recycle pool.
    static func find(_ number: Int64) -> WinUIView? {
        guard let view = live.find(number), !view.isPooled else { return nil }
        return view
    }

    /// How many views Swift holds - what a test counts to see every one let go.
    static var liveCount: Int { live.count - WinUIRecyclePool.totalCount }

    // MARK: - What every view takes

    /// Whether this view has no active transform, placed drawing, opacity, or blur presenter.
    /// A declared transition may reserve blur room while the row is idle; that
    /// reserve is not an active drawing effect.
    var hasIdentityDrawing: Bool {
        transform == .identity && placedDrawing == nil && blurPresenter == nil
            && opacity == 1 && placedOpacity == 1 && blur == 0
    }

    /// Whether this view's drawing transform can be emitted directly into a
    /// GPU `DisplayList` (2D scale/rotation only; translations stay native for
    /// zero-repaint Composition animations, and 3D tips require native Projection).
    var hasDisplayListCompatibleTransform: Bool {
        placedDrawing == nil
            && transform.translationX == 0 && transform.translationY == 0
            && transform.rotationX == 0 && transform.rotationY == 0
    }

    /// Whether this view has a non-identity 2D scale/rotation transform.
    var hasNonIdentity2DTransform: Bool {
        transform.scaleX != 1 || transform.scaleY != 1 || transform.rotation != 0
    }

    /// Whether this view has effects (opacity, 2D scale/rotation) that a flattened
    /// layout can draw on the host GPU DisplayLayer when it contains no native children.
    var hasDisplayListFlattenableEffects: Bool {
        hasDisplayListCompatibleTransform
            && blurPresenter == nil && blur == 0 && !multiplyBlend
    }

    /// Whether this view needs GPU DisplayList wrappers (opacity or 2D transform)
    /// that cannot apply to native XAML child controls lifted above the DisplayLayer.
    var needsPureGpuSubtreeForFlattening: Bool {
        effectiveOpacity < 1 || hasNonIdentity2DTransform
    }

    /// Whether this view has no transform, blur, or multiply blend preventing GPU DisplayList rendering.
    var hasDisplayListCompatibleEffects: Bool {
        hasDisplayListCompatibleTransform && blurPresenter == nil
            && blur == 0 && !multiplyBlend
    }

    /// Combined opacity used by both native XAML and GPU `DisplayList` rendering.
    var effectiveOpacity: Double { opacity * placedOpacity * controlStateOpacity }

    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        if !shown, isLayoutOnly, self is WinUILayoutView { setLayoutOnly(false) }
        isShown = shown
        if isLayoutOnly {
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_set_shown(presentationHandle, shown)
        markMaterialDirtyIfNeeded()
    }

    /// How opaque the view's own property draws it, with a placing layout's opacity over it; written only where
    /// it differs from what was.
    func setOpacity(_ opacity: Double) {
        if opacity < 1, isLayoutOnly, let layout = self as? WinUILayoutView, layout.hasNativeChildInSubtree {
            setLayoutOnly(false)
        }
        self.opacity = opacity
        let drawn = opacity * placedOpacity * controlStateOpacity
        guard drawn != writtenOpacity else { return }
        writtenOpacity = drawn
        if isLayoutOnly {
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_set_opacity(presentationHandle, drawn)
        markMaterialDirtyIfNeeded()
        refreshNativeSafeBarDrawing()
    }

    /// Prepare before insertion where a declared modifier or transition needs
    /// blur. Adding a modifier later creates the same retained native boundary.
    func prepareBlur(forLazyRow: Bool = false) {
        if isLayoutOnly, self is WinUILayoutView { setLayoutOnly(false) }
        guard blurPresenter == nil, !isDetached else { return }
        guard Self.arranging == 0, Self.measuring == 0 else {
            pendingBlurPresenter = true
            scheduleBlurCommit()
            return
        }
        pendingBlurPresenter = false
        // The lazy host stops drawing a flattened row on the very next arrange.
        // Attach its own drawing host now, while child mutations are legal, so
        // the row can paint in that same pass instead of waiting for dispatch.
        if let layout = self as? WinUILayoutView, layout.canHostDisplayList,
           forLazyRow || placingLayout is WinUILazyView, !layout.usesViewportDisplayList {
            swiftomniui_winui_panel_prepare_display_host(handle)
        }
        blurPresenter = swiftomniui_winui_blur_make(nativeAllocation ?? handle)
        if let blurPresenter {
            nativeParentChanged()
            if let frame = placed {
                swiftomniui_winui_arrange(blurPresenter, frame.x, frame.y, frame.width, frame.height)
            }
        }
    }

    func setBlur(_ radius: Double) {
        let radius = radius.isFinite ? max(0, radius) : 0
        if radius > 0, isLayoutOnly, self is WinUILayoutView { setLayoutOnly(false) }
        guard radius != blur else { return }
        blur = radius
        writeDrawingEffects()
        refreshNativeSafeBarDrawing()
    }

    func setMultiplyBlend(_ enabled: Bool) {
        if enabled, isLayoutOnly, self is WinUILayoutView { setLayoutOnly(false) }
        guard enabled != multiplyBlend else { return }
        multiplyBlend = enabled
        writeDrawingEffects()
    }

    private func scheduleBlurCommit() {
        guard !blurCommitPending else { return }
        blurCommitPending = true
        WinUIDoorbell.afterPass { [weak self] in
            guard let self else { return }
            self.blurCommitPending = false
            guard !self.isDetached else { return }
            if self.pendingBlurPresenter {
                self.pendingBlurPresenter = false
                self.prepareBlur()
            }
            self.writeDrawingEffects()
        }
    }

    func writeDrawingEffects() {
        let radius = (blur * blur + inheritedBlur * inheritedBlur).squareRoot()
        let multiply = multiplyBlend && hasBlendContent
        guard !isDetached, radius != writtenBlur || multiply != writtenMultiplyBlend else { return }
        // Creating a presenter changes native ownership exactly once. Never
        // change parent/child relationships during Measure or Arrange.
        if blurPresenter == nil, radius > 0 || multiply {
            guard Self.arranging == 0, Self.measuring == 0 else {
                scheduleBlurCommit()
                return
            }
            prepareBlur()
        }
        guard let blurPresenter else { return }
        let reserve = max(radius, max(sourceElement?.properties[.blur]?.number ?? 0, transitionBlurReserve))
        if swiftomniui_winui_drawing_effects_set(blurPresenter, radius, reserve, multiply) {
            writtenBlur = radius
            writtenMultiplyBlend = multiply
            markMaterialDirtyIfNeeded()
        }
    }

    var hasBlendContent: Bool { true }

    /// How a placing layout draws the view over the place it gave, and how opaque; nil and 1 for as the view says.
    /// Design: docs/design/platforms/winui/drawing.md#a-placed-child
    func setPlacedDrawing(_ drawing: HostDrawingTransform?, opacity: Double) {
        if (drawing != nil || opacity < 1), isLayoutOnly, self is WinUILayoutView { setLayoutOnly(false) }
        guard drawing != placedDrawing || opacity != placedOpacity else { return }
        let transformChanged = drawing != placedDrawing

        placedDrawing = drawing
        placedOpacity = opacity
        writeTransform()
        setOpacity(self.opacity)
        refreshNativeSafeBarDrawing()
        if transformChanged {
            WinUIRenderer.shared?.runtime.frames.laidOut()
        }
    }

    /// Whether clicks and touches go through the view to what is behind it.
    func setIgnoresInput(_ ignores: Bool) {
        guard ignores != ignoresInput else { return }
        ignoresInput = ignores
        if isLayoutOnly {
            invalidateHostDisplayList()
        } else {
            updateHitTesting()
        }
    }

    private(set) var enabled = true
    private var ignoresInput = false
    private var writtenHitTestable = true

    /// A control style can dim an authored label without replacing its opacity
    /// modifier or an insertion/removal transition's presentation.
    var controlStateOpacity: Double { 1 }

    /// Controls enter their native Disabled state. Panels have no IsEnabled,
    /// but still stop pointer input; descendants receive the same environment.
    func setEnabled(_ enabled: Bool) {
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        if !enabled, isLayoutOnly, self is WinUILayoutView { setLayoutOnly(false) }
        guard !isLayoutOnly || hasNativeHandle else { return }
        swiftomniui_winui_set_enabled(handle, enabled)
        updateHitTesting()
        setOpacity(opacity)
    }

    /// Most panels suppress hit testing when disabled. A drawing surface can
    /// instead take the hit and suppress its own input, like a native control.
    var retainsHitSurfaceWhenDisabled: Bool { false }

    private func updateHitTesting() {
        let testable = (enabled || retainsHitSurfaceWhenDisabled) && !ignoresInput
        guard testable != writtenHitTestable else { return }
        writtenHitTestable = testable
        swiftomniui_winui_set_hit_testable(presentationHandle, testable)
    }

    /// Whether the view lays itself out and writes in its element's direction: a control does; a layout, whose
    /// places the host layer's arithmetic mirrors, and a drawing, which no direction turns, stand left to right.
    /// Design: docs/design/platforms/winui/layout.md#right-to-left
    var takesDirection: Bool { false }

    /// The view WinUI holds the element's direction in: this one where it takes it; nil where it stands left to right.
    var directionHolder: WinUIView? { takesDirection ? self : nil }

    /// Lays the view out in `direction` where it takes one, else left to right: written either way, as WinUI hands
    /// an element's direction down to what stands in it.
    func setDirection(_ direction: LayoutDirection) {
        let next = takesDirection && direction == .rightToLeft
        guard next != writtenRightToLeft else { return }
        if cachesIntrinsicMeasurements {
            discardMeasurementResults()
        }
        writtenRightToLeft = next
        swiftomniui_winui_set_flow_direction(handle, writtenRightToLeft)
    }

    /// Where the view is drawn among its layout's children, written only where it differs.
    func setZIndex(_ z: Int32) {
        guard z != writtenZIndex else { return }
        writtenZIndex = z
        swiftomniui_winui_set_z_index(presentationHandle, z)
    }

    /// Moves, turns and scales the view where its layout put it, in DIPs and degrees.
    func setTransform(_ transform: HostDrawingTransform) {
        if isLayoutOnly {
            let compatible = placedDrawing == nil
                && transform.translationX == 0 && transform.translationY == 0
                && transform.rotationX == 0 && transform.rotationY == 0
            let nonIdentity2D = transform.scaleX != 1 || transform.scaleY != 1 || transform.rotation != 0
            let needsNative: Bool
            if let layout = self as? WinUILayoutView {
                needsNative = !compatible || (nonIdentity2D && layout.hasNativeChildInSubtree)
            } else {
                needsNative = !compatible
            }
            if needsNative { setLayoutOnly(false) }
        }
        guard transform != self.transform else { return }
        self.transform = transform
        if isLayoutOnly {
            invalidateHostDisplayList()
            return
        }
        writeTransform()
        refreshNativeSafeBarDrawing()
        // A render transform changes only the pixels around an already laid
        // out slot. Most views therefore need no frame-report pass here.
        // Keep it only for a view that explicitly reads its own transformed
        // frame. Treating every scale/offset sample as layout completion makes
        // a native control remeasure while a transition is still running.
        if sourceElement?.readsOwnFrame == true {
            WinUIRenderer.shared?.runtime.frames.laidOut()
        }
    }

    /// How the view is drawn over its place.
    var drawing: HostDrawingTransform {
        transform
    }

    /// Writes how the view is drawn about its pivot in the size it was last placed at: moved, turned and scaled flat
    /// by its render transform, then tipped by a projection where it tips (`HostDrawingTransform.tip`).
    /// Design: docs/design/platforms/winui/drawing.md#a-tipped-view
    private func writeTransform() {
        let drawn = drawing
        let size = committedFrame ?? Rect(x: 0, y: 0, width: 0, height: 0)
        let targetHandle = presentationHandle
        let centerX = drawn.pivotX * size.width
        let centerY = drawn.pivotY * size.height
        var mask: UInt32 = 0
        if let previous = writtenTransform, previous.handle == targetHandle {
            if previous.translationX != drawn.translationX { mask |= 1 << 0 }
            if previous.translationY != drawn.translationY { mask |= 1 << 1 }
            if previous.rotation != drawn.rotation { mask |= 1 << 2 }
            if previous.scaleX != drawn.scaleX { mask |= 1 << 3 }
            if previous.scaleY != drawn.scaleY { mask |= 1 << 4 }
            if previous.centerX != centerX { mask |= 1 << 5 }
            if previous.centerY != centerY { mask |= 1 << 6 }
        } else {
            mask = 0x7f
        }
        if mask != 0 {
            WinUILayoutEngine.shared.invalidateWindowOrigins()
            swiftomniui_winui_set_transform_masked(
                targetHandle, drawn.translationX, drawn.translationY, drawn.rotation,
                drawn.scaleX, drawn.scaleY, centerX, centerY, mask)
            writtenTransform = WrittenCompositeTransform(
                handle: targetHandle,
                translationX: drawn.translationX,
                translationY: drawn.translationY,
                rotation: drawn.rotation,
                scaleX: drawn.scaleX,
                scaleY: drawn.scaleY,
                centerX: centerX,
                centerY: centerY)
            markMaterialDirtyIfNeeded()
        }
        let ownTip = drawn.tip(width: size.width, height: size.height)
        let tip = safeBarDrawing.map { (ownTip ?? .identity) * $0 } ?? ownTip
        guard tip != writtenTip else { return }
        writtenTip = tip
        markMaterialDirtyIfNeeded()
        guard let tip else { return swiftomniui_winui_set_projection(targetHandle, nil) }
        let numbers = [
            tip.m11, tip.m12, tip.m13, tip.m14, tip.m21, tip.m22, tip.m23, tip.m24,
            tip.m31, tip.m32, tip.m33, tip.m34, tip.m41, tip.m42, tip.m43, tip.m44,
        ]
        swiftomniui_winui_set_projection(targetHandle, numbers)
    }

    /// Asks WinUI to measure this element again, and every panel above it.
    func invalidateMeasure() {
        guard WinUILayoutUpdates.invalidate(self) else { return }
        discardMeasurementResults()
        guard !WinUILayoutUpdates.enqueue(self, measure: true) else { return }
        requestNativeMeasure()
    }

    func clearLastNativeMeasure() {
        lastNativeMeasure = nil
    }

    func discardMeasurementResults() {
        measurementRevision &+= 1
        measuredSizes.removeAll(keepingCapacity: true)
        lastNativeMeasure = nil
    }

    /// A real MeasureOverride consumes requests made before it started.
    /// Invalidations raised during this measurement can still enqueue a new pass.
    func beganNativeMeasure() {
        nativeMeasurePending = false
    }

    /// Native controls may measure internally, outside the panel callbacks.
    /// Custom panels can prove that their first native measurement is still due.
    var requiresNativeMeasureInvalidation: Bool { true }

    func requestNativeMeasure() {
        guard requiresNativeMeasureInvalidation else { return }
        guard Self.arranging == 0, Self.measuring == 0 else {
            guard !nativeMeasurePending else { return }
            nativeMeasurePending = true
            WinUIDoorbell.afterPass { [weak self] in
                guard let self, !self.isDetached, self.nativeMeasurePending else { return }
                self.nativeMeasurePending = false
                self.invalidateNativeMeasure()
            }
            return
        }
        nativeMeasurePending = false
        invalidateNativeMeasure()
    }

    /// Native invalidation is separate from discarding Swift's arithmetic:
    /// a viewport notice may update the tree inside ArrangeOverride.
    func invalidateNativeMeasure() {
        lastNativeMeasure = nil
        if isLayoutOnly {
            nearestNativeHost?.invalidateNativeMeasure()
            return
        }
        swiftomniui_winui_invalidate_measure(layoutHandle)
    }

    /// Loaded can change a TextBlock's resources after it was measured outside
    /// the XAML tree. Refresh those exact native proposals, without telling the
    /// enclosing layout that its size changed unless a result actually differs.
    /// Other cached proposals must also be refreshed: a later resize may return
    /// to one of them without rebuilding the view.
    func refreshMeasurementsAfterAttachment(includingAttached: Bool = false) -> Bool {
        let previous = measuredSizes.filter { includingAttached || !$0.attached }
        guard !previous.isEmpty else { return false }
        measuredSizes.removeAll { includingAttached || !$0.attached }
        if includingAttached { lastNativeMeasure = nil }
        // Re-read XAML's answer after attachment only for the active/last proposal
        // rather than re-probing stale detached WindowContentSizing widths (nil / 0).
        var changed = false
        // Check both the unconstrained proposal (width == nil, used by parent stacks
        // to size their intrinsic cross-axis) and the last constrained proposal so a
        // post-Loaded template resize (e.g. Button chrome) is never masked by a
        // narrower pre-Loaded Arrange width.
        var toProbe: [(width: Double?, height: Double?, size: LayoutSize, attached: Bool)] = []
        if let unconstrained = previous.last(where: { $0.width == nil }) {
            toProbe.append(unconstrained)
        }
        if let constrained = previous.last(where: { ($0.width ?? 0) > 0 }),
           constrained.width != toProbe.first?.width || constrained.height != toProbe.first?.height {
            toProbe.append(constrained)
        }
        if toProbe.isEmpty, let fallback = previous.last {
            toProbe.append(fallback)
        }
        for entry in toProbe {
            let current = measure(width: entry.width, height: entry.height)
            if current != entry.size { changed = true }
        }
        if changed { measurementRevision &+= 1 }
        return changed
    }

    /// The exact native Measure proposal and answer currently held by XAML's
    /// UIElement, valid until content/hierarchy/attachment changes or
    /// `invalidateNativeMeasure()` clears it.
    private var lastNativeMeasure: (width: Double?, height: Double?, size: LayoutSize, revision: Int, hierarchy: Int, attached: Bool)?

    /// Select the real native allocation independently of intrinsic answers.
    /// A parent's Arrange may prepare children that have not entered Arrange.
    func prepareMeasure(width: Double, height: Double? = nil) {
        guard !isLayoutOnly else { return }
        precondition(!isNativeArranging, "an arranging view cannot measure itself")
        _ = measureNative(width: width, height: height, preparing: true)
    }

    /// XAML arranges native controls and their templates from the completed
    /// Measure result. A different final slot is not another Measure proposal:
    /// measuring a SplitView, scroller or list here changes its DesiredSize
    /// and restarts the parent that is currently arranging it. SOUI panels
    /// prepare descendant plans; native leaf boundaries own internal controls'
    /// preparation without changing the boundary's Measure contract.
    func prepareAllocation(in bounds: Rect) {}

    /// The element's size for the room offered, in DIPs; nil offers any.
    /// Design: docs/design/platforms/winui/layout.md#measured-every-pass
    func measure(width: Double?, height: Double?) -> LayoutSize {
        measureNative(width: width, height: height)
    }

    /// Text and pictures own all intrinsic inputs. Arithmetic can reuse their
    /// answers across proposals; prepareMeasure still restores XAML's actual
    /// allocation before Arrange. Stateful native controls keep their own path.
    var cachesIntrinsicMeasurements: Bool { false }

    /// Whether measuring at `(offeredW, offeredH)` with result `(rw, rh)` proves
    /// identical sizing for any `(w, h)` in `[rw, offeredW] x [rh, offeredH]`.
    /// False for `RichTextBlock` with `InlineUIContainer` whose unconstrained
    /// XAML measure does not bound finite-width wrapping.
    var supportsMonotonicWidthCache: Bool { cachesIntrinsicMeasurements }

    /// A native template may own the validity of both its native and enclosing intrinsic answers.
    var retainsIntrinsicSizeAnswers: Bool { true }

    private func measureNative(width: Double?, height: Double?, preparing: Bool = false) -> LayoutSize {
        WinUILayoutUpdates.measured(self)
        // Use XAML's single-precision proposal as the cache key. Unknown
        // proposals are measured on this child, never answered from DesiredSize
        // produced by an unrelated width or height.
        let width = width.map { Double(Float($0)) }
        let height = height.map { Double(Float($0)) }
        if retainsIntrinsicSizeAnswers, !preparing, WinUILayoutView.queryingSize > 0 || cachesIntrinsicMeasurements {
            if let measured = measuredSizes.first(where: {
                $0.width == width && $0.height == height
            }) {
                return measured.size
            }
            // Monotonic wrapping theorem: if measuring an intrinsic leaf (Text/Image)
            // at `(offeredW, offeredH)` produced `(rw, rh)` with `rw <= w <= offeredW`,
            // then width `w` cannot break any existing line nor pull a wrapped word up.
            // Likewise, if `rh <= h <= offeredH` (or `offeredH == nil`), finite height
            // `h` cannot clip/trim any line, so the intrinsic size is identical.
            if supportsMonotonicWidthCache, let w = width {
                let attachedNow = isAttached
                if let enclosing = measuredSizes.first(where: {
                    $0.attached == attachedNow && ($0.size.width > 0 || $0.size.height > 0)
                        && $0.size.width <= w && ($0.width == nil || w <= $0.width!)
                        && (height == nil
                            ? $0.height == nil
                            : (($0.height == nil || $0.height! >= height!) && $0.size.height <= height!))
                }) {
                    return enclosing.size
                }
            }
        }
        precondition(!isNativeArranging, "native size probes cannot reenter an arranging view")
        if nativeMeasurePending {
            // Consume the queued request before this Measure, not after it completed.
            nativeMeasurePending = false
            invalidateNativeMeasure()
        }
        let contentRevision = measurementRevision
        let attached = cachesIntrinsicMeasurements && isAttached
        lastNativeMeasure = nil
        var size = [0.0, 0.0]
        withNativeMeasure {
            swiftomniui_winui_measure(presentationHandle, width ?? .infinity, height ?? .infinity, &size)
        }
        let measured = LayoutSize(width: size[0], height: size[1])
        guard contentRevision == measurementRevision else {
            measuredSizes.removeAll(keepingCapacity: true)
            return measured
        }
        if let previous = measuredSizes.first(where: { $0.width == width && $0.height == height }),
           previous.size != measured {
            // A changed answer at the same proposal invalidates all intrinsic
            // answers for the old native content, not just this allocation.
            measuredSizes.removeAll(keepingCapacity: true)
            measurementRevision &+= 1
            Self.nativeSizeRevision &+= 1
        }
        lastNativeMeasure = (width, height, measured, measurementRevision, hierarchyRevision, attached)
        if WinUILayoutView.queryingSize > 0 {
            // A new intrinsic proposal changed XAML's last measurement. Only
            // native preparation is stale; arithmetic answers by width remain valid.
            var parent = placingLayout
            while let layout = parent {
                layout.intrinsicNativeProbeChangedPreparation()
                parent = (layout as? WinUIScrollDocument)?.scrollView ?? layout.placingLayout
            }
        }
        guard retainsIntrinsicSizeAnswers else { return measured }
        measuredSizes.removeAll { $0.width == width && $0.height == height }
        // Only a few proposals are active at a time. Resizing must not retain every width ever visited.
        if measuredSizes.count == 8 { measuredSizes.removeFirst() }
        measuredSizes.append((width, height, measured, attached))
        return measured
    }

    /// What the element last measured at, read from WinUI without marking it.
    var desiredSize: LayoutSize {
        if isLayoutOnly {
            let frame = laidOutFrame
            return LayoutSize(width: frame.width, height: frame.height)
        }
        var size = [0.0, 0.0]
        swiftomniui_winui_desired_size(presentationHandle, &size)
        return LayoutSize(width: size[0], height: size[1])
    }

    /// Whether this view is a native WinUI interactive/airspace control that should be positioned
    /// as a flat Platform View overlay directly on `SwiftOmniUIRootHost` during `WinUILayoutEngine` passes.
    var isPlatformViewOverlay: Bool { false }

    /// Whether this view is currently attached to `window.rootHost`'s flat Platform View overlay layer.
    private(set) var isHostedInRootOverlay = false

    private var usesRootHostOverlay: Bool {
        guard isPlatformViewOverlay,
              !(self is WinUIInputView),
              !isLayoutOnly, !isDetached, !isPooled,
              nativeSafeBarOwner == nil,
              nativeContentOwner == nil,
              placingLayout?.isLayoutOnly == true,
              let host = nearestNativeHost,
              let win = sourceElement?.winUI.owningWindow,
              win.content === host,
              WinUILayoutEngine.shared.activeRootHost != nil,
              !WinUILayoutEngine.shared.insideScrollSurface else {
            return false
        }
        if let el = sourceElement?.winUI, el.isInPopupOrChrome { return false }
        return true
    }

    /// Places the element at `place`, in DIPs of its parent: at once inside a pass, and between passes by asking
    /// the layout for one. Its size is its words' room while its place travels.
    /// Design: docs/design/platforms/winui/layout.md#a-place-between-passes
    func layout(_ place: Rect, usingDepartureSeat: Bool = false) {
        var place = place
        if let placementBottom { place.y = placementBottom - place.height }
        if !usingDepartureSeat, var frozen = departureFrame {
            var ancestor = sourceElement?.parent
            while let element = ancestor {
                if let view = element.winUI.view {
                    frozen.x -= view.placedFrame.x
                    frozen.y -= view.placedFrame.y
                }
                ancestor = element.parent
            }
            place = frozen
        } else if arrivingAtDestination {
            // The insertion phase is relative to the settled layout. Cancel only
            // ancestor placement motion, never the transition's own transform.
            arrivingAtDestination = false
            var ancestor = placingLayout
            while let layout = ancestor {
                if let target = layout.destinationOrigin {
                    place.x += target.x - layout.placedFrame.x
                    place.y += target.y - layout.placedFrame.y
                    arrivingAtDestination = true
                }
                if layout.arrivingAtDestination { break }
                ancestor = layout.placingLayout
            }
        }
        let moved = placed != place
        if nativeSafeBarOwner == nil { placed = place }
        if Self.arranging > 0 {
            if nativeSafeBarOwner == nil, let placingLayout {
                let childContext = placingLayout.context(for: self, at: place)
                if childContext.bounds == childContext.layout,
                   childContext.container == childContext.layout,
                   childContext.keyboard == childContext.layout {
                    setLayoutContext(childContext)
                } else {
                    setLayoutContext(childContext.ignoring(sourceElement?.ignoresSafeArea))
                }
            }
            let hostOffset = (placingLayout?.isLayoutOnly == true)
                ? placingLayout!.flattenedOriginInHost : Point(x: 0, y: 0)
            flattenedOriginInHost = Point(x: hostOffset.x + place.x, y: hostOffset.y + place.y)
            let room = wordsRoom ?? place
            // Complete placement input, preserving the native Measure result.
            // Flattened layouts prepare their own plan inside `arrangeFlattened`;
            // only native views need the pre-allocation pass here.
            if !isLayoutOnly {
                prepareAllocation(in: Rect(0, 0, room.width, room.height))
            }
            if let layout = self as? WinUILayoutView, placingLayout != nil {
                layout.standsAt = place.width
            }
            commitAllocationGeometry(in: place)
            if isLayoutOnly {
                if (!hearing.isEmpty || hasFlattenedContextMenu), !ignoresInput, isShown {
                    WinUILayoutView.activeHitTargets?.append(
                        WinUILayoutView.FlattenedHitTarget(
                            view: self,
                            rect: Rect(x: flattenedOriginInHost.x, y: flattenedOriginInHost.y,
                                       width: room.width, height: room.height),
                            hearing: hearing,
                            hasContextMenu: hasFlattenedContextMenu))
                }
                if let layout = self as? WinUILayoutView {
                    layout.arrangeFlattened(in: Rect(x: 0, y: 0, width: room.width, height: room.height))
                } else if drawsIntoHostDisplayList, WinUILayoutView.activeDisplayList != nil {
                    let has2D = hasNonIdentity2DTransform
                    if has2D {
                        let cx = flattenedOriginInHost.x + drawing.pivotX * room.width
                        let cy = flattenedOriginInHost.y + drawing.pivotY * room.height
                        WinUILayoutView.activeDisplayList!.append(
                            .pushTransform(centerX: cx, centerY: cy, scaleX: drawing.scaleX, scaleY: drawing.scaleY, rotation: drawing.rotation))
                    }
                    emitDisplayItems(into: &WinUILayoutView.activeDisplayList!,
                                     origin: flattenedOriginInHost,
                                     size: LayoutSize(width: room.width, height: room.height))
                    if has2D {
                        WinUILayoutView.activeDisplayList!.append(.popTransform)
                    }
                }
                return
            }
            let engine = WinUILayoutEngine.shared
            if usesRootHostOverlay {
                let winOrigin = Point(
                    x: engine.currentWindowOrigin.x + place.x + hostOffset.x,
                    y: engine.currentWindowOrigin.y + place.y + hostOffset.y)
                let winFrame = Rect(x: winOrigin.x, y: winOrigin.y, width: room.width, height: room.height)
                engine.recordGeometry(
                    viewNumber: number,
                    windowOrigin: winOrigin,
                    frame: Rect(x: place.x, y: place.y, width: room.width, height: room.height))
                engine.recordPlatformView(
                    handle: presentationHandle,
                    frame: winFrame,
                    clip: engine.currentWindowClip,
                    opacity: engine.currentOpacity * opacity * placedOpacity,
                    zIndex: engine.allocateZOrder(),
                    visible: isShown)
                if !isHostedInRootOverlay {
                    isHostedInRootOverlay = true
                    placingLayout?.holdChildren()
                }
                return
            }
            if isHostedInRootOverlay, (placingLayout?.isLayoutOnly == false || engine.insideScrollSurface) {
                isHostedInRootOverlay = false
                engine.detachPlatformView(handle: presentationHandle, from: sourceElement?.winUI.owningWindow?.rootHost)
                placingLayout?.holdChildren()
            }
            WinUILayoutView.flattenedSawNativeDescendant = true
            let arrangedOrigin = Point(
                x: engine.currentWindowOrigin.x + place.x + hostOffset.x,
                y: engine.currentWindowOrigin.y + place.y + hostOffset.y)
            engine.recordGeometry(
                viewNumber: number,
                windowOrigin: arrangedOrigin,
                frame: Rect(x: place.x, y: place.y, width: room.width, height: room.height))
            if engine.runningPass, let childLayout = self as? WinUILayoutView {
                let prevOrigin = engine.currentWindowOrigin
                let prevClip = engine.currentWindowClip
                let prevOpacity = engine.currentOpacity
                engine.currentWindowOrigin = arrangedOrigin
                if childLayout.box.clips {
                    let ownClip = Rect(x: arrangedOrigin.x, y: arrangedOrigin.y, width: room.width, height: room.height)
                    engine.currentWindowClip = prevClip.map { a in
                        let x0 = max(a.x, ownClip.x), y0 = max(a.y, ownClip.y)
                        let x1 = min(a.x + a.width, ownClip.x + ownClip.width)
                        let y1 = min(a.y + a.height, ownClip.y + ownClip.height)
                        return Rect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
                    } ?? ownClip
                }
                engine.currentOpacity = prevOpacity * opacity * placedOpacity
                childLayout.arrange(width: room.width, height: room.height)
                engine.markArrangedInCurrentPass(childLayout.number, width: room.width, height: room.height)
                engine.currentWindowOrigin = prevOrigin
                engine.currentWindowClip = prevClip
                engine.currentOpacity = prevOpacity
            }
            withNativeArrange {
                needsNativeArrangeAfterMaterialize = false
                swiftomniui_winui_arrange(presentationHandle,
                                          place.x + hostOffset.x, place.y + hostOffset.y,
                                          room.width, room.height)
            }
        } else if moved {
            // The parent's next Arrange prepares the latest presentation slot.
            // No queued measurement from an older animation frame can overwrite it.
            placingLayout?.invalidateArrange()
        }
    }

    /// A native owner can arrange this view without going through `layout`.
    /// SOUI placement has already committed its presentation size before
    /// entering XAML, which can use a different destination room for words.
    func commitNativeAllocation(width: Double, height: Double) {
        guard !isNativeArranging else { return }
        let bounds = Rect(0, 0, width, height)
        guard committedFrame != bounds else { return }
        withNativeArrange { commitAllocationGeometry(in: bounds) }
    }

    /// Publishes drawing geometry only: never measures, arranges or invalidates
    /// ancestors. Both native ownership and SOUI placement enter here.
    private func commitAllocationGeometry(in bounds: Rect) {
        let resized = committedFrame.map { $0.width != bounds.width || $0.height != bounds.height } ?? true
        committedFrame = bounds
        commitGeometry(in: bounds)
        if resized, !isLayoutOnly, transform != .identity || placedDrawing != nil { writeTransform() }
        if resized, !paintsBySize.isEmpty {
            for what in paintsBySize.keys.sorted() {
                paintsBySize[what]?(LayoutSize(width: bounds.width, height: bounds.height))
            }
        }
    }

    /// Size-dependent drawing committed with the actual native Arrange.
    func commitGeometry(in bounds: Rect) {}

    /// Paints `what` with `paint` at the view's size now, and again at each new size where its brushes follow the
    /// size of what they paint (`WinUIBrush.followsSize`).
    /// Design: docs/design/platforms/winui/drawing.md#a-box-and-its-brush
    func paint(_ what: String, followsSize: Bool, _ paint: @escaping (LayoutSize) -> Void) {
        paintsBySize[what] = followsSize ? paint : nil
        let frame = committedFrame ?? Rect(0, 0, 0, 0)
        paint(LayoutSize(width: frame.width, height: frame.height))
    }

    /// Nothing of the view's own follows where its place travels.
    func travels(to destination: Rect?) {}

    /// The size the view's words are laid out at while its place travels; nil for its place's.
    var wordsRoom: Rect? { nil }

    /// Where the element's top left corner stands in its window's content, in DIPs.
    var origin: Point {
        if isLayoutOnly {
            let host = nearestNativeHost
            let base = host?.origin ?? Point(x: 0, y: 0)
            var tx = drawing.translationX
            var ty = drawing.translationY
            var cursor = placingLayout
            while let layout = cursor, layout !== host {
                tx += layout.drawing.translationX
                ty += layout.drawing.translationY
                cursor = layout.placingLayout
            }
            return Point(x: base.x + flattenedOriginInHost.x + tx, y: base.y + flattenedOriginInHost.y + ty)
        }
        if (Self.arranging > 0 || Self.measuring > 0 || WinUILayoutEngine.shared.runningPass),
           let cached = WinUILayoutEngine.shared.cachedWindowOrigin(for: number) {
            return cached
        }
        if (needsNativeArrangeAfterMaterialize || !swiftomniui_winui_is_attached(handle)), let parent = placingLayout {
            let base = parent.origin
            let local = placed ?? committedFrame ?? Rect(0, 0, 0, 0)
            return Point(x: base.x + local.x + drawing.translationX,
                         y: base.y + local.y + drawing.translationY)
        }
        var corner = [0.0, 0.0]
        swiftomniui_winui_origin(handle, &corner)
        let pt = Point(x: corner[0], y: corner[1])
        if Self.arranging > 0 || Self.measuring > 0 || WinUILayoutEngine.shared.runningPass {
            WinUILayoutEngine.shared.recordWindowOrigin(viewNumber: number, windowOrigin: pt)
        }
        return pt
    }

    /// The position produced by Arrange relative to a native ancestor.
    /// RenderTransform and composition animations do not change layout input.
    func layoutOffset(relativeTo ancestor: WinUIView) -> Point? {
        if isLayoutOnly {
            guard let host = nearestNativeHost else { return nil }
            if host === ancestor { return flattenedOriginInHost }
            if ancestor.isLayoutOnly, ancestor.nearestNativeHost === host {
                return Point(flattenedOriginInHost.x - ancestor.flattenedOriginInHost.x,
                             flattenedOriginInHost.y - ancestor.flattenedOriginInHost.y)
            }
            guard let base = host.layoutOffset(relativeTo: ancestor) else { return nil }
            return Point(base.x + flattenedOriginInHost.x, base.y + flattenedOriginInHost.y)
        }
        if ancestor.isLayoutOnly, let host = ancestor.nearestNativeHost,
           let selfOffset = layoutOffset(relativeTo: host) {
            return Point(selfOffset.x - ancestor.flattenedOriginInHost.x,
                         selfOffset.y - ancestor.flattenedOriginInHost.y)
        }
        var offset = [0.0, 0.0]
        guard swiftomniui_winui_layout_offset(handle, ancestor.handle, &offset) else { return nil }
        return Point(offset[0], offset[1])
    }

    private struct ReportOffsetStamp: Equatable {
        let place: Rect
        let allocation: Rect
        let words: Rect?
        let revision: Int
        let hierarchy: Int
        let context: Int
        let hasBlurPresenter: Bool
        let parentAllocation: Rect?
        let parentRevision: Int
        let parentHierarchy: Int
        let parentContext: Int
        let parentHasBlurPresenter: Bool
    }
    @MainActor private final class ReportOffset {
        weak var parent: WinUILayoutView?
        let stamp: ReportOffsetStamp
        let point: Point
        init(parent: WinUILayoutView, stamp: ReportOffsetStamp, point: Point) {
            self.parent = parent; self.stamp = stamp; self.point = point
        }
    }
    private var reportOffset: ReportOffset?

    /// Scrolling changes the document's root transform, not every label's
    /// allocation within it. Keep the native local answer until layout inputs
    /// change. Native-owned controls and extra presentation boundaries continue
    /// to query XAML, whose internal offsets Swift does not own.
    func reportingLayoutOffset(relativeTo parent: WinUILayoutView) -> (point: Point, cached: Bool)? {
        let ownsLayout = self is WinUILabelView || self is WinUIImageView || self is WinUIPathView
            || self is WinUICustomLayoutView
            || (self as? WinUILayoutView)?.retainsArithmeticOnNativeMeasure == true
        guard ownsLayout, let placed, let committedFrame,
              nativeAllocation == nil,
              nativeContentOwner == nil, nativeLayoutOwner == nil, nativeSafeBarOwner == nil,
              parent.nativeAllocation == nil,
              !(parent is WinUIScrollView) else {
            reportOffset = nil
            return layoutOffset(relativeTo: parent).map { ($0, false) }
        }
        let stamp = ReportOffsetStamp(
            place: placed, allocation: committedFrame, words: wordsRoom,
            revision: measurementRevision, hierarchy: hierarchyRevision, context: layoutContextRevision,
            hasBlurPresenter: blurPresenter != nil,
            parentAllocation: parent.committedFrame, parentRevision: parent.measurementRevision,
            parentHierarchy: parent.hierarchyRevision, parentContext: parent.layoutContextRevision,
            parentHasBlurPresenter: parent.blurPresenter != nil)
        if let previous = reportOffset, previous.parent === parent, previous.stamp == stamp {
            return (previous.point, true)
        }
        guard let point = layoutOffset(relativeTo: parent) else { reportOffset = nil; return nil }
        reportOffset = ReportOffset(parent: parent, stamp: stamp, point: point)
        return (point, false)
    }

    /// Where the view stands, in DIPs: its frame in its parent, its place in the window, and the frame the
    /// window's content - clear of its chrome - stands in there.
    // A placement context already supplies the safe region. Resolve a window
    // fallback only when needed, and reuse the caller's native frame read.
    func frameReport(safeArea: @autoclosure () -> Rect, frame actualFrame: Rect? = nil,
                     cache: WinUIFrameReportCache? = nil, generation: UInt64 = 0,
                     layoutGeneration: UInt64? = nil) -> [Double] {
        let inPopover = cache?.isInPopover(sourceElement, generation: generation, layoutGeneration: layoutGeneration)
            ?? (sourceElement?.enclosing(type: .popover) != nil)
        let document = cache?.documentCoordinates(
            of: self, generation: generation, layoutGeneration: layoutGeneration, inPopover: inPopover)
        // A Flyout is hosted in a separate native visual tree. A document
        // estimate and a native origin cannot be mixed when resolving anchors.
        let corner = inPopover ? origin : (document.flatMap { cache?.rootOrigin(of: $0) } ?? origin)
        let local = safeAreaContext?.safe
        let safe = local.map { Rect(corner.x + $0.x, corner.y + $0.y, $0.width, $0.height) } ?? safeArea()
        var frame = placedFrame
        let actual = actualFrame ?? laidOutFrame
        frame.width = actual.width
        frame.height = actual.height
        if cache != nil {
            if let document {
                return [
                    frame.x, frame.y, frame.width, frame.height,
                    corner.x, corner.y,
                    safe.x, safe.y, safe.width, safe.height,
                    Double(document.document.number), document.offset.x, document.offset.y,
                ]
            }
            return MountedElement.frameNumbers(place: frame, corner: corner, safeArea: safe)
        }
        var numbers = MountedElement.frameNumbers(place: frame, corner: corner, safeArea: safe)
        // Document coordinates remove the shared scroll translation only. A
        // child's own drawing transform still belongs in its anchor's frame.
        guard drawing.isIdentity else { return numbers }
        var ancestor = placingLayout
        while let layout = ancestor {
            if layout is WinUIScrollDocument {
                if let offset = layoutOffset(relativeTo: layout) {
                    numbers += [Double(layout.number), offset.x, offset.y]
                }
                break
            }
            guard layout.drawing.isIdentity else { break }
            ancestor = layout.placingLayout
        }
        return numbers
    }

    /// Where WinUI laid the element out in its parent, in DIPs.
    private struct LayoutReportFrameCache {
        let layoutGeneration: UInt64
        let hierarchyRevision: Int
        let measurementRevision: Int
        let layoutContextRevision: Int
        let placed: Rect?
        let frame: Rect?
    }
    private var reportFrameCache: LayoutReportFrameCache?

    func laidOutFrame(forLayoutGeneration generation: UInt64) -> Rect {
        if isLayoutOnly { return committedFrame ?? placed ?? Rect(0, 0, 0, 0) }
        // Views placed directly by SOUI's layout engine already have their exact parent-relative
        // frame in `committedFrame`, avoiding a per-view COM ActualOffset/ActualSize round-trip.
        if Self.measuring == 0, Self.arranging == 0, !isDetached,
           placingLayout != nil, nativeSafeBarOwner == nil, wordsRoom == nil,
           let committed = committedFrame {
            return committed
        }
        if Self.measuring == 0, Self.arranging == 0, !isDetached,
           let cached = reportFrameCache,
           cached.layoutGeneration == generation,
           cached.hierarchyRevision == hierarchyRevision,
           cached.measurementRevision == measurementRevision,
           cached.layoutContextRevision == layoutContextRevision,
           cached.placed == placed,
           let frame = cached.frame {
            return frame
        }
        let frame = laidOutFrame
        if Self.measuring == 0, Self.arranging == 0, !isDetached {
            reportFrameCache = LayoutReportFrameCache(
                layoutGeneration: generation, hierarchyRevision: hierarchyRevision,
                measurementRevision: measurementRevision, layoutContextRevision: layoutContextRevision,
                placed: placed, frame: frame)
        }
        return frame
    }

    func isAttached(forLayoutGeneration generation: UInt64) -> Bool {
        if isLayoutOnly {
            guard !isDetached, !isPooled else { return false }
            return nearestNativeHost?.isAttached(forLayoutGeneration: generation) ?? false
        }
        if Self.measuring == 0, Self.arranging == 0, !isDetached,
           let cached = reportFrameCache,
           cached.layoutGeneration == generation,
           cached.hierarchyRevision == hierarchyRevision,
           cached.measurementRevision == measurementRevision,
           cached.layoutContextRevision == layoutContextRevision,
           cached.placed == placed {
            return true
        }
        let attached = isAttached
        if attached, Self.measuring == 0, Self.arranging == 0, !isDetached {
            let existing = reportFrameCache
            let sameStamp = existing?.layoutGeneration == generation
                && existing?.hierarchyRevision == hierarchyRevision
                && existing?.measurementRevision == measurementRevision
                && existing?.layoutContextRevision == layoutContextRevision
                && existing?.placed == placed
            reportFrameCache = LayoutReportFrameCache(
                layoutGeneration: generation, hierarchyRevision: hierarchyRevision,
                measurementRevision: measurementRevision, layoutContextRevision: layoutContextRevision,
                placed: placed, frame: sameStamp ? existing?.frame : nil)
        }
        return attached
    }

    var laidOutFrame: Rect {
        if isLayoutOnly {
            let base = committedFrame ?? placed ?? Rect(0, 0, 0, 0)
            if let room = wordsRoom {
                return Rect(x: base.x, y: base.y, width: room.width, height: room.height)
            }
            return base
        }
        if (Self.arranging > 0 || Self.measuring > 0 || WinUILayoutEngine.shared.runningPass),
           placingLayout != nil, let cached = WinUILayoutEngine.shared.cachedFrame(for: number) {
            return cached
        }
        var frame = [0.0, 0.0, 0.0, 0.0]
        swiftomniui_winui_frame(presentationHandle, &frame)
        let hostOffset = (placingLayout?.isLayoutOnly == true)
            ? placingLayout!.flattenedOriginInHost : Point(x: 0, y: 0)
        return Rect(x: frame[0] - hostOffset.x, y: frame[1] - hostOffset.y, width: frame[2], height: frame[3])
    }

    var isAttached: Bool {
        let inPass = Self.measuring > 0 || Self.arranging > 0
        if inPass, let attachmentInPass, attachmentInPass.pass == Self.attachmentPass {
            return attachmentInPass.attached
        }
        if isLayoutOnly {
            let attached = !isDetached && !isPooled && (nearestNativeHost?.isAttached ?? false)
            if inPass { attachmentInPass = (Self.attachmentPass, attached) }
            return attached
        }
        // Native hierarchy mutations are deferred while a layout pass runs.
        // Every plan/dependency in that pass sees the same attachment; do not
        // repeat IsLoaded/XamlRoot COM queries for each nested preparation.
        // Outside layout, always ask XAML so Loaded/Unloaded stays observable.
        let attached = swiftomniui_winui_is_attached(handle)
        if inPass { attachmentInPass = (Self.attachmentPass, attached) }
        return attached
    }

    /// The control's one accent colour; nil for the platform's.
    /// Design: docs/design/platforms/winui/controls.md#a-controls-accent
    func setTint(_ tint: HostValue?) {
        let argb = tint?.argb
        swiftomniui_winui_set_tint(handle, argb ?? 0, argb != nil, PressedFill.underPointer, PressedFill.pressed)
    }

    /// What assistive technology meets of the view: nil words and presence for the control's own, a heading level
    /// of 0 for none.
    /// Design: docs/design/platforms/winui/controls.md#what-assistive-technology-meets
    func setAccessibility(_ words: AccessibilityWords) {
        let met: Int32 = switch words.presence {
        case nil: 0
        case .met: 1
        case .hidden: 2
        // A control's parts are its template's, left out with it; a layout holds its children back itself.
        case .hiddenWithChildren: self is WinUILayoutView ? 2 : 3
        }
        swiftomniui_winui_set_accessibility(handle, words.identifier, words.label, words.hint, words.headingLevel, met)
    }

    /// The user clicked the view.
    func clicked() {}

    /// The user turned the view on or off: a switch, a check box, a button
    /// that stays pressed.
    func toggled(_ on: Bool) {}

    /// The user chose one of the view's entries by its place: an action of the window's chrome, or its way back (-1)
    /// or sidebar toggle (-2); a tab.
    func chose(_ index: Int) {}

    /// What the view presents opened or closed of WinUI's accord: a split view's sidebar, a picker's list, a date
    /// picker's calendar, a context menu, a menu button's menu, a popover's card.
    ///
    /// A popup standing over the pointer holds the hover of what it stands over, so the base counts each by the view
    /// that presents it, and reads from that view what the popup holds of the element tree - its own content, which
    /// the popup does not stand over; a view that overrides this and does not call it - a split view's sidebar, which
    /// opens beside the pointer - is no popup over it.
    /// Design: docs/design/platforms/winui/input.md#a-popup-over-the-pointer
    func presented(_ open: Bool) {
        if open {
            WinUIHoverHold.began(self)
        } else {
            WinUIHoverHold.ended(self)
        }
    }

    /// The user picked a day - its year, month and day - or a time of day - its hour, minute and 0.
    func picked(_ first: Int32, _ second: Int32, _ third: Int32) {}

    /// What the items of the menus the view offers do, in their order: its context menu's, or a menu bar's.
    var menuActions: [() -> Void] = []
    private var hasNativeContextMenu = false
    private(set) var flattenedContextMenu: WinUIMenu?
    var hasFlattenedContextMenu: Bool { flattenedContextMenu != nil }

    /// Gives the view `menu` as its context menu; an empty one takes it away.
    /// Design: docs/design/platforms/winui/pages.md#menus
    func setContextMenu(_ menu: WinUIMenu) {
        menuActions = menu.actions
        let empty = menu.kinds.isEmpty
        if isLayoutOnly {
            let next: WinUIMenu? = empty ? nil : menu
            let changed = (flattenedContextMenu != nil) != (next != nil)
            let redraw = !changed && flattenedContextMenu.map { !menu.draws(like: $0) } == true
            flattenedContextMenu = next
            if hasNativeContextMenu, hasNativeHandle {
                hasNativeContextMenu = false
                swiftomniui_winui_set_context_menu(handle, number, nil, nil, nil, nil, nil, 0)
            }
            if changed { nearestNativeHost?.invalidateArrange() }
            // A deferred submenu can change while the row's transient flyout is open.
            guard redraw || (changed && empty) else { return }
        } else {
            flattenedContextMenu = nil
            if empty && !hasNativeContextMenu { return }
            hasNativeContextMenu = !empty
        }
        WinUIStrings.withCStrings(menu.titles) { titles in
            WinUIStrings.withCStrings(menu.identifiers) { identifiers in
                menu.kinds.withUnsafeBufferPointer { kinds in
                    menu.enabled.withUnsafeBufferPointer { enabled in
                        swiftomniui_winui_set_context_menu(
                            isLayoutOnly ? nil : handle, number, kinds.baseAddress, titles, enabled.baseAddress, identifiers,
                            menu.mounts, Int32(kinds.count))
                    }
                }
            }
        }
    }

    func showFlattenedContextMenu(on host: WinUILayoutView, at point: Point) {
        if let renderer = WinUIRenderer.shared, let source = sourceElement {
            source.requestMenuContent(mount: nil, in: renderer.runtime)
        }
        guard let menu = flattenedContextMenu, !menu.kinds.isEmpty else { return }
        WinUIStrings.withCStrings(menu.titles) { titles in
            WinUIStrings.withCStrings(menu.identifiers) { identifiers in
                menu.kinds.withUnsafeBufferPointer { kinds in
                    menu.enabled.withUnsafeBufferPointer { enabled in
                        swiftomniui_winui_show_context_menu_at(
                            host.handle, number, point.x, point.y,
                            kinds.baseAddress, titles, enabled.baseAddress, identifiers,
                            menu.mounts, Int32(kinds.count))
                    }
                }
            }
        }
    }

    /// The user holds the view down or lets it go: a scroller taken hold of, a button's press.
    func held(_ holding: Bool) {}

    /// What the view does when the keyboard comes into it or leaves; nil hears nothing.
    private var onFocusChanged: ((Bool) -> Void)?

    /// Hears the keyboard come into the view and leave it, while `action` is set.
    func setFocusChanged(_ action: ((Bool) -> Void)?) {
        if (action != nil) != (onFocusChanged != nil) { swiftomniui_winui_hear_focus(handle, number, action != nil) }
        onFocusChanged = action
    }

    /// The keyboard came into the view or left it.
    func focusChanged(_ focused: Bool) {
        onFocusChanged?(focused)
    }

    /// The user chose the item at `index` of the view's menus.
    func menuChosen(_ index: Int) {
        if menuActions.indices.contains(index) { menuActions[index]() }
    }

    /// What of the user's input the view listens for; what hears it.
    private(set) var hearing: Hearing = []
    var selectionInput: ((Int32, Point) -> Void)?
    private var onHeard: ((HeardInput) -> Void)?

    /// The press the view heard, on its way to a drag by the host layer's rule.
    private var press = DragRecognition(distance: WinUIView.dragDistance)

    /// The system's drag distance, in DIPs.
    private static let dragDistance: DragRecognition.Distance = {
        var distance = [4.0, 4.0]
        swiftomniui_winui_drag_distance(&distance)
        return .eachAxis(x: distance[0], y: distance[1])
    }()

    private var writtenNativeHearing: Hearing = []
    private var writtenNativeContextMenuHearing = false

    /// The hearing bits that must be registered on this view's native WinUI handle.
    /// Host panels (`WinUILayoutView`) union in the pointer/tap bits needed by
    /// flattened (`isLayoutOnly`) interactive descendants.
    var effectiveNativeHearing: Hearing { hearing }
    var effectiveNativeContextMenuHearing: Bool { false }

    /// Synchronizes `effectiveNativeHearing` to the native WinUI handle if materialized.
    var isPassivePointerHost: Bool { false }
    private(set) var writtenNativePassivePointer = false

    func syncNativeHearing() {
        guard !isLayoutOnly || hasNativeHandle else { return }
        let target = isLayoutOnly ? Hearing([]) : effectiveNativeHearing
        let targetContext = isLayoutOnly ? false : effectiveNativeContextMenuHearing
        let targetPassive = isLayoutOnly ? false : isPassivePointerHost
        guard target != writtenNativeHearing || targetContext != writtenNativeContextMenuHearing
            || targetPassive != writtenNativePassivePointer else { return }
        writtenNativeHearing = target
        writtenNativeContextMenuHearing = targetContext
        writtenNativePassivePointer = targetPassive
        WinUIHover.setPassive(targetPassive, for: self)
        let bits = target.rawValue
            | (targetContext ? UInt32(SwiftOmniUIHearingContextMenu.rawValue) : 0)
            | (targetPassive ? UInt32(SwiftOmniUIHearingPassivePointer.rawValue) : 0)
        swiftomniui_winui_hear(handle, number, bits)
    }

    func heardContextRequested(at point: Point) {}

    /// Listens for what `hearing` names, `heard` hearing it; the relay is told only a change, in its bits, which
    /// are `Hearing`'s.
    /// Design: docs/design/platforms/winui/input.md
    func hear(_ hearing: Hearing, _ heard: @escaping (HeardInput) -> Void) {
        onHeard = hearing.isEmpty ? nil : heard
        guard hearing != self.hearing else { return }

        if !hearing.contains(.pointer) { WinUIHover.forget(self) }
        self.hearing = hearing
        if isLayoutOnly && !hasNativeHandle {
            invalidateHostDisplayList()
            return
        }
        syncNativeHearing()
    }

    /// What the relay says the view heard.
    ///
    /// A popup standing over the pointer takes the pointer with it, so WinUI tells the views under it that it left -
    /// which it did not. That exit is withheld while a popup stands over the view; a pointer coming back on the view
    /// drops what was withheld, since its hover never left either. A popup standing over one layer is no popup over
    /// the layer it opens in: what stands in a popup - its own card's content, where the pointer is - hears the
    /// pointer's own exits, and so does a card's content while a popup opened from inside it stands over the card.
    /// Design: docs/design/platforms/winui/input.md#a-popup-over-the-pointer
    /// A tap at `point` in this view's coordinates. Host panels override this to
    /// hit-test flattened (`isLayoutOnly`) interactive descendants at the exact
    /// WinUI `Tapped` coordinates rather than relying on prior pointer-move state.
    func heardTap(run: Int, at point: Point) {
        heard(.tap(run: run))
    }

    func heard(_ heard: HeardInput) {
        switch heard {
        case .pointer(let event, _):
            if event == .pointerPressed {
                WinUITextView.flushDeferredScrollTextLayouts(force: true)
            } else if event == .pointerEntered || event == .pointerExited {
                heardHover(heard)
                return
            }
        case .tap:
            WinUITextView.flushDeferredScrollTextLayouts(force: true)
        default:
            break
        }
        deliver(heard)
    }

    func heardHover(_ heard: HeardInput) {
        if case .pointer(.pointerEntered, _) = heard {
            WinUIHoverHold.resumed(self)
        } else if WinUIHoverHold.standsOver(self) {
            WinUIHoverHold.withhold(heard, for: self)
            return
        }
        deliver(heard)
    }

    /// What the view heard, past the hold above - what the hold itself uses when a popup's going settles it.
    func deliver(_ heard: HeardInput) {
        if case .pointer(let event, _) = heard, event == .pointerEntered || event == .pointerExited,
           hearing.contains(.pointer), !WinUIHover.changed(to: event == .pointerEntered, for: self) { return }
        if case .drag(let phase, let x, let y, let at, let from) = heard {
            func local(_ point: Point) -> Point {
                var output = [Double](repeating: 0, count: 2)
                guard swiftomniui_winui_point_from_root(handle, point.x, point.y, &output) else { return point }
                return Point(output[0], output[1])
            }
            onHeard?(.drag(phase, x: x, y: y, at: local(at), from: local(from)))
        } else { onHeard?(heard) }
    }

    /// A press the relay tells - down, moved, let go or taken away, at `point` of the window's content: a drag by the
    /// host layer's rule, and as it becomes one the view holds the pointer.
    /// Design: docs/design/platforms/winui/input.md#a-press-dragged
    func heardPress(phase: Int32, at point: Point) {
        switch phase {
        case 0:
            WinUITextView.flushDeferredScrollTextLayouts(force: true)
            press.pressed(at: point)
        case 1:
            let wasDragging = press.isDragging
            let told = press.moved(to: point)
            if press.isDragging, !wasDragging { swiftomniui_winui_press_dragged(number) }
            for each in told { heard(each) }
        default:
            if let end = press.ended(letGo: phase == 2) { heard(end) }
        }
    }

    /// The element left the tree: the view lets go of everything that would call back into it. A view that
    /// overrides this lets go of what every view holds first, then of its own.
    func detach() {
        if isHostedInRootOverlay {
            isHostedInRootOverlay = false
            WinUILayoutEngine.shared.detachPlatformView(
                handle: presentationHandle,
                from: sourceElement?.winUI.owningWindow?.rootHost)
        }
        if isLayoutOnly { invalidateHostDisplayList() }
        setFileDrop(false)
        swiftomniui_winui_selection_interaction_clear(number)
        selectionInput = nil
        isDetached = true
        WinUIHoverHold.letGo(of: self)
        WinUIHover.forget(self)
        // The popups it presented stood with it, and their going settles what they held.
        WinUIHoverHold.ended(self)
        if let blurPresenter { swiftomniui_winui_blur_clear(blurPresenter) }
        if hasNativeContextMenu {
            hasNativeContextMenu = false
            swiftomniui_winui_set_context_menu(handle, number, nil, nil, nil, nil, nil, 0)
        }
        flattenedContextMenu = nil
        if !hearing.isEmpty { hear([]) { _ in } }
        setFocusChanged(nil)
        menuActions = []
        paintsBySize = [:]
    }

    var allowsHearingOnRecycle: Bool { false }

    var canRecycleBase: Bool {
        !isDetached && !isPooled && isShown && hasIdentityDrawing && !multiplyBlend
            && writtenOpacity == 1 && writtenZIndex == 0 && !writtenRightToLeft && writtenTip == nil
            && (hearing.isEmpty || allowsHearingOnRecycle) && nativeContentOwner == nil && nativeLayoutOwner == nil
            && nativeSafeBarOwner == nil && paintsBySize.isEmpty && (menuActions.isEmpty || isLayoutOnly) && !hasNativeContextMenu
            && selectionInput == nil && enabled && !ignoresInput && nativeAllocation == nil
            && !watchingNativeHeight && !isToolbarControl && blurPresenter == nil
    }

    var canRecycle: Bool {
        !isLayoutOnly && canRecycleBase
    }

    func prepareForRecycle() {
        isPooled = true
        if let parent = placingLayout, !parent.isPooled {
            parent.noteRecycledChildDetached()
        }
        if let host = nearestNativeHost, !host.isPooled, host !== placingLayout {
            host.noteRecycledChildDetached()
        } else if placingLayout == nil {
            var ancestor = sourceElement?.parent
            while let current = ancestor {
                if let layout = (current.native as? WinUIElement)?.view as? WinUILayoutView,
                   !layout.isLayoutOnly, !layout.isPooled {
                    layout.noteRecycledChildDetached()
                    break
                }
                ancestor = current.parent
            }
        }
        WinUILayoutUpdates.forget(self)
        WinUILayoutEngine.shared.forgetGeometry(for: number)
        WinUIHover.forget(self)
        writtenNativePassivePointer = false
        if hasNativeHandle {
            swiftomniui_winui_detach_from_parent(presentationHandle)
        }
        sourceElement = nil
        placingLayout = nil
        placed = nil
        committedFrame = nil
        arrivingAtDestination = false
        departureFrame = nil
        departureSeat = nil
        placementBottom = nil
        flattenedOriginInHost = Point(x: 0, y: 0)
        cachedInsideScroller = nil
        nativeMeasurePending = false
        flattenedContextMenu = nil
        menuActions = []
        transitionBlurReserve = 0
        setFocusChanged(nil)
        discardMeasurementResults()
    }

    func reclaimFromPool() {
        isPooled = false
        isDetached = false
        discardMeasurementResults()
    }
}

/// Bounded LIFO recycle pool strictly for pure Zero-COM flattened views
/// (`!hasNativeHandle && isLayoutOnly`). Native XAML controls/panels are always
/// created fresh so stale XAML/DisplayLayer surfaces can never leak across views.
@MainActor
final class WinUIRecyclePool {
    static var current: WinUIRecyclePool?
    private(set) static var totalCount = 0
    private static let bucketLimit = 96

    private var gpuLabels: [WinUILabelView] = []
    private var gpuImages: [WinUIImageView] = []
    private var gpuPaths: [WinUIPathView] = []
    private var gpuDividers: [WinUIDividerView] = []
    private var flatVStacks: [WinUIStackView] = []
    private var flatHStacks: [WinUIStackView] = []
    private var flatZStacks: [WinUIZStackView] = []
    private var flatGrids: [WinUIGridView] = []
    private var flatPlainButtons: [WinUIPlainButtonView] = []

    var count: Int {
        gpuLabels.count + gpuImages.count + gpuPaths.count + gpuDividers.count
            + flatVStacks.count + flatHStacks.count + flatZStacks.count + flatGrids.count + flatPlainButtons.count
    }

    static func dequeueDivider() -> WinUIDividerView { WinUIDividerView() }
    static func dequeueLabel() -> WinUILabelView { WinUILabelView() }
    static func dequeueImage() -> WinUIImageView { WinUIImageView() }
    static func dequeuePath() -> WinUIPathView { WinUIPathView() }
    static func dequeueStack(axis: StackArithmetic.Axis) -> WinUIStackView { WinUIStackView(axis: axis) }
    static func dequeueGrid() -> WinUIGridView { WinUIGridView() }
    static func dequeueButton() -> WinUIButtonView { WinUIButtonView() }
    static func dequeuePlainButton() -> WinUIPlainButtonView { WinUIPlainButtonView() }
    static func dequeueSwitch() -> WinUISwitchView { WinUISwitchView() }
    static func dequeueCheckBox() -> WinUICheckBoxView { WinUICheckBoxView() }
    static func dequeueSlider() -> WinUISliderView { WinUISliderView() }
    static func dequeueProgressBar() -> WinUIProgressBarView { WinUIProgressBarView() }

    static func dequeueZeroComLabel() -> WinUILabelView {
        if let pool = current, let reused = pool.gpuLabels.popLast() {
            totalCount -= 1
            reused.reclaimFromPool()
            return reused
        }
        return WinUILabelView(gpuOnly: true)
    }

    static func dequeueZeroComImage() -> WinUIImageView {
        if let pool = current, let reused = pool.gpuImages.popLast() {
            totalCount -= 1
            reused.reclaimFromPool()
            return reused
        }
        return WinUIImageView(gpuOnly: true)
    }

    static func dequeueZeroComPath() -> WinUIPathView {
        if let pool = current, let reused = pool.gpuPaths.popLast() {
            totalCount -= 1
            reused.reclaimFromPool()
            return reused
        }
        return WinUIPathView(gpuOnly: true)
    }

    static func dequeueZeroComDivider() -> WinUIDividerView {
        if let pool = current, let reused = pool.gpuDividers.popLast() {
            totalCount -= 1
            reused.reclaimFromPool()
            return reused
        }
        return WinUIDividerView(gpuOnly: true)
    }

    static func dequeueZeroComZStack() -> WinUIZStackView {
        if let pool = current, let reused = pool.flatZStacks.popLast() {
            totalCount -= 1
            reused.reclaimFromPool()
            return reused
        }
        return WinUIZStackView(flattened: true)
    }

    static func dequeueZeroComStack(axis: StackArithmetic.Axis) -> WinUIStackView {
        if let pool = current {
            let reused = axis == .vertical ? pool.flatVStacks.popLast() : pool.flatHStacks.popLast()
            if let reused {
                totalCount -= 1
                reused.reclaimFromPool()
                return reused
            }
        }
        return WinUIStackView(axis: axis, flattened: true)
    }

    static func dequeueZeroComGrid() -> WinUIGridView {
        if let pool = current, let reused = pool.flatGrids.popLast() {
            totalCount -= 1
            reused.reclaimFromPool()
            return reused
        }
        return WinUIGridView(flattened: true)
    }

    static func dequeueZeroComPlainButton() -> WinUIPlainButtonView {
        if let pool = current, let reused = pool.flatPlainButtons.popLast() {
            totalCount -= 1
            reused.reclaimFromPool()
            return reused
        }
        return WinUIPlainButtonView(flattened: true)
    }

    func recycle(_ view: WinUIView) -> Bool {
        guard !view.hasNativeHandle, view.isLayoutOnly, view.canRecycle else { return false }
        if type(of: view) == WinUILabelView.self, let label = view as? WinUILabelView {
            guard gpuLabels.count < Self.bucketLimit else { return false }
            label.prepareForRecycle()
            gpuLabels.append(label)
            Self.totalCount += 1
            return true
        }
        if type(of: view) == WinUIImageView.self, let image = view as? WinUIImageView {
            guard gpuImages.count < Self.bucketLimit else { return false }
            image.prepareForRecycle()
            gpuImages.append(image)
            Self.totalCount += 1
            return true
        }
        if type(of: view) == WinUIPathView.self, let path = view as? WinUIPathView {
            guard gpuPaths.count < Self.bucketLimit else { return false }
            path.prepareForRecycle()
            gpuPaths.append(path)
            Self.totalCount += 1
            return true
        }
        if type(of: view) == WinUIDividerView.self, let divider = view as? WinUIDividerView {
            guard gpuDividers.count < Self.bucketLimit else { return false }
            divider.prepareForRecycle()
            gpuDividers.append(divider)
            Self.totalCount += 1
            return true
        }
        if type(of: view) == WinUIZStackView.self, let zstack = view as? WinUIZStackView {
            guard flatZStacks.count < Self.bucketLimit else { return false }
            zstack.prepareForRecycle()
            flatZStacks.append(zstack)
            Self.totalCount += 1
            return true
        }
        if type(of: view) == WinUIStackView.self, let stack = view as? WinUIStackView {
            if stack.axis == .vertical {
                guard flatVStacks.count < Self.bucketLimit else { return false }
                stack.prepareForRecycle()
                flatVStacks.append(stack)
            } else {
                guard flatHStacks.count < Self.bucketLimit else { return false }
                stack.prepareForRecycle()
                flatHStacks.append(stack)
            }
            Self.totalCount += 1
            return true
        }
        if type(of: view) == WinUIGridView.self, let grid = view as? WinUIGridView {
            guard flatGrids.count < Self.bucketLimit else { return false }
            grid.prepareForRecycle()
            flatGrids.append(grid)
            Self.totalCount += 1
            return true
        }
        if type(of: view) == WinUIPlainButtonView.self, let button = view as? WinUIPlainButtonView {
            guard flatPlainButtons.count < Self.bucketLimit else { return false }
            button.prepareForRecycle()
            flatPlainButtons.append(button)
            Self.totalCount += 1
            return true
        }
        return false
    }

    func drain() {
        let removed = count
        guard removed > 0 else { return }
        gpuLabels.removeAll()
        gpuImages.removeAll()
        gpuPaths.removeAll()
        flatVStacks.removeAll()
        flatHStacks.removeAll()
        flatGrids.removeAll()
        flatPlainButtons.removeAll()
        Self.totalCount = max(0, Self.totalCount - removed)
    }
}

/// Native parent walks shared only within one geometry reporting transaction.
/// A dense text tree otherwise repeats the same VisualTreeHelper/ActualOffset
/// queries for every label, all the way to its scroll document, every frame.
@MainActor
final class WinUIFrameReportCache {
    private(set) var nativeOffsetReads = 0
    struct Coordinates {
        let document: WinUIScrollDocument
        let offset: Point
    }
    struct DocumentMatrix {
        let m11: Double
        let m12: Double
        let m21: Double
        let m22: Double
        let offsetX: Double
        let offsetY: Double
        var isTranslation: Bool { m11 == 1 && m12 == 0 && m21 == 0 && m22 == 1 }
        func transform(_ point: Point) -> Point {
            Point(point.x * m11 + point.y * m21 + offsetX, point.x * m12 + point.y * m22 + offsetY)
        }
    }
    /// A scroll changes the document's root translation, but it does not
    /// change the local path from a label to that document. Keep that path
    /// across scroll reports and discard it only after a real layout pass.
    private var generation: UInt64?
    private var layoutGeneration: UInt64?
    private var coordinates: [Int64: Coordinates] = [:]
    private var popoverCoordinates: [Int64: Coordinates] = [:]
    private var unsupported: Set<Int64> = []
    private var documentMatrices: [Int64: DocumentMatrix] = [:]
    private var transformedDocuments: Set<Int64> = []
    private var safeAreas: [UInt64: Rect] = [:]
    private var popoverStates: [UInt64: Bool] = [:]

    private func resetIfNeeded(generation: UInt64, layoutGeneration: UInt64? = nil) {
        if let layoutGeneration, self.layoutGeneration != layoutGeneration {
            coordinates.removeAll(keepingCapacity: true)
            popoverCoordinates.removeAll(keepingCapacity: true)
            unsupported.removeAll(keepingCapacity: true)
            safeAreas.removeAll(keepingCapacity: true)
            popoverStates.removeAll(keepingCapacity: true)
            self.layoutGeneration = layoutGeneration
        }
        if layoutGeneration == nil, self.generation != generation {
            coordinates.removeAll(keepingCapacity: true)
            popoverCoordinates.removeAll(keepingCapacity: true)
            unsupported.removeAll(keepingCapacity: true)
            safeAreas.removeAll(keepingCapacity: true)
            popoverStates.removeAll(keepingCapacity: true)
        }
        guard self.generation != generation else { return }
        documentMatrices.removeAll(keepingCapacity: true)
        transformedDocuments.removeAll(keepingCapacity: true)
        self.generation = generation
    }

    func isInPopover(_ element: MountedElement?, generation: UInt64, layoutGeneration: UInt64?) -> Bool {
        guard let element else { return false }
        resetIfNeeded(generation: generation, layoutGeneration: layoutGeneration)
        if let cached = popoverStates[element.mount] { return cached }
        let result: Bool
        if element.type == .popover {
            result = true
        } else if let parent = element.parent {
            result = isInPopover(parent, generation: generation, layoutGeneration: layoutGeneration)
        } else {
            result = false
        }
        popoverStates[element.mount] = result
        return result
    }

    func documentCoordinates(of view: WinUIView, generation: UInt64, layoutGeneration: UInt64?,
                             inPopover: Bool = false) -> Coordinates? {
        resetIfNeeded(generation: generation, layoutGeneration: layoutGeneration)
        if inPopover, let held = popoverCoordinates[view.number] { return held }
        guard let coordinates = read(view) else { return nil }
        guard inPopover else { return coordinates }
        var native = [0.0, 0.0]
        // Use the actual visual-to-document transform in the Flyout. The
        // accumulated layout slots may omit native presenter offsets.
        if view.isLayoutOnly {
            guard let host = view.nearestNativeHost,
                  swiftomniui_winui_translation_in(host.handle, coordinates.document.handle, &native) else { return nil }
            let resolved = Coordinates(
                document: coordinates.document,
                offset: Point(native[0] + view.flattenedOriginInHost.x, native[1] + view.flattenedOriginInHost.y))
            popoverCoordinates[view.number] = resolved
            return resolved
        }
        guard swiftomniui_winui_translation_in(view.handle, coordinates.document.handle, &native) else { return nil }
        let resolved = Coordinates(document: coordinates.document, offset: Point(native[0], native[1]))
        popoverCoordinates[view.number] = resolved
        return resolved
    }

    func safeArea(of element: MountedElement, in host: WinUIRenderer, generation: UInt64,
                  layoutGeneration: UInt64? = nil) -> Rect {
        resetIfNeeded(generation: generation, layoutGeneration: layoutGeneration)
        if let cached = safeAreas[element.mount] { return cached }
        let area = host.safeArea(of: element)
        safeAreas[element.mount] = area
        return area
    }

    private func rootMatrix(of document: WinUIScrollDocument) -> DocumentMatrix? {
        if transformedDocuments.contains(document.number) { return nil }
        if let held = documentMatrices[document.number] { return held }
        if let scroll = document.scrollView, !scroll.held, scroll.direction == .leftToRight,
           let parent = read(scroll), let outer = rootMatrix(of: parent.document), outer.isTranslation,
           let local = document.layoutOffset(relativeTo: scroll) {
            let offset = scroll.scroller.standing.offset
            let composed = DocumentMatrix(
                m11: 1, m12: 0, m21: 0, m22: 1,
                offsetX: outer.offsetX + parent.offset.x + local.x - offset.x,
                offsetY: outer.offsetY + parent.offset.y + local.y - offset.y)
            documentMatrices[document.number] = composed
            return composed
        }
        var values = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        guard swiftomniui_winui_matrix_to_root(document.handle, &values) else {
            transformedDocuments.insert(document.number)
            return nil
        }
        let matrix = DocumentMatrix(
            m11: values[0], m12: values[1], m21: values[2], m22: values[3],
            offsetX: values[4], offsetY: values[5])
        documentMatrices[document.number] = matrix
        return matrix
    }

    func rootOrigin(of coordinates: Coordinates) -> Point? {
        guard let matrix = rootMatrix(of: coordinates.document) else { return nil }
        return matrix.transform(coordinates.offset)
    }

    private func read(_ view: WinUIView) -> Coordinates? {
        if let held = coordinates[view.number] { return held }
        if unsupported.contains(view.number) { return nil }
        if let document = view as? WinUIScrollDocument {
            let result = Coordinates(document: document, offset: Point(0, 0))
            coordinates[view.number] = result
            return result
        }
        if view.isLayoutOnly {
            var current: WinUIView? = view
            var host: WinUILayoutView?
            while let cursor = current {
                guard cursor.drawing.isIdentity else {
                    unsupported.insert(view.number)
                    return nil
                }
                guard let parent = cursor.placingLayout else { break }
                if !parent.isLayoutOnly {
                    host = parent
                    break
                }
                current = parent
            }
            guard let host, let above = read(host) else {
                unsupported.insert(view.number)
                return nil
            }
            let result = Coordinates(
                document: above.document,
                offset: Point(above.offset.x + view.flattenedOriginInHost.x,
                              above.offset.y + view.flattenedOriginInHost.y))
            coordinates[view.number] = result
            return result
        }
        guard view.drawing.isIdentity, let parent = view.placingLayout,
              let above = read(parent), let local = view.reportingLayoutOffset(relativeTo: parent) else {
            unsupported.insert(view.number)
            return nil
        }
        if !local.cached { nativeOffsetReads += 1 }
        let result = Coordinates(document: above.document,
                                 offset: Point(above.offset.x + local.point.x, above.offset.y + local.point.y))
        coordinates[view.number] = result
        return result
    }
}

extension WinUIView: PlacedView {
    /// Where the view stands in its parent, in DIPs - where the host last placed it, or where WinUI has it.
    var placedFrame: Rect {
        get { placed ?? laidOutFrame }
        set { layout(newValue) }
    }
}
