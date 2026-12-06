// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// What a lazy container's view does alike: it keeps the children in view
/// mounted - and only those - telling the tree which identities the window
/// wants built, and standing each at the offset its measure says.
///
/// The run's length is the estimates' before the children exist, so the
/// scroll room answers at once; a child's own measure lands as it mounts and
/// shifts the places after it, the way a scroller of estimated rows does.
/// Design: docs/design/host/items.md#the-view-moving
@MainActor
class GTKLazyView: GTKTravellingLayout {
    /// The direction the children stack in.
    let axis: StackArithmetic.Axis

    /// The cells' bookkeeping: identities, mounted children, the runs' measures.
    let cells: LazyCells

    /// The children mounted now, by identity.
    private(set) var mounted: [String: GTKLayoutItem] = [:]
    var readerTarget: String?

    /// The scroller whose window the run answers, and the ear it hears it by.
    private weak var watching: GTKScrollView?
    private var ear: GTKScrollEar?

    /// Natural sizes survive scrolling; content invalidation or a changed
    /// cross-axis proposal clears only the measurements that can be stale.
    var measured: [String: (proposal: Double?, size: LayoutSize, revision: Int)] = [:]
    var measuredAcross: Double?
    var naturalAcross = 44.0
    var anchorTarget: Double?
    var geometryChanged = false

    /// A window change under way asks the run again once, not per notice.
    private var retellQueued = false
    private var lastAcknowledgedGeneration = 0
    var pendingDepartingShift = Point.zero

    var travellingIdentities: Set<String> {
        if cells.animatesChanges { return Set(mounted.keys) }
        return Set(mounted.compactMap { identity, item in
            places.layoutMotion?.isTravelling(mount: item.mount) == true ? identity : nil
        })
    }

    /// Whether changed rows are ready to animate; native allocation must never wait for realization.
    ///
    /// A source patch reaches a run's arrangement before the realization that mounts the rows it
    /// added. Spending the change there would leave those rows arriving with nothing to travel
    /// under; readiness gates animation consumption, never native allocation.
    /// A pass with no change waiting is never held: the rows already mounted keep the places the
    /// last arrangement gave them, and holding them would show the room of a frame that has gone.
    func canArrangeRows() -> Bool {
        guard cells.animatesChanges else { return true }
        // Nowhere to ask means nothing arrives: an unasked run keeps no row back for good.
        guard cells.element?.handler(.realizedChanged) != nil else { return true }
        guard cells.requestedItemsAreCurrent, !cells.needsMeasurement else {
            retell()
            return false
        }
        // A row of the change stands in the built window once the tree has answered. One outside
        // it - a row the window has dropped, or one held by its own travelling - is no part of
        // what is waiting, and an unmounted one of those must not hold the change back for good.
        let waiting = cells.inserting.contains { identity in
            guard let place = cells.position(of: identity), cells.built.contains(place) else { return false }
            return mounted[identity] == nil
        }
        guard !waiting else {
            retell()
            return false
        }
        return true
    }

    /// Begins the arrangement, spending the change's kept motion where one still waits: a run that
    /// holds its children by a window mounts the rows of a data change in a later patch, which
    /// names no timing of its own. The first ready arrangement takes the kept motion, so none
    /// outlives the change it belongs to.
    func beginArrangementOfRows(width: Double) -> Bool {
        guard canArrangeRows() else { return false }
        let motion = takeArrivalMotion()
        if cells.animatesChanges, let motion { places.animation = motion }
        places.begin(width: width, animating: cells.animatesChanges,
                     anchorOffset: Point(axis == .horizontal ? cells.anchorShift : 0,
                                         axis == .vertical ? cells.anchorShift : 0), refining: true,
                     followingPresentation: takePresentationFrame(), presentedLanes: takePresentedLanes(),
                     presentedItems: takePresentedItems())
        pendingDepartingShift = Point(axis == .horizontal ? cells.anchorShift : 0,
                                      axis == .vertical ? cells.anchorShift : 0)
        return true
    }

