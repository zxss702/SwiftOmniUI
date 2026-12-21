//
//  WinUILazyView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/6.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// One entry per measured identity. Reading the widest row is constant time;
/// changing a width repairs only its path through this indexed max heap.
struct WinUILazyCrossExtents {
    private var heap: [(identity: String, extent: Double)] = []
    private var positions: [String: Int] = [:]

    var maximum: Double? { heap.first?.extent }

    subscript(identity: String) -> Double? {
        get { positions[identity].map { heap[$0].extent } }
        set {
            if let index = positions[identity] {
                if let newValue {
                    guard heap[index].extent != newValue else { return }
                    heap[index].extent = newValue
                } else {
                    let last = heap.removeLast()
                    positions.removeValue(forKey: identity)
                    guard index < heap.count else { return }
                    heap[index] = last
                    positions[last.identity] = index
                }
                repair(at: index)
            } else if let newValue {
                positions[identity] = heap.count
                heap.append((identity, newValue))
                repair(at: heap.count - 1)
            }
        }
    }

    private mutating func swap(_ a: Int, _ b: Int) {
        heap.swapAt(a, b)
        positions[heap[a].identity] = a
        positions[heap[b].identity] = b
    }

    private mutating func repair(at index: Int) {
        var index = index
        if index > 0, heap[index].extent > heap[(index - 1) / 2].extent {
            while index > 0 {
                let parent = (index - 1) / 2
                guard heap[index].extent > heap[parent].extent else { break }
                swap(index, parent)
                index = parent
            }
        } else {
            while index * 2 + 1 < heap.count {
                var child = index * 2 + 1
                if child + 1 < heap.count, heap[child + 1].extent > heap[child].extent { child += 1 }
                guard heap[child].extent > heap[index].extent else { break }
                swap(index, child)
                index = child
            }
        }
    }
}

/// What a lazy container's view does alike: it keeps the children in view
/// mounted - and only those - telling the tree which identities the window
/// wants built, and standing each at the offset its measure says.
///
/// The run's length is the estimates' before the children exist, so the
/// scroll room answers at once; a child's own measure lands as it mounts and
/// shifts the places after it, the way a scroller of estimated rows does.
/// Design: docs/design/host/items.md#the-view-moving
@MainActor
class WinUILazyView: WinUITravellingLayout {
    override var canHostFlattenedChildren: Bool { true }
    override var canHostDisplayList: Bool { true }
    override var usesViewportDisplayList: Bool { true }

    private static let maxTileCoverageSpan = 12288.0
    private var lastMountedGPUContentBounds: Rect?
    /// Last document bounds actually committed to the viewport DisplayLayer.
    /// A transient arrange can unmount the old window before the incoming rows
    /// are placed; clearing then blanks the compositor's live scroll.
    private var lastCommittedGPUContentBounds: Rect?

    private func clampedTileWindow(within content: Rect, liveViewport: Rect?) -> Rect {
        var x = content.x
        var y = content.y
        var w = content.width
        var h = content.height
        if let live = liveViewport, live.width > 0, live.height > 0 {
            let axisExtent = axis == .vertical ? live.height : live.width
            let paintMargin = (motionDirection != nil || jumpViewport != nil)
                ? max(768.0, axisExtent * 1.25)
                : max(512.0, axisExtent * 0.75)
            if axis == .vertical {
                let minY = max(content.y, (live.y - paintMargin).rounded(.down))
                let maxY = min(content.y + content.height, (live.y + live.height + paintMargin).rounded(.up))
                if maxY > minY {
                    y = minY
                    h = min(Self.maxTileCoverageSpan, maxY - minY)
                }
                if w > Self.maxTileCoverageSpan {
                    let center = live.x + live.width * 0.5
                    let desiredStart = (center - Self.maxTileCoverageSpan * 0.5).rounded(.down)
                    let maxStart = content.x + content.width - Self.maxTileCoverageSpan
                    x = min(max(content.x, desiredStart), maxStart)
                    w = Self.maxTileCoverageSpan
                }
            } else {
                let minX = max(content.x, (live.x - paintMargin).rounded(.down))
                let maxX = min(content.x + content.width, (live.x + live.width + paintMargin).rounded(.up))
                if maxX > minX {
                    x = minX
                    w = min(Self.maxTileCoverageSpan, maxX - minX)
                }
                if h > Self.maxTileCoverageSpan {
                    let center = live.y + live.height * 0.5
                    let desiredStart = (center - Self.maxTileCoverageSpan * 0.5).rounded(.down)
                    let maxStart = content.y + content.height - Self.maxTileCoverageSpan
                    y = min(max(content.y, desiredStart), maxStart)
                    h = Self.maxTileCoverageSpan
                }
            }
            return Rect(x: x, y: y, width: w, height: h)
        }
        if w > Self.maxTileCoverageSpan { w = Self.maxTileCoverageSpan }
        if h > Self.maxTileCoverageSpan { h = Self.maxTileCoverageSpan }
        return Rect(x: x, y: y, width: w, height: h)
    }

    private func refreshDisplayViewportWindowIfNeeded(for liveViewport: Rect) {
        guard hasNativeDisplayList,
              let content = lastCommittedGPUContentBounds ?? lastMountedGPUContentBounds,
              let current = lastDisplayViewport else { return }
        let axisExtent = axis == .vertical ? liveViewport.height : liveViewport.width
        let margin = max(256.0, axisExtent * 0.4)
        let needsShiftY = (liveViewport.y - current.y < margin && current.y > content.y + 0.5)
            || ((current.y + current.height) - (liveViewport.y + liveViewport.height) < margin
                && current.y + current.height < content.y + content.height - 0.5)
        let needsShiftX = (liveViewport.x - current.x < margin && current.x > content.x + 0.5)
            || ((current.x + current.width) - (liveViewport.x + liveViewport.width) < margin
                && current.x + current.width < content.x + content.width - 0.5)
        if needsShiftX || needsShiftY {
            updateViewportDisplayWindow(clampedTileWindow(within: content, liveViewport: liveViewport))
        }
    }

    override func displayListViewport(in bounds: Rect) -> Rect? {
        guard bounds.width > 0, bounds.height > 0 else {
            lastMountedGPUContentBounds = nil
            return nil
        }
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for item in mounted.values {
            guard item.view.isLayoutOnly, let place = item.view.placed else { continue }
            minX = min(minX, place.x)
            minY = min(minY, place.y)
            maxX = max(maxX, place.x + place.width)
            maxY = max(maxY, place.y + place.height)
        }
        guard minX.isFinite, minY.isFinite, maxX > minX, maxY > minY else {
            if hasNativeDisplayList, let previous = lastCommittedGPUContentBounds,
               !cells.orderedIdentities.isEmpty {
                lastMountedGPUContentBounds = previous
                return clampedTileWindow(within: previous,
                                         liveViewport: jumpViewport ?? announcedRect ?? lastTargetViewport ?? effectiveViewport)
            }
            lastMountedGPUContentBounds = nil
            return nil
        }
        let x: Double
        let right: Double
        if axis == .vertical {
            x = bounds.x
            right = bounds.x + bounds.width
        } else {
            x = max(bounds.x, minX.rounded(.down))
            right = min(bounds.x + bounds.width, maxX.rounded(.up))
        }
        let y: Double
        let bottom: Double
        if axis == .horizontal {
            y = bounds.y
            bottom = bounds.y + bounds.height
        } else {
            y = max(bounds.y, minY.rounded(.down))
            bottom = min(bounds.y + bounds.height, maxY.rounded(.up))
        }
        let w = right - x
        let h = bottom - y
        guard w > 0, h > 0 else {
            lastMountedGPUContentBounds = nil
            return nil
        }
        let content = Rect(x: x, y: y, width: w, height: h)
        lastMountedGPUContentBounds = content
        return clampedTileWindow(within: content,
                                 liveViewport: jumpViewport ?? announcedRect ?? lastTargetViewport ?? effectiveViewport)
    }
    /// The direction the children stack in.
    let axis: StackArithmetic.Axis

    /// The cells' bookkeeping: identities, mounted children, the runs' measures.
    let cells: LazyCells

    /// The children mounted now, by identity.
    private(set) var mounted: [String: WinUILayoutItem] = [:]
    /// A reader can name a row outside the native window. Keep that destination
    /// requested until its real layout has satisfied the scroll operation.
    var readerTarget: String?
    private var readerAnchor: Double?

    func requestReaderTarget(_ identity: String, anchor: Double?) {
        readerTarget = identity
        readerAnchor = anchor
        guard let place = cells.position(of: identity) else { return }
        let perRun = self is WinUILazyGridView ? max(1, cells.window?.perRun ?? 1) : 1
        let grid = self is WinUILazyGridView
        let run = cells.runs.location(of: place).run
        let count = cells.runs.count(items: cells.orderedIdentities.count, perRun: perRun)
        let start = grid ? cells.runs.offset(of: run, count: count) : cells.offset(of: place)
        let extent = grid ? cells.runs.extent(of: run) : cells.extents.extent(of: identity)
        let target = start..<(start + max(1, extent))
        cells.show(cells.window?.span ?? target, perRun: perRun, grid: grid, realize: target)
    }
    private var identitiesByView: [Int64: String] = [:]
    private var measurementRows: Set<String> = []
    private var measuredEmptyGeneration = -1
    var isPreparingRows = false

    override var hasNativeProposals: Bool { true }
    // Preparation always consumes dirty rows and cross-axis changes before
    // checking the plan. Those paths invalidate changed geometry explicitly;
    // a native callback alone need not discard the whole retained window.
    override var retainsArithmeticOnNativeMeasure: Bool { true }

    // A committed window can contain new rows (including empty fragments)
    // even when its range and the document's estimated extent did not change.
    var needsRowMeasurements: Bool {
        !measurementRows.isEmpty || (cells.requestedItemsAreCurrent
            && cells.element?.lazyRequestGeneration != measuredEmptyGeneration)
    }

    // Row invalidation names its work directly. A viewport pass must not
    // rediscover that work by polling every surviving row's revision.
    func rowMeasurementChanged(_ view: WinUIView) {
        if let identity = identitiesByView[view.number] {
            measurementRows.insert(identity)
            notifyEnclosingScrollViewSubtreeInvalidated()
        }
    }

    func measureMountedRows() {
        measurementRows.formUnion(mounted.keys)
        measuredEmptyGeneration = -1
    }

    func takeMeasurementRows() -> Set<String> {
        let rows = measurementRows
        measurementRows = []
        return rows
    }

    func completedMeasurement(_ identity: String) { measurementRows.remove(identity) }

    func rowSize(_ identity: String, item: WinUILayoutItem, proposedWidth: Double?) -> LayoutSize {
        if let kept = measured[identity], kept.proposal == proposedWidth,
           measuredRevisions[identity] == item.view.measurementRevision,
           measuredContexts[identity] == item.view.layoutContextRevision {
            return kept.size
        }
        // Row geometry selects the final native proposal; it must not prepare
        // the same subtree first at an unspecified height. prepareChildren
        // measures the completed plan and retries it if native sizes change.
        let size = Self.querySize { item.size(offered: proposedWidth) }
        cells.measurements += 1
        measured[identity] = (proposedWidth, size)
        measuredRevisions[identity] = item.view.measurementRevision
        measuredContexts[identity] = item.view.layoutContextRevision
        return size
    }

    /// A mounted row has a real measurement before its first visible placement.
    /// Only rows that have not been requested keep an estimated document extent.
    override func prepareLayoutContent(in bounds: Rect, measuringNative: Bool) {
        // setItems records new/replaced rows; measurement and context revisions
        // notify rowMeasurementChanged directly. A changed cross-axis proposal
        // records all rows in contentSize. Do not poll every retained row again
        // for each native Measure/Arrange and each visible-window refinement.
        let previousQuery = Self.queryingSize
        let previousPreparation = isPreparingRows
        Self.queryingSize = 0
        isPreparingRows = true
        defer {
            Self.queryingSize = previousQuery
            isPreparingRows = previousPreparation
        }
        _ = contentSize(width: axis == .vertical ? bounds.width : nil)
    }

    func takeEmptyRows() -> [String] {
        guard cells.requestedItemsAreCurrent,
              let generation = cells.element?.lazyRequestGeneration,
              generation != measuredEmptyGeneration else { return [] }
        measuredEmptyGeneration = generation
        return cells.orderedIdentities[cells.built].filter { mounted[$0] == nil }
    }

    // New rows must have real arranged coordinates before the native scroller
    // can use them as anchors. Promote them on the following measure pass.
    private var pendingAnchors: Set<Int64> = []
    private var placedAnchors: Set<Int64> = []
    private var readyAnchors: Set<Int64> = []
    // A vertical stack registers one already presented row, not every row in
    // its predicted window. Keep its native identity through the realization.
    private var viewportAnchor: String?
    private struct TailAnchorSample {
        let view: Int64
        let end: Double
        let revision: Int
        var adjusting = false
    }
    private var tailAnchorSample: TailAnchorSample?
    private var usesVisibleRowAnchor: Bool { true }
    private var mountedSourceID: ObjectIdentifier?
    private var hasMountedSource = false
    private var lastAcknowledgedGeneration = 0

    /// The scroller whose window the run answers, and the ear it hears it by.
    private weak var watching: WinUIScrollView?

    /// Natural sizes survive scrolling; content invalidation or a changed
    /// cross-axis proposal clears only the measurements that can be stale.
    var measured: [String: (proposal: Double?, size: LayoutSize)] = [:]
    /// The revision of each row's view when it was measured: a row is measured again when its own view changed.
    var measuredRevisions: [String: Int] = [:]
    private var measuredContexts: [String: Int] = [:]
    var measuredRevision = -1
    var measuredAcross: Double?
    var naturalAcross = 44.0
    /// The across size of every row measured in the room `measuredAcross` names: the
    /// widest row the document was told about, and not the widest row now mounted.
    var acrossWidest = WinUILazyCrossExtents()
    var geometryChanged = false
    var pendingArrangeForGeometry = false
    var measuredExtent = 0.0
    var correctingEstimatedExtent = false
    private var contentExtentRevision = 0
    override var parentMeasurementRevision: Int { contentExtentRevision }

    /// A window change under way asks the run again once, not per notice.
    private var retellQueued = false
    /// WinUI's effective viewport is the compositor's window in this panel's coordinates.
    private var effectiveViewport: Rect?
    private var lastTargetViewport: Rect?
    private var lastReportedVisibleSpan: Range<Double>?
    private var previousPreparationDuration = 0.0
    private var latestPreparationDuration = 0.0
    private var preparedRowCosts = WinUILazyCrossExtents()
    private var preparingIdentities: Set<String> = []
    private(set) var scrollVelocity = 0.0
    private(set) var scrollAcceleration = 0.0
    private(set) var scrollInterval = 0.0
    var preparationDuration: Double { max(latestPreparationDuration, preparedRowCosts.maximum ?? 0) }
    private(set) var scrollObservationLead = 0.0
    private var preparationStarted: Double?
    private var arrangedPreparation = WinUILazyPrefetch.PreparedRows()
    private var displayInterval: Double {
        let refresh = WinUIFrameClock.current?.refreshInterval ?? 0
        return refresh > 0 ? refresh : scrollInterval
    }

    /// The viewport the scroller's own notices last named - newer than the
    /// effective viewport while a move stands between them.
    private var announcedRect: Rect?
    /// A program jump deferred by native layout still owes its requested window.
    private var preparedViewport: Rect?
    /// ScrollTo without animation is still asynchronous. Keep its prepared
    /// window until that native operation completes or is cancelled.
    fileprivate var jumpViewport: Rect?
    private var jumpNeedsNeighbours = true
    /// ScrollTo is asynchronous. Keep already placed rows covering the old
    /// viewport until the native request completes; never build the gap between
    /// that viewport and a distant destination.
    private var jumpRetained: Set<String> = []
    private var pendingScrollTarget: Point?
    private(set) var isWaitingForViewport = false
    /// The ear the run hears its scroller's moves by, ahead of the effective viewport's notice.
    private var scrollEar: WinUIScrollEar?
    /// A notice realizing rows is under way; one it raises itself is heard
    /// after it, its viewport already taken.
    private var inViewportChange = false
    private var pendingViewport = false
    private var fillingWindow = false
    private var pendingContentExtent = false
    private(set) var placedFirstWindow = false
    private(set) var expansionRuns = 1
    var pendingDepartingShift = Point.zero

