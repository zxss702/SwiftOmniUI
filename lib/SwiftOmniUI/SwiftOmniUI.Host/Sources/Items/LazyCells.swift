//
//  LazyCells.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/6.
//

@_spi(Host) import SwiftOmniUICore

/// What a host's lazy container holds of one lazy layout, and what it tells
/// the tree - alike on every host: the children's identities in order, the
/// ones standing in view, the mounted subtree each builds, and the run's
/// arithmetic.
///
/// Where a collection (`ItemsCells`) is asked for entries by the cells its
/// toolkit reuses, a lazy container asks itself: it measures the room on
/// screen, names the children in it by `tell`, and the tree mounts those -
/// and only those - under it.
/// Design: docs/design/host/items.md#the-view-moving
@_spi(Host) @MainActor public final class LazyCells {
    /// Whether a lazy window's realization is waiting for its render: moving a window's cells moves no window's
    /// bounds. The host that presents the render clears it.
    public nonisolated(unsafe) static var realizing = false

    /// The lazy element, while it stands in the tree.
    public private(set) weak var element: MountedElement?

    private var reportedLeadingItems: [String]?
    private var reportedVisibleItems: [String]?
    private weak var runtime: HostRuntime?

    /// Compatibility for hosts that need a flat table. Lazy layouts use the
    /// persistent order below, so a local source edit does not copy every ID.
    public var identities: [String] { source?.identities ?? directIdentities }

    private var directIdentities: [String] = []
    /// Every child's identity in display order, sharing unchanged source leaves.
    public private(set) var orderedIdentities = HostLazyIdentitySequence()

    private var contentRevision = -1
    private var itemsRevision = -1
    private var positions: [String: Int] = [:]
    private var source: HostLazySource?
    /// Measurement can expand the edited window several times before placement.
    /// Stop classifying insertions when the viewport leaves it or placement commits.
    private var insertionPredecessor: HostLazySource?
    private var changePredecessor: (source: HostLazySource, extents: LazyExtents, runs: LazyRunExtents, perRun: Int)?
    private var prefetchPlan: (demand: Range<Double>, target: Range<Double>, perRun: Int, grid: Bool)?
    /// Opt in to a physical window on both sides of demand, prioritizing this direction.
    public var physicalPrefetchDirection: FloatingPointSign?
    private var prefetchInvalidated = false
    private var lastPerRun = 1
    private var gridSections: Set<String> = []
    /// Native hosts can hold optional work until the requested rows have been
    /// measured. The callback must not keep the native layout alive.
    public var prefetchReady: (() -> Bool)?
    /// Distance entering the viewport over one observed scroll interval. Hosts
    /// can request that many rows together instead of imposing one row/frame.
    public var prefetchStepDistance = 0.0
    /// Starts a host's measurement of the time until newly requested rows are ready.
    /// Capture the native owner weakly; its native preparation completes the sample.
    public var onRowsRequested: (() -> Void)?
    /// Echoed by this lazy element's own render, independently of unrelated
    /// work still waiting elsewhere in the scene.
    private var requestedGeneration: Int?

    /// Content changes waiting for arrangement. Measurement and viewport realization must
    /// not consume this; the host clears it after beginning the changed arrangement.
    public var animatesChanges = false
    /// New source identities awaiting their first placement; recycled neighbours never enter here.
    public var inserting: Set<String> = []
    /// The source positions mounted, including the fixed neighbour window.
    public private(set) var built: Range<Int> = 0..<0
    /// Existing rows retained while their presentation is still moving.
    public private(set) var retained: Set<String> = []

    /// The last viewport and geometry asked for. Identical layout notices do
    /// not perform another range lookup or send another render.
    public var window: (span: Range<Double>, revision: Int, perRun: Int, realize: Range<Double>)?
    public private(set) var windowIncludesNeighbours = true

    /// An incremental host stopped at an unmeasured run. Measure it before
    /// expanding the same window; an unchanged 44-point estimate still resumes.
    public private(set) var needsMeasurement = false

    /// A repeated native viewport must still resume invalidated optional work.
    public var needsWindowUpdate: Bool { needsMeasurement || prefetchInvalidated }

    /// Requested rows have finished their render. During a patch or a held
    /// transaction, a missing native row can still be waiting for that render.
    public var requestedItemsAreCurrent: Bool {
        guard let runtime, let element, element.handler(.realizedChanged) != nil else { return false }
        if orderedIdentities.isEmpty, requestedGeneration == nil { return true }
        guard let requestedGeneration else { return false }
        return !runtime.intake.isApplying && element.lazyRequestGeneration == requestedGeneration
    }

    /// Diagnostic counts for the work a lazy window actually performs.
    public private(set) var requests = 0
    /// Viewport range lookups performed.
    public var searches = 0
    /// Native child measurements performed.
    public var measurements = 0

    /// Viewport-origin correction not yet compensated by the mounted presentation frames.
    public var anchorShift = 0.0

    private var anchor: (identity: String, place: Int, inset: Double, origin: Double, viewport: Double, trailing: Bool)?

    /// The run's arithmetic: measured extents by identity, the rest at 44.
    public var extents = LazyExtents()

    /// A grid's arithmetic: one extent a row, measured of the tallest cell
    /// it holds; forgotten where the column count changes the runs.
    public var runs = LazyRunExtents()

    /// The cells of `element`, telling `runtime`.
    public init(_ element: MountedElement, in runtime: HostRuntime) {
        self.element = element
        self.runtime = runtime
    }