    override func holdDeparting() {
        let shift = pendingDepartingShift
        pendingDepartingShift = .zero
        for item in mounted.values where item.departing {
            var frame = item.view.placedFrame
            if shift != .zero {
                frame.x += shift.x
                frame.y += shift.y
            }
            item.view.layout(frame)
        }
    }

    init(axis: StackArithmetic.Axis, cells: LazyCells) {
        self.axis = axis
        self.cells = cells
        super.init()
        cells.prefetchReady = { [weak self] in
            guard let self else { return false }
            return !self.cells.animatesChanges
        }
    }

    /// The mounted children, held by identity.
    func setItems(_ items: [(identity: String, item: GTKLayoutItem)]) {
        let generation = cells.element?.lazyRequestGeneration ?? 0
        let requestAcknowledged = generation != lastAcknowledgedGeneration
        lastAcknowledgedGeneration = generation
        let now = Dictionary(items.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        guard now.keys != mounted.keys || now.contains(where: {
            mounted[$0.key]?.arranges(like: $0.value) != true
        }) else {
            if requestAcknowledged && cells.animatesChanges { invalidateMeasurements() }
            return
        }
        for (identity, previous) in mounted {
            if now[identity]?.view !== previous.view || now[identity]?.values != previous.values {
                measured.removeValue(forKey: identity)
            }
        }
        mounted = now
        for item in items { item.item.view.placingLayout = self }
        setChildren(items.map(\.item.view))
        invalidateMeasurements()
    }

    /// The nearest scroller clipping this run on its own axis, or none: a
    /// scroller turned the other way narrows nothing of this run's window.
    private var clip: GTKScrollView? {
        var widget = gtk_widget_get_parent(widget)
        while let current = widget {
            if GTKPanel.holds(current),
               let view = GTKView.find(GTKPanel.number(of: current)) as? GTKScrollView {
                if view.orientation.takes(axis) { return view }
            }
            widget = gtk_widget_get_parent(current)
        }
        return nil
    }

    /// The window the run shows - the scroller's room brought into this view,
    /// along the run.
    var span: Range<Double>? {
        guard !cells.orderedIdentities.isEmpty, let scroll = clip,
              let document = scroll.scroller.content else { return nil }
        var bounds = graphene_rect_t()
        guard gtk_widget_compute_bounds(self.widget, document.widget, &bounds) != 0 else { return nil }
        let room = axis == .vertical
            ? Double(gtk_widget_get_height(scroll.scroller.widget))
            : Double(gtk_widget_get_width(scroll.scroller.widget))
        // value-changed precedes the viewport's allocation. Document coordinates plus the
        // adjustment's current offset describe one instant; the old viewport transform does not.
        let offset = scroll.scroller.standing.offset
        let start = axis == .vertical
            ? Double(bounds.origin.y) - offset.y : Double(bounds.origin.x) - offset.x
        let own = axis == .vertical
            ? Double(gtk_widget_get_height(widget))
            : Double(gtk_widget_get_width(widget))
        let low = max(0, -start), high = min(own, room - start)
        guard high > low else { return nil }
        return low..<high
    }

    /// Asks the tree for the children the window wants; each kind answers
    /// which places a span holds. No scroller to narrow by means all of them.
    /// One retell a layout pass, after GTK has laid the frame out.
    private func retell() {
        guard !retellQueued else { return }
        retellQueued = true
        GTKDoorbell.afterLayout { [weak self] in
            guard let self else { return }
            self.retellQueued = false
            self.watchClip()
            if self.geometryChanged {
                self.geometryChanged = false
                self.invalidateMeasurements()
                // Allocation will commit the new adjustment bounds. Only the
                // anchor write waits for that; current visible rows can load now.
            }
            // No clip to narrow by means all of it stands in view - a lazy
            // container outside any scroller builds every child.
            guard self.watching != nil else {
                self.cells.tellAll()
                return
            }
            if let origin = self.anchorTarget, let scroll = self.watching,
               let document = scroll.scroller.content as? GTKScrollDocument {
                let size = document.contentSize(width: Double(gtk_widget_get_width(document.widget)))
                let room = self.axis == .vertical
                    ? Double(gtk_widget_get_height(scroll.scroller.widget))
                    : Double(gtk_widget_get_width(scroll.scroller.widget))
                let extent = self.axis == .vertical ? size.height : size.width
                let reach = self.axis == .vertical
                    ? scroll.scroller.standing.reach.y : scroll.scroller.standing.reach.x
                // An idle callback can follow measurement but precede the frame's allocation.
                // Keep the anchor until the adjustment contains this document's current extent;
                // writing earlier loses it when GTK constrains the value to the old bounds.
                var target = scroll.scroller.standing.offset
                var bounds = graphene_rect_t()
                if abs(max(room, extent) - room - reach) < 1,
                   gtk_widget_compute_bounds(self.widget, document.widget, &bounds) != 0 {
                    if self.axis == .vertical { target.y = Double(bounds.origin.y) + origin }
                    else { target.x = Double(bounds.origin.x) + origin }
                    self.anchorTarget = nil
                    scroll.scroller.move(to: target)
                }
            }
            self.tellWindow(self.span ?? 0..<0)
            self.watching?.resolvePositionRequest()
        }
    }

    /// The places standing in `span`, as the kind's runs count them.
    func tellWindow(_ span: Range<Double>) {}

    /// Recomputes the places when the scroller's window moved.
    private func watchClip() {
        let scroller = clip
        guard scroller !== watching else { return }
        ear?.owner = nil
        watching = scroller
        let ear = GTKScrollEar(owner: self) { [weak self] in
            self?.windowMoved()
        }
        self.ear = ear
        scroller?.scroller.ears.append(ear)
    }

    private func windowMoved() {
        if GTKView.allocating == 0, !geometryChanged, anchorTarget == nil, !retellQueued {
            tellWindow(span ?? 0..<0)
        }
        retell()
    }

    /// Every allocation re-asks the window - GTK allocates the document again
    /// when the viewport moves it.
    override func allocate(width: Double, height: Double) {
        super.allocate(width: width, height: height)
        retell()
    }

    /// GTK asks the run's measure again where its places moved.
    func revalidateMeasurements(across: Bool, forSize: Int32) {
        // GTK can invalidate an intrinsic size without a core patch (native input,
        // font or CSS changes). Revalidate only rows whose own measurement revision
        // actually moved instead of re-measuring every mounted subtree on every query.
        for (identity, item) in mounted where !item.departing {
            guard let cached = measured[identity],
                  cached.revision != item.view.measurementRevision else { continue }
            let size = item.size(offered: cached.proposal)
            if size != cached.size {
                measured[identity] = (cached.proposal, size, item.view.measurementRevision)
                cells.measurements += 1
            } else {
                measured[identity] = (cached.proposal, size, item.view.measurementRevision)
            }
        }
    }

    override func measure(across: Bool, forSize: Int32) -> Double {
        revalidateMeasurements(across: across, forSize: forSize)
        retell()
        return super.measure(across: across, forSize: forSize)
    }

    override func detach() {
        cells.cancelPrefetch()
        super.detach()
        ear?.owner = nil
        ear = nil
        watching = nil
    }
}

/// A lazy stack: one child a place.
final class GTKLazyStackView: GTKLazyView {
    private var arrangedExtentsRevision = -1
    private var arrangedTotal = -1.0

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