    /// The mounted rows still on their way: a change's own rows while the change stands, and
    /// afterwards the mounts the motion itself says are moving.
    ///
    /// A row the run no longer shows is none of them. `LazyCells.show` keeps only the rows it
    /// still holds a place for, so one left here would stand against the set the run kept for
    /// good - a viewport re-ask, and a window re-tell, on every pass until the animation ends,
    /// and for ever where none ends.
    var travellingIdentities: Set<String> {
        if !cells.animatesChanges, places.layoutMotion == nil, jumpRetained.isEmpty, jumpViewport == nil {
            if let anchor = viewportAnchor, cells.position(of: anchor) != nil {
                return [anchor]
            }
            return []
        }
        let moving: Set<String>
        if cells.animatesChanges {
            moving = Set(mounted.keys)
        } else if let motion = places.layoutMotion {
            moving = Set(mounted.compactMap { identity, item in
                motion.isTravelling(mount: item.mount) ? identity : nil
            })
        } else {
            moving = []
        }
        var kept = jumpRetained
        if let viewportAnchor { kept.insert(viewportAnchor) }
        if let destination = jumpViewport.flatMap({ windowSpan(in: $0) }) {
            let perRun = cells.window?.perRun ?? 1
            let count = cells.orderedIdentities.count
            let grid = self is WinUILazyGridView
            let places = grid
                ? cells.runs.places(in: destination, overscan: 0, count: cells.runs.count(items: count, perRun: perRun))
                : cells.places(in: destination, overscan: 0)
            let neighbours = max(0, places.lowerBound - 1)..<(places.upperBound + 1)
            let requested = grid ? cells.runs.items(in: neighbours, count: count) : neighbours.clamped(to: 0..<count)
            // Rows already selected by the destination need no extra retention
            // request. Tiny moves within one mounted window must remain no-ops.
            kept = Set(kept.filter { identity in
                guard let position = cells.position(of: identity) else { return false }
                return !requested.contains(position)
            })
        }
        return Set(moving.union(kept).filter { cells.position(of: $0) != nil })
    }

    init(axis: StackArithmetic.Axis, cells: LazyCells) {
        self.axis = axis
        self.cells = cells
        super.init()
        // As in the recycled macOS stack, measuring one row replaces just
        // that row's estimate. A running mean moves every unknown row.
        cells.extents.usesMeasuredEstimate = !usesVisibleRowAnchor
        cells.runs.usesMeasuredEstimate = !usesVisibleRowAnchor
        cells.onRowsRequested = { [weak self] in
            // Opening a page measures the whole first viewport, often with cold
            // templates/fonts. It is not the latency of one incoming scroll
            // batch and must not inflate the first fling's prediction.
            guard let self, self.watching?.held == true else { return }
            let next = Set(self.cells.orderedIdentities[self.cells.built])
            let continues = !self.preparingIdentities.isDisjoint(with: next)
            self.preparingIdentities.formIntersection(next)
            self.preparingIdentities.formUnion(next.filter { self.mounted[$0] == nil })
            // Expanding the same unarranged window must not restart the timer:
            // a cheap neighbour after a table used to hide that table's entire
            // construction time. A disjoint request does supersede the old work.
            if !continues { self.preparationStarted = WinUIFrameClock.monotonic() }
        }
        cells.prefetchReady = { [weak self] in
            guard let self else { return false }
            let reason: String
            if self.isDetached { reason = "detached" }
            else if self.cells.animatesChanges { reason = "animation" }
            else if WinUIView.arranging != 0 || WinUIView.measuring != 0 { reason = "layout-pass" }
            else if self.placed == nil { reason = "unallocated" }
            else if self.needsRowMeasurements { reason = "measurement" }
            else if self.hasUnplacedRows() { reason = "placement" }
            else { reason = "ready" }
            if let observer = WinUIElement.workObserver, let sourceElement = self.sourceElement {
                observer("prefetch-gate-" + reason, sourceElement.type, 0)
            }
            return reason == "ready"
        }
        swiftomniui_winui_panel_enable_viewport_tiles(handle)
        swiftomniui_winui_panel_watch_viewport(handle, true)
    }

    /// A sparse patch can refresh row content without rebuilding layout items.
    func refreshContent() {
        let contentChanged = cells.takeItems()
        refreshContent(contentChanged: contentChanged)
    }

    private func refreshContent(contentChanged: Bool) {
        let generation = cells.element?.lazyRequestGeneration ?? 0
        let requestAcknowledged = generation != lastAcknowledgedGeneration
        lastAcknowledgedGeneration = generation
        let source = cells.element?.lazyRows
        let sourceID = source.map(ObjectIdentifier.init)
        let sourceChanged = !hasMountedSource || mountedSourceID != sourceID
        let followsSource = hasMountedSource && source?.predecessor == mountedSourceID
        mountedSourceID = sourceID
        hasMountedSource = true
        // A content revision can be only a drawing change. The row's own measurement
        // revision is the layout signal; an unchanged revision needs no native pass.
        // Structural changes still need a pass to place their new window.
        let rowSizeChanged = contentChanged && !measurementRows.isEmpty
        // A retained row may grow without changing the source identities.
        // Its later siblings still need the patch's placement law.
        if rowSizeChanged { cells.animatesChanges = true }
        if sourceChanged || !measurementRows.isEmpty || (requestAcknowledged && cells.animatesChanges) {
            invalidateMeasure()
            invalidateArrange()
        }
        if sourceChanged {
            // A local edit removes only widths belonging to deleted identities.
            // Surviving offscreen measurements need neither scanning nor rebuilding.
            if let source, followsSource {
                for identity in source.removed { acrossWidest[identity] = nil }
                // A splice preserves the measurements of the surviving IDs.
                // setItems and row revision notifications already enqueue any
                // mounted row whose view or measurement inputs actually changed.
            } else {
                acrossWidest = WinUILazyCrossExtents()
                measureMountedRows()
            }
            if cells.total != measuredExtent { commitChangedContentExtent() }
            else { invalidateNativeAnchorLayout() }
        }
        if sourceChanged || requestAcknowledged { retell() }
    }

    func setItems(_ items: [(identity: String, item: WinUILayoutItem)], contentChanged: Bool = false) {
        notifyEnclosingScrollViewSubtreeInvalidated()
        let observer = WinUIElement.workObserver
        var stageStarted = observer == nil ? 0 : WinUIFrameClock.monotonic()
        func recordStage(_ name: String) {
            guard let observer, let sourceElement else { return }
            let now = WinUIFrameClock.monotonic()
            observer(name, sourceElement.type, now - stageStarted)
            stageStarted = now
        }
        let sourceID = cells.element?.lazyRows.map(ObjectIdentifier.init)
        let sourceChanged = !hasMountedSource || mountedSourceID != sourceID
        var now: [String: WinUILayoutItem] = [:]
        now.reserveCapacity(items.count)
        for (identity, item) in items where now[identity] == nil {
            now[identity] = item
        }
        guard now.keys != mounted.keys || now.contains(where: {
            mounted[$0.key]?.arranges(like: $0.value) != true
        }) else {
            // A content patch may change a row's drawing without changing its
            // geometry. Re-measure only when its own view says its size is stale.
            refreshContent(contentChanged: contentChanged)
            return
        }
        if now.contains(where: { identity, item in
            guard let old = mounted[identity], old.view === item.view else { return false }
            return !old.arranges(like: item)
        }) { cells.animatesChanges = true }
        for (identity, previous) in mounted {
            if now[identity]?.view !== previous.view {
                preparedRowCosts[identity] = nil
                identitiesByView.removeValue(forKey: previous.view.number)
                measurementRows.remove(identity)
                if !previous.view.isLayoutOnly {
                    swiftomniui_winui_scroller_anchor(previous.view.presentationHandle, false)
                }
                if viewportAnchor == identity { viewportAnchor = nil }
                pendingAnchors.remove(previous.view.number)
                placedAnchors.remove(previous.view.number)
                readyAnchors.remove(previous.view.number)
            }
            if now[identity]?.view !== previous.view || now[identity]?.values != previous.values {
                measured.removeValue(forKey: identity)
                measuredRevisions.removeValue(forKey: identity)
                measuredContexts.removeValue(forKey: identity)
            }
        }
        if !cells.inserting.isDisjoint(with: now.keys) { cells.animatesChanges = true }
        for item in items {
            identitiesByView[item.item.view.number] = item.identity
            if mounted[item.identity]?.arranges(like: item.item) != true {
                measurementRows.insert(item.identity)
            }
            if cells.inserting.contains(item.identity),
               let phase = item.item.element?.transition?.insertion {
                // Translation needs a native transform. Resolve ownership before
                // setChildren, not inside the first insertion frame in Arrange.
                if phase.blur != nil {
                    item.item.view.prepareBlur()
                } else if phase.offset != nil || phase.move != nil,
                          places.willAnimate(arrivalMotion: arrivalMotion) {
                    item.item.view.setLayoutOnly(false)
                }
            }
            item.item.view.placingLayout = self
            if mounted[item.identity]?.view !== item.item.view
                || mounted[item.identity]?.departing != item.item.departing {
                let view = item.item.view
                if !view.isLayoutOnly {
                    swiftomniui_winui_scroller_anchor(view.presentationHandle, false)
                }
                if viewportAnchor == item.identity { viewportAnchor = nil }
                readyAnchors.remove(view.number)
                placedAnchors.remove(view.number)
                if item.item.departing { pendingAnchors.remove(view.number) }
                else { pendingAnchors.insert(view.number) }
            }
        }
        mounted = now
        measuredEmptyGeneration = -1
        recordStage("rows-update")
        refreshContent(contentChanged: contentChanged)
        recordStage("rows-refresh")
        rowViews = items.map(\.item.view)
        setChildren(heldViews())
        recordStage("rows-attach")
        // Recycling and row patches only change this panel's arrangement.
        // The document is invalidated when measured content extent actually
        // changes, never for a paint-only update or a zero-COM overscan row swap.
        forgetMeasurements()
        let hasNativeRows = rowViews.contains { !$0.isLayoutOnly }
        if !placedFirstWindow || sourceChanged || hasNativeRows || cells.total != measuredExtent {
            invalidateMeasure()
        }
        invalidateArrange()
        if sourceChanged, cells.total != measuredExtent { commitChangedContentExtent() }
    }

    func commitChangedContentExtent() {
        if fillingWindow { pendingContentExtent = true; return }
        // Internal row invalidation is not a changed document size. Parents
        // observe this revision only when this layout reports a new extent.
        contentExtentRevision &+= 1
        // Discard old arithmetic now; native requests already defer during layout.
        // If the enclosing owner or scroll document is ALREADY inside its own
        // real MeasureOverride (`isNativeMeasuring && queryingSize == 0`), it is
        // about to return this exact new extent directly to XAML right now —
        // do not queue a redundant post-pass `requestNativeMeasure()` that would
        // force a second full XAML layout pass at the same width!
        let scroll = clip ?? declaredScroll
        let owner = placingLayout ?? declaredScroll
        // `ScrollDocument.MeasureOverride` computes its layout plan inside
        // `Self.querySize`, so `queryingSize > 0` even during a real native
        // MeasureOverride. `isNativeMeasuring` alone proves the owner/document
        // is inside its real MeasureOverride and about to return this extent.
        let documentIsMeasuring = scroll?.document.isNativeMeasuring == true
        let ownerIsMeasuring = documentIsMeasuring || owner?.isNativeMeasuring == true
            || (owner?.isLayoutOnly == true && owner?.nearestNativeHost?.isNativeMeasuring == true)
        ProgramWrite.perform {
            forgetMeasurements()
            owner?.childExtentDidChange(self, skipNativeMeasureIfMeasuring: ownerIsMeasuring)
            if let scroll {
                if documentIsMeasuring {
                    scroll.document.forgetMeasurements()
                } else {
                    scroll.invalidateContentExtent()
                }
            }
        }
    }

    /// The scroller an ancestor element declares on this run's own axis, where the placing
    /// layouts do not reach one yet.
    private var declaredScroll: WinUIScrollView? {
        var ancestor = sourceElement?.parent
        while let each = ancestor {
            if let scroll = each.winUI.view as? WinUIScrollView, scroll.orientation.takes(axis) { return scroll }
            ancestor = each.parent
        }
        return nil
    }

    /// The nearest scroller clipping this run on its own axis, found up the
    /// placing layouts through the document it holds, or none: a scroller
    /// turned the other way narrows nothing of this run's window.
    private var clip: WinUIScrollView? {
        var layout: WinUILayoutView? = placingLayout
        while let current = layout {
            if let document = current as? WinUIScrollDocument {
                guard let scroll = document.scrollView else { break }
                if scroll.orientation.takes(axis) { return scroll }
                layout = scroll.placingLayout
            } else {
                layout = current.placingLayout
            }
        }
        return nil
    }

    /// Scroll notices name the actual position before layout's viewport event catches up.
    private var viewport: Rect? {
        announcedRect ?? effectiveViewport
    }

    private var initialStackEdge: Edge? {
        guard self is WinUILazyStackView, axis == .vertical,
              let edge = watching?.initialEdge, edge == .top || edge == .bottom else { return nil }
        return edge
    }

    private var includesNeighbours: Bool {
        initialStackEdge == nil || motionDirection != nil || readerTarget != nil
            || (jumpViewport != nil && jumpNeedsNeighbours && initialStackEdge == nil)
    }

    fileprivate var motionDirection: FloatingPointSign? {
        if scrollVelocity != 0 { return scrollVelocity > 0 ? .plus : .minus }
        // ScrollAnimationStarting precedes the first compositor movement.
        // Its endpoints only supply a direction for the bounded buffer;
        // they must never select the destination as the visible window.
        guard let scroll = watching, scroll.held, let end = scroll.scroller.finalOffset else { return nil }
        let start = scroll.scroller.standing.offset
        let distance = axis == .vertical ? end.y - start.y : end.x - start.x
        return distance == 0 ? nil : distance.sign
    }

    func isInitialWindowPlaced(in scroll: WinUIScrollView, beforeMoving: Bool) -> Bool {
        guard !isDetached, clip === scroll, !cells.orderedIdentities.isEmpty else { return true }
        let span: Range<Double>?
        if beforeMoving {
            // Vertical lazy stacks (including wrapped ones like .selectable())
            // resolve the pending bottom/top window from their measured extent.
            guard self is WinUILazyStackView, axis == .vertical,
                  scroll.initialEdge == .top || scroll.initialEdge == .bottom else { return true }
            guard let window = cells.window else { retell(); return false }
            span = window.span
        } else {
            guard let rect = currentNativeViewport() else {
                if placingLayout !== scroll.document, !isAttached { return true }
                retell()
                return false
            }
            span = windowSpan(in: rect)
        }
        guard let span, !span.isEmpty else { return true }
        guard hasBuiltVisibleWindow(in: span), !hasUnplacedRows(in: cells.places(in: span, overscan: 0)) else {
            retell()
            return false
        }
        return true
    }

    func viewportReported(_ rect: Rect) {
        // EffectiveViewportChanged can arrive inside XAML's own layout. Fill
        // visible demand from the coalesced turn, never mutate children there.
        watchClip()
        // EffectiveViewportChanged fires as the compositor translates content.
        // During a live scroll the display frame already samples that window.
        if watching?.held == true {
            WinUIRenderer.shared?.runtime.displayCycle.hold()
            return
        }
        guard let current = currentNativeViewport() else { return }
        effectiveViewport = current
        announcedRect = current
        if !placedFirstWindow, WinUIView.arranging == 0, WinUIView.measuring == 0, !inViewportChange {
            runRetell()
        } else {
            retell()
        }
    }