    /// Takes a fresh content source. Insertions, removals and moves preserve the
    /// measured sizes of surviving identities; a row's own view revision
    /// determines whether its content needs a new measurement.
    @discardableResult
    public func takeItems() -> Bool {
        guard let element else { return false }
        let revision = element.lazyContentRevision
        let sourceRevision = element.lazyItemsRevision
        guard sourceRevision != itemsRevision || revision != contentRevision else { return false }
        contentRevision = revision
        // Identities arriving or leaving change what the window mounts and
        // which measurements survive. A content revision bump alone changes
        // neither; the patched children re-measure on their next layout pass.
        if sourceRevision != itemsRevision {
            cancelPrefetch()
            requestedGeneration = nil
            let wasKnown = itemsRevision >= 0
            itemsRevision = sourceRevision
            if let next = element.lazyRows {
                let follows = source.map { next.predecessor == ObjectIdentifier($0) } ?? false
                if wasKnown {
                    if follows {
                        switch next.edit {
                        case .replace(let before, let after):
                            if !before.isEmpty || !after.isEmpty { animatesChanges = true }
                        case .move(let range, _):
                            if !range.isEmpty { animatesChanges = true }
                        }
                    } else { animatesChanges = true }
                }
                if changePredecessor == nil, wasKnown, let source {
                    changePredecessor = (source, extents, runs, lastPerRun)
                }
                insertionPredecessor = wasKnown ? (insertionPredecessor ?? source) : nil
                inserting = inserting.filter { next.position(of: $0) != nil }
                if wasKnown, follows, let previous = source,
                   case .replace(_, let after) = next.edit, after.count <= 128 {
                    for index in after {
                        let identity = next.sequence[index]
                        if previous.position(of: identity) == nil {
                            inserting.insert(identity)
                        }
                    }
                }
                extents.adopt(next)
                source = next
                positions = [:]
                directIdentities = []
                orderedIdentities = next.sequence
                gridSections = gridSections.filter { next.position(of: $0) != nil }
                runs.adopt(next, perRun: lastPerRun, sections: gridSectionPositions())
                built = 0..<0
                window = nil
                needsMeasurement = false
            } else {
                changePredecessor = nil
                insertionPredecessor = nil
                // Direct host SPI users can still provide the .items property.
                let now = element.value(.items)?.strings ?? []
                if now != directIdentities || source != nil {
                    if wasKnown { animatesChanges = true }
                    let next = Dictionary(now.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                    if wasKnown { inserting.formUnion(next.keys.filter { position(of: $0) == nil }) }
                    inserting = inserting.filter { next[$0] != nil }
                    extents.keep(identities: Set(next.keys))
                    positions = next
                    extents.adopt(positions: positions)
                    directIdentities = now
                    orderedIdentities = HostLazyIdentitySequence(now)
                    source = nil
                    built = 0..<0
                    window = nil
                    needsMeasurement = false
                    runs.resetSource()
                    gridSections = gridSections.filter { next[$0] != nil }
                    runs.setSections(gridSectionPositions(), items: next.count, perRun: lastPerRun)
                }
            }
        }
        if orderedIdentities.isEmpty {
            anchor = nil
            anchorShift = 0
            retained = []
        }
        return true
    }

    /// The place `identity` shows at; nil where it is none of them.
    public func position(of identity: String) -> Int? {
        source?.position(of: identity) ?? positions[identity]
    }

    /// Learn section rows when their views are realized. Keep the breaks when a
    /// section leaves the viewport so previously measured rows keep their place.
    public func updateGridSections(_ realized: [(identity: String, isSection: Bool)], perRun: Int) -> Bool {
        lastPerRun = perRun
        var changed = false
        for (identity, isSection) in realized {
            if isSection {
                guard position(of: identity) != nil else { continue }
                if gridSections.insert(identity).inserted { changed = true }
            } else if gridSections.remove(identity) != nil {
                changed = true
            }
        }
        if changed {
            runs.setSections(gridSectionPositions(), items: orderedIdentities.count, perRun: perRun)
        } else {
            runs.group(perRun: perRun, items: orderedIdentities.count)
        }
        return changed
    }

    private func gridSectionPositions() -> [Int] {
        gridSections.compactMap { position(of: $0) }.sorted()
    }

    /// The mounted subtree of `identity`, where there is one.
    public func item(_ identity: String) -> MountedElement? {
        element?.children.first {
            if let source = $0.lazyIdentity { return source == identity }
            return $0.id == .manual(identity)
        }
    }

    /// The mounted children, each with the place its identity stands at, in
    /// the order they show.
    public var mounted: [(place: Int, item: MountedElement)] {
        guard let element else { return [] }
        return element.children.compactMap { child in
            guard case .manual(let identity) = child.id,
                  let place = position(of: child.lazyIdentity ?? identity) else { return nil }
            return (place, child)
        }
        .sorted { $0.0 < $1.0 }
    }

    /// Where `place`'s child begins on the run, counting the padding head.
    public func offset(of place: Int) -> Double {
        extents.offset(of: place, in: orderedIdentities)
    }

    /// The places standing in `span` - `from` to `to` on the run - widened by
    /// `overscan` at both ends.
    public func places(in span: Range<Double>, overscan: Double) -> Range<Int> {
        extents.places(in: span, overscan: overscan, in: orderedIdentities)
    }

    /// The whole run's length, both paddings in.
    public var total: Double {
        extents.total(in: orderedIdentities)
    }

    /// Reads a viewport only when it or the content geometry changed. Shared
    /// by every host's stack and grid, including empty and clipped windows.
    /// `span` describes the actual anchor. `demand` can prepare a program jump;
    /// with `prefetch`, the rest of `realize` is optional work for later frames.
    public func show(_ span: Range<Double>, perRun: Int = 1, grid: Bool = false, realize: Range<Double>? = nil,
                     measureBeforeExpanding: Bool = false, keeping: Set<String> = [],
                     prefetch: Bool = false, demand: Range<Double>? = nil, unknownRuns: Int = 1,
                     retaining: Range<Double>? = nil, includesNeighbours: Bool = true,
                     measureFromEnd: Bool = false, visibleSpan: Range<Double>? = nil) {
        var identities = orderedIdentities
        let perRun = max(1, perRun)
        let prefetch = prefetch && includesNeighbours
        lastPerRun = perRun
        let realize = realize ?? span
        let reportSpan = visibleSpan ?? span
        if !grid, let element, let runtime {
            if element.handler(LazyVStackContract.leadingItemChanged.token) != nil {
                let place = extents.leadingPlace(at: reportSpan.lowerBound, in: identities)
                let identity = place.map { identities[$0] }
                let publicID = identity.map { source?.scrollID(forIdentity: $0) ?? $0 }
                let items = publicID.map { [$0] } ?? []
                if reportedLeadingItems != items {
                    reportedLeadingItems = items
                    element.send(LazyVStackContract.leadingItemChanged.token, [.strings(items)], in: runtime)
                    identities = orderedIdentities
                }
            }
            if element.handler(LazyVStackContract.visibleItemsChanged.token) != nil {
                let visiblePlaces = extents.places(in: reportSpan, overscan: 0, in: identities)
                var items: [String] = []
                items.reserveCapacity(visiblePlaces.count)
                for place in visiblePlaces {
                    let identity = identities[place]
                    items.append(source?.scrollID(forIdentity: identity) ?? identity)
                }
                if reportedVisibleItems != items {
                    reportedVisibleItems = items
                    element.send(LazyVStackContract.visibleItemsChanged.token, [.strings(items)], in: runtime)
                    identities = orderedIdentities
                }
            }
        }
        if grid { runs.group(perRun: perRun, items: identities.count) }
        let revision = grid ? runs.revision : extents.revision
        let keeping = keeping.filter { position(of: $0) != nil }
        guard window?.span != span || window?.revision != revision || window?.perRun != perRun
            || window?.realize != realize || needsMeasurement || retained != keeping
            || windowIncludesNeighbours != includesNeighbours
            || prefetch && prefetchInvalidated else { return }
        let moved = window?.revision == revision && window?.span != span
        prefetchInvalidated = false
        window = (span, revision, perRun, realize)
        windowIncludesNeighbours = includesNeighbours
        searches += 1
        let runCount = grid ? runs.count(items: identities.count, perRun: perRun) : identities.count
        let wanted = grid
            ? runs.places(in: realize, overscan: 0, count: runCount)
            : extents.places(in: realize, overscan: 0, in: identities)
        let shown = realize == span ? wanted : grid
            ? runs.places(in: span, overscan: 0, count: runCount)
            : extents.places(in: span, overscan: 0, in: identities)
        if !shown.isEmpty, anchor == nil || moved {
            if span.lowerBound > 0 {
                let place = grid ? runs.start(of: shown.lowerBound, items: identities.count) : shown.lowerBound
                let origin = grid
                    ? runs.offset(of: shown.lowerBound, count: runCount)
                    : extents.offset(of: place, in: identities)
                let total = grid
                    ? runs.total(count: runCount)
                    : extents.total(in: identities)
                anchor = (identities[place], place, span.lowerBound - origin, span.lowerBound,
                          span.upperBound - span.lowerBound, span.lowerBound > 0 && abs(span.upperBound - total) < 1)
            } else {
                anchor = nil
            }
        }
        guard let element else { return }
        let windowRuns = includesNeighbours
            ? max(0, wanted.lowerBound - 1)..<(wanted.upperBound + 1) : wanted
        let demandItems = grid ? runs.items(in: windowRuns, count: identities.count)
            : windowRuns.clamped(to: 0..<identities.count)
        var lower = demandItems.lowerBound
        var upper = demandItems.upperBound
        if measureBeforeExpanding, includesNeighbours, unknownRuns > 1 {
            if !measureFromEnd, lower < built.upperBound, built.lowerBound <= lower {
                // The host has measured dense rows in this same visible window.
                // Keep the unseen rows' geometry at 44, but do not force a series
                // of tiny renders solely because that estimate overstates them.
                upper = max(upper, movedBoundary(built.upperBound, by: unknownRuns, grid: grid))
            } else if measureFromEnd, upper > built.lowerBound, built.upperBound >= upper {
                lower = min(lower, movedBoundary(built.lowerBound, by: -unknownRuns, grid: grid))
            }
        }
        let requested = lower..<upper
        needsMeasurement = false
        if measureBeforeExpanding, !wanted.isEmpty {
            // The estimate describes scroll room, not permission to build an
            // entire set of potentially tall cards. Start with one unknown
            // run; a host with measured density can supply a bounded batch.
            // Let native measurement correct the range before continuing.
            var remaining = max(1, unknownRuns)
            let first = grid ? runs.location(of: lower).run : lower
            let last = grid ? runs.location(of: upper - 1).run : upper - 1
            let forward = !measureFromEnd
            for run in stride(from: forward ? first : last, through: forward ? last : first,
                              by: forward ? 1 : -1) {
                let known = grid ? runs.hasMeasurement(for: run)
                    : extents.hasMeasurement(for: identities[run])
                if !known {
                    remaining -= 1
                    if remaining > 0 { continue }
                    if forward {
                        upper = grid ? runs.start(of: run + 1, items: identities.count) : run + 1
                    } else {
                        lower = grid ? runs.start(of: run, items: identities.count) : run
                    }
                    break
                }
            }
            let preserveRange = retaining.map {
                prefetchRequestedRange(demand: demand ?? span, target: $0, perRun: perRun, grid: grid)
            } ?? requested
            // Keep surviving native seats within this window (and its retained
            // resting buffer) attached while learning an inserted row's size.
            // A partial fill or offscreen append must not briefly evict a
            // focused control or resting-buffer row and recreate it on the next pass.
            for child in element.children {
                guard case .manual(let identity) = child.id,
                      let place = position(of: child.lazyIdentity ?? identity),
                      preserveRange.contains(place) else { continue }
                let run = grid ? runs.location(of: place).run : place
                let start = grid ? runs.start(of: run, items: identities.count) : place
                let end = grid ? runs.start(of: run + 1, items: identities.count) : place + 1
                lower = min(lower, max(preserveRange.lowerBound, start))
                upper = max(upper, min(preserveRange.upperBound, end))
            }
            needsMeasurement = lower > requested.lowerBound || upper < requested.upperBound
            if includesNeighbours, let retaining, lower < upper {
                // A moving viewport can reach a batch before native measurement
                // finishes. Fill demand without evicting the rest of that batch
                // and then rebuilding it as prefetch in the following pass.
                let allowed = prefetchRequestedRange(demand: demand ?? span, target: retaining,
                                                     perRun: perRun, grid: grid)
                let start = max(built.lowerBound, allowed.lowerBound)
                let end = min(built.upperBound, allowed.upperBound)
                if start < end, start <= upper, lower <= end {
                    lower = min(lower, start)
                    upper = max(upper, end)
                }
            }
        }
        if prefetch, !measureBeforeExpanding {
            let visible = requestedRange(in: demand ?? span, perRun: perRun, grid: grid)
            let target = !wanted.isEmpty && lower < upper
                ? prefetchRequestedRange(demand: demand ?? span, target: realize,
                                         perRun: perRun, grid: grid) : 0..<0
            var within = visible
            let start = max(built.lowerBound, target.lowerBound)
            let held = start..<max(start, min(built.upperBound, target.upperBound))
            // Keep only contiguous, bounded neighbours, never the intervening
            // document after a jump to a distant viewport.
            if !held.isEmpty, !visible.isEmpty,
               held.lowerBound <= visible.upperBound, visible.lowerBound <= held.upperBound {
                within = min(held.lowerBound, visible.lowerBound)..<max(held.upperBound, visible.upperBound)
            }
            // Keep the bounded neighbours above when demand moves continuously.
            // A disjoint jump already leaves `within` at its visible range.
            if !target.isEmpty, demand == nil || element.handler(.realizedChanged) == nil {
                within = target
            }
            lower = within.lowerBound
            upper = within.upperBound
            if !visible.isEmpty, within != target, element.handler(.realizedChanged) != nil {
                prefetchPlan = (demand ?? span, realize, perRun, grid)
            } else { cancelPrefetch(invalidate: false) }
        } else { cancelPrefetch(invalidate: false) }
        let clampedLower = max(0, min(lower, identities.count))
        let clampedUpper = max(clampedLower, min(upper, identities.count))
        let within = clampedLower < clampedUpper && !wanted.isEmpty ? clampedLower..<clampedUpper : 0..<0
        if !built.isEmpty, !within.isEmpty, !built.overlaps(within) { insertionPredecessor = nil }
        if let previous = insertionPredecessor, !within.isEmpty {
            for identity in identities[within] where previous.position(of: identity) == nil {
                inserting.insert(identity)
            }
        }
        if !needsMeasurement { inserting.formIntersection(identities[within]) }
        // When the incoming batch is already queued and visible rows remain
        // covered, retire the old edge together with that batch. A separate
        // shrink request would diff and patch the same window twice, and would
        // make the ready batch wait for acknowledgement of an eviction alone.
        let onlyRetires = !within.isEmpty && built.lowerBound <= within.lowerBound
            && built.upperBound >= within.upperBound
        if prefetchPlan == nil || !onlyRetires || retained != keeping {
            request(within, keeping: keeping)
        }
        // The visible request is always dispatched before optional neighbours.
        if prefetchPlan != nil {
            runtime?.lazyPrefetch.schedule(owner: self, ready: { [weak self] in
                guard let self, self.requestedItemsAreCurrent else { return false }
                return self.prefetchReady?() ?? true
            }) { [weak self] in self?.prefetchOne() ?? false }
        }
    }

    private func requestedRange(in span: Range<Double>, perRun: Int, grid: Bool) -> Range<Int> {
        let identities = orderedIdentities
        let count = runs.count(items: identities.count, perRun: perRun)
        let places = grid ? runs.places(in: span, overscan: 0, count: count)
            : extents.places(in: span, overscan: 0, in: identities)
        guard !places.isEmpty else { return 0..<0 }
        let neighbours = max(0, places.lowerBound - 1)..<(places.upperBound + 1)
        return grid ? runs.items(in: neighbours, count: identities.count)
            : neighbours.clamped(to: 0..<identities.count)
    }

    /// Convert the physical lead to rows using the density already measured
    /// next to the viewport. Unknown rows still carry the document's 44-DIP
    /// estimate; using that estimate to count incoming rows makes a dense file
    /// list consume its entire lead after only half the requested distance.
    private func prefetchRequestedRange(demand: Range<Double>, target: Range<Double>,
                                        perRun: Int, grid: Bool) -> Range<Int> {
        let estimated = requestedRange(in: target, perRun: perRun, grid: grid)
        if physicalPrefetchDirection != nil { return estimated }
        // A learned extent index already converts the physical prediction to
        // rows. Replacing those measured extents with a median row count can
        // cross an entire tall Markdown table and build several more tables
        // beyond the predicted window. Keep the density fallback only for
        // hosts whose unseen rows still use the fixed provisional estimate.
        if grid ? runs.usesMeasuredEstimate : extents.usesMeasuredEstimate { return estimated }
        let visible = requestedRange(in: demand, perRun: perRun, grid: grid)
        guard !estimated.isEmpty, !visible.isEmpty else { return estimated }
        let extent = nearbyMeasuredRunExtent(perRun: perRun, grid: grid,
                                             forward: target.upperBound > demand.upperBound,
                                             visible: visible)
        if target.upperBound > demand.upperBound {
            let runs = predictedRuns(for: target.upperBound - demand.upperBound,
                                     extent: extent, perRun: perRun)
            return visible.lowerBound..<movedBoundary(visible.upperBound, by: runs, grid: grid)
        }
        if target.lowerBound < demand.lowerBound {
            let runs = predictedRuns(for: demand.lowerBound - target.lowerBound,
                                     extent: extent, perRun: perRun)
            return movedBoundary(visible.lowerBound, by: -runs, grid: grid)..<visible.upperBound
        }
        return estimated
    }

    private func predictedRuns(for distance: Double, extent: Double, perRun: Int) -> Int {
        let items = orderedIdentities.count
        let count = runs.hasSections ? runs.count(items: items, perRun: perRun) : items / perRun
        guard distance.isFinite else { return count }
        return Int(min(Double(count), max(0, (distance / extent).rounded(.up))))
    }

    private func movedBoundary(_ boundary: Int, by distance: Int, grid: Bool) -> Int {
        let count = orderedIdentities.count
        guard distance != 0 else { return boundary }
        guard grid, runs.hasSections else {
            return max(0, min(count, boundary + distance * (grid ? lastPerRun : 1)))
        }
        let run = boundary < count ? runs.location(of: boundary).run : runs.count(items: count, perRun: lastPerRun)
        return runs.start(of: max(0, run + distance), items: count)
    }

    /// The density at the incoming edge, shared by visible fill and optional
    /// look-ahead so both convert physical distance with the same measurements.
    public func measuredRunExtent(perRun: Int, grid: Bool, forward: Bool) -> Double {
        nearbyMeasuredRunExtent(perRun: perRun, grid: grid, forward: forward)
    }

    private func nearbyMeasuredRunExtent(perRun: Int, grid: Bool, forward: Bool,
                                         visible: Range<Int>? = nil) -> Double {
        let range = built.isEmpty ? (visible ?? built) : built
        guard !range.isEmpty else { return 44 }
        let first = grid ? runs.location(of: range.lowerBound).run : range.lowerBound
        let last = (grid ? runs.location(of: range.upperBound - 1).run : range.upperBound - 1) + 1
        let sample = forward ? max(first, last - 16)..<last : first..<min(last, first + 16)
        var values: [Double] = []
        for run in sample {
            let index = grid ? runs.start(of: run, items: orderedIdentities.count) : run
            guard index < orderedIdentities.count else { continue }
            let measured = grid ? runs.hasMeasurement(for: run)
                : extents.hasMeasurement(for: orderedIdentities[index])
            if measured {
                let extent = grid ? runs.extent(of: run)
                                  : extents.extent(of: orderedIdentities[index])
                if extent > 0 {
                    values.append(extent)
                }
            }
        }
        guard !values.isEmpty else { return 44 }
        values.sort()
        return max(1, values[values.count / 2])
    }

    /// Stops optional work when the source or the native presentation disappears.
    public func cancelPrefetch(invalidate: Bool = true) {
        prefetchPlan = nil
        if invalidate { prefetchInvalidated = true }
        runtime?.lazyPrefetch.cancel(owner: self)
    }

    private func prefetchOne() -> Bool {
        guard let plan = prefetchPlan, !built.isEmpty else { return false }
        guard requestedItemsAreCurrent else { return true }
        let target = prefetchRequestedRange(demand: plan.demand, target: plan.target,
                                            perRun: plan.perRun, grid: plan.grid)
        guard !target.isEmpty else { prefetchPlan = nil; return false }
        var lower = max(built.lowerBound, target.lowerBound)
        var upper = min(built.upperBound, target.upperBound)
        guard lower < upper else { prefetchPlan = nil; return false }
        // Keep pace with incoming content, not the entire latency-based target.
        // This is a distance bound, independent of whether geometry is cached.
        let forward: Bool
        if let direction = physicalPrefetchDirection {
            // Finish the preferred edge first, then fill the opposite edge.
            forward = upper < target.upperBound && (direction == .plus || lower == target.lowerBound)
        } else {
            // Warm the trailing (forward) resting buffer first, then the leading edge.
            forward = upper < target.upperBound
        }
        let distance = max(0, prefetchStepDistance)
        let extent = nearbyMeasuredRunExtent(perRun: plan.perRun, grid: plan.grid, forward: forward)
        let batch = max(1, predictedRuns(for: distance, extent: extent, perRun: plan.perRun))
        if forward {
            upper = min(target.upperBound, movedBoundary(upper, by: batch, grid: plan.grid))
        } else if lower > target.lowerBound {
            lower = max(target.lowerBound, movedBoundary(lower, by: -batch, grid: plan.grid))
        } else {
            upper = min(target.upperBound, movedBoundary(upper, by: batch, grid: plan.grid))
        }
        let within = lower..<upper
        request(within, keeping: retained)
        let more = within != target
        if !more { prefetchPlan = nil }
        return more
    }

    private func request(_ within: Range<Int>, keeping: Set<String>) {
        let identities = orderedIdentities
        guard let element, let runtime, within != built || retained != keeping else { return }
        if !inserting.isDisjoint(with: identities[within]) { animatesChanges = true }
        // Retain actual moving rows, not all unbuilt rows between their old
        // and new positions. This keeps the window lazy during a large insertion.
        let extra = keeping.compactMap { position(of: $0) }.filter { !within.contains($0) }
        if within == built {
            let previousExtra = retained.compactMap { position(of: $0) }.filter { !built.contains($0) }
            if previousExtra.sorted() == extra.sorted() {
                retained = keeping
                return
            }
        }
        let addsRows = !within.isEmpty
            && (within.lowerBound < built.lowerBound || within.upperBound > built.upperBound)
        built = within
        retained = keeping
        requests += 1
        if addsRows { onRowsRequested?() }
        Self.realizing = true
        let requested = (Array(within) + extra).sorted().map { identities[$0] }
        let generation = nextRequestGeneration(for: element)
        element.send(.realizedChanged, [.strings(requested), .number(Double(generation))], in: runtime)
    }

    private func nextRequestGeneration(for element: MountedElement) -> Int {
        let previous = max(requestedGeneration ?? 0, element.lazyRequestGeneration)
        // The transport carries this lane as Double, so keep every generation exact.
        let generation = previous >= 9_007_199_254_740_991 ? 1 : previous + 1
        requestedGeneration = generation
        return generation
    }

    /// The corrected viewport origin after measurements or data move its anchor.
    /// A viewport at the end stays at the end. Hosts apply this absolute origin
    /// because their native scroller may already have clamped a shrinking document.
    public func correctedOrigin(perRun: Int = 1, grid: Bool = false,
                                scrollRange: ClosedRange<Double>? = nil, atTrailingEdge: Bool? = nil) -> Double? {
        let identities = orderedIdentities
        guard let held = anchor, !identities.isEmpty else { return nil }
        let place = position(of: held.identity) ?? min(held.place, identities.count - 1)
        let count = runs.count(items: identities.count, perRun: perRun)
        let start = grid
            ? runs.offset(of: runs.location(of: place).run, count: count)
            : extents.offset(of: place, in: identities)
        let total = grid
            ? runs.total(count: count)
            : extents.total(in: identities)
        // Deleting the anchor or shortening the document can put the requested
        // origin beyond the native scroll reach. Compensate only the offset
        // the scroller can actually apply, not an unreachable presentation shift.
        let range = scrollRange ?? 0...max(0, total - held.viewport)
        let origin = (atTrailingEdge ?? held.trailing) ? range.upperBound
            : min(range.upperBound, max(range.lowerBound, start + held.inset))
        anchorShift += origin - held.origin
        anchor = (identities[place], place, held.inset, origin, held.viewport, held.trailing)
        return abs(origin - held.origin) > 0.0001 ? origin : nil
    }

    /// Without a scroller there is no viewport to narrow by.
    public func tellAll() {
        cancelPrefetch()
        let identities = orderedIdentities
        guard let element, let runtime, built != 0..<identities.count else { return }
        if let previous = insertionPredecessor {
            for identity in identities where previous.position(of: identity) == nil {
                inserting.insert(identity)
            }
            insertionPredecessor = nil
        }
        if !inserting.isEmpty { animatesChanges = true }
        built = 0..<identities.count
        retained = []
        needsMeasurement = false
        // The window is re-asked, not kept: a run that told the tree to build every row
        // because no scroller clipped it - a first mount, a re-parenting - narrows back to
        // the window its scroller names the moment one does. A kept window standing for the
        // same span would leave every row of the source built for good, and every later
        // patch, hover and row measure costing what the whole source costs.
        window = nil
        requests += 1
        onRowsRequested?()
        let generation = nextRequestGeneration(for: element)
        element.send(.realizedChanged, [.strings(Array(identities)), .number(Double(generation))], in: runtime)
    }

    /// Run-axis delta between a surviving row's pre-change offset and its current
    /// offset (compensated for `anchorShift`) so newly materialized suffix rows
    /// travel alongside already-mounted siblings.
    public func previousDisplacementDelta(for identity: String, perRun: Int = 1, grid: Bool = false) -> Double? {
        guard var previous = changePredecessor,
              let newPlace = position(of: identity),
              let oldPlace = previous.source.position(of: identity) else { return nil }
        let oldOrigin: Double
        let newOrigin: Double
        if grid {
            let oldPerRun = max(1, previous.perRun)
            let newPerRun = max(1, perRun)
            let oldCount = previous.runs.count(items: previous.source.sequence.count, perRun: oldPerRun)
            let newCount = runs.count(items: orderedIdentities.count, perRun: newPerRun)
            oldOrigin = previous.runs.offset(of: previous.runs.location(of: oldPlace).run, count: oldCount)
            newOrigin = runs.offset(of: runs.location(of: newPlace).run, count: newCount)
        } else {
            oldOrigin = previous.extents.offset(of: oldPlace, in: previous.source.sequence)
            newOrigin = extents.offset(of: newPlace, in: orderedIdentities)
        }
        changePredecessor = previous
        let delta = oldOrigin - newOrigin + anchorShift
        return abs(delta) > 0.5 ? delta : nil
    }

    /// Commits a ready arrangement's change bookkeeping so unmeasured intermediate passes
    /// do not drop transitions or displacement history prematurely.
    public func consumeAnimationChange() {
        animatesChanges = false
        anchorShift = 0
        inserting.removeAll(keepingCapacity: true)
        insertionPredecessor = nil
        changePredecessor = nil
    }

}

/// Measured child extents; each place not yet measured stands at 44.
/// The host invalidates measurements when the source or its cross-axis size changes.
@_spi(Host) public struct LazyExtents: Sendable {
    /// The spacing between adjacent children or runs.
    public var spacing: Double? = nil {
        didSet { if spacing != oldValue { revision += 1 } }
    }
    /// Space before the first and after the last child or run.
    public var padding: (head: Double, tail: Double) = (0, 0) {
        didSet { if padding != oldValue { revision += 1 } }
    }
    /// Hosts can learn document length from actual measurements without
    /// constructing unseen children. The sequence keeps measured sums/counts,
    /// so updating this estimate never scans the source or mounted views.
    public var usesMeasuredEstimate = false {
        didSet { if usesMeasuredEstimate != oldValue { revision += 1 } }
    }
    /// Advisory extent for unmeasured items (defaults to 44 DIP).
    public var defaultEstimate: Double = 44 {
        didSet { if defaultEstimate != oldValue { revision += 1 } }
    }
    public var estimate: Double {
        usesMeasuredEstimate ? max(1, sums.measuredAverage ?? defaultEstimate) : max(1, defaultEstimate)
    }
    /// O(1) mean of all measured extents so far, or nil before any row is measured.
    public var measuredAverage: Double? { sums.measuredAverage }
    /// Geometry version used to reuse viewport searches.
    public private(set) var revision = 0
    private var measured: [String: Double] = [:]
    private var index: [String: Int] = [:]
    private var sums = LazyExtentTree()
    private var source: HostLazySource?

