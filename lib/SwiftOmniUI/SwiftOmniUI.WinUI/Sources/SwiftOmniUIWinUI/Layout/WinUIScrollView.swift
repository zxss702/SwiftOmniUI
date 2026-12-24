//
//  WinUIScrollView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A ScrollView: a SwiftOmniUI layout holding WinUI's own scroller around the document it moves.
/// Design: docs/design/platforms/winui/layout.md#scrolling
@MainActor
final class WinUIScrollView: WinUILayoutView {
    /// Says, on a display frame, where the user moved the scroller from and to, in DIPs.
    var onOffsetChanged: ((Point, Point) -> Void)?

    /// Says, on a display frame, that the user's movement came to rest.
    var onScrollStopped: (() -> Void)?

    /// Asks for the display's frames: the scroller moves, or has something to say.
    var onFramesWanted: (() -> Void)?

    /// Says the scroller's layout, content size, insets, or offset may have changed.
    var onGeometryChanged: (() -> Void)?

    private(set) var orientation = Axis.vertical

    // The viewport cut is independent of a shaped box and its safe-area layout.
    var clipsViewport = true {
        didSet { if clipsViewport != oldValue { invalidateArrange() } }
    }

    /// Where the scroller stands, in DIPs, as it last said.
    private(set) var offset = Point(x: 0, y: 0)

    /// The user's movement, and its rest.
    private let movement = ScrollMovement()
    private var horizontalSamples = WinUILazyPrefetch.MotionSamples()
    private var lazyMotionStart: (offset: Point, time: Double)?
    private var verticalSamples = WinUILazyPrefetch.MotionSamples()
    private var lazyVelocity = Point(0, 0)
    private var lazyAcceleration = Point(0, 0)
    private var lazyInterval = Point(0, 0)
    private var lazyObservationLead = Point(0, 0)
    private var inFrameTick = false
    private var lazyPreparation = Point(0, 0)
    private var precedingLazyPreparation = Point(0, 0)

    /// An incoming nested lazy panel has no timing sample of its own yet.
    /// Reuse the last neighbouring batches in this scroller until it has one;
    /// zero would incorrectly predict that its first subtree is ready instantly.
    func recordLazyPreparation(_ duration: Double, on axis: StackArithmetic.Axis) {
        if axis == .vertical {
            lazyPreparation.y = max(duration, precedingLazyPreparation.y)
            precedingLazyPreparation.y = duration
        } else {
            lazyPreparation.x = max(duration, precedingLazyPreparation.x)
            precedingLazyPreparation.x = duration
        }
    }

    func preparationTime(on axis: StackArithmetic.Axis) -> Double {
        axis == .vertical ? lazyPreparation.y : lazyPreparation.x
    }

    /// Incremented whenever this scroll view or any descendant inside it is
    /// invalidated, scrolled, or updated. Lets an enclosing `safeAreaInset`
    /// ZStack verify in O(1) that a sibling bar update left this scroll subtree clean.
    var subtreeInvalidationGen = 0

    let scroller = WinUIScrollerView()
    let document = WinUIScrollDocument()

    /// Holds the content in a stack where the scroller was given more than one child.
    private var wrapper: WinUIStackView?
    private var wraps = false

    /// Where the program moved the scroller, until the scroller says it stands there.
    /// Design: docs/design/platforms/winui/layout.md#the-programs-move
    private var programTarget: Point?
    private weak var readerRoot: MountedElement?
    private weak var readerLazy: WinUILazyView?
    private var readerIdentity: String?
    private var readerDestination: (name: String, x: Double?, y: Double?)?
    private var readerMove: Point?
    private var resolvingReader = false

    /// The offset the tree writes, kept for the first layout where it comes before it.
    private var writtenOffset = WrittenScrollOffset()
    /// The edge to follow as the extent changes, until another move takes over.
    private var pinnedEdge: Edge?
    /// Taking hold releases the destination, not the edge used to anchor reflow.
    private var startedAtBottom: Bool?
    var anchorsFromBottom: Bool { startedAtBottom ?? (defaultAnchor?.y == 1) }
    private var positionRequest: ScrollPositionRequest?
    private var appliedPositionRevision: String?
    private var resolvingPosition = false
    private var watchingPosition = false
    private var waitingForInitialEdge = false
    private var waitingForDefaultAnchor = false
    private var layoutWatchInstalled = false

    var initialEdge: Edge? { waitingForInitialEdge ? pinnedEdge : nil }

    /// Content and indicators resolve the same remaining region. These are
    /// arithmetic values; native margin writes are committed after layout.
    private var writtenPadding = EdgeInsets(0)
    private var barsInsets = EdgeInsets(0)
    /// The safe-area insets applied to this ScrollView's viewport (top toolbar / bottom bars).
    var safeViewportInsets: EdgeInsets { barsInsets }
    private var pendingInsets: EdgeInsets?
    private var commitPending = false
    private var detached = false
    private struct WeakTiledPanel { weak var panel: WinUILayoutView? }
    private var viewportTiledPanels: [WeakTiledPanel] = []