    private func currentNativeViewport() -> Rect? {
        guard let scroll = watching else { return nil }
        let result = scroll.scroller.viewport(of: self)
        switch result {
        case .ready(var rect):
            isWaitingForViewport = false
            // DirectScroll viewport reads now follow the compositor tracker.
            // Any remaining TransformToVisual lead is still applied so visible
            // realization tracks the on-screen window rather than a stale notice.
            if scroll.held {
                let lead = scroll.liveObservationLead()
                if axis == .vertical { rect.y += lead.y }
                else { rect.x += lead.x }
            }
            return rect
        case .failed:
            preconditionFailure("WinUI could not read the lazy view's native viewport")
        case .notReady:
            // The relay retains the request and resumes it from a real native
            // layout notification. Do not turn an old allocation into a viewport.
            isWaitingForViewport = true
            effectiveViewport = nil
            announcedRect = nil
            lastTargetViewport = nil
            preparedViewport = nil
            return nil
        }
    }

    /// A native viewport notice triggers a fresh intersection read. Its event
    /// rectangle can already precede another allocation or compositor offset.
    /// Program jumps supply their explicit target separately.
    func viewportChanged(_ reported: Rect, effective: Bool = true, target override: Rect? = nil,
                         completingJump: Bool = false, fillingVisible: Bool = false) {
        guard clip != nil else { return }
        watchClip()
        let rect: Rect
        if effective {
            guard let current = currentNativeViewport() else { return }
            rect = current
            effectiveViewport = current
            announcedRect = current
        } else {
            rect = reported
        }
        // A finite empty intersection is a real offscreen window. It must
        // retire the previous visible range instead of waiting for attachment.
        guard rect.x.isFinite, rect.y.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.width >= 0, rect.height >= 0 else {
            preconditionFailure("WinUI supplied an invalid lazy viewport")
        }
        isWaitingForViewport = false
        if let override { preparedViewport = override }
        // A notice a mount or a place of this one's own raises answers nothing
        // new - but its viewport is news, so it re-asks once this one is over.
        guard !inViewportChange else { pendingViewport = true; return }
        inViewportChange = true
        defer {
            inViewportChange = false
            if pendingViewport {
                pendingViewport = false
                WinUIDoorbell.afterPass { [weak self] in
                    guard let self, let viewport = self.viewport else { return }
                    self.viewportChanged(viewport, effective: false, fillingVisible: true)
                }
            }
        }
        if override == nil, jumpViewport != nil {
            if watching.map({ swiftomniui_winui_scroller_jump_pending($0.scroller.handle) }) == true {
                return
            }
            jumpViewport = nil
            jumpRetained.removeAll(keepingCapacity: true)
        }
        guard var target = override ?? preparedViewport ?? jumpViewport ?? announcedRect ?? viewport else { return }
        if let identity = readerTarget, let place = cells.position(of: identity) {
            let perRun = self is WinUILazyGridView ? max(1, cells.window?.perRun ?? 1) : 1
            let run = cells.runs.location(of: place).run
            let count = cells.runs.count(items: cells.orderedIdentities.count, perRun: perRun)
            let start = self is WinUILazyGridView
                ? cells.runs.offset(of: run, count: count) : cells.offset(of: place)
            let extent = self is WinUILazyGridView ? cells.runs.extent(of: run) : cells.extents.extent(of: identity)
            let room = axis == .vertical ? target.height : target.width
            let origin = axis == .vertical ? target.y : target.x
            let destination: Double
            if let anchor = readerAnchor {
                destination = start + anchor * (extent - room)
            } else if extent > room || start + extent > origin + room {
                // Match the native reader: an oversized row stays aligned to
                // its trailing edge instead of alternating on every notice.
                destination = start + extent - room
            } else {
                destination = min(origin, start)
            }
            // Prepare the real viewport around the row, not the row's entire
            // height. A tall message must not expand the realization window.
            if axis == .vertical { target.y = max(0, destination) }
            else { target.x = max(0, destination) }
        }
        let edge = initialStackEdge
        cells.physicalPrefetchDirection = motionDirection
        let viewportLength = axis == .vertical ? target.height : target.width
        if motionDirection != nil {
            let frameSpan = max(displayInterval, min(preparationDuration, 48.0))
            let desiredStep = max(abs(scrollVelocity) * frameSpan * 3.0, 480.0)
            cells.prefetchStepDistance = min(desiredStep, max(min(viewportLength * 2.5, 1920.0), 480.0))
        } else if placedFirstWindow, initialStackEdge == nil, viewportLength > 0 {
            cells.prefetchStepDistance = min(viewportLength * 0.35, 280.0)
        } else {
            cells.prefetchStepDistance = 0
        }
        let neighbours = includesNeighbours
        let scroll = neighbours ? nil : watching
        let standing = edge == nil ? nil : scroll?.scroller.standing
        let directItem: WinUILayoutItem? = scroll?.document.items.first.flatMap { $0.view === self ? $0 : nil }
        let allocation = directItem == nil ? nil : scroll?.scroller.laidOutFrame
        let documentWidth = directItem == nil ? nil : scroll?.document.laidOutFrame.width
        let fromEnd = edge == .bottom || (edge == nil && motionDirection == .minus)
        // Measure the initial edge against the current document estimate, even
        // while the native presenter still has the previous scroll range.
        let grid = self is WinUILazyGridView
        let unshifted = target
        let initialAllocatedExtent = allocatedExtent
        let initialBaseTotal = grid
            ? cells.runs.total(count: cells.runs.count(items: cells.orderedIdentities.count, perRun: cells.window?.perRun ?? 1))
            : cells.total
        func initialWindow() -> (rect: Rect, extent: Double?) {
            var rect = unshifted
            var extent: Double?
            var bottom = standing?.reach.y ?? 0
            if let scroll, let directItem, let allocation, let documentWidth {
                let plan = Self.querySize {
                    ScrollArithmetic.arrange(
                        directItem, padding: scroll.document.layoutPadding, orientation: scroll.orientation,
                        in: LayoutSize(width: documentWidth, height: allocation.height))
                }
                extent = axis == .vertical ? plan.place.height : plan.place.width
                bottom = max(0, plan.document.height - allocation.height)
            } else if edge != nil {
                // When the lazy stack is wrapped (e.g. .padding / .selectable / .overlay),
                // directItem is nil, but the stack's own measured total still shifts the
                // document's bottom reach by the same delta. Keep the target window pinned
                // to the live bottom instead of scanning backward through stale offsets.
                let liveTotal = grid
                    ? cells.runs.total(count: cells.runs.count(items: cells.orderedIdentities.count, perRun: cells.window?.perRun ?? 1))
                    : cells.total
                let delta = liveTotal - initialBaseTotal
                extent = max(0, initialAllocatedExtent + delta)
                bottom = max(0, bottom + delta)
            }
            if let edge, let standing {
                rect.y += (edge == .bottom ? bottom : 0) - standing.offset.y
            }
            return (rect, extent)
        }
        let initial = initialWindow()
        target = initial.rect
        let end = axis == .vertical ? target.y + target.height : target.x + target.width
        let mayMeasurePastAllocation = !grid && edge == nil && end > initialAllocatedExtent
        let revision = grid ? cells.runs.revision : cells.extents.revision
        if WinUIView.arranging == 0, WinUIView.measuring == 0 {
            selectViewportAnchor(in: viewport)
        }
        let keeping = travellingIdentities
        // Anchor geometry follows the actual native window. Only an explicit
        // program jump selects a different window before that position changes.
        var incoming = windowSpan(in: target, extent: initial.extent)
        var visibleReportSpan = safeVisibleSpan(in: target, extent: initial.extent) ?? incoming
        // A finite zero-area panel has not yet received a native allocation.
        // Preserve the previous window until the scroller can name real room.
        guard cells.orderedIdentities.isEmpty || allocatedExtent > 0 else { return }
        var span = edge != nil ? incoming : self.span ?? incoming
        var realize = neighbours ? realizationSpan(in: target) : incoming
        var demand = immediateDemandSpan(in: target, incoming: incoming, realize: realize)
        // An outer lazy row may itself be a lazy document. Its native panel
        // exists before entering the viewport, but previously its empty visible
        // intersection discarded all look-ahead, leaving that entire row blank
        // until it became visible. Prepare only the buffered intersection,
        // through the same optional frame queue as ordinary ahead work.
        if incoming == nil {
            cells.cancelPrefetch(invalidate: false)
            if realize != nil {
                scheduleOffscreenWindow()
                return
            }
            let start = axis == .vertical ? target.y : target.x
            let room = axis == .vertical ? target.height : target.width
            let approaching = scrollVelocity > 0 ? start + room <= 0
                : scrollVelocity < 0 && start >= allocatedExtent
            if approaching, !cells.built.isEmpty {
                // A viewport change can leave a prepared panel just outside
                // the buffer. Keep its bounded batch until it enters, motion
                // stops/reverses, or the outer lazy window releases the panel. Otherwise each
                // sample destroys and rebuilds the same expensive Markdown.
                WinUIRenderer.shared?.runtime.lazyPrefetch.cancel(owner: self)
                return
            }
        }
        // A stationary stack only realizes demand. Its wider resting span
        // retains rows already built; it is not a request for new rows.
        let resting = !grid && motionDirection == nil && jumpViewport == nil
        guard lastTargetViewport != target || lastReportedVisibleSpan != visibleReportSpan
            || cells.window?.span != (span ?? 0..<0)
            || cells.window?.realize != ((resting ? demand ?? span : realize) ?? 0..<0)
            || cells.window?.revision != revision || cells.needsWindowUpdate
            || measuredRevision != measurementRevision || needsRowMeasurements || geometryChanged
            || cells.retained != keeping || cells.windowIncludesNeighbours != neighbours
        else { preparedViewport = nil; return }
        // Never replace native rows during a pass that cannot measure their
        // replacements. The frame clock resumes this whole update after the pass.
        guard WinUIView.arranging == 0, WinUIView.measuring == 0 else {
            retell()
            return
        }
        preparedViewport = nil
        let previous = lastTargetViewport
        lastTargetViewport = target
        lastReportedVisibleSpan = visibleReportSpan
        if neighbours, cells.windowIncludesNeighbours,
           !cells.needsMeasurement, !needsRowMeasurements, !geometryChanged, !cells.animatesChanges,
           measuredRevision == measurementRevision, cells.window?.revision == revision,
           (axis == .vertical ? previous?.width == target.width : previous?.height == target.height),
           let span, let realize {
            let perRun = cells.window?.perRun ?? 1
            let count = cells.orderedIdentities.count
            let wanted = grid
                ? cells.runs.places(in: realize, overscan: 0, count: cells.runs.count(items: count, perRun: perRun))
                : cells.places(in: realize, overscan: 0)
            let neighbours = max(0, wanted.lowerBound - 1)..<(wanted.upperBound + 1)
            let requested = grid ? cells.runs.items(in: neighbours, count: count) : neighbours.clamped(to: 0..<count)
            if !wanted.isEmpty, requested == cells.built {
                cells.show(span, perRun: perRun, grid: grid, realize: realize, keeping: keeping,
                           prefetch: true, demand: demand, visibleSpan: visibleReportSpan)
                return
            }
        }
        var needsArrangement = false
        let fill = completingJump || fillingVisible || (!neighbours && incoming != nil)
        fillingWindow = fill
        defer {
            fillingWindow = false
            expansionRuns = 1
            if pendingContentExtent {
                pendingContentExtent = false
                commitChangedContentExtent()
            }
            // XAML must measure the changed extent before placing the new rows.
            if needsArrangement {
                if (completingJump || fillingVisible), edge == nil, placedFirstWindow,
                   !cells.animatesChanges, WinUIView.arranging == 0, WinUIView.measuring == 0 {
                    let actual = laidOutFrame
                    if actual.width > 0, actual.height > 0 {
                        placeWhileMeasuring(makeLayoutPlan(in: Rect(0, 0, actual.width, actual.height)))
                    }
                }
                if WinUIView.arranging == 0, WinUIView.measuring == 0 { invalidateNativeAnchorLayout() }
                invalidateArrange()
            }
        }
        var measuredWindows: Set<Range<Int>> = []
        var retriedWindows: Set<Range<Int>> = []
        while true {
            let built = cells.built
            let before = grid ? cells.runs.revision : cells.extents.revision
            if (neighbours || edge != nil), let fillTarget = demand ?? incoming,
               cells.requestedItemsAreCurrent, !needsRowMeasurements {
                let perRun = cells.window?.perRun ?? 1
                let count = cells.runs.count(items: cells.orderedIdentities.count, perRun: perRun)
                let targetExtent = fillTarget.upperBound - fillTarget.lowerBound
                if !built.isEmpty {
                    let first = grid ? cells.runs.location(of: built.lowerBound).run : built.lowerBound
                    let last = grid ? cells.runs.location(of: built.upperBound - 1).run : built.upperBound - 1
                    var hasKnown = false
                    for run in first...last {
                        let measured = grid ? cells.runs.hasMeasurement(for: run)
                            : cells.extents.hasMeasurement(for: cells.orderedIdentities[run])
                        if measured { hasKnown = true; break }
                    }
                    let head = grid ? cells.runs.offset(of: first, count: count) : cells.offset(of: first)
                    let tail = grid ? cells.runs.offset(of: last + 1, count: count) : cells.offset(of: last + 1)
                    let missingBefore = min(targetExtent, max(0, head - fillTarget.lowerBound))
                    let missingAfter = min(targetExtent, max(0, fillTarget.upperBound - tail))
                    let remaining = min(targetExtent, missingBefore + missingAfter)
                    if hasKnown {
                        let observed = cells.measuredRunExtent(perRun: perRun, grid: grid,
                                                               forward: missingAfter >= missingBefore)
                        let needed = Int((remaining / observed).rounded(.up))
                        expansionRuns = max(1, needed)
                    } else if let avg = (grid ? cells.runs.measuredAverage : cells.extents.measuredAverage), avg > 0 {
                        let needed = Int((remaining / avg).rounded(.up))
                        expansionRuns = min(64, max(1, needed))
                    } else {
                        expansionRuns = 1
                    }
                } else if let avg = (grid ? cells.runs.measuredAverage : cells.extents.measuredAverage), avg > 0 {
                    let needed = Int((targetExtent / avg).rounded(.up))
                    expansionRuns = min(64, max(1, needed))
                } else {
                    expansionRuns = 1
                }
            }
            let requestStarted = WinUIElement.workObserver == nil ? 0 : WinUIFrameClock.monotonic()
            tellWindow(span ?? 0..<0, realize: realize ?? 0..<0, demand: demand,
                       includesNeighbours: neighbours, measureFromEnd: fromEnd,
                       visibleSpan: visibleReportSpan)
            if let observe = WinUIElement.workObserver, let sourceElement {
                observe("window-request", sourceElement.type, WinUIFrameClock.monotonic() - requestStarted)
            }
            // The coalesced turn completes visible demand before the next
            // composition. Optional ahead work never enters this loop. Native
            // callbacks only enqueue the turn, so scroll input can return first.
            if !fill { return }
            // Complete only this viewport. Shorter-than-estimated rows can expose
            // further rows; those are visible work, not next-frame prefetch.
            guard WinUIView.arranging == 0, WinUIView.measuring == 0,
                  cells.element?.handler(.realizedChanged) == nil || cells.requestedItemsAreCurrent,
                  placed != nil else { return }
            if cells.built != built || measuredRevision != measurementRevision
                || needsRowMeasurements || cells.anchorShift != 0 {
                let actual = laidOutFrame
                // Query geometry while filling. Preparing every nested native
                // allocation here and again in XAML Measure repeats the whole
                // incoming subtree's work. The normal native pass prepares the
                // completed visible window once before Arrange.
                let geometryStarted = WinUIElement.workObserver == nil ? 0 : WinUIFrameClock.monotonic()
                prepareLayoutContent(in: Rect(0, 0, actual.width, actual.height), measuringNative: completingJump)
                if let observe = WinUIElement.workObserver, let sourceElement {
                    observe("window-geometry", sourceElement.type, WinUIFrameClock.monotonic() - geometryStarted)
                }
                needsArrangement = true
            }
            let after = grid ? cells.runs.revision : cells.extents.revision
            if edge != nil || directItem != nil || (mayMeasurePastAllocation && after != before) {
                if (edge != nil || directItem != nil), after != before { forgetMeasurements() }
                let next = initialWindow()
                lastTargetViewport = next.rect
                incoming = windowSpan(in: next.rect, extent: next.extent)
                visibleReportSpan = safeVisibleSpan(in: next.rect, extent: next.extent) ?? incoming
                span = edge != nil ? incoming : self.span ?? incoming
                realize = neighbours ? realizationSpan(in: next.rect) : incoming
                demand = edge != nil ? incoming : immediateDemandSpan(in: next.rect, incoming: incoming, realize: realize)
            }
            let windowChanged = cells.window?.span != (span ?? 0..<0)
            let visibleReady = hasBuiltVisibleWindow(in: incoming ?? 0..<0)
            let needsMoreVisible = cells.needsMeasurement || needsRowMeasurements || windowChanged
                || (cells.window?.revision != after && !visibleReady)
            guard needsMoreVisible else {
                // Filling demand cancels the old optional job. Resume the new
                // buffered window now, before this frame drains prefetch;
                // waiting for another Arrange lets a fling outrun every batch.
                if cells.window?.realize != (realize ?? 0..<0), hasMountedWindow(in: incoming ?? 0..<0) {
                    tellWindow(span ?? 0..<0, realize: realize ?? 0..<0, demand: incoming,
                               includesNeighbours: neighbours, measureFromEnd: fromEnd,
                               visibleSpan: visibleReportSpan)
                }
                return
            }
            // A pending native proposal or a repeated range needs a layout pass,
            // not another synchronous attempt. Reentrant viewport changes are
            // handled by the existing pendingViewport handoff above.
            let progressed = measuredWindows.insert(cells.built).inserted
                || ((!neighbours && (after != before || windowChanged) || mayMeasurePastAllocation && windowChanged)
                    && retriedWindows.insert(cells.built).inserted)
            guard !pendingViewport, progressed else {
                retell()
                return
            }
        }
    }