    // Internal structural checks used by regression tests, without runtime logging.
    var storageNodes: Int { sums.storageNodes }

    /// Starts with a provisional extent until the first window is measured.
    public init() {}

    /// A complete child measurement. Zero is a valid size.
    public mutating func measure(_ identity: String, extent: Double) {
        guard extent.isFinite, extent >= 0, measured[identity] != extent else { return }
        let before = measured[identity]
        let previous = before ?? estimate
        measured[identity] = extent
        if let place = source?.position(of: identity) ?? index[identity] { sums.measure(place, extent: extent) }
        if extent != previous { revision += 1 }
    }

    /// Reordering invalidates positions even when every identity survives; `adopt` follows.
    public mutating func keep(identities: Set<String>) {
        measured = measured.filter { identities.contains($0.key) }
        index = [:]
        source = nil
        sums = LazyExtentTree()
        revision += 1
    }

    /// Takes the places the identities stand at, summing what is measured over them.
    public mutating func adopt(positions: [String: Int]) {
        source = nil
        index = positions
        var ordered = Array(repeating: Optional<Double>.none, count: positions.count)
        for (identity, extent) in measured {
            if let place = positions[identity] { ordered[place] = extent }
        }
        sums = LazyExtentTree(ordered) { $0 }
    }

    /// Applies the source's local edit without re-summing surviving measurements.
    /// A skipped snapshot or a raw SPI source has no applicable edit: rebuild once.
    public mutating func adopt(_ next: HostLazySource) {
        guard source !== next else { return }
        if let source, next.predecessor == ObjectIdentifier(source) {
            switch next.edit {
            case .replace(let before, let after):
                let allNew = next.sequence[after].allSatisfy {
                    source.position(of: $0) == nil && measured[$0] == nil
                }
                let replacement = allNew ? LazyExtentTree(count: after.count)
                    : LazyExtentTree(next.sequence[after], measurement: { measured[$0] })
                sums.replace(before, with: replacement)
            case .move(let range, let destination):
                sums.move(range, to: destination)
            }
            for identity in next.removed { measured[identity] = nil }
        } else {
            measured = measured.filter { next.position(of: $0.key) != nil }
            sums = measured.isEmpty ? LazyExtentTree(count: next.sequence.count)
                : LazyExtentTree(next.sequence, measurement: { measured[$0] })
        }
        source = next
        index = [:]
        revision += 1
    }