    func registerViewportTiledPanel(_ panel: WinUILayoutView) {
        if viewportTiledPanels.contains(where: { $0.panel === panel }) { return }
        viewportTiledPanels.removeAll { $0.panel == nil }
        viewportTiledPanels.append(WeakTiledPanel(panel: panel))
    }

    /// Slides already-painted tile windows. Live scrolling does this once a
    /// display frame, not on every native offset sample.
    private func refreshTiledDisplayWindows() {
        for item in document.items {
            if let panel = item.view as? WinUILayoutView, panel.lastDisplayViewport != nil {
                panel.updateScrollDisplayViewport(in: self)
            }
        }
        if !viewportTiledPanels.isEmpty {
            var hasDead = false
            for entry in viewportTiledPanels {
                if let panel = entry.panel {
                    if panel.lastDisplayViewport != nil {
                        panel.updateScrollDisplayViewport(in: self)
                    }
                } else {
                    hasDead = true
                }
            }
            if hasDead { viewportTiledPanels.removeAll { $0.panel == nil } }
        }
    }

    private var bars = (vertical: ScrollIndicatorVisibility.automatic, horizontal: ScrollIndicatorVisibility.automatic)

    override init() {
        super.init()
        movement.onFramesWanted = { [weak self] in self?.onFramesWanted?() }
        scroller.onScrolled = { [weak self] standing in
            guard let self else { return }
            self.scrolled(to: standing)
        }
        scroller.onHeld = { [weak self] holding in self?.scrollerHeld(holding) }
        scroller.placingLayout = self
        document.scrollView = self
        setChildren([scroller])
        configure()
    }

    /// The content: one child, or several stacked down.
    @discardableResult
    override func setItems(_ items: [WinUILayoutItem]) -> Bool {
        wraps = items.count > 1

        var changed = false
        if wraps {
            let stack = wrapper ?? {
                let made = WinUIStackView(axis: .vertical)
                made.spacing = 0
                wrapper = made
                return made
            }()
            changed = stack.setItems(items)
            changed = document.setItems([WinUILayoutItem(view: stack)]) || changed
        } else {
            changed = document.setItems(items)
            wrapper = nil
        }
        if changed {
            subtreeInvalidationGen &+= 1
            invalidateMeasurements()
        }
        return changed
    }

    override func forgetMeasurements() {
        subtreeInvalidationGen &+= 1
        super.forgetMeasurements()
        document.forgetMeasurements()
        wrapper?.forgetMeasurements()
    }

    /// A lazy descendant can change the document's extent without changing this
    /// ScrollView's allocated frame. Make the native presenter read that extent
    /// again so its scroll range and thumb follow the same geometry as the rows.
    func invalidateContentExtent() {
        subtreeInvalidationGen &+= 1
        document.invalidateOwnMeasurements()
    }

    /// Where a `.defaultScrollAnchor` asks the scroller to begin: fractions
    /// across and down the content and the room. Applied once, on the first
    /// layout with a document to place.
    private var defaultAnchor: (x: Double, y: Double)?
    private var anchoredOnce = false

    /// Whether each axis moves only where the content fills the view: WinUI's `ScrollMode`. Down alone at first:
    /// the scroller's own set leaves a view that names no other way with down alone, and a patch that names no
    /// member of this registration never reaches `apply` to say otherwise.
    private var modes = (vertical: Int32(1), horizontal: Int32(0))
    private var inputDisabled = false