    private var allocatedExtent: Double {
        axis == .vertical
            ? (placed?.height ?? laidOutFrame.height) : (placed?.width ?? laidOutFrame.width)
    }


    /// The safe visible portion of `rect` inside the scroller (excluding top toolbar
    /// and bottom safe-area bars), clipped to this run's document extent.
    private func safeVisibleSpan(in rect: Rect, extent: Double? = nil) -> Range<Double>? {
        let insets = watching?.safeViewportInsets ?? EdgeInsets(0)
        guard insets != EdgeInsets(0) else { return windowSpan(in: rect, extent: extent) }
        let safeRect: Rect
        if axis == .vertical {
            let h = rect.height - insets.top - insets.bottom
            guard h > 0 else { return windowSpan(in: rect, extent: extent) }
            safeRect = Rect(rect.x, rect.y + insets.top, rect.width, h)
        } else {
            let w = rect.width - insets.left - insets.right
            guard w > 0 else { return windowSpan(in: rect, extent: extent) }
            safeRect = Rect(rect.x + insets.left, rect.y, w, rect.height)
        }
        return windowSpan(in: safeRect, extent: extent)
    }

    /// The window `rect` shows of the run, clipped to its document extent.
    private func windowSpan(in rect: Rect, extent: Double? = nil) -> Range<Double>? {
        guard !cells.orderedIdentities.isEmpty, (axis == .vertical ? rect.height : rect.width) > 0 else { return nil }
        let start = axis == .vertical ? rect.y : rect.x
        let room = axis == .vertical ? rect.height : rect.width
        // The native scroller bounds its own offset. This run can be wholly
        // outside that viewport when several lazy containers share a document;
        // clamping to its first/last page would build offscreen rows forever.
        // XAML's window jitters by a float's worth between notices; snapped to
        // a sixty-fourth, one place stands either in or out of it, not both.
        let grain = 1.0 / 64.0
        let low = (max(0, start) / grain).rounded() * grain
        let end = start + room
        var limit = extent ?? allocatedExtent
        // Changing a stack's source can grow past its old allocation before
        // XAML measures again. Read that live tail only when demand reaches it.
        if extent == nil, limit > 0, end > limit, self is WinUILazyStackView, initialStackEdge == nil {
            limit = max(limit, cells.total)
        }
        let high = (min(limit, end) / grain).rounded() * grain
        guard high > low else { return nil }
        return low..<high
    }

    private var predictedTravel: Double {
        guard scrollVelocity != 0 else { return 0 }
        let leadInterval = displayInterval
        let readiness = preparationDuration > 0 ? preparationDuration : (watching?.preparationTime(on: axis) ?? 0)
        // Cap readiness so one slow frame cannot trigger a runaway multi-screen
        // synchronous burst, while still covering genuinely heavy rows (tables/Markdown).
        let boundedReadiness = min(readiness, 160.0)
        // currentNativeViewport() already applies the live compositor lead, so
        // observationLead is 0 here to avoid double-counting.
        return WinUILazyPrefetch.distance(
            velocity: scrollVelocity, interval: leadInterval,
            readiness: boundedReadiness + displayInterval, neighbour: 0,
            observationLead: 0, acceleration: scrollAcceleration)
    }

    /// Single definition of the immediate span that must be discovered and
    /// measured synchronously before Arrange paints: the live visible viewport
    /// plus only 1.5 frames of travel (capped at 0.25 * viewport) so continuous
    /// scrolling stays on the smooth, frame-paced incremental `lazyPrefetch` path
    /// instead of stalling the UI thread with multi-dozen-row synchronous bursts.
    private func immediateDemandSpan(in rect: Rect, incoming: Range<Double>? = nil,
                                     realize: Range<Double>? = nil) -> Range<Double>? {
        let visible = incoming ?? windowSpan(in: rect)
        guard let visible else { return nil }
        guard scrollVelocity != 0, let direction = motionDirection,
              let targetRealize = realize ?? realizationSpan(in: rect) else { return visible }
        let room = axis == .vertical ? rect.height : rect.width
        let frameSpan = max(displayInterval, min(preparationDuration, 96.0))
        let immediateLead = abs(scrollVelocity) * (frameSpan * 1.5)
        let step = min(max(immediateLead, min(room * 0.35, 220.0)), min(room * 1.25, 760.0))
        guard step > 0 else { return visible }
        if direction == .plus {
            return visible.lowerBound..<min(targetRealize.upperBound, visible.upperBound + step)
        }
        return max(targetRealize.lowerBound, visible.lowerBound - step)..<visible.upperBound
    }

    /// Resting overscan kept pre-built and pre-painted above and below the
    /// visible viewport on WinUI so DirectComposition's compositor-thread scroll
    /// never lands in blank space on the first frame of a wheel/trackpad gesture
    /// or after brief pauses between wheel notches.
    private func restingOverscan(for room: Double) -> Double {
        self is WinUILazyGridView ? min(room * 0.3, 240.0) : min(room * 0.45, 360.0)
    }

    /// While moving, combine a generous base buffer on both edges with
    /// velocity/latency-aware leading lookahead and monotonic leading-edge
    /// hysteresis. At rest (after the initial visible window is placed), keep a
    /// bounded resting overscan buffer filled asynchronously via prefetch so
    /// scroll starts never expose unpainted white space.
    func realizationSpan(in rect: Rect) -> Range<Double>? {
        let room = axis == .vertical ? rect.height : rect.width
        guard room > 0 else { return windowSpan(in: rect) }
        guard let direction = motionDirection else {
            guard placedFirstWindow, initialStackEdge == nil else { return windowSpan(in: rect) }
            let rest = restingOverscan(for: room)
            var expanded = rect
            if axis == .vertical {
                expanded.y -= rest
                expanded.height += rest * 2.0
            } else {
                expanded.x -= rest
                expanded.width += rest * 2.0
            }
            return windowSpan(in: expanded)
        }
        let baseBuffer = max(room * 0.75, 480.0)
        let travel = min(abs(predictedTravel), room * 3.0)
        let leadingExtra = max(baseBuffer, travel)
        let trailingExtra = max(room * 0.5, 360.0)
        var expanded = rect
        if axis == .vertical {
            if direction == .plus {
                expanded.y -= trailingExtra
                expanded.height += trailingExtra + leadingExtra
            } else {
                expanded.y -= leadingExtra
                expanded.height += leadingExtra + trailingExtra
            }
        } else {
            if direction == .plus {
                expanded.x -= trailingExtra
                expanded.width += trailingExtra + leadingExtra
            } else {
                expanded.x -= leadingExtra
                expanded.width += leadingExtra + trailingExtra
            }
        }
        guard let predicted = windowSpan(in: expanded) else { return nil }
        guard scrollVelocity != 0, let span = windowSpan(in: rect) else { return predicted }
        let grid = self is WinUILazyGridView
        let perRun = cells.window?.perRun ?? 1
        let runCount = cells.runs.count(items: cells.orderedIdentities.count, perRun: perRun)
        let built = cells.built
        guard !built.isEmpty else { return predicted }
        func offset(_ run: Int) -> Double {
            grid ? cells.runs.offset(of: run, count: runCount) : cells.offset(of: run)
        }
        let firstBuilt = grid ? cells.runs.location(of: built.lowerBound).run : built.lowerBound
        let afterBuilt = (grid ? cells.runs.location(of: built.upperBound - 1).run : built.upperBound - 1) + 1
        let overlapsBuilt = offset(firstBuilt) < span.upperBound && offset(afterBuilt) > span.lowerBound
        guard overlapsBuilt else { return predicted }
        // Monotonic leading-edge hysteresis: a brief velocity dip during
        // continuous scrolling must not evict already-prepared incoming rows
        // only to rebuild them on the next frame. Keep them only within the
        // previous realization window: a built row always overhangs that
        // window by up to one row, and feeding its end back in as the new
        // bound would grow the window by one row every frame forever.
        let previous = cells.window?.realize
        if scrollVelocity > 0 {
            let keptUpper = min(allocatedExtent, offset(afterBuilt), previous?.upperBound ?? predicted.upperBound)
            return predicted.lowerBound..<max(predicted.upperBound, keptUpper)
        } else {
            let keptLower = max(0, offset(firstBuilt), previous?.lowerBound ?? predicted.lowerBound)
            return min(predicted.lowerBound, keptLower)..<predicted.upperBound
        }
    }

    private func scheduleOffscreenWindow() {
        WinUIRenderer.shared?.runtime.lazyPrefetch.schedule(owner: self, ready: { [weak self] in
            guard let self, !self.isDetached, self.placed != nil,
                  !self.cells.animatesChanges,
                  self.cells.built.isEmpty || self.cells.requestedItemsAreCurrent,
                  WinUIView.arranging == 0, WinUIView.measuring == 0 else { return false }
            // A never-requested panel has no acknowledgement to wait for.
            // Once a row is requested, its render and native placement gate
            // subsequent work just like an ordinary prefetch batch.
            return self.cells.built.isEmpty || (!self.needsRowMeasurements && !self.hasUnplacedRows())
        }) { [weak self] in
            guard let self, self.motionDirection != nil,
                  let rect = self.currentNativeViewport(), self.windowSpan(in: rect) == nil,
                  let target = self.realizationSpan(in: rect) else { return false }
            let grid = self is WinUILazyGridView
            let perRun = self.cells.window?.perRun ?? 1
            let batch: Int
            if self.cells.built.isEmpty {
                batch = 1
            } else {
                let observed = self.cells.measuredRunExtent(perRun: perRun, grid: grid,
                                                            forward: self.motionDirection == .plus)
                let step = max(abs(self.scrollVelocity) * self.displayInterval * 3.0,
                               (target.upperBound - target.lowerBound) * 0.5)
                batch = max(1, Int((step / observed).rounded(.up)))
            }
            self.cells.show(0..<0, perRun: perRun,
                            grid: grid, realize: target, measureBeforeExpanding: true,
                            unknownRuns: batch)
            return self.cells.needsMeasurement
        }
    }

    /// The window the run shows, clipped to its document extent.
    var span: Range<Double>? {
        viewport.flatMap { windowSpan(in: $0) }
    }

    private func registerViewportAnchor(_ identity: String?) {
        guard identity != viewportAnchor else { return }
        tailAnchorSample = nil
        if let old = viewportAnchor, let item = mounted[old], !item.view.isLayoutOnly {
            swiftomniui_winui_scroller_anchor(item.view.presentationHandle, false)
        }
        viewportAnchor = identity
        if let identity, let item = mounted[identity] {
            if item.view.isLayoutOnly {
                // Registered by placeAnchorStandIn once it stands at the row.
                _ = anchorHandle(for: item.view)
                invalidateArrange()
            } else {
                swiftomniui_winui_scroller_anchor(item.view.presentationHandle, true)
            }
        }
    }

    /// XAML's ScrollPresenter anchors on a native element. A GPU-drawn row has
    /// none, so one transparent native stand-in per lazy run follows the
    /// nominated row's frame each Arrange; the presenter compensates the
    /// offset by its movement exactly as it would for the row itself.
    private var anchorStandIn: WinUIShapeView?
    private var anchorStandInRegistered = false
    /// The mounted row views in the order the window holds them.
    private var rowViews: [WinUIView] = []

    override func heldViews() -> [WinUIView] {
        anchorStandIn.map { rowViews + [$0] } ?? rowViews
    }

    private func anchorHandle(for view: WinUIView) -> SwiftOmniUIObjectRef? {
        guard view.isLayoutOnly else { return view.presentationHandle }
        if anchorStandIn == nil {
            let standIn = WinUIShapeView(ellipse: false)
            standIn.placingLayout = self
            anchorStandIn = standIn
            setChildren(heldViews())
        }
        return anchorStandIn?.presentationHandle
    }

    /// Places the stand-in at the nominated flattened row's arranged frame.
    /// ScrollPresenter snapshots its anchor's bounds before arranging content
    /// and compensates by the difference afterwards. Moving one registered
    /// stand-in from row A to row B would read as content movement, so a new
    /// nomination moves it unregistered and registers it after this pass.
    private var standInIdentity: String?
    var debugAnchorState: String {
        "anchor=\(viewportAnchor ?? "nil") standIn=\(standInIdentity ?? "nil") registered=\(anchorStandInRegistered) standInFrame=\(String(describing: anchorStandIn?.placed)) visibleRowAnchor=\(usesVisibleRowAnchor)"
    }

    private func placeAnchorStandIn() {
        guard let standIn = anchorStandIn else { return }
        var target: (identity: String, frame: Rect)?
        if let identity = viewportAnchor, let item = mounted[identity],
           item.view.isLayoutOnly, let frame = item.view.placed {
            target = (identity, frame)
        }
        guard target?.identity != standInIdentity else {
            if let target { standIn.layout(target.frame) }
            return
        }
        if anchorStandInRegistered {
            anchorStandInRegistered = false
            swiftomniui_winui_scroller_anchor(standIn.presentationHandle, false)
        }
        standInIdentity = target?.identity
        guard let target else { return }
        standIn.layout(target.frame)
        let identity = target.identity
        WinUIDoorbell.afterPass { [weak self] in
            guard let self, !self.isDetached, let standIn = self.anchorStandIn,
                  self.standInIdentity == identity, !self.anchorStandInRegistered else { return }
            self.anchorStandInRegistered = true
            swiftomniui_winui_scroller_anchor(standIn.presentationHandle, true)
        }
    }