    /// Forget sizes that were measured under a different layout proposal.
    public mutating func reset() {
        measured = [:]
        sums = LazyExtentTree(count: source?.sequence.count ?? index.count)
        revision += 1
    }

    /// The measured child extent, or the current estimate.
    public func extent(of identity: String) -> Double {
        measured[identity] ?? estimate
    }

    /// Whether this child's estimate has been replaced by a native measurement.
    public func hasMeasurement(for identity: String) -> Bool { measured[identity] != nil }

    private var gap: Double { spacing ?? StackArithmetic.automaticSpacing }

    private mutating func sync<Identities: RandomAccessCollection>(_ identities: Identities)
        where Identities.Element == String, Identities.Index == Int {
        if let source, source.sequence.count == identities.count { return }
        guard index.count != identities.count else { return }
        adopt(positions: Dictionary(identities.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Where `place` begins: the extents before it, measured or estimated, and a gap after each. O(log n).
    public mutating func offset<Identities: RandomAccessCollection>(of place: Int, in identities: Identities) -> Double
        where Identities.Element == String, Identities.Index == Int {
        sync(identities)
        let count = identities.count, place = max(0, min(place, count))
        let known = sums.before(place)
        let gaps = count == 0 ? 0 : (place == count ? count - 1 : place)
        return padding.head + known.extent + estimate * Double(place - known.count) + Double(gaps) * gap
    }

    /// Estimated length of the entire data source, including both paddings.
    public mutating func total<Identities: RandomAccessCollection>(in identities: Identities) -> Double
        where Identities.Element == String, Identities.Index == Int {
        guard identities.count > 0 else { return padding.head + padding.tail }
        return offset(of: identities.count, in: identities) + padding.tail
    }

    /// The item owning the leading edge, including its following gap and tail padding.
    public mutating func leadingPlace<Identities: RandomAccessCollection>(
        at origin: Double, in identities: Identities
    ) -> Int? where Identities.Element == String, Identities.Index == Int {
        guard !identities.isEmpty else { return nil }
        // Absorb sub-pixel DPI snapping when a programmatic scroll lands at an item's exact top.
        let probe = origin + 0.5
        var lower = 0, upper = identities.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if offset(of: middle, in: identities) <= probe { lower = middle + 1 }
            else { upper = middle }
        }
        return max(0, lower - 1)
    }

    /// Only actual intersections count as visible; spacing is not a child. O(log² n).
    public mutating func places<Identities: RandomAccessCollection>(
        in span: Range<Double>, overscan: Double, in identities: Identities
    ) -> Range<Int> where Identities.Element == String, Identities.Index == Int {
        guard identities.count > 0, !span.isEmpty else { return 0..<0 }
        let lo = span.lowerBound - overscan, hi = span.upperBound + overscan
        var lower = 0, upper = identities.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            let end = offset(of: middle + 1, in: identities) - (middle + 1 < identities.count ? gap : 0)
            if end <= lo { lower = middle + 1 }
            else { upper = middle }
        }
        let first = lower
        upper = identities.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if offset(of: middle, in: identities) < hi { lower = middle + 1 }
            else { upper = middle }
        }
        return first < lower ? first..<lower : 0..<0
    }
}

/// Measured row or column extents; each run not yet measured stands at 44.
/// The host invalidates measurements when the source or its cross-axis size changes.
@_spi(Host) public struct LazyRunExtents: Sendable {
    /// The spacing between adjacent children or runs.
    public var spacing: Double = 0 {
        didSet { if spacing != oldValue { revision += 1 } }
    }
    /// Space before the first and after the last child or run.
    public var padding: (head: Double, tail: Double) = (0, 0) {
        didSet { if padding != oldValue { revision += 1 } }
    }
    public var usesMeasuredEstimate = false {
        didSet { if usesMeasuredEstimate != oldValue { revision += 1 } }
    }
    /// Estimate rows/columns, not individual cells of a grid run.
    public var estimate: Double {
        usesMeasuredEstimate ? max(1, sums.measuredAverage ?? 44) : 44
    }
    /// Geometry version used to reuse viewport searches.
    public private(set) var revision = 0
    private var sums = LazyExtentTree()
    private var source: HostLazySource?
    private var sourcePerRun = 1
    private var sections: [Int] = []
    private var packing = LazyGridRunMap(perRun: 1, sections: [])
    var hasSections: Bool { !sections.isEmpty }