    private func measureMountedRows(across: Double, forceRevalidate: Bool) {
        for (identity, item) in mounted where !item.departing && cells.position(of: identity) != nil {
            let margin = item.values.margin
            let proposal: Double? = axis == .vertical ? max(0, across - margin.left - margin.right) : nil
            let cached = measured[identity]
            let size: LayoutSize
            if !forceRevalidate, let cached, cached.proposal == proposal,
               cached.revision == item.view.measurementRevision {
                size = cached.size
            } else {
                size = item.size(offered: proposal)
                measured[identity] = (proposal, size, item.view.measurementRevision)
                if cached?.size != size || cached?.proposal != proposal {
                    cells.measurements += 1
                }
            }
            let extent = axis == .vertical
                ? size.height + margin.top + margin.bottom
                : size.width + margin.left + margin.right
            cells.extents.measure(identity, extent: extent)
        }
        if axis == .horizontal {
            naturalAcross = mounted.compactMap { identity, item -> Double? in
                guard !item.departing, let size = measured[identity]?.size else { return nil }
                return size.height + item.values.margin.top + item.values.margin.bottom
            }.max() ?? (cells.orderedIdentities.isEmpty ? 0 : 44)
        }
    }

    override func measure(width: Double?, height: Double?) -> LayoutSize {
        if (axis == .vertical && (width ?? 0) > 0) || axis == .horizontal {
            let before = cells.extents.revision
            let across = max(0, (width ?? 0) - padding.left - padding.right)
            measureMountedRows(across: across, forceRevalidate: false)
            if cells.extents.revision != before {
                measurements.invalidate()
            }
        }
        return super.measure(width: width, height: height)
    }