    /// The scroller's orientation, padding, bars, where a reader's default
    /// anchor asks it to begin, and an offset the tree moved it to.
    func apply(
        orientation: Axis, padding: EdgeInsets, verticalBar: ScrollIndicatorVisibility,
        horizontalBar: ScrollIndicatorVisibility, defaultAnchor: UnitPoint?, offset: Point?,
        bounce: ScrollBounceBehavior, bounceAxes: Axis.Set, position: ScrollPositionRequest? = nil,
        inputDisabled: Bool = false
    ) {
        self.inputDisabled = inputDisabled
        let mode: Int32 = bounce == .basedOnSize ? 2 : 1
        modes = (
            vertical: orientation == .horizontal || orientation == .neither ? 0
                : (bounceAxes.contains(.vertical) ? mode : 1),
            horizontal: orientation == .vertical || orientation == .neither ? 0
                : (bounceAxes.contains(.horizontal) ? mode : 1))
        if orientation != self.orientation || verticalBar != bars.vertical || horizontalBar != bars.horizontal {
            self.orientation = orientation
            bars = (verticalBar, horizontalBar)
            configure()
        } else {
            scroller.setModes(vertical: modes.vertical, horizontal: modes.horizontal, inputDisabled: inputDisabled)
        }
        if let position, position.revision != appliedPositionRevision {
            finishDefaultAnchor(consume: false)
            finishReaderDestination()
            if let edge = position.edge {
                if !anchoredOnce {
                    startedAtBottom = edge == .bottom
                    // An explicit edge takes precedence over the default anchor.
                    anchoredOnce = true
                    let frame = scroller.laidOutFrame
                    if frame.width <= 0 || frame.height <= 0 {
                        waitingForInitialEdge = true
                        // Keep the viewport and its background drawn while the document finds its edge.
                        document.setOpacity(0)
                    }
                }
                pinnedEdge = edge
            } else {
                pinnedEdge = nil
                revealInitialEdge()
            }
            appliedPositionRevision = position.revision
            positionRequest = position
            schedulePositionResolution()
        } else if position == nil, appliedPositionRevision != nil {
            appliedPositionRevision = nil
            cancelPosition()
        }
        writtenPadding = padding
        let resolvedPadding = SafeAreaArithmetic.physicalInsets(padding, direction: direction) + barsInsets
        if document.layoutPadding != resolvedPadding {
            document.layoutPadding = resolvedPadding
            document.forgetMeasurements()
            wrapper?.forgetMeasurements()
        }
        document.orientation = orientation
        self.defaultAnchor = defaultAnchor.map { ($0.x, $0.y) }
        if waitingForDefaultAnchor && defaultAnchor == nil { finishDefaultAnchor() }

        if let target = writtenOffset.written(offset, standing: self.offset, orientation: orientation) {
            finishDefaultAnchor()
            finishReaderDestination()
            move(to: target)
        } else if position == nil, !anchoredOnce, !waitingForDefaultAnchor, let defaultAnchor {
            if defaultAnchor.x == 0 && defaultAnchor.y == 0 {
                anchoredOnce = true
            } else {
                waitingForDefaultAnchor = true
                // Keep a transitioning scroll view visible from frame 0 so its
                // insertion transition (e.g. .transition(.offset(...))) is not
                // hidden behind opacity 0 while the initial scroll anchor settles.
                if !hasInsertionTransition {
                    document.setOpacity(0)
                }
                refreshLayoutWatch()
                WinUIDoorbell.afterInitialLayout { [weak self] in self?.resolveDefaultAnchor() }
            }
        }
    }

    override func contentSize(width: Double?) -> LayoutSize {
        // No native properties, parent relationships, or invalidations here.
        return document.naturalSize(width: width)
    }