    /// Starts with a provisional extent until the first window is measured.
    public init() {}

    /// A complete run, measured as the largest of its current cells. Zero is a valid size.
    public mutating func measure(_ run: Int, extent: Double) {
        guard run >= 0, extent.isFinite, extent >= 0, sums.extent(at: run) != extent else { return }
        let previous = sums.extent(at: run) ?? estimate
        if run >= sums.count {
            sums.replace(sums.count..<sums.count, with: LazyExtentTree(count: run + 1 - sums.count))
        }
        sums.measure(run, extent: extent)
        if extent != previous { revision += 1 }
    }

    /// Forget sizes that were measured under a different layout proposal.
    public mutating func reset() {
        sums = LazyExtentTree(count: sums.count)
        revision += 1
    }

    mutating func resetSource() {
        source = nil
        reset()
    }

    /// The measured run extent, or the current estimate.
    public func extent(of run: Int) -> Double { sums.extent(at: run) ?? estimate }

    /// Whether this complete grid run has been measured.
    public func hasMeasurement(for run: Int) -> Bool { sums.extent(at: run) != nil }

    /// O(1) mean of all measured run extents so far, or nil before any run is measured.
    public var measuredAverage: Double? { sums.measuredAverage }

    mutating func group(perRun: Int, items: Int) {
        guard perRun != sourcePerRun else { return }
        setSections(sections, items: items, perRun: perRun)
    }