    /// Choose before realizing the next window, from measured rows that have
    /// already had a real native Arrange. The presenter holds this actual view
    /// through the layout change; the stack does not write a scroll offset.
    private func selectViewportAnchor(in visualViewport: Rect?) {
        guard usesVisibleRowAnchor else { return }
        guard let visualViewport, let scroll = watching,
              visualViewport.width > 0, visualViewport.height > 0,
              initialStackEdge == nil, jumpViewport == nil, readerTarget == nil else {
            registerViewportAnchor(nil)
            return
        }
        // Realization follows the compositor so it can paint incoming rows.
        // Anchor eligibility instead follows the presenter's layout viewport:
        // using the visual viewport here can nominate a row XAML rejects.
        var bounds = [0.0, 0.0, 0.0, 0.0]
        guard swiftomniui_winui_scroller_anchor_viewport(scroll.scroller.handle, handle, &bounds) else {
            registerViewportAnchor(nil)
            return
        }
        let rect = Rect(bounds[0], bounds[1], bounds[2], bounds[3])
        let standing = scroll.scroller.standing
        let vertical = axis == .vertical
        let grid = self is WinUILazyGridView
        func isMeasured(_ identity: String, index: Int) -> Bool {
            grid ? cells.runs.hasMeasurement(for: cells.runs.location(of: index).run)
                 : cells.extents.hasMeasurement(for: identity)
        }
        let reachAlong = vertical ? standing.reach.y : standing.reach.x
        let offsetAlong = vertical ? standing.offset.y : standing.offset.x
        let atEnd = reachAlong > 0 && abs(offsetAlong - reachAlong) < 0.5
        let fromBottom = atEnd || (vertical && scroll.anchorsFromBottom)
        // ScrollPresenter may anchor its content during Arrange before it
        // publishes the new reach. Keep the already nominated, arranged tail
        // across this split publication if a measured layout actually moved
        // it. Active input and a changed tail identity use ordinary ranking.
        let revision = grid ? cells.runs.revision : cells.extents.revision
        let viewportEnd = vertical ? rect.y + rect.height : rect.x + rect.width
        let tail = cells.orderedIdentities.last
        let tailIndex = cells.orderedIdentities.count - 1
        var nativeTail: (identity: String, number: Int64, end: Double)?
        if (atEnd || tailAnchorSample != nil), !scroll.held,
           let documentItem = scroll.document.items.first, documentItem.view === self,
           (vertical ? scroll.document.layoutPadding.bottom == 0 && documentItem.values.margin.bottom == 0
                     : scroll.document.layoutPadding.right == 0 && documentItem.values.margin.right == 0),
           let tail, tailIndex >= 0, let item = mounted[tail], item.isShown, !item.departing,
           isMeasured(tail, index: tailIndex), !pendingAnchors.contains(item.view.number),
           item.view.isAttached {
            let frame = item.view.laidOutFrame
            if frame.width > 0, frame.height > 0, frame.y < rect.y + rect.height,
               frame.y + frame.height > rect.y, frame.x < rect.x + rect.width,
               frame.x + frame.width > rect.x {
                nativeTail = (tail, item.view.number, vertical ? frame.y + frame.height : frame.x + frame.width)
            }
        }
        if !atEnd,
           let nativeTail, viewportAnchor == nativeTail.identity,
           var sample = tailAnchorSample, sample.view == nativeTail.number,
           sample.revision != revision,
           abs(viewportEnd - nativeTail.end) < 0.5,
           sample.end != nativeTail.end || sample.adjusting {
            sample.adjusting = true
            tailAnchorSample = sample
            return
        }
        // A grid edit can invalidate the run's measurement before the still-arranged
        // anchor has moved. Keep that row through Arrange so its displacement is visible
        // to the scroller; a fresh nomination still needs a measured run.
        if !fromBottom, let existing = viewportAnchor, let item = mounted[existing],
           item.isShown, !item.departing, let index = cells.position(of: existing),
           ((grid && cells.animatesChanges) || isMeasured(existing, index: index)), let frame = item.view.placed,
           !pendingAnchors.contains(item.view.number), frame.height > 0, frame.width > 0,
           frame.y < rect.y + rect.height, frame.y + frame.height > rect.y,
           frame.x < rect.x + rect.width, frame.x + frame.width > rect.x {
            tailAnchorSample = nil
            return
        }
        var anchor: (identity: String, edge: Double, index: Int)?
        for (identity, item) in mounted {
            guard item.isShown, !item.departing,
                  let index = cells.position(of: identity),
                  isMeasured(identity, index: index),
                  let frame = item.view.placed,
                  !pendingAnchors.contains(item.view.number), frame.height > 0, frame.width > 0,
                  frame.y < rect.y + rect.height, frame.y + frame.height > rect.y,
                  frame.x < rect.x + rect.width, frame.x + frame.width > rect.x else { continue }
            let start = vertical ? frame.y : frame.x
            let end = vertical ? frame.y + frame.height : frame.x + frame.width
            let edge = fromBottom ? end : start
            if let anchor {
                if edge == anchor.edge {
                    if fromBottom ? index <= anchor.index : index >= anchor.index { continue }
                } else if fromBottom ? edge < anchor.edge : edge > anchor.edge {
                    continue
                }
            }
            anchor = (identity, edge, index)
        }
        registerViewportAnchor(anchor?.identity)
        if atEnd, let nativeTail, viewportAnchor == nativeTail.identity {
            if abs(viewportEnd - nativeTail.end) < 0.5 {
                tailAnchorSample = TailAnchorSample(view: nativeTail.number, end: nativeTail.end, revision: revision)
            }
        } else {
            tailAnchorSample = nil
        }
    }

    override func invalidateNativeMeasure() {
        // New rows can dirty this panel before their real sizes reach the
        // document. Dirty the native owner first so its pre-Arrange snapshot
        // still sees the old row geometry, even on a child-only size change.
        if (needsRowMeasurements || geometryChanged || cells.anchorShift != 0),
           WinUIView.arranging == 0, WinUIView.measuring == 0 {
            invalidateNativeAnchorLayout()
        }
        super.invalidateNativeMeasure()
    }

    fileprivate func invalidateNativeAnchorLayout() {
        guard viewportAnchor != nil, let scroller = watching?.scroller else { return }
        swiftomniui_winui_scroller_invalidate_anchor_layout(scroller.handle)
    }

    /// Asks the tree for the children the window wants; each kind answers
    /// which places a span holds. No scroller to narrow by means all of them.
    /// One retell a pass, once the layout under way is over.
    private func runRetell(knownViewport: Rect? = nil) {
        guard !isDetached else { return }
        retellQueued = false
        watchClip()
        if geometryChanged {
            geometryChanged = false
            // Only dirty arrange if `arrange(in:)` has not already laid out
            // these updated row geometries during the just-completed pass.
            if pendingArrangeForGeometry {
                pendingArrangeForGeometry = false
                invalidateArrange()
            }
        }
        // No clip to narrow by means all of it stands in view - a lazy
        // container outside any scroller builds every child.
        guard watching != nil else {
            guard isAttached else { return }
            // Attachment can precede installation of placingLayout links.
            // A declared same-axis scroller is not an unbounded container.
            guard declaredScroll == nil else { return }
            cells.tellAll()
            return
        }
        // Layout and native anchoring may move the viewport after the notification.
        // Reconcile against its current position, not the queued notification's origin.
        guard let rect = knownViewport ?? currentNativeViewport() else { return }
        announcedRect = rect
        let revision = self is WinUILazyGridView ? cells.runs.revision : cells.extents.revision
        let jumpFinished = jumpViewport != nil
            && (watching.map { !swiftomniui_winui_scroller_jump_pending($0.scroller.handle) } ?? true)
        let requested = self is WinUILazyStackView && motionDirection == nil && jumpViewport == nil
            ? span : realizationSpan(in: rect)
        if preparedViewport != nil || lastTargetViewport != viewport || cells.window == nil
            || cells.needsWindowUpdate || cells.window?.span != (span ?? 0..<0)
            || cells.window?.realize != (requested ?? 0..<0)
            || cells.windowIncludesNeighbours != includesNeighbours
            || cells.window?.revision != revision
            || measuredRevision != measurementRevision || needsRowMeasurements
            || cells.retained != travellingIdentities || jumpFinished {
            if let viewport {
                let demandSpan = immediateDemandSpan(in: viewport)
                let fill = cells.animatesChanges
                    || (demandSpan.map { !hasBuiltVisibleWindow(in: $0) } ?? false)
                viewportChanged(viewport, effective: false, fillingVisible: fill)
            }
        }
        arrangeVisibleRowsIfNeeded()
    }

    /// First-time visible rows are measured in the fill, but `placeWhileMeasuring`
    /// only records their slots. Flattened children emit DisplayList commands
    /// during Arrange, and that paint is what the compositor needs before the
    /// next frame. Arrange here once the visible window is built, instead of
    /// waiting for the following XAML pass.
    private func arrangeVisibleRowsIfNeeded() {
        guard placedFirstWindow, !cells.animatesChanges,
              WinUIView.arranging == 0, WinUIView.measuring == 0,
              let visible = span, hasBuiltVisibleWindow(in: visible) else { return }
        let grid = self is WinUILazyGridView
        let perRun = cells.window?.perRun ?? 1
        let count = cells.orderedIdentities.count
        let wanted = grid
            ? cells.runs.places(in: visible, overscan: 0, count: cells.runs.count(items: count, perRun: perRun))
            : cells.places(in: visible, overscan: 0)
        let requested = grid ? cells.runs.items(in: wanted, count: count) : wanted
        // Arrange only when the visible window itself still has unplaced rows.
        guard hasUnplacedRows(in: requested) else { return }
        let actual = allocatedBounds.width > 0 && allocatedBounds.height > 0
            ? allocatedBounds : laidOutFrame
        guard actual.width > 0, actual.height > 0 else { return }
        // The scroller must snapshot the old row before a fill moves it.
        // An isolated child Arrange would paint the displacement a frame
        // before the parent can compensate it.
        if let viewportAnchor, let row = mounted[viewportAnchor]?.view, let old = row.placed,
           let next = makeLayoutPlan(in: Rect(0, 0, actual.width, actual.height)).first(where: { $0.view === row })?.place,
           axis == .vertical ? next.y != old.y : next.x != old.x {
            invalidateNativeAnchorLayout()
            invalidateArrange()
            return
        }
        arrange(width: actual.width, height: actual.height)
    }

    private func retell() {
        guard !retellQueued, !isDetached else { return }
        retellQueued = true
        let work: @MainActor () -> Void = { [weak self] in
            guard let self, self.retellQueued else { return }
            self.runRetell()
        }
        if self is WinUILazyStackView, !placedFirstWindow {
            WinUIDoorbell.afterInitialLayout(work)
        } else {
            WinUIDoorbell.afterPass(work)
        }
    }

    /// The places standing in `span`, as the kind's runs count them; `realize`
    /// is the window a moving scroller can show before the next notice.
    func tellWindow(_ span: Range<Double>, realize: Range<Double>, demand: Range<Double>?,
                    includesNeighbours: Bool = true, measureFromEnd: Bool = false,
                    visibleSpan: Range<Double>? = nil) {}

    /// Update anchor bookkeeping; only native viewport reports establish the visible coordinates.
    /// Native scroll anchoring adjusts the offset after layout commits the new extent.
    func commitAnchor(extent: Double, perRun: Int = 1, grid: Bool = false) {
        guard initialStackEdge == nil else { return }
        // The native row is the sole scrolling anchor. The existing delta
        // bookkeeping is only needed for structural animation start frames.
        if usesVisibleRowAnchor && !cells.animatesChanges { return }
        if axis == .vertical, let document = placingLayout as? WinUIScrollDocument,
           let item = document.items.first, item.view === self, let scroll = document.scrollView,
           scroll.scroller.laidOutFrame.height > 0 {
            // The window for realizing rows can already show the last row
            // while the native scroller can still move through the bottom inset.
            let values = item.values
            let size = Extent.bounded(values.height ?? extent, minimum: values.minimumHeight, maximum: values.maximumHeight)
            let insets = values.margin + document.layoutPadding
            let start = -insets.top
            let end = max(start, size + insets.bottom - scroll.scroller.laidOutFrame.height)
            let standing = scroll.scroller.standing
            let atEnd = standing.reach.y > 0 && abs(standing.reach.y - standing.offset.y) < 0.5
            _ = cells.correctedOrigin(perRun: perRun, grid: grid, scrollRange: start...end, atTrailingEdge: atEnd)
        } else {
            _ = cells.correctedOrigin(perRun: perRun, grid: grid)
        }
    }

    /// Recomputes the places when the scroller's window moved.
    private func watchClip() {
        let scroll = clip
        guard scroll !== watching else { return }
        registerViewportAnchor(nil)
        watching = scroll
        effectiveViewport = nil
        lastTargetViewport = nil
        announcedRect = nil
        preparedViewport = nil
        pendingScrollTarget = nil
        jumpViewport = nil
        jumpRetained.removeAll()
        scrollVelocity = 0
        scrollAcceleration = 0
        scrollInterval = 0
        scrollObservationLead = 0
        isWaitingForViewport = false
        placedFirstWindow = false
        scrollEar = nil
        if let scroll {
            let motion = scroll.lazyMotion(on: axis)
            scrollVelocity = scroll.held ? motion.velocity : 0
            scrollAcceleration = scroll.held ? motion.acceleration : 0
            scrollInterval = motion.interval
            let ear = WinUIScrollEar(owner: self) { [weak self] in self?.scrollerMoved() }
            ear.frame = { [weak self] in self?.scrollerMoved(onFrame: true) }
            ear.announce = { [weak self] target in self?.prepareFor(target) }
            ear.controllerAnnounce = { [weak self] target in self?.prepareFor(target, fromController: true) }
            scroll.scroller.ears.append(ear)
            scrollEar = ear
            // An outer scroll changes the visible intersection even without a
            // XAML Clip. Its offset is not a jump target for the inner list.
            var ancestor = scroll.sourceElement?.parent
            while let element = ancestor {
                if let outer = element.winUI.view as? WinUIScrollView, outer !== scroll {
                    let observer = WinUIScrollEar(owner: ear) { [weak self] in self?.retell() }
                    outer.scroller.ears.append(observer)
                }
                ancestor = element.parent
            }
        }
    }

    /// Retain the larger of adjacent samples so a cheap batch cannot immediately
    /// discard the preparation latency measured by the preceding batch.
    private func recordPreparationDuration(_ duration: Double, identities: Set<String>) {
        let count = max(1, identities.count)
        let perRow = duration / Double(count)
        // A large jump batch constructs dozens of rows at once; attributing
        // that entire jump duration to every individual row inflates
        // predictedTravel into a multi-viewport burst on the next scroll frame.
        // Keep single-row costs (e.g. a heavy table) intact while scaling
        // multi-row jump bursts down to an incremental batch estimate.
        let incremental = count <= 4 ? duration : min(duration, perRow * 4)
        latestPreparationDuration = max(incremental, previousPreparationDuration)
        previousPreparationDuration = incremental
        // Two cheap paragraph batches must not erase the cost of a table still
        // in this window. The indexed maximum follows mounted rows only; it
        // neither scans all rows per frame nor keeps a historic worst case.
        for identity in identities where mounted[identity] != nil {
            preparedRowCosts[identity] = perRow
        }
        watching?.recordLazyPreparation(incremental, on: axis)
    }

    private func observeScroll() {
        guard let scroll = watching, scroll.held else { return }
        let sample = scroll.lazyMotion(on: axis)
        scrollVelocity = sample.velocity
        scrollAcceleration = sample.acceleration
        scrollInterval = sample.interval
    }