    override var hasNativeProposals: Bool { true }
    override var retainsArithmeticOnNativeMeasure: Bool { true }
    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let viewport = resolve(in: Rect(0, 0, width ?? size.width, size.height))
        return [NativeProposal(view: scroller, place: viewport)]
    }

    override func restoreLayoutContext(in bounds: Rect, proposals: [NativeProposal]) {
        // Cached plans still restore the document's inherited insets before
        // its native presenter measures. The plan's finite bounds already
        // resolve an unspecified axis to its natural extent.
        _ = resolve(in: bounds)
    }

    private var viewportCut: Rect?

    override func writeCut(width: Double, height: Double) {
        super.writeCut(width: width, height: height)
        // Clip in the scroller's local coordinates, including both safe-area strips.
        let viewport = backgroundBounds(in: Rect(0, 0, width, height))
        let wanted = clipsViewport ? viewport : nil
        guard wanted != viewportCut else { return }
        viewportCut = wanted
        swiftomniui_winui_set_clip(scroller.layoutHandle, clipsViewport, SwiftOmniUIOutlineRectangle, 0,
                                   viewport.width, viewport.height)
    }

    override func backgroundBounds(in bounds: Rect) -> Rect {
        box.clips ? bounds : layoutSafeArea(in: bounds).viewport(in: bounds, axes: orientation)
    }

    override func activeArrangementRoom(in bounds: Rect) -> Rect { bounds }

    override func travels(to destination: Rect?) {
        isTravellingViewport = destination != nil
        super.travels(to: destination)
    }

    static var travellingViewportCount = 0

    private(set) var isTravellingViewport = false {
        didSet {
            if isTravellingViewport != oldValue {
                Self.travellingViewportCount += isTravellingViewport ? 1 : -1
            }
        }
    }

    isolated deinit {
        if isTravellingViewport {
            Self.travellingViewportCount -= 1
        }
    }

    override func safeAreaChanged() {
        subtreeInvalidationGen &+= 1
        if let context = safeAreaContext { _ = resolve(in: context.layout) }
        super.safeAreaChanged()
    }

    private func resolve(in bounds: Rect) -> Rect {
        let context = layoutSafeArea(in: bounds)
        let viewport = box.clips ? bounds : context.viewport(in: bounds, axes: orientation)
        let insets = SafeAreaContext.insets(of: context.safe, in: viewport)
        let consumed = context.consumed + insets
        if document.consumedInsets != consumed {
            document.consumedInsets = consumed
            document.layoutContextChanged()
            document.forgetMeasurements()
        }
        let padding = SafeAreaArithmetic.physicalInsets(writtenPadding, direction: direction) + insets
        if document.layoutPadding != padding {
            let horizontalChanged = document.layoutPadding.left != padding.left
                || document.layoutPadding.right != padding.right
            document.layoutPadding = padding
            // Resolved padding belongs to this proposal. Commit its native
            // contribution once after layout; selecting another plan must not
            // dirty an ancestor that is still measuring or arranging us.
            document.layoutContextChanged()
            document.forgetMeasurements()
            if horizontalChanged {
                wrapper?.forgetMeasurements()
            }
        }
        if barsInsets != insets || document.padding != padding { pendingInsets = insets }
        barsInsets = insets
        if pendingInsets != nil, !commitPending {
            commitPending = true
            WinUIDoorbell.afterInitialLayout { [weak self] in
                guard let self else { return }
                self.commitPending = false
                guard !self.detached, let insets = self.pendingInsets else { return }
                self.pendingInsets = nil
                self.document.padding = SafeAreaArithmetic.physicalInsets(self.writtenPadding, direction: self.direction) + insets
                self.scroller.insetScrollbars(insets)
                self.resolvePositionRequest()
                self.resolveDefaultAnchor()
            }
        }
        return viewport
    }

    private func refreshLayoutWatch() {
        let needed = waitingForDefaultAnchor || watchingPosition || readerDestination != nil
        guard needed != layoutWatchInstalled else { return }
        layoutWatchInstalled = needed
        if needed {
            swiftomniui_winui_scroller_watch_layout(scroller.handle, number) { number in
                MainActor.assumeIsolated {
                    guard let owner = WinUIView.find(number) as? WinUIScrollView else { return }
                    owner.resolvePositionRequest()
                    owner.resolveReaderDestination()
                    owner.resolveDefaultAnchor()
                }
            }
        } else {
            swiftomniui_winui_scroller_watch_layout(scroller.handle, number, nil)
        }
    }

    private func schedulePositionResolution() {
        watchingPosition = true
        refreshLayoutWatch()
        WinUIDoorbell.afterPass { [weak self] in
            self?.resolvePositionRequest()
        }
    }

    private func stopWatchingPosition() {
        guard watchingPosition else { return }
        watchingPosition = false
        refreshLayoutWatch()
    }

    private func cancelPosition() {
        positionRequest = nil
        pinnedEdge = nil
        stopWatchingPosition()
        revealInitialEdge()
    }

    /// The native viewport extends under bars; its document alone reserves
    /// their region. Descendants receive a consumed context, independent of
    /// the document's moving origin and of any enclosing scroller.
    override func arrange(in bounds: Rect) {
        let engine = WinUILayoutEngine.shared
        let prevScroll = engine.insideScrollSurface
        engine.insideScrollSurface = true
        defer { engine.insideScrollSurface = prevScroll }
        for proposal in preparedLayoutPlan(in: bounds) { proposal.view?.layout(proposal.place) }
        guard document.padding == document.layoutPadding else { return }
        if let target = writtenOffset.laidOutNow() {
            finishDefaultAnchor()
            move(to: target)
        }
    }

    /// Wakes pending initial-edge or default-anchor resolution once a nested
    /// lazy stack finishes placing its initial window (event-driven, no busy spin).
    func lazyInitialWindowPlaced() {
        guard !detached else { return }
        if watchingPosition { resolvePositionRequest() }
        if waitingForDefaultAnchor { resolveDefaultAnchor() }
    }

    /// The allocation can occur before the scroller publishes its range.
    /// Use its existing extent/layout notification before consuming the anchor.
    // A frame or GeometryReader can own the slide instead of the scroll view.
    // Stop at a sibling group or outer viewport so its transition stays independent.
    private var hasInsertionTransition: Bool {
        var current = sourceElement
        while let element = current {
            if element.transition != nil { return true }
            guard let parent = element.parent, parent.type != .scrollView, parent.type != .list,
                  !parent.children.contains(where: {
                      $0 !== element && !$0.isDeparting && $0.bool(.isLayoutDecoration) != true
                  }) else { break }
            current = parent
        }
        return false
    }

    /// Keep the document covered until the first native jump lands.
    private func resolveDefaultAnchor() {
        guard waitingForDefaultAnchor, !detached, !held,
              document.padding == document.layoutPadding else { return }
        guard let defaultAnchor else { finishDefaultAnchor(); return }
        if case .notReady = scroller.viewport(of: document) { return }
        var place = [0.0, 0.0]
        var ready: Int32 = 0
        swiftomniui_winui_scroller_place_for(
            scroller.handle, document.handle, defaultAnchor.x, defaultAnchor.y, &ready, &place)
        guard ready != 0 else { return }
        let standing = scroller.standing
        if let room = scroller.placed, room.width > 0, room.height > 0 {
            let content = document.contentSize(width: room.width)
            if defaultAnchor.y >= 0.99, content.height <= room.height + 0.5, standing.reach.y <= 0.5 {
                finishDefaultAnchor()
                return
            }
            if defaultAnchor.y >= 0.99, abs(max(0, content.height - room.height) - standing.reach.y) > 0.5 {
                return
            }
        }
        let target = ScrollArithmetic.kept(Point(x: place[0], y: place[1]), reach: standing.reach)
        let needsMove = ScrollArithmetic.differs(target, standing.offset)
        let directStack = document.items.first.flatMap { item in
            item.isShown ? item.view as? WinUILazyStackView : nil
        }
        let lazyReady = !swiftomniui_winui_scroller_jump_pending(scroller.handle)
            && (directStack?.isInitialWindowPlaced(in: self, beforeMoving: needsMove) ?? true)
            && scroller.ears.allSatisfy { ear in
                guard let stack = ear.owner as? WinUILazyStackView, stack !== directStack else { return true }
                return stack.isInitialWindowPlaced(in: self, beforeMoving: needsMove)
            }
        guard lazyReady else { return }
        if !needsMove {
            finishDefaultAnchor()
        } else if programTarget != target || !swiftomniui_winui_scroller_jump_pending(scroller.handle) {
            move(to: target)
        }
    }

    private func finishDefaultAnchor(consume: Bool = true) {
        if consume { anchoredOnce = true }
        guard waitingForDefaultAnchor else { return }
        waitingForDefaultAnchor = false
        if !waitingForInitialEdge { document.setOpacity(1) }
        refreshLayoutWatch()
        if !detached { onGeometryChanged?() }
    }

    private func resolvePositionRequest() {
        guard watchingPosition, !detached, !resolvingPosition, !held,
              document.padding == document.layoutPadding else { return }
        resolvingPosition = true
        defer { resolvingPosition = false }

        let standing = scroller.standing
        if let edge = pinnedEdge {
            // A zero range is valid for short documents once WinUI has a real viewport.
            if waitingForInitialEdge, case .notReady = scroller.viewport(of: document) { return }
            var target = standing.offset
            switch edge {
            case .top: target.y = 0
            case .bottom: target.y = standing.reach.y
            case .leading: target.x = direction == .rightToLeft ? standing.reach.x : 0
            case .trailing: target.x = direction == .rightToLeft ? 0 : standing.reach.x
            }
            if let room = scroller.placed, room.width > 0, room.height > 0 {
                let content = document.contentSize(width: room.width)
                if edge == .bottom, content.height <= room.height + 0.5, standing.reach.y <= 0.5 {
                    positionRequest = nil
                    revealInitialEdge()
                    return
                }
                if edge == .bottom, abs(max(0, content.height - room.height) - standing.reach.y) > 0.5 {
                    return
                }
                if (edge == .leading || edge == .trailing),
                   abs(max(0, content.width - room.width) - standing.reach.x) > 0.5 {
                    return
                }
            }
            let needsMove = ScrollArithmetic.differs(standing.offset, target)
            if waitingForInitialEdge {
                let directStack = document.items.first.flatMap { item in
                    item.isShown ? item.view as? WinUILazyStackView : nil
                }
                guard !swiftomniui_winui_scroller_jump_pending(scroller.handle),
                      directStack?.isInitialWindowPlaced(in: self, beforeMoving: needsMove) ?? true,
                      scroller.ears.allSatisfy({ ear in
                          guard let stack = ear.owner as? WinUILazyStackView, stack !== directStack else { return true }
                          return stack.isInitialWindowPlaced(in: self, beforeMoving: needsMove)
                      }) else { return }
            }
            if !needsMove {
                positionRequest = nil
                revealInitialEdge()
            } else if programTarget != target || !swiftomniui_winui_scroller_jump_pending(scroller.handle) {
                move(to: target)
            }
            return
        }
        guard let request = positionRequest else { return }
        if let id = request.id {
            guard let root = sourceElement else { return }
            positionRequest = nil
            stopWatchingPosition()
            scroll(to: id, in: root, anchorX: request.anchor?.x, anchorY: request.anchor?.y)
            return
        }
        // Point requests can arrive in the same patch as a larger document.
        // Wait if WinUI would clamp earlier than the current layout would.
        guard let room = scroller.placed, room.width > 0, room.height > 0 else { return }
        let content = document.contentSize(width: room.width)
        if (orientation == .horizontal || orientation == .both), let x = request.x,
           min(x, max(0, content.width - room.width)) > standing.reach.x + 0.5 { return }
        if (orientation == .vertical || orientation == .both), let y = request.y,
           min(y, max(0, content.height - room.height)) > standing.reach.y + 0.5 { return }
        positionRequest = nil
        stopWatchingPosition()
        move(to: Point(x: request.x ?? standing.offset.x, y: request.y ?? standing.offset.y))
    }

    private func revealInitialEdge() {
        guard waitingForInitialEdge else { return }
        waitingForInitialEdge = false
        document.setOpacity(1)
        onGeometryChanged?()
    }

    // MARK: - The user's movement

    /// The scroller's view changed: the program's move arriving, or the user's, joined to the moves before it until
    /// the display's next frame.
    private func scrolled(to standing: Point) {
        guard standing != offset else { return }
        subtreeInvalidationGen &+= 1
        let previous = offset
        offset = standing
        WinUILayoutView.scrollFlattenedHover(in: document, by: Point(standing.x - previous.x, standing.y - previous.y))
        if !held {
            refreshTiledDisplayWindows()
        }
        onGeometryChanged?()
        if waitingForInitialEdge { schedulePositionResolution() }

        if let target = programTarget {
            if !ScrollArithmetic.differs(target, standing) {
                programTarget = nil
                if waitingForDefaultAnchor { resolveDefaultAnchor() }
                return
            }
            if !held && swiftomniui_winui_scroller_jump_pending(scroller.handle) {
                return
            }
            programTarget = nil
        }
        // Suppress binding feedback, not the native position itself. Layout
        // anchoring can change that position while a tree patch is being applied.
        guard !ProgramWrite.isWriting, !waitingForInitialEdge else { return }
        // A bare offset change may be layout anchoring. Keep a point request
        // until the native range is ready; hold and scrollbar requests can supersede it.
        if let request = positionRequest, request.edge == nil, request.id == nil { return }
        finishDefaultAnchor()
        cancelPosition()
        movement.userMoved(from: previous, to: standing)
    }

    private var deferredScrollFlushQueued = false
    private func scheduleDeferredScrollFlush() {
        guard !deferredScrollFlushQueued else { return }
        deferredScrollFlushQueued = true
        WinUIDoorbell.afterPass { [weak self] in
            guard let self else { return }
            self.deferredScrollFlushQueued = false
            guard !self.detached, !self.held, !self.wantsFrames else { return }
            WinUITextView.flushDeferredScrollTextLayouts()
            WinUIRenderer.shared?.runtime.frames.laidOut()
        }
    }

    /// The user took hold of the scroller, or let go of it and left it to throw on.
    private func scrollerHeld(_ holding: Bool) {
        horizontalSamples = .init()
        verticalSamples = .init()
        lazyVelocity = Point(0, 0)
        lazyAcceleration = Point(0, 0)
        lazyInterval = Point(0, 0)
        lazyObservationLead = Point(0, 0)
        if holding {
            finishDefaultAnchor()
            cancelPosition()
            finishReaderDestination()
            programTarget = nil
            movement.holdBegan()
            lazyMotionStart = (scroller.standing.offset, WinUIFrameClock.monotonic())
        } else {
            lazyMotionStart = nil
            movement.holdEnded(rests: true)
            scheduleDeferredScrollFlush()
        }
        for ear in scroller.ears { ear.moved() }
    }

    /// Whether the scroller needs the display's frames.
    var wantsFrames: Bool { movement.wantsFrames }

    /// Whether the user holds the scroller: a live scroll the compositor sweeps
    /// under its own power, ahead of this thread's notices.
    var held: Bool { movement.holding }

    /// Shifts active motion velocity samples when scroll anchoring displaces
    /// document coordinates during live scrolling so prefetch direction stays intact.
    func shiftMotionSamples(dx: Double, dy: Double) {
        if dx != 0 { horizontalSamples.shift(by: dx) }
        if dy != 0 { verticalSamples.shift(by: dy) }
        if let start = lazyMotionStart {
            lazyMotionStart = (Point(start.offset.x + dx, start.offset.y + dy), start.time)
        }
    }

    /// Every lazy descendant follows one physical movement. A newly created
    /// nested panel can use its scroller's existing samples immediately.
    func lazyMotion(on axis: StackArithmetic.Axis) -> (velocity: Double, interval: Double, acceleration: Double) {
        axis == .vertical ? (lazyVelocity.y, lazyInterval.y, lazyAcceleration.y)
            : (lazyVelocity.x, lazyInterval.x, lazyAcceleration.x)
    }

    private func observeLazyMotion(at offset: Point, now: Double) {
        let refresh = WinUIFrameClock.current?.refreshInterval ?? 0
        guard held else { return }
        if let start = lazyMotionStart {
            lazyMotionStart = nil
            // The host's frame clock can use another origin (including a
            // deterministic test clock). Translate the captured start into it,
            // using the measured elapsed interval, rather than discarding the
            // first movement merely to establish an offset baseline.
            let elapsed = max(0, WinUIFrameClock.monotonic() - start.time)
            _ = horizontalSamples.observe(offset: start.offset.x, time: now - elapsed, refreshInterval: refresh)
            _ = verticalSamples.observe(offset: start.offset.y, time: now - elapsed, refreshInterval: refresh)
        }
        // Sample once per display frame. Mixing ViewChanged and Rendering
        // timestamps gives fragments of one movement different time origins,
        // causing the predicted lead to alternately grow and collapse.
        if let sample = horizontalSamples.observe(offset: offset.x, time: now, refreshInterval: refresh) {
            lazyVelocity.x = sample.velocity; lazyInterval.x = sample.interval
            lazyAcceleration.x = sample.acceleration
        }
        if let sample = verticalSamples.observe(offset: offset.y, time: now, refreshInterval: refresh) {
            lazyVelocity.y = sample.velocity; lazyInterval.y = sample.interval
            lazyAcceleration.y = sample.acceleration
        }
    }

    /// DirectScroll now reports the compositor tracker position while a gesture
    /// is live. Any remaining difference between that offset and the document
    /// viewport is the TransformToVisual lead lazy realization still applies.
    func liveObservationLead() -> Point {
        guard held else { return Point(0, 0) }
        if inFrameTick {
            return Point(abs(lazyObservationLead.x) > 0.5 ? lazyObservationLead.x : 0,
                         abs(lazyObservationLead.y) > 0.5 ? lazyObservationLead.y : 0)
        }
        guard case .ready(let docRect) = scroller.viewport(of: document) else { return Point(0, 0) }
        let standing = scroller.standing.offset
        let dx = standing.x - docRect.x
        let dy = standing.y - docRect.y
        return Point(abs(dx) > 0.5 ? dx : 0, abs(dy) > 0.5 ? dy : 0)
    }

    func observationLead(on axis: StackArithmetic.Axis) -> Double {
        axis == .vertical ? lazyObservationLead.y : lazyObservationLead.x
    }

    /// One frame of the display: what the scroller has to say, said here and nowhere else.
    func frame(now: Double) {
        if held {
            let offset = scroller.standing.offset
            // This position is read now, rather than at RenderingTime (the
            // frame XAML started earlier). Layout can advance the native
            // offset while delaying that callback. Pairing its newer position
            // with an older frame timestamp invents an acceleration and makes
            // the following realization request still larger.
            observeLazyMotion(at: offset, now: WinUIFrameClock.current?.now() ?? now)
            if case .ready(let rect) = scroller.viewport(of: document) {
                lazyObservationLead = Point(offset.x - rect.x, offset.y - rect.y)
            } else { lazyObservationLead = Point(0, 0) }
        }
        // Keep the visible window current through inertia, independently of
        // how many native ViewChanged notifications arrived between frames.
        scroller.ears.removeAll { $0.owner == nil }
        inFrameTick = true
        defer { inFrameTick = false }
        if held { refreshTiledDisplayWindows() }
        for ear in scroller.ears {
            if let frame = ear.frame { frame() }
            else { ear.moved() }
        }
        if pinnedEdge != nil {
            resolvePositionRequest()
        }
        if waitingForDefaultAnchor {
            resolveDefaultAnchor()
        }
        for report in movement.frame(now: now) {
            switch report {
            case .moved(let from, let to): onOffsetChanged?(from, to)
            case .rested:
                onScrollStopped?()
                scheduleDeferredScrollFlush()
            }
        }
    }

    override func detach() {
        detached = true
        isTravellingViewport = false
        finishDefaultAnchor()
        stopWatchingPosition()
        finishReaderDestination()
        pendingInsets = nil
        super.detach()
        onOffsetChanged = nil
        onScrollStopped = nil
        onGeometryChanged = nil
        onFramesWanted = nil
        scroller.detach()
    }

    // MARK: - WinUI's scroller

    /// A reader names logical content, including rows not yet materialized.
    /// Observe completed native layouts rather than consuming an initial zero
    /// allocation or scheduling a second layout to make the request work.
    @discardableResult
    func scroll(to name: String, in root: MountedElement, anchorX: Double?, anchorY: Double?) -> Bool {
        finishReaderDestination()
        func lazyTarget(in element: MountedElement) -> (WinUILazyView, String)? {
            if let view = (element.native as? WinUIElement)?.view as? WinUILazyView,
               let identity = element.lazyRows?.identity(forScrollID: name)
                    ?? (view.cells.position(of: name) != nil ? name : nil) { return (view, identity) }
            for child in element.children {
                if child !== root, (child.native as? WinUIElement)?.view is WinUIScrollView { continue }
                if let found = lazyTarget(in: child) { return found }
            }
            return nil
        }
        let lazy = lazyTarget(in: root)
        guard lazy != nil || root.first(id: .manual(name)) != nil else { return false }
        finishDefaultAnchor()
        cancelPosition()
        readerRoot = root
        readerLazy = lazy?.0
        readerIdentity = lazy?.1
        readerDestination = (name, anchorX, anchorY)
        refreshLayoutWatch()
        if let (view, identity) = lazy {
            view.requestReaderTarget(identity, anchor: view.axis == .vertical ? anchorY : anchorX)
        }
        resolveReaderDestination()
        return true
    }

    private func finishReaderDestination() {
        guard readerDestination != nil else { return }
        readerLazy?.finishReaderTarget()
        readerLazy = nil
        readerIdentity = nil
        readerRoot = nil
        readerDestination = nil
        readerMove = nil
        refreshLayoutWatch()
    }

    /// An explicit native scrollbar request supersedes an unfinished reader jump.
    func cancelReaderDestination() {
        finishDefaultAnchor()
        finishReaderDestination()
        cancelPosition()
    }

    private func resolveReaderDestination() {
        guard !resolvingReader, let request = readerDestination, let root = readerRoot else { return }
        resolvingReader = true
        defer { resolvingReader = false }
        func nativeView(_ element: MountedElement) -> WinUIView? {
            if let view = (element.native as? WinUIElement)?.view { return view }
            let children = request.y == 1 ? Array(element.children.reversed()) : element.children
            for child in children { if let view = nativeView(child) { return view } }
            return nil
        }
        let descendant: WinUIView?
        if let identity = readerIdentity, let lazy = readerLazy {
            guard lazy.cells.position(of: identity) != nil else { finishReaderDestination(); return }
            // One logical ForEach row can contain several sibling views.
            // Its native row container supplies their complete bounds.
            descendant = lazy.mounted[identity]?.view
        } else {
            guard let target = root.first(id: .manual(request.name)) else { finishReaderDestination(); return }
            descendant = nativeView(target)
        }
        guard let descendant, descendant.placed != nil else { return }
        let rowsReady = readerLazy.map { $0.cells.requestedItemsAreCurrent && !$0.needsRowMeasurements
            && !$0.cells.needsMeasurement } ?? true
        guard rowsReady else { return }
        guard let resolved = resolvePlace(for: descendant, anchorX: request.x, anchorY: request.y) else { return }
        let standing = scroller.standing
        let destination = ScrollArithmetic.kept(resolved, reach: standing.reach)
        if !ScrollArithmetic.differs(destination, standing.offset) {
            finishReaderDestination()
        } else if readerMove.map({ ScrollArithmetic.differs($0, destination) }) ?? true {
            readerMove = destination
            move(to: destination)
        }
    }

    private func resolvePlace(for descendant: WinUIView, anchorX: Double?, anchorY: Double?) -> Point? {
        var place = [0.0, 0.0]
        var found: Int32 = 0
        if descendant.isLayoutOnly, let placed = descendant.placed,
           let host = descendant.nearestNativeHost {
            var hostOrigin = [0.0, 0.0]
            swiftomniui_winui_scroller_place_for(scroller.handle, host.handle, 0, 0, &found, &hostOrigin)
            guard found != 0 else { return nil }
            let local = descendant.layoutOffset(relativeTo: host) ?? descendant.flattenedOriginInHost
            let offset = scroller.standing.offset
            let room = scroller.laidOutFrame
            let itemX = hostOrigin[0] + local.x
            let itemY = hostOrigin[1] + local.y
            if scroller.standing.reach.x > 0 {
                if let ax = anchorX {
                    place[0] = itemX + ax * placed.width - ax * room.width
                } else if placed.width > room.width || itemX + placed.width > offset.x + room.width {
                    place[0] = itemX + placed.width - room.width
                } else if itemX < offset.x {
                    place[0] = itemX
                } else {
                    place[0] = offset.x
                }
            } else {
                place[0] = offset.x
            }
            if scroller.standing.reach.y > 0 {
                if let ay = anchorY {
                    place[1] = itemY + ay * placed.height - ay * room.height
                } else if placed.height > room.height || itemY + placed.height > offset.y + room.height {
                    place[1] = itemY + placed.height - room.height
                } else if itemY < offset.y {
                    place[1] = itemY
                } else {
                    place[1] = offset.y
                }
            } else {
                place[1] = offset.y
            }
            return Point(x: place[0], y: place[1])
        }
        swiftomniui_winui_scroller_place_for(
            scroller.handle, descendant.handle, anchorX ?? .nan, anchorY ?? .nan, &found, &place)
        guard found != 0 else { return nil }
        return Point(x: place[0], y: place[1])
    }

    private func configure() {
        scroller.set(
            content: document, orientation: orientation, verticalBar: bars.vertical, horizontalBar: bars.horizontal)
        scroller.setModes(vertical: modes.vertical, horizontal: modes.horizontal, inputDisabled: inputDisabled)
    }

    /// Scrolls until `descendant` stands where the anchors say: fractions
    /// across and down it and the room, an absent one for "only where it is
    /// not wholly in view".
    func scroll(toDescendant descendant: WinUIView, anchorX: Double?, anchorY: Double?) {
        guard let destination = resolvePlace(for: descendant, anchorX: anchorX, anchorY: anchorY) else { return }
        move(to: destination)
    }

    var scrollGeometryNumbers: [Double]? {
        guard !waitingForInitialEdge else { return nil }
        let standing = scroller.standing.offset
        let content = document.contentPlacedSize
        let insets = document.layoutPadding
        let container = scroller.placed
        // Native zero is before the inset; ScrollGeometry's zero is at the content itself.
        return [
            standing.x - insets.left, standing.y - insets.top,
            content.width, content.height,
            insets.top, insets.left, insets.bottom, insets.right,
            container?.width ?? 0, container?.height ?? 0,
        ]
    }

    /// Moves the scroller to `target`, kept within what it reaches, as the program's move; one already there is
    /// left alone, as the scroller would say nothing of it.
    private func move(to target: Point) {
        let standing = scroller.standing
        let kept = ScrollArithmetic.kept(target, reach: standing.reach)
        guard ScrollArithmetic.differs(kept, standing.offset) else {
            offset = standing.offset
            return
        }

        subtreeInvalidationGen &+= 1
        programTarget = kept
        scroller.move(to: kept)
        onGeometryChanged?()
    }
}