    mutating func setSections(_ sections: [Int], items: Int, perRun: Int) {
        guard perRun != sourcePerRun || sections != self.sections else { return }
        let next = LazyGridRunMap(perRun: perRun, sections: sections)
        let first: Int
        if perRun == sourcePerRun {
            let common = zip(self.sections, sections).prefix { $0.0 == $0.1 }.count
            let before = common < self.sections.count ? self.sections[common] : items
            let after = common < sections.count ? sections[common] : items
            let item = min(before, after)
            first = min(sums.count, packing.location(of: item).run, next.location(of: item).run)
        } else {
            first = 0
        }
        let count = next.count(items: items)
        let kept = min(first, count)
        sums.replace(kept..<sums.count, with: LazyExtentTree(count: count - kept))
        self.sections = sections
        packing = next
        sourcePerRun = perRun
        revision += 1
    }

    /// Convert between content indices and runs without expanding the row source.
    public func count(items: Int, perRun: Int) -> Int {
        if perRun == sourcePerRun { return packing.count(items: items) }
        return LazyGridRunMap(perRun: perRun, sections: sections).count(items: items)
    }

    /// A nil track means the section occupies this entire run.
    public func location(of item: Int) -> (run: Int, track: Int?) { packing.location(of: item) }

    public func start(of run: Int, items: Int) -> Int { min(items, packing.start(of: run)) }