    private func scrollerMoved(onFrame: Bool = false) {
        if watching?.held != true {
            // An idle pause is not rendering latency for the next gesture.
            preparationStarted = nil
            preparingIdentities.removeAll(keepingCapacity: true)
            arrangedPreparation.reset()
        } else if onFrame, let prepared = arrangedPreparation.completed(at: swiftomniui_winui_last_rendered_time()) {
            // Rendering announces an upcoming frame and can fire more than
            // once per refresh. Only Rendered confirms that XAML completed a
            // frame after these rows received their native arrangement.
            recordPreparationDuration(prepared.duration, identities: prepared.identities)
        }
        guard let rect = currentNativeViewport() else { return }
        if let scroll = watching {
            if !scroll.held {
                scrollVelocity = 0
                scrollAcceleration = 0
                scrollObservationLead = 0
            } else if onFrame {
                observeScroll()
                scrollObservationLead = scroll.observationLead(on: axis)
            } else {
                observeScroll()
            }
        }
        // Replenish physical travel for optional trailing/extra prefetch.
        let viewportLength = axis == .vertical ? rect.height : rect.width
        if motionDirection != nil {
            let frameSpan = max(displayInterval, min(preparationDuration, 48.0))
            let desiredStep = max(abs(scrollVelocity) * frameSpan * 3.0, 480.0)
            cells.prefetchStepDistance = min(desiredStep, max(min(viewportLength * 2.5, 1920.0), 480.0))
        } else if placedFirstWindow, initialStackEdge == nil, viewportLength > 0 {
            cells.prefetchStepDistance = min(viewportLength * 0.35, 280.0)
        } else {
            cells.prefetchStepDistance = 0
        }
        // A native scroll notification records position only. Coalesce row
        // realization outside the ScrollPresenter's callback/layout stack.
        announcedRect = rect
        refreshDisplayViewportWindowIfNeeded(for: rect)
        if let target = pendingScrollTarget {
            pendingScrollTarget = nil
            prepareFor(target)
        }
        // On a CompositionTarget.Rendering frame tick, initial viewport ready, or
        // whenever a fast compositor-thread scroll exposes unbuilt visible rows,
        // realize incoming rows synchronously on this frame so the viewport never flashes white.
        // A live thumb drag or fling reports every pointer/scroll sample on the
        // UI thread. Building the incoming window inside that callback stalls
        // the thumb; the display frame fills it while the previous paint stays up.
        let visibleStart = axis == .vertical ? rect.y : rect.x
        let visibleEnd = visibleStart + (axis == .vertical ? rect.height : rect.width)
        let visibleSpan = visibleStart..<visibleEnd
        let hasUnbuiltVisible = visibleEnd > visibleStart
            && (!hasBuiltVisibleWindow(in: visibleSpan) || !hasMountedWindow(in: visibleSpan))
        let holding = watching?.held == true
        let paintCoversLive = lastCommittedGPUContentBounds.map { covers($0, rect) } ?? false
        // While the compositor still shows painted rows, a held thumb or fling
        // must not build the next window inside the pointer callback. Fill as
        // soon as that paint no longer covers the live viewport.
        if (onFrame || !placedFirstWindow || (hasUnbuiltVisible && (!holding || !paintCoversLive))),
           WinUIView.arranging == 0, WinUIView.measuring == 0, !inViewportChange {
            runRetell(knownViewport: rect)
        } else {
            retell()
        }
    }

    /// Keep the last committed viewport paint when this arrange has not yet
    /// placed a window that covers what the compositor is showing.
    override func commitViewportDisplayList(_ list: DisplayList, viewport: Rect?) {
        if shouldHoldPreviousViewportPaint(list: list, viewport: viewport) {
            // displayListViewport already recorded the partial window. The
            // compositor is still showing the last committed bounds.
            lastMountedGPUContentBounds = lastCommittedGPUContentBounds
            return
        }
        super.commitViewportDisplayList(list, viewport: viewport)
        lastCommittedGPUContentBounds = hasNativeDisplayList ? lastMountedGPUContentBounds : nil
    }

    private func shouldHoldPreviousViewportPaint(list: DisplayList, viewport: Rect?) -> Bool {
        guard hasNativeDisplayList, !cells.orderedIdentities.isEmpty else { return false }
        let live = jumpViewport ?? announcedRect ?? currentNativeViewport() ?? lastTargetViewport ?? effectiveViewport
        let replacementReady = !list.isEmpty
            && viewport.map { $0.width > 0 && $0.height > 0 } == true
            && placedRowsCover(live)
        if replacementReady { return false }
        if list.isEmpty || viewport == nil { return true }
        guard let live, let previous = lastCommittedGPUContentBounds else { return false }
        return intersects(previous, live)
    }

    private func placedRowsCover(_ live: Rect?) -> Bool {
        guard let live else { return false }
        var low = Double.infinity
        var high = -Double.infinity
        for item in mounted.values {
            guard item.isShown, !item.departing, item.view.isLayoutOnly, let place = item.view.placed else { continue }
            if axis == .vertical {
                low = min(low, place.y)
                high = max(high, place.y + place.height)
            } else {
                low = min(low, place.x)
                high = max(high, place.x + place.width)
            }
        }
        guard low.isFinite, high > low else { return false }
        return covers(Rect(x: axis == .vertical ? live.x : low,
                           y: axis == .vertical ? low : live.y,
                           width: axis == .vertical ? live.width : high - low,
                           height: axis == .vertical ? high - low : live.height),
                      live)
    }

    private func covers(_ content: Rect, _ viewport: Rect) -> Bool {
        let contentStart = axis == .vertical ? content.y : content.x
        let contentEnd = contentStart + (axis == .vertical ? content.height : content.width)
        let liveStart = axis == .vertical ? viewport.y : viewport.x
        let liveEnd = liveStart + (axis == .vertical ? viewport.height : viewport.width)
        let start = max(liveStart, 0)
        let end = min(liveEnd, allocatedExtent > 0 ? allocatedExtent : liveEnd)
        guard end > start else { return true }
        return contentStart <= start + 1 && contentEnd >= end - 1
    }

    private func intersects(_ frame: Rect, _ viewport: Rect) -> Bool {
        let start = axis == .vertical ? frame.y : frame.x
        let end = start + (axis == .vertical ? frame.height : frame.width)
        let leading = axis == .vertical ? viewport.y : viewport.x
        let trailing = leading + (axis == .vertical ? viewport.height : viewport.width)
        return start < trailing && end > leading
    }

    private func hasUnplacedRows(in range: Range<Int>? = nil) -> Bool {
        for number in pendingAnchors {
            guard let identity = identitiesByView[number], let item = mounted[identity],
                  item.isShown, !item.departing else { continue }
            if let range {
                guard let position = cells.position(of: identity), range.contains(position) else { continue }
            }
            return true
        }
        return false
    }

    func hasMountedWindow(in span: Range<Double>) -> Bool {
        guard cells.requestedItemsAreCurrent, let window = cells.window else { return false }
        let perRun = window.perRun
        let grid = self is WinUILazyGridView
        let count = cells.orderedIdentities.count
        let wanted = grid
            ? cells.runs.places(in: span, overscan: 0, count: cells.runs.count(items: count, perRun: perRun))
            : cells.places(in: span, overscan: 0)
        guard !wanted.isEmpty else { return false }
        let requested = grid ? cells.runs.items(in: wanted, count: count) : wanted
        let lower = requested.lowerBound, upper = requested.upperBound
        guard cells.built.lowerBound <= lower, cells.built.upperBound >= upper else { return false }
        // Querying row geometry does not mean that XAML has arranged the
        // incoming native subtree. Do not cancel/follow up a batch while its
        // demanded rows still have no first native placement.
        guard !hasUnplacedRows(in: lower..<upper) else { return false }
        if !needsRowMeasurements, !cells.needsMeasurement { return true }
        // Readiness belongs to the demanded viewport. An incoming offscreen
        // batch can still need measurement without making the visible rows
        // unready; otherwise the next viewport pass cancels that batch and
        // removes it before XAML ever measures or paints it.
        for place in lower..<upper {
            let identity = cells.orderedIdentities[place]
            guard let item = mounted[identity] else {
                guard measuredEmptyGeneration == cells.element?.lazyRequestGeneration else { return false }
                continue
            }
            guard measured[identity] != nil,
                  measuredRevisions[identity] == item.view.measurementRevision,
                  measuredContexts[identity] == item.view.layoutContextRevision else { return false }
        }
        return true
    }

    /// Whether every run intersecting `span` is already built and measured, ignoring
    /// native arrange placement so the fill loop finishes the visible viewport
    /// before yielding to paint.
    func hasBuiltVisibleWindow(in span: Range<Double>) -> Bool {
        guard let window = cells.window else { return false }
        let grid = self is WinUILazyGridView
        let perRun = window.perRun
        let count = cells.orderedIdentities.count
        let wanted = grid
            ? cells.runs.places(in: span, overscan: 0, count: cells.runs.count(items: count, perRun: perRun))
            : cells.places(in: span, overscan: 0)
        guard !wanted.isEmpty else { return true }
        guard cells.requestedItemsAreCurrent, !needsRowMeasurements else { return false }
        let requested = grid ? cells.runs.items(in: wanted, count: count) : wanted
        let lower = requested.lowerBound, upper = requested.upperBound
        guard cells.built.lowerBound <= lower, cells.built.upperBound >= upper else { return false }
        for run in wanted {
            let measured = grid ? cells.runs.hasMeasurement(for: run)
                : cells.extents.hasMeasurement(for: cells.orderedIdentities[run])
            if !measured { return false }
        }
        return true
    }

    /// A jump the program makes: realize the window it lands in before the
    /// scroller moves, so the compositor's first frame at the new offset
    /// already shows rows rather than the bare document behind them.
    func prepareFor(_ target: Point, fromController: Bool = false) {
        guard let scroll = watching else { return }
        if initialStackEdge != nil {
            retell()
            return
        }
        guard let displayed = currentNativeViewport() else {
            pendingScrollTarget = target
            return
        }
        var bounds = [0.0, 0.0, 0.0, 0.0]
        guard swiftomniui_winui_scroller_anchor_viewport(scroll.scroller.handle, handle, &bounds) else {
            pendingScrollTarget = target
            return
        }
        // Offset arithmetic and the viewport it translates must come from
        // the same presenter clock. During consecutive jumps the compositor
        // can still display the previous destination after Offset changes.
        var rect = Rect(bounds[0], bounds[1], bounds[2], bounds[3])
        pendingScrollTarget = nil
        // The compositor can still be painting the old viewport when the
        // previous request has already committed its landing to the presenter.
        // Keep both bounded windows until the replacement is reconciled;
        // never accumulate retained rows across a chain of jumps.
        let previousLanding = jumpViewport ?? rect
        let previousPlaces = windowSpan(in: previousLanding).map { span in
            guard self is WinUILazyGridView else { return cells.places(in: span, overscan: 0) }
            let count = cells.orderedIdentities.count
            let perRun = cells.window?.perRun ?? 1
            let runs = cells.runs.places(in: span, overscan: 0, count: cells.runs.count(items: count, perRun: perRun))
            return cells.runs.items(in: runs, count: count)
        }
        func intersects(_ frame: Rect, _ viewport: Rect) -> Bool {
            let start = axis == .vertical ? frame.y : frame.x
            let end = start + (axis == .vertical ? frame.height : frame.width)
            let leading = axis == .vertical ? viewport.y : viewport.x
            let trailing = leading + (axis == .vertical ? viewport.height : viewport.width)
            return start < trailing && end > leading
        }
        // Dragging the bar's thumb, or a step of its track, moves the view a
        // little at a time: one continuous user scroll. Realize the incoming
        // strip before the presenter shows it, but keep the visible row as the
        // native anchor - releasing it would let a row above that measures
        // taller than its estimate push the whole visible page the other way.
        if fromController, jumpViewport == nil {
            var landing = rect
            let standing = scroll.scroller.standing.offset
            if axis == .vertical { landing.y += target.y - standing.y }
            else { landing.x += target.x - standing.x }
            if intersects(landing, displayed) {
                viewportChanged(landing, effective: false, target: landing, fillingVisible: true)
                return
            }
        }
        jumpRetained = Set(mounted.compactMap { identity, item in
            guard item.isShown, !item.departing else { return nil }
            // A queued destination can own rows before their first native
            // Arrange. Retain its actual mounted identities by the requested
            // interval, not a placed frame that has not been published yet.
            if let place = cells.position(of: identity), previousPlaces?.contains(place) == true { return identity }
            return item.view.placed.map { intersects($0, displayed) } == true ? identity : nil
        })
        let standing = scroll.scroller.standing.offset
        if axis == .vertical { rect.y += target.y - standing.y }
        else { rect.x += target.x - standing.x }
        jumpNeedsNeighbours = true
        if self is WinUILazyStackView, let displayedSpan = windowSpan(in: displayed),
           let previousSpan = windowSpan(in: previousLanding), let destinationSpan = windowSpan(in: rect),
           hasMountedWindow(in: displayedSpan), hasMountedWindow(in: previousSpan) {
            let previous = cells.places(in: previousSpan, overscan: 0)
            let destination = cells.places(in: destinationSpan, overscan: 0)
            let retained = previous.clamped(to: destination)
            let incoming = destination.count - retained.count
            if !retained.isEmpty, incoming <= 1,
               cells.orderedIdentities[destination].allSatisfy({ cells.extents.hasMeasurement(for: $0) }) {
                // Move within an arranged window, or replace only its one
                // newly visible measured row. The existing native coverage
                // needs no speculative neighbour to prepare this landing.
                jumpNeedsNeighbours = false
            }
        }
        jumpViewport = rect
        viewportChanged(rect, effective: false, target: rect, completingJump: true)
    }

    /// Animation readiness only: a place in the air lands in the window it
    /// asks for, and a move of the scroller's brings one.
    func canArrangeRows() -> Bool {
        // Only a change still waiting for its rows is held back. A plain viewport pass places
        // what it holds; holding it would leave the mounted rows standing at the places of the
        // last arrangement until some later pass happened to resume them.
        guard cells.animatesChanges else { return true }
        if !places.willAnimate(arrivalMotion: arrivalMotion) {
            if !cells.requestedItemsAreCurrent { retell() }
            return true
        }
        // A source patch can reach Arrange before its window patch and native
        // measurements. Do not consume patchArrived/animatesChanges in that
        // intermediate pass: it would leave the real insertion with no law.
        let visibleSpan = initialStackEdge == nil ? self.span : cells.window?.span
        let visibleReady = visibleSpan.map { !cells.needsMeasurement && !needsRowMeasurements && hasMountedWindow(in: $0) } ?? false
        guard cells.element?.handler(.realizedChanged) == nil
            || (cells.requestedItemsAreCurrent && !cells.needsMeasurement)
            || visibleReady else {
            retell()
            return false
        }
        if !cells.requestedItemsAreCurrent { retell() }
        if cells.element?.handler(.realizedChanged) != nil,
           let span = visibleSpan,
           !visibleReady,
           !hasBuiltVisibleWindow(in: span) {
            retell()
            return false
        }
        // The rows the change added stand in the built window and are measured in the pass before
        // its arrangement. A row outside that window - one the window has dropped, or one kept
        // alive by its own travelling - is no part of what is waiting, and an unmeasured one of
        // those must not hold the change back for good.
        let waiting = mounted.contains { entry in
            guard !entry.value.departing, let place = cells.position(of: entry.key),
                  cells.built.contains(place) else { return false }
            // A plan may have probed the new size already. Its row still
            // needs to publish that size to the extent index before the
            // offsets (and hence the gaps) are ready.
            return measurementRows.contains(entry.key)
                || measured[entry.key] == nil
                || measuredRevisions[entry.key] != entry.value.view.measurementRevision
                || measuredContexts[entry.key] != entry.value.view.layoutContextRevision
        }
        guard !waiting else {
            retell()
            return false
        }
        return true
    }