    /// As wide as offered and as long as the run measures.
    override func contentSize(width: Double?) -> LayoutSize {
        let total = cells.total
        return axis == .vertical
            ? LayoutSize(width: width ?? 0, height: total)
            : LayoutSize(width: total, height: naturalAcross + padding.top + padding.bottom)
    }

    override func revalidateMeasurements(across: Bool, forSize: Int32) {
        let measureNew = (axis == .vertical && !across && forSize > 0) || axis == .horizontal
        let before = cells.extents.revision
        if measureNew {
            let cross = max(0, Double(forSize) - padding.left - padding.right)
            measureMountedRows(across: cross, forceRevalidate: true)
        } else {
            for (identity, item) in mounted where !item.departing && cells.position(of: identity) != nil {
                guard let cached = measured[identity] else { continue }
                let margin = item.values.margin
                let size = item.size(offered: cached.proposal)
                if size != cached.size {
                    measured[identity] = (cached.proposal, size, item.view.measurementRevision)
                    cells.measurements += 1
                    let extent = axis == .vertical
                        ? size.height + margin.top + margin.bottom
                        : size.width + margin.left + margin.right
                    cells.extents.measure(identity, extent: extent)
                } else if cached.revision != item.view.measurementRevision {
                    measured[identity] = (cached.proposal, size, item.view.measurementRevision)
                }
            }
        }
        if cells.extents.revision != before {
            measurements.invalidate()
        }
    }

    /// Every mounted child measures, is stood at its offset, and the window
    /// re-asks what the tree builds.
    override func arrange(in bounds: Rect) {
        let across = max(0, axis == .vertical
            ? bounds.width - padding.left - padding.right
            : bounds.height - padding.top - padding.bottom)
        if measuredAcross != across {
            // Offscreen sizes remain estimates of the scroll extent. Mounted rows
            // validate their proposal below; a width change must not first replace
            // the whole document with 44-point rows and then grow/shrink it again.
            measuredAcross = across
        }
        let previousCross = naturalAcross
        measureMountedRows(across: across, forceRevalidate: false)
        if axis == .horizontal, naturalAcross != previousCross {
            invalidateMeasurements()
        }
        if let origin = cells.correctedOrigin() { anchorTarget = origin }
        let ready = beginArrangementOfRows(width: axis == .vertical ? bounds.width : bounds.height)
        if cells.extents.revision != arrangedExtentsRevision || cells.total != arrangedTotal {
            measurements.invalidate()
            geometryChanged = true
            arrangedExtentsRevision = cells.extents.revision
            arrangedTotal = cells.total
        }
        var pending = LazyStackPendingSlots(axis: axis, direction: direction, spacing: cells.extents.spacing)
        if !ready {
            for item in mounted.values where !item.departing && item.isShown {
                if let frame = item.view.placed { pending.retain(frame, margin: item.values.margin) }
            }
        }
        for (identity, item) in mounted {
            guard !item.departing else { continue }
            let margin = item.values.margin
            guard let place = cells.position(of: identity), let size = measured[identity]?.size else { continue }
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
            let targetPlace = direction.places(frame, in: bounds)
            guard ready else {
                if let retained = item.view.placed {
                    item.view.layout(retained)
                } else if pending.reserve(targetPlace, margin: margin) {
                    item.view.layout(targetPlace)
                }
                continue
            }
            var placed = item
            let inserted = cells.inserting.contains(identity)
            if !inserted { placed.fadeIn = nil }
            var arrivedFrom: Rect?
            if cells.animatesChanges, !inserted,
               let delta = cells.previousDisplacementDelta(for: identity) {
                var origin = frame
                if axis == .vertical { origin.y += delta }
                else { origin.x += delta }
                arrivedFrom = direction.places(origin, in: bounds)
            }
            self.place(placed, at: targetPlace, arrivedFrom: arrivedFrom)
        }
        if ready { cells.consumeAnimationChange() }
    }