    public func items(in runs: Range<Int>, count: Int) -> Range<Int> {
        start(of: runs.lowerBound, items: count)..<start(of: runs.upperBound, items: count)
    }

    /// Aligned edits preserve unaffected grid runs. An edit changing how cells
    /// group invalidates only the suffix starting at its first affected run.
    public mutating func adopt(_ next: HostLazySource, perRun: Int, sections: [Int] = []) {
        let perRun = max(1, perRun)
        let nextPacking = LazyGridRunMap(perRun: perRun, sections: sections)
        let count = nextPacking.count(items: next.sequence.count)
        if let source, next.predecessor == ObjectIdentifier(source), sourcePerRun == perRun {
            if !self.sections.isEmpty || !sections.isEmpty {
                // The edit can move section breaks. Keep measurements for
                // complete runs before the first affected item.
                let item: Int
                switch next.edit {
                case .replace(let before, _): item = before.lowerBound
                case .move(let range, let destination): item = min(range.lowerBound, destination)
                }
                let first = min(sums.count, count, packing.location(of: item).run, nextPacking.location(of: item).run)
                sums.replace(first..<sums.count, with: LazyExtentTree(count: count - first))
            } else {
                switch next.edit {
                case .replace(let before, let after):
                    let first = before.lowerBound / perRun
                    if (after.count - before.count).isMultiple(of: perRun) {
                        let end = min(sums.count, (before.upperBound + perRun - 1) / perRun)
                        let newEnd = min(count, (after.upperBound + perRun - 1) / perRun)
                        sums.replace(first..<end, with: LazyExtentTree(count: newEnd - first))
                    } else {
                        sums.replace(first..<sums.count, with: LazyExtentTree(count: count - first))
                    }
                case .move(let range, let destination):
                    if range.lowerBound.isMultiple(of: perRun), range.upperBound.isMultiple(of: perRun),
                       destination.isMultiple(of: perRun) {
                        sums.move((range.lowerBound / perRun)..<(range.upperBound / perRun), to: destination / perRun)
                    } else {
                        let first = min(range.lowerBound, destination) / perRun
                        sums.replace(first..<sums.count, with: LazyExtentTree(count: count - first))
                    }
                }
            }
        } else { sums = LazyExtentTree(count: count) }
        source = next
        sourcePerRun = perRun
        self.sections = sections
        packing = nextPacking
        revision += 1
    }