    override func arrange(in bounds: Rect) {
        if !placedFirstWindow, self is WinUILazyStackView {
            watchClip()
            if cells.window == nil { retell() }
        }
        let firstSpan = initialStackEdge != nil ? cells.window?.span : self.span
        if !placedFirstWindow, self is WinUILazyStackView, scrollVelocity == 0,
           let span = firstSpan, !span.isEmpty, cells.element?.handler(.realizedChanged) != nil {
            guard hasBuiltVisibleWindow(in: span) else {
                retell()
                return
            }
        }
        // A change's motion stands until the arrangement that can place its rows: a run that
        // holds its children by a window mounts those rows in a later patch, which names no
        // timing of its own. The first ready arrangement takes the kept motion, so none outlives
        // the change it belongs to.
        let ready = canArrangeRows()
        guard ready else {
            placeWhileMeasuring(preparedLayoutPlan(in: bounds))
            placeAnchorStandIn()
            retell()
            return
        }
        let wasPlacedFirstWindow = placedFirstWindow
        if let firstSpan, !firstSpan.isEmpty { placedFirstWindow = true }
        if !wasPlacedFirstWindow && placedFirstWindow {
            retell()
            if let scroll = watching {
                WinUIDoorbell.afterPass { [weak scroll] in scroll?.lazyInitialWindowPlaced() }
            }
        }
        onConsumeTransition?()
        let motion = takeArrivalMotion()
        if cells.animatesChanges, let motion { places.animation = motion }
        places.begin(width: axis == .vertical ? bounds.width : bounds.height,
                     animating: cells.animatesChanges && !receivesPresentedRoom,
                     anchorOffset: Point(axis == .horizontal ? cells.anchorShift : 0,
                                         axis == .vertical ? cells.anchorShift : 0), refining: true,
                     // The scroll-axis extent changes when rows grow, arrive or
                     // leave. It is a result of the edit, not an external resize;
                     // treating it as one suppresses every surviving row's
                     // displacement animation. Only the cross-axis proposal
                     // determines whether the layout was resized.
                     consumingPatch: true,
                     followingPresentation: takePresentationFrame(),
                     presentedLanes: takePresentedLanes(),
                     presentedItems: takePresentedItems())
        pendingDepartingShift = Point(axis == .horizontal ? cells.anchorShift : 0,
                                      axis == .vertical ? cells.anchorShift : 0)
        // Snapshot the nominated anchor row's previous origin (both flattened and native)
        // so we can report its exact displacement to DirectScrollPanel on this same Arrange pass
        // and shift velocity samples so upward scrolling never inverts prefetch direction.
        var anchorBefore: (identity: String, origin: Point)?
        if watching != nil, initialStackEdge == nil, jumpViewport == nil, readerTarget == nil,
           let anchorID = viewportAnchor, let anchorItem = mounted[anchorID],
           !anchorItem.departing, let oldFrame = anchorItem.view.placed {
            anchorBefore = (anchorID, Point(x: oldFrame.x, y: oldFrame.y))
        }
        let grid = self is WinUILazyGridView
        let perRun = cells.window?.perRun ?? 1
        var growingRow = false
        for proposal in preparedLayoutPlan(in: bounds) {
            guard let view = proposal.view, let identity = identitiesByView[view.number],
                  var item = mounted[identity] else { continue }
            let inserted = cells.inserting.contains(identity)
            if !inserted { item.fadeIn = nil }
            var arrivedFrom: Rect?
            if cells.animatesChanges, !inserted,
               let delta = cells.previousDisplacementDelta(for: identity, perRun: perRun, grid: grid) {
                var origin = proposal.place
                if axis == .vertical { origin.y += delta }
                else { origin.x += direction == .rightToLeft ? -delta : delta }
                arrivedFrom = origin
            }
            // Already mounted rows can reveal new paragraphs immediately. Move
            // trailing rows with that growth, not through the newly visible ink.
            if !grid, axis == .vertical, !inserted, let old = view.placed,
               old.height > 0, proposal.place.height > old.height + 0.5 {
                growingRow = true
            }
            place(item, at: proposal.place, arrivedFrom: arrivedFrom,
                  immediateLanes: growingRow ? [.y, .height] : [])
        }
        if let before = anchorBefore, let scroll = watching,
           let anchorItem = mounted[before.identity], !anchorItem.departing,
           let newFrame = anchorItem.view.placed {
            let dx = axis == .horizontal ? (newFrame.x - before.origin.x) : 0
            let dy = axis == .vertical ? (newFrame.y - before.origin.y) : 0
            if abs(dx) > 0.1 || abs(dy) > 0.1 {
                swiftomniui_winui_scroller_compensate_anchor(scroll.scroller.handle, dx, dy)
                scroll.shiftMotionSamples(dx: dx, dy: dy)
            }
        }
        placeAnchorStandIn()
        pendingArrangeForGeometry = false
        let wasAnimatingChanges = cells.animatesChanges
        cells.consumeAnimationChange()
        if wasAnimatingChanges || watching == nil || jumpViewport != nil
            || cells.needsWindowUpdate || needsRowMeasurements
            || cells.retained != travellingIdentities {
            retell()
        }
    }

    /// On an unfinished pass, retained rows still use their old offsets.
    /// Only use an estimated slot for a new stack row if that slot leaves the
    /// configured spacing on both sides of the already presented rows.
    private func placeWhileMeasuring(_ plan: [NativeProposal]) {
        var pending = (self as? WinUILazyStackView).map {
            LazyStackPendingSlots(axis: axis, direction: direction, spacing: $0.spacing)
        }
        if pending != nil {
            for entry in mounted.values where !entry.departing && entry.isShown {
                guard let frame = entry.view.placed else { continue }
                pending?.retain(frame, margin: entry.values.margin)
            }
        }
        for proposal in plan {
            guard let view = proposal.view else { continue }
            // An insertion has no standing frame. Its first presentation belongs
            // to the ready arrangement, alongside the displacement of its siblings.
            if let identity = identitiesByView[view.number], cells.inserting.contains(identity) { continue }
            if let placed = view.placed {
                view.layout(placed)
                continue
            }
            if let identity = identitiesByView[view.number], let item = mounted[identity],
               pending?.reserve(proposal.place, margin: item.values.margin) == false { continue }
            view.layout(proposal.place)
        }
    }

    /// A departing presenter remains in this panel, but takes no document room.
    /// At the old native end it can share the actual surviving tail's seat.
    @MainActor
    final class DepartureSeat {
        let identity: String
        weak var anchor: WinUIView?
        let separation: Double
        var local: Rect

        init(identity: String, anchor: WinUIView, anchorFrame: Rect, local: Rect) {
            self.identity = identity
            self.anchor = anchor
            self.local = local
            self.separation = local.y - anchorFrame.y
        }
    }

    /// Flattened rows stay in `mounted` without joining `attachedChildren`.
    private func holdsMountedRow(_ view: WinUIView) -> Bool {
        guard view.placingLayout === self else { return false }
        if attachedChildren.contains(where: { $0 === view }) { return true }
        return mounted.values.contains { $0.view === view }
    }

    func captureDepartureSeat(for view: WinUIView) -> DepartureSeat? {
        guard usesVisibleRowAnchor, let scroll = watching, !scroll.held,
              let documentItem = scroll.document.items.first, documentItem.view === self,
              let tail = viewportAnchor, tail == cells.orderedIdentities.last,
              let sample = tailAnchorSample,
              let item = mounted[tail], item.view.number == sample.view,
              item.view !== view, item.view.placingLayout === self, view.placingLayout === self,
              item.view.isAttached, view.isAttached, item.isShown, !item.departing,
              holdsMountedRow(item.view), holdsMountedRow(view) else { return nil }
        let standing = scroll.scroller.standing
        guard standing.reach.y > 0, abs(standing.offset.y - standing.reach.y) < 0.5 else { return nil }
        let tailFrame = item.view.laidOutFrame
        let departureFrame = view.laidOutFrame
        var viewport = [0.0, 0.0, 0.0, 0.0]
        guard tailFrame.width > 0, tailFrame.height > 0,
              departureFrame.width > 0, departureFrame.height > 0,
              swiftomniui_winui_scroller_anchor_viewport(scroll.scroller.handle, handle, &viewport),
              departureFrame.y + departureFrame.height > viewport[1],
              departureFrame.y < viewport[1] + viewport[3] else { return nil }
        return DepartureSeat(identity: tail, anchor: item.view, anchorFrame: tailFrame, local: departureFrame)
    }

    override func holdDeparting() {
        let shift = pendingDepartingShift
        pendingDepartingShift = .zero
        for item in mounted.values where item.departing {
            if let seat = item.view.departureSeat {
                // The tail already stood in its new native slot this pass.
                // Follow that view, not the scroller's offset or estimated reach.
                if let anchor = seat.anchor {
                    if cells.orderedIdentities.last == seat.identity,
                       let peer = mounted[seat.identity], peer.view === anchor,
                       !peer.departing, peer.isShown, anchor.isAttached,
                       holdsMountedRow(anchor) {
                        let frame = anchor.laidOutFrame
                        if frame.width > 0, frame.height > 0 {
                            seat.local.y = frame.y + seat.separation
                        }
                    } else {
                        // Don't adopt or reacquire an anchor mid-transition.
                        seat.anchor = nil
                    }
                }
                item.view.layout(seat.local, usingDepartureSeat: true)
                continue
            }
            var frame = item.view.placedFrame
            if shift != .zero {
                // layout(_:) reconstructs the outgoing slot from this frozen
                // frame. Apply the document shift there so it survives Arrange.
                if var frozen = item.view.departureFrame {
                    frozen.x += shift.x
                    frozen.y += shift.y
                    item.view.departureFrame = frozen
                }
                frame.x += shift.x
                frame.y += shift.y
            }
            item.view.layout(frame)
        }
    }

    /// Measuring again, the window is re-asked: a new pass is a new chance
    /// for the places the run holds.
    override func measure(width: Double, height: Double) -> LayoutSize {
        if Self.queryingSize > 0 {
            return super.measure(width: width, height: height)
        }
        for number in readyAnchors {
            guard let identity = identitiesByView[number], let item = mounted[identity],
                  !item.departing, !item.view.isLayoutOnly else { continue }
            swiftomniui_winui_scroller_anchor(item.view.presentationHandle, true)
        }
        readyAnchors.removeAll(keepingCapacity: true)
        if watching == nil || !placedFirstWindow || cells.window == nil
            || cells.needsWindowUpdate || needsRowMeasurements || geometryChanged {
            retell()
        }
        return super.measure(width: width, height: height)
    }

    override func place(_ item: WinUILayoutItem, at place: Rect, arrivedFrom: Rect? = nil, immediateLanes: AnimationLanes = []) {
        super.place(item, at: place, arrivedFrom: arrivedFrom, immediateLanes: immediateLanes)
        if WinUIView.arranging > 0, !item.departing, pendingAnchors.contains(item.view.number) {
            placedAnchors.insert(item.view.number)
        }
    }

    override func arrange(width: Double, height: Double) {
        super.arrange(width: width, height: height)
        let acquiredNativeFrames = !placedAnchors.isEmpty
        if !usesVisibleRowAnchor { readyAnchors.formUnion(placedAnchors) }
        pendingAnchors.subtract(placedAnchors)
        placedAnchors.removeAll(keepingCapacity: true)
        // Select the first anchor after the first real layout. In later
        // layouts retain the existing anchor until the viewport asks again.
        if usesVisibleRowAnchor && acquiredNativeFrames && viewportAnchor == nil {
            WinUIDoorbell.afterPass { [weak self] in
                guard let self, !self.isDetached, self.viewportAnchor == nil else { return }
                self.selectViewportAnchor(in: self.currentNativeViewport())
            }
        }
        if let started = preparationStarted, cells.requestedItemsAreCurrent,
           !needsRowMeasurements, !hasUnplacedRows() {
            if let completed = arrangedPreparation.arranged(
                started: started, rendered: swiftomniui_winui_last_rendered_time(), identities: preparingIdentities) {
                recordPreparationDuration(completed.duration, identities: completed.identities)
            }
            preparingIdentities.removeAll(keepingCapacity: true)
            preparationStarted = nil
        }
    }

    override func detach() {
        WinUIRenderer.shared?.runtime.lazyPrefetch.cancel(owner: self)
        viewportAnchor = nil
        tailAnchorSample = nil
        for item in mounted.values where !item.view.isLayoutOnly {
            swiftomniui_winui_scroller_anchor(item.view.presentationHandle, false)
        }
        if let standIn = anchorStandIn, anchorStandInRegistered {
            swiftomniui_winui_scroller_anchor(standIn.presentationHandle, false)
        }
        anchorStandInRegistered = false
        standInIdentity = nil
        anchorStandIn = nil
        rowViews = []
        pendingAnchors.removeAll()
        placedAnchors.removeAll()
        readyAnchors.removeAll()
        identitiesByView.removeAll()
        measurementRows.removeAll()
        measuredEmptyGeneration = -1
        cells.cancelPrefetch()
        preparationStarted = nil
        arrangedPreparation.reset()
        preparingIdentities.removeAll()
        preparedRowCosts = WinUILazyCrossExtents()
        super.detach()
        swiftomniui_winui_panel_watch_viewport(handle, false)
        effectiveViewport = nil
        lastTargetViewport = nil
        announcedRect = nil
        preparedViewport = nil
        pendingScrollTarget = nil
        jumpViewport = nil
        jumpRetained.removeAll()
        isWaitingForViewport = false
        watching = nil
        scrollEar = nil
    }
}

/// A lazy stack: one child a place.
final class WinUILazyStackView: WinUILazyView {
    /// The room between two children.
    var spacing: Double? {
        didSet { cells.extents.spacing = spacing; if spacing != oldValue { invalidateMeasurements() } }
    }

    /// Advisory extent in DIPs for unmeasured rows.
    var estimatedItemHeight: Double? {
        didSet {
            let next = max(1, estimatedItemHeight ?? 44)
            if cells.extents.defaultEstimate != next {
                cells.extents.defaultEstimate = next
                invalidateMeasurements()
            }
        }
    }

    /// The room inside the stack's own edge.
    var padding = EdgeInsets(0) {
        didSet {
            if padding != oldValue {
                cells.extents.padding = (head: axis == .vertical ? padding.top : padding.left,
                                       tail: axis == .vertical ? padding.bottom : padding.right)
                invalidateMeasurements()
            }
        }
    }

    /// The current proposal determines wrapping; intrinsic queries read the
    /// measured extent index without substituting a previous native frame.
    override func contentSize(width: Double?) -> LayoutSize {
        let width = width.flatMap { $0.isFinite ? Double(Float($0)) : nil }
        let across = axis == .vertical
            ? width.map { max(0, $0 - padding.left - padding.right) } : nil
        if isPreparingRows {
            let revision = cells.extents.revision
            var measuredEstimate = false
            let widest = acrossWidest.maximum
            if measuredAcross != across {
                // Retain offscreen extents as estimates. Resetting them all to 44
                // changes the scroll range before any new measurement exists.
                // The proposal-keyed cache below still remeasures every mounted
                // row at the new width before committing its actual extent.
                acrossWidest = WinUILazyCrossExtents()
                measuredAcross = across
                measureMountedRows()
                forgetMeasurements()
            }
            // Empty fragments are acknowledged once per window, not per measure.
            for identity in takeEmptyRows() {
                measuredEstimate = measuredEstimate || !cells.extents.hasMeasurement(for: identity)
                cells.extents.measure(identity, extent: 0)
            }
            for item in mounted.values where item.departing {
                if item.view.committedFrame == nil, let frame = item.view.placed {
                    _ = item.size(offered: frame.width)
                }
            }
            for identity in takeMeasurementRows() {
                guard let item = mounted[identity], !item.departing,
                      cells.position(of: identity) != nil else { continue }
                let margin = item.values.margin
                let proposal = across.map { Double(Float(max(0, $0 - margin.left - margin.right))) }
                let size = rowSize(identity, item: item, proposedWidth: proposal)
                let acrossSize = axis == .vertical
                    ? size.width + margin.left + margin.right : size.height + margin.top + margin.bottom
                let extent = axis == .vertical
                    ? size.height + margin.top + margin.bottom
                    : size.width + margin.left + margin.right
                measuredEstimate = measuredEstimate || !cells.extents.hasMeasurement(for: identity)
                cells.extents.measure(identity, extent: extent)
                acrossWidest[identity] = acrossSize
                completedMeasurement(identity)
            }
            if widest != acrossWidest.maximum { forgetMeasurements() }
            // A finite proposal fixes a vertical stack's returned width. Scanning every
            // row ever measured in this room cannot affect that answer. An intrinsic
            // cross-axis size still uses the widest measured row, including rows that
            // have scrolled out, so the document does not narrow while scrolling.
            if axis != .vertical || width == nil {
                let natural = acrossWidest.maximum ?? (cells.orderedIdentities.isEmpty ? 0 : 44)
                if naturalAcross != natural {
                    geometryChanged = true
                    pendingArrangeForGeometry = true
                    commitChangedContentExtent()
                }
                naturalAcross = natural
            }
            let total = cells.total
            commitAnchor(extent: total)
            if total != measuredExtent { correctingEstimatedExtent = measuredEstimate && !cells.animatesChanges }
            if cells.extents.revision != revision || total != measuredExtent {
                geometryChanged = true
                pendingArrangeForGeometry = true
                forgetLayoutPlans()
                if total != measuredExtent {
                    commitChangedContentExtent()
                } else {
                    // The row positions changed even though the extent did
                    // not. Let the presenter arrange around the same view.
                    invalidateNativeAnchorLayout()
                }
            }
            measuredExtent = total
            if !needsRowMeasurements { measuredRevision = measurementRevision }
        }
        let total = cells.total
        return axis == .vertical
            ? LayoutSize(width: width ?? (acrossWidest.maximum ?? naturalAcross) + padding.left + padding.right, height: total)
            : LayoutSize(width: total, height: naturalAcross + padding.top + padding.bottom)
    }