    override func tellWindow(_ span: Range<Double>) {
        let target = readerTarget.flatMap { identity -> Range<Double>? in
            guard let place = cells.position(of: identity) else { return nil }
            let start = cells.offset(of: place)
            return start..<(start + max(1, cells.extents.extent(of: identity)))
        }
        let room = max(0, span.upperBound - span.lowerBound)
        let margin = room * 0.5
        let realize = target ?? (span.isEmpty ? nil : (span.lowerBound - margin)..<(span.upperBound + margin))
        let observed = max(20, cells.measuredRunExtent(perRun: 1, grid: false, forward: true))
        let unknownRuns = room > 0 ? max(2, Int((room / observed).rounded(.up)) + 1) : 1
        cells.show(span, realize: realize, keeping: travellingIdentities,
                   prefetch: false, unknownRuns: unknownRuns)
    }
}

/// A lazy grid: the cells fill the tracks across its run, a run at a time -
/// a `LazyVGrid`'s run is a row of its columns, a `LazyHGrid`'s a column of
/// its rows.
final class GTKLazyGridView: GTKLazyView {
    /// The tracks across - `flowColumns` down a grid, `flowRows` across one.
    var tracks: [GridItem] = [] { didSet { if tracks != oldValue { columns = [] } } }

    /// The room between one run and the next.
    var runSpacing = 0.0 {
        didSet { if runSpacing != oldValue { cells.runs.spacing = runSpacing; invalidateMeasurements() } }
    }

    /// Where the tracks stand together across the grid.
    var trackAlignment: AxisAlignment = .center {
        didSet { if trackAlignment != oldValue { invalidateMeasurements() } }
    }
    /// The room between the tracks.
    var trackSpacing = 0.0 { didSet { if trackSpacing != oldValue { columns = [] } } }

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
    private var columns: [Double] = [] {
        didSet {
            if columns != oldValue {
                // The rows' own measures are kept: each names the track width it was taken at,
                // and only the rows whose proposal changed are measured again.
                if columns.count != oldValue.count { cells.runs.reset() }
                invalidateMeasurements()
            }
        }
    }

    /// The room across - inside the padding, the tracks take it all.
    private var acrossRoom = 0.0

    /// The cells a run holds.
    private var perRun: Int { max(1, columns.count) }

    /// The runs the cells make.
    private var runCount: Int { cells.runs.count(items: cells.orderedIdentities.count, perRun: perRun) }

    /// As wide as offered and as long as the runs measure.
    override func contentSize(width: Double?) -> LayoutSize {
        let room = max(0, axis == .vertical
            ? (width.map { $0 - padding.left - padding.right } ?? acrossRoom)
            : acrossRoom)
        let proposed = LazyGridTracks.resolve(tracks, width: room, spacing: trackSpacing)
        let count = cells.runs.count(items: cells.orderedIdentities.count, perRun: max(1, proposed.count))
        let total = cells.runs.total(count: count)
        return axis == .vertical
            ? LayoutSize(width: width ?? 0, height: total)
            : LayoutSize(width: total, height:
                LazyGridTracks.extents(proposed, width: room, spacing: trackSpacing).reduce(0, +)
                + Double(max(0, proposed.count - 1)) * trackSpacing + padding.top + padding.bottom)
    }