    /// Where run `place` begins: the extents before it and a gap after each. O(log n).
    public mutating func offset(of place: Int, count: Int) -> Double {
        // Speculative track counts must not truncate committed measurements.
        // Places beyond the stored sequence are already covered by the estimate.
        let place = max(0, min(place, count))
        let known = sums.before(place)
        return padding.head + known.extent + estimate * Double(place - known.count) + Double(place) * spacing
    }

    /// Estimated length of the entire data source, including both paddings.
    public mutating func total(count: Int) -> Double {
        guard count > 0 else { return padding.head + padding.tail }
        return offset(of: count, count: count) + padding.tail - spacing
    }

    /// Only actual intersections count as visible; spacing is not a child. O(log² n).
    public mutating func places(in span: Range<Double>, overscan: Double, count: Int) -> Range<Int> {
        guard count > 0, !span.isEmpty else { return 0..<0 }
        let lo = span.lowerBound - overscan, hi = span.upperBound + overscan
        var lower = 0, upper = count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if offset(of: middle + 1, count: count) - spacing <= lo { lower = middle + 1 }
            else { upper = middle }
        }
        let first = lower
        upper = count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if offset(of: middle, count: count) < hi { lower = middle + 1 }
            else { upper = middle }
        }
        return first < lower ? first..<lower : 0..<0
    }
}

/// Ordinary items fill tracks in order. A section closes any partial run,
/// and owns the next one. Only known breaks need an entry in this index.
private struct LazyGridRunMap: Sendable {
    private struct SectionBreak: Sendable {
        let item: Int
        let run: Int
    }

    private let perRun: Int
    private let breaks: [SectionBreak]

    init(perRun: Int, sections: [Int]) {
        let perRun = max(1, perRun)
        self.perRun = perRun
        var item = 0, run = 0
        breaks = sections.map { section in
            let distance = section - item
            let sectionRun = run + (distance + perRun - 1) / perRun
            item = section + 1
            run = sectionRun + 1
            return SectionBreak(item: section, run: sectionRun)
        }
    }

    func count(items: Int) -> Int { items == 0 ? 0 : location(of: items - 1).run + 1 }

    func location(of item: Int) -> (run: Int, track: Int?) {
        guard let section = last(at: item, by: \.item) else { return (item / perRun, item % perRun) }
        if item == section.item { return (section.run, nil) }
        let distance = item - section.item - 1
        return (section.run + 1 + distance / perRun, distance % perRun)
    }

    func start(of run: Int) -> Int {
        guard let section = last(at: run, by: \.run) else { return run * perRun }
        if run == section.run { return section.item }
        return section.item + 1 + (run - section.run - 1) * perRun
    }

    private func last(at value: Int, by key: KeyPath<SectionBreak, Int>) -> SectionBreak? {
        var low = 0, high = breaks.count
        while low < high {
            let middle = low + (high - low) / 2
            if breaks[middle][keyPath: key] <= value { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : breaks[low - 1]
    }
}

/// A lazy grid's tracks across its run: the columns a `LazyVGrid` fills, or
/// the rows a `LazyHGrid` fills, resolved for the room the host gives.
@_spi(Host) public enum LazyGridTracks {
    /// The sizes `items` stand for at `width`: stated tracks as they stand,
    /// an `.adaptive` one as many `.flexible` copies as the room fits.
    public static func resolve(_ items: [GridItem], width: Double?, spacing: Double) -> [GridItem.Size] {
        GridArithmetic.resolvedFlow(items, width: width, spacing: spacing)
    }

    /// How wide each resolved track stands: fixed as stated, the rest
    /// sharing what is left within their bounds.
    public static func extents(_ tracks: [GridItem.Size], width: Double, spacing: Double) -> [Double] {
        var taken = spacing * Double(max(tracks.count - 1, 0))
        var shares = 0
        for track in tracks {
            switch track {
            case .fixed(let width): taken += width
            case .flexible, .adaptive: shares += 1
            }
        }
        let share = max(0, width - taken) / Double(max(shares, 1))
        return tracks.map { track in
            switch track {
            case .fixed(let width): return width
            case .flexible(let minimum, let maximum), .adaptive(let minimum, let maximum):
                return min(max(share, minimum), max(minimum, maximum))
            }
        }
    }
}