    override func makeLayoutPlan(in bounds: Rect) -> [NativeProposal] {
        let across = max(0, axis == .vertical
            ? bounds.width - padding.left - padding.right
            : bounds.height - padding.top - padding.bottom)
        var proposals: [NativeProposal] = []
        proposals.reserveCapacity(mounted.count)
        for (identity, item) in mounted {
            guard !item.departing, let place = cells.position(of: identity) else { continue }
            let margin = item.values.margin
            let proposal = axis == .vertical
                ? Double(Float(max(0, across - margin.left - margin.right))) : nil
            let size = rowSize(identity, item: item, proposedWidth: proposal)
            let extent = cells.extents.extent(of: identity)
            let run = cells.offset(of: place)
            let frame: Rect
            if axis == .vertical {
                let open = across - margin.left - margin.right
                let expands = item.values.expandingAxes == .horizontal || item.values.expandingAxes == .both
                let width = Extent.of(
                    option: expands ? 3 : item.values.horizontal, stated: item.values.width,
                    natural: size.width,
                    available: open, minimum: item.values.minimumWidth,
                    maximum: item.values.maximumWidth)
                let x = padding.left + margin.left + Extent.start(
                    option: item.values.horizontal, extent: width, start: 0,
                    available: open,
                    guide: item.values.horizontalGuide?.slot == item.values.horizontal
                        ? item.values.horizontalGuide?.offset : nil)
                frame = Rect(x: x, y: run + margin.top, width: width,
                             height: extent - margin.top - margin.bottom)
            } else {
                let open = across - margin.top - margin.bottom
                let expands = item.values.expandingAxes == .vertical || item.values.expandingAxes == .both
                let height = Extent.of(
                    option: expands ? 3 : item.values.vertical, stated: item.values.height,
                    natural: size.height,
                    available: open, minimum: item.values.minimumHeight,
                    maximum: item.values.maximumHeight)
                let y = padding.top + margin.top + Extent.start(
                    option: item.values.vertical, extent: height, start: 0,
                    available: open,
                    guide: item.values.verticalGuide?.slot == item.values.vertical
                        ? item.values.verticalGuide?.offset : nil)
                frame = Rect(x: run + margin.left, y: y,
                             width: extent - margin.left - margin.right, height: height)
            }
            proposals.append(NativeProposal(view: item.view, place: direction.places(frame, in: bounds)))
        }
        return proposals
    }

    override func tellWindow(_ span: Range<Double>, realize: Range<Double>, demand: Range<Double>?,
                             includesNeighbours: Bool, measureFromEnd: Bool,
                             visibleSpan: Range<Double>? = nil) {
        let targetCheck = demand ?? span
        let prefetch = includesNeighbours && (motionDirection != nil || jumpViewport != nil)
            && hasBuiltVisibleWindow(in: targetCheck) && hasMountedWindow(in: span)
        cells.show(span, realize: prefetch ? realize : targetCheck, measureBeforeExpanding: !prefetch,
                   keeping: travellingIdentities, prefetch: prefetch, demand: demand, unknownRuns: expansionRuns,
                   retaining: includesNeighbours ? realize : nil, includesNeighbours: includesNeighbours,
                   measureFromEnd: measureFromEnd, visibleSpan: visibleSpan)
    }
}

/// A lazy grid: the cells fill the tracks across its run, a run at a time -
/// a `LazyVGrid`'s run is a row of its columns, a `LazyHGrid`'s a column of
/// its rows.
final class WinUILazyGridView: WinUILazyView {
    /// The tracks across - `flowColumns` down a grid, `flowRows` across one.
    var tracks: [GridItem] = [] {
        didSet {
            if tracks != oldValue {
                columns = []
                invalidateMeasurements()
            }
        }
    }

    /// The room between one run and the next.
    var runSpacing = 0.0 {
        didSet { if runSpacing != oldValue { cells.runs.spacing = runSpacing; invalidateMeasurements() } }
    }

    /// Where the tracks stand together across the grid.
    var trackAlignment: AxisAlignment = .center {
        didSet { if trackAlignment != oldValue { invalidateMeasurements() } }
    }
    /// The room between the tracks.
    var trackSpacing = 0.0 {
        didSet {
            if trackSpacing != oldValue {
                columns = []
                invalidateMeasurements()
            }
        }
    }

    /// The room inside the grid's own edge.
    var padding = EdgeInsets(0) {
        didSet {
            if padding != oldValue {
                cells.runs.padding = (head: axis == .vertical ? padding.top : padding.left,
                                       tail: axis == .vertical ? padding.bottom : padding.right)
                invalidateMeasurements()
            }
        }
    }

    /// The track extents at the room now, kept until the room or they change;
    /// a changed count makes new runs, and their measures go.
    private var columns: [Double] = []

    /// The room across - inside the padding, the tracks take it all.
    private var acrossRoom = 0.0

    /// The cells a run holds.
    private var perRun: Int { max(1, columns.count) }

    /// The runs the cells make.
    private var runCount: Int { cells.runs.count(items: cells.orderedIdentities.count, perRun: perRun) }

    override var contentSizeDependsOnHeight: Bool { axis == .horizontal }

    override func contentSize(proposal: ProposedViewSize) -> LayoutSize {
        let height = proposal.height.flatMap { $0.isFinite ? max(0, $0 - padding.top - padding.bottom) : nil }
        return gridContentSize(width: proposal.width, crossHeight: height)
    }

    override func contentSize(width: Double?) -> LayoutSize {
        gridContentSize(width: width, crossHeight: isPreparingRows ? acrossRoom : nil)
    }

    /// Both axes belong to this proposal. An unspecified cross axis resolves
    /// declared tracks at their ideal/minimum extents, not at an old frame.
    private func gridContentSize(width: Double?, crossHeight: Double?) -> LayoutSize {
        let width = width.flatMap { $0.isFinite ? Double(Float($0)) : nil }
        let room = max(0, axis == .vertical
            ? width.map { $0 - padding.left - padding.right } ?? 0
            : crossHeight ?? 0)
        let proposed = LazyGridTracks.resolve(tracks, width: room, spacing: trackSpacing)
        let widths = LazyGridTracks.extents(proposed, width: room, spacing: trackSpacing)
        if isPreparingRows {
            let revision = cells.runs.revision
            if widths != columns {
                // A different grouping invalidates run identities. A width-only
                // change keeps their previous extents as estimates until measured.
                if widths.count != columns.count { cells.runs.reset() }
                columns = widths
                // Each row is measured at its own track's width, which the proposal names: a
                // row whose track kept its width keeps its measurement, so a track count or a
                // width that returns to a former one costs no native measure.
                measureMountedRows()
                geometryChanged = true
                pendingArrangeForGeometry = true
                forgetMeasurements()
            }
            var runExtents: [Int: Double] = [:]
            var pendingRuns: Set<Int> = []
            var changedRuns: Set<Int> = []
            if !widths.isEmpty {
                var changed = takeMeasurementRows().union(takeEmptyRows())
                if cells.updateGridSections(changed.compactMap { identity in
                    if let item = mounted[identity], item.departing { return nil }
                    return (identity, mounted[identity]?.values.columnSpan == LazyVGridContract.sectionColumnSpan)
                }, perRun: perRun) {
                    measureMountedRows()
                    changed.formUnion(takeMeasurementRows())
                }
                for identity in changed {
                    if let place = cells.position(of: identity) { changedRuns.insert(cells.runs.location(of: place).run) }
                }
            }
            for run in changedRuns {
                runExtents[run] = 0
                let items = cells.runs.items(in: run..<(run + 1), count: cells.orderedIdentities.count)
                for place in items {
                    let identity = cells.orderedIdentities[place]
                    guard let item = mounted[identity] else {
                        // Retained animation cells can stand outside the requested
                        // window. Do not shrink their run using a partial row.
                        if !cells.requestedItemsAreCurrent || !cells.built.contains(place) {
                            pendingRuns.insert(run)
                        }
                        continue
                    }
                    guard !item.departing else { pendingRuns.insert(run); continue }
                    let track = cells.runs.location(of: place).track
                    let width = track.map { widths[$0] } ?? room
                    let margin = item.values.margin
                    let proposal: Double? = axis == .vertical
                        ? Double(Float(max(0, width - margin.left - margin.right))) : nil
                    let size = rowSize(identity, item: item, proposedWidth: proposal)
                    let extent = axis == .vertical
                        ? size.height + margin.top + margin.bottom
                        : size.width + margin.left + margin.right
                    runExtents[run] = max(runExtents[run] ?? 0, extent)
                    completedMeasurement(identity)
                }
            }
            for (run, extent) in runExtents where !pendingRuns.contains(run) {
                cells.runs.measure(run, extent: extent)
            }
            for item in mounted.values where item.departing {
                if item.view.committedFrame == nil, let frame = item.view.placed {
                    _ = item.size(offered: frame.width)
                }
            }
            let total = cells.runs.total(count: runCount)
            commitAnchor(extent: total, perRun: perRun, grid: true)
            if cells.runs.revision != revision || total != measuredExtent {
                geometryChanged = true
                pendingArrangeForGeometry = true
                forgetLayoutPlans()
                if total != measuredExtent { commitChangedContentExtent() }
            }
            measuredExtent = total
            if !needsRowMeasurements { measuredRevision = measurementRevision }
        }
        let count = cells.runs.count(items: cells.orderedIdentities.count, perRun: max(1, proposed.count))
        let total = widths.count == columns.count ? cells.runs.total(count: count)
            : cells.runs.padding.head + cells.runs.padding.tail + Double(count) * cells.runs.estimate
                + Double(max(0, count - 1)) * runSpacing
        return axis == .vertical
            ? LayoutSize(width: width ?? (widths.reduce(0, +)
                + Double(max(widths.count - 1, 0)) * trackSpacing + padding.left + padding.right), height: total)
            : LayoutSize(width: total, height: widths.reduce(0, +)
                + Double(max(widths.count - 1, 0)) * trackSpacing + padding.top + padding.bottom)
    }

    override func prepareLayoutContent(in bounds: Rect, measuringNative: Bool) {
        acrossRoom = max(0, axis == .vertical
            ? bounds.width - padding.left - padding.right
            : bounds.height - padding.top - padding.bottom)
        super.prepareLayoutContent(in: bounds, measuringNative: measuringNative)
    }

    override func makeLayoutPlan(in bounds: Rect) -> [NativeProposal] {
        let widths = columns
        guard !widths.isEmpty else { return [] }
        var proposals: [NativeProposal] = []
        proposals.reserveCapacity(mounted.count)
        var trackOrigins: [Double] = []
        let extent = widths.reduce(0, +) + Double(max(widths.count - 1, 0)) * trackSpacing
        var start = Extent.start(option: trackAlignment.rawValue, extent: extent,
                                 start: axis == .vertical ? padding.left : padding.top,
                                 available: acrossRoom)
        for width in widths {
            trackOrigins.append(start)
            start += width + trackSpacing
        }

        for (identity, item) in mounted {
            guard !item.departing, let place = cells.position(of: identity) else { continue }
            let (run, track) = cells.runs.location(of: place)
            let trackWidth = track.map { widths[$0] } ?? acrossRoom
            let trackOrigin = track.map { trackOrigins[$0] } ?? padding.left
            let margin = item.values.margin
            let proposal = axis == .vertical
                ? Double(Float(max(0, trackWidth - margin.left - margin.right))) : nil
            let size = rowSize(identity, item: item, proposedWidth: proposal)
            let origin = cells.runs.offset(of: run, count: runCount)
            let runExtent = cells.runs.extent(of: run)
            let frame: Rect
            if axis == .vertical {
                let open = trackWidth - margin.left - margin.right
                let expands = track == nil || item.values.expandingAxes == .horizontal || item.values.expandingAxes == .both
                let width = Extent.of(
                    option: expands ? 3 : item.values.horizontal, stated: item.values.width,
                    natural: size.width,
                    available: max(0, open), minimum: item.values.minimumWidth,
                    maximum: item.values.maximumWidth)
                let x = trackOrigin + margin.left + Extent.start(
                    option: item.values.horizontal, extent: width, start: 0,
                    available: max(0, open),
                    guide: item.values.horizontalGuide?.slot == item.values.horizontal
                        ? item.values.horizontalGuide?.offset : nil)
                frame = Rect(x: x, y: origin + margin.top, width: width,
                             height: runExtent - margin.top - margin.bottom)
            } else {
                let open = trackWidth - margin.top - margin.bottom
                let expands = item.values.expandingAxes == .vertical || item.values.expandingAxes == .both
                let height = Extent.of(
                    option: expands ? 3 : item.values.vertical, stated: item.values.height,
                    natural: size.height,
                    available: max(0, open), minimum: item.values.minimumHeight,
                    maximum: item.values.maximumHeight)
                let y = trackOrigin + margin.top + Extent.start(
                    option: item.values.vertical, extent: height, start: 0,
                    available: max(0, open),
                    guide: item.values.verticalGuide?.slot == item.values.vertical
                        ? item.values.verticalGuide?.offset : nil)
                frame = Rect(x: origin + margin.left, y: y,
                             width: runExtent - margin.left - margin.right, height: height)
            }
            proposals.append(NativeProposal(view: item.view, place: direction.places(frame, in: bounds)))
        }
        return proposals
    }

    override func tellWindow(_ span: Range<Double>, realize: Range<Double>, demand: Range<Double>?,
                             includesNeighbours: Bool, measureFromEnd: Bool,
                             visibleSpan: Range<Double>? = nil) {
        let targetCheck = demand ?? span
        let prefetch = hasBuiltVisibleWindow(in: targetCheck) && hasMountedWindow(in: span)
        cells.show(span, perRun: perRun, grid: true, realize: prefetch ? realize : targetCheck,
                   measureBeforeExpanding: !prefetch, keeping: travellingIdentities,
                   prefetch: prefetch, demand: demand, unknownRuns: expansionRuns, retaining: realize,
                   visibleSpan: visibleSpan)
    }
}

private extension Axis {
    /// Whether a scroller of this axis can clip a lazy run of `axis` - a
    /// vertical run answers a vertical scroller's window, or one going both
    /// ways.
    func takes(_ axis: StackArithmetic.Axis) -> Bool {
        switch (self, axis) {
        case (.both, _), (.vertical, .vertical), (.horizontal, .horizontal): true
        default: false
        }
    }
}