    override func arrange(in bounds: Rect) {
        acrossRoom = axis == .vertical
            ? bounds.width - padding.left - padding.right
            : bounds.height - padding.top - padding.bottom
        let room = max(0, acrossRoom)
        let next = LazyGridTracks.extents(
            LazyGridTracks.resolve(tracks, width: room, spacing: trackSpacing),
            width: room, spacing: trackSpacing)
        if next != columns { columns = next }
        let widths = columns
        guard !widths.isEmpty else { return }
        let revision = cells.runs.revision
        _ = cells.updateGridSections(mounted.compactMap { identity, item in
            item.departing ? nil : (identity, item.values.columnSpan == LazyVGridContract.sectionColumnSpan)
        }, perRun: perRun)
        var runExtents: [Int: Double] = [:]
        for (identity, item) in mounted {
            guard !item.departing, let place = cells.position(of: identity) else { continue }
            let (run, track) = cells.runs.location(of: place)
            let trackWidth = track.map { widths[$0] } ?? room
            let margin = item.values.margin
            let proposal: Double? = axis == .vertical
                ? max(0, trackWidth - margin.left - margin.right) : nil
            let cached = measured[identity]
            let size: LayoutSize
            if let cached, cached.proposal == proposal,
               cached.revision == item.view.measurementRevision {
                size = cached.size
            } else {
                size = item.size(offered: proposal)
                measured[identity] = (proposal, size, item.view.measurementRevision)
                if cached?.size != size || cached?.proposal != proposal {
                    cells.measurements += 1
                }
            }
            let extent = axis == .vertical
                ? size.height + margin.top + margin.bottom
                : size.width + margin.left + margin.right
            runExtents[run] = max(runExtents[run] ?? 0, extent)
        }
        for (run, extent) in runExtents { cells.runs.measure(run, extent: extent) }
        if let origin = cells.correctedOrigin(perRun: perRun, grid: true) { anchorTarget = origin }
        let ready = beginArrangementOfRows(width: axis == .vertical ? bounds.width : bounds.height)
        if cells.runs.revision != revision {
            measurements.invalidate()
            geometryChanged = true
        }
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
            guard !item.departing, let place = cells.position(of: identity),
                  let size = measured[identity]?.size else { continue }
            let (run, track) = cells.runs.location(of: place)
            let trackWidth = track.map { widths[$0] } ?? room
            let trackOrigin = track.map { trackOrigins[$0] } ?? padding.left
            let margin = item.values.margin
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
            let targetPlace = direction.places(frame, in: bounds)
            guard ready else {
                item.view.layout(item.view.placed ?? targetPlace)
                continue
            }
            var placed = item
            let inserted = cells.inserting.contains(identity)
            if !inserted { placed.fadeIn = nil }
            var arrivedFrom: Rect?
            if cells.animatesChanges, !inserted,
               let delta = cells.previousDisplacementDelta(for: identity, perRun: perRun, grid: true) {
                var origin = frame
                if axis == .vertical { origin.y += delta }
                else { origin.x += delta }
                arrivedFrom = direction.places(origin, in: bounds)
            }
            self.place(placed, at: targetPlace, arrivedFrom: arrivedFrom)
        }
        if ready { cells.consumeAnimationChange() }
    }

    override func tellWindow(_ span: Range<Double>) {
        let target = readerTarget.flatMap { identity -> Range<Double>? in
            guard let place = cells.position(of: identity) else { return nil }
            let count = runCount
            let run = cells.runs.location(of: place).run
            let start = cells.runs.offset(of: run, count: count)
            return start..<(start + max(1, cells.runs.extent(of: run)))
        }
        let room = max(0, span.upperBound - span.lowerBound)
        let margin = room * 0.5
        let realize = target ?? (span.isEmpty ? nil : (span.lowerBound - margin)..<(span.upperBound + margin))
        let observed = max(20, cells.measuredRunExtent(perRun: perRun, grid: true, forward: true))
        let unknownRuns = room > 0 ? max(2, Int((room / observed).rounded(.up)) + 1) : 1
        cells.show(span, perRun: perRun, grid: true, realize: realize,
                   keeping: travellingIdentities, prefetch: false, unknownRuns: unknownRuns)
    }
}

private extension Axis {
    /// Whether a scroller of this axis can clip a lazy run of `axis`.
    func takes(_ axis: StackArithmetic.Axis) -> Bool {
        switch (self, axis) {
        case (.both, _), (.vertical, .vertical), (.horizontal, .horizontal): true
        default: false
        }
    }
}
