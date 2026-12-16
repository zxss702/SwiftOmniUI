//
//  WinUIItemsView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A List backed directly by the same `WinUIScrollView` + `LazyExtents` +
/// viewport-batched GPU `DisplayLayer` architecture as `LazyVStack`, differing
/// only in list styling (padding, spacing, selection highlight, and activation).
/// Zero WinUI `controls::ItemsView` / `ItemsRepeater` / `ItemContainer` COM objects.
@MainActor
final class WinUIItemsView: WinUILayoutView {
    let cells: ItemsCells
    let scroll = WinUIScrollView()
    let stack: WinUIItemsStack

    private var shape = ItemsLayout.list()
    private var hasAppliedLayout = false
    private var style = ListStyleKind.automatic
    private var choice = Choice(chosen: [], mode: .none, invokable: false)
    private var released = false
    private var pendingScrollTarget: Point?
    private var scrollWatchInstalled = false
    private let reducesMotion: () -> Bool

    struct Choice: Equatable {
        var chosen: [String]
        var mode: SelectionMode
        var invokable: Bool
    }

    private func applyScrollSettings() {
        let padding = style == .plain ? EdgeInsets(0) : EdgeInsets(8)
        scroll.apply(
            orientation: shape.isAcross ? .horizontal : .vertical,
            padding: padding,
            verticalBar: .automatic,
            horizontalBar: .automatic,
            defaultAnchor: nil,
            offset: nil,
            bounce: .automatic,
            bounceAxes: .vertical)
    }

    init(cells: ItemsCells, reducesMotion: @escaping () -> Bool) {
        self.cells = cells
        self.reducesMotion = reducesMotion
        self.stack = WinUIItemsStack(cells: cells)
        super.init()
        stack.owner = self
        scroll.placingLayout = self
        applyScrollSettings()
        scroll.setItems([WinUILayoutItem(view: stack)])
        let ear = WinUIScrollEar(owner: stack) { [weak self] in
            self?.stack.viewportMoved()
            self?.applyPendingScrollIfReady()
        }
        ear.announce = { [weak self] target in
            self?.stack.viewportMoved(to: target)
        }
        scroll.scroller.ears.append(ear)
        scroll.onGeometryChanged = { [weak self] in
            self?.stack.viewportMoved()
            self?.applyPendingScrollIfReady()
        }
        setChildren([scroll])
    }

    // MARK: - What the tree says

    func apply(layout: ItemsLayout, style: ListStyleKind, mode: SelectionMode) {
        var scrollChanged = false
        if style != self.style {
            self.style = style
            stack.listStyle = style
            scrollChanged = true
        }
        if !hasAppliedLayout || layout != shape {
            hasAppliedLayout = true
            shape = layout
            let (across, spacing): (Bool, Double) = switch layout {
            case .list(let spacing): (false, spacing)
            case .row(let spacing): (true, spacing)
            case .grid(_, let spacing): (false, spacing)
            }
            stack.configure(across: across, spacing: spacing)
            scrollChanged = true
            invalidateMeasurements()
        }
        if scrollChanged {
            applyScrollSettings()
        }
        if cells.takeEntries() != nil {
            stack.entriesChanged()
        }
        let nextChoice = Choice(
            chosen: cells.selected,
            mode: mode,
            invokable: cells.element?.handler(.itemActivated) != nil)
        if nextChoice != choice {
            choice = nextChoice
            stack.updateChoice(nextChoice)
        }
    }

    func childrenChanged() {
        cells.childrenChanged()
        stack.childrenChanged()
    }

    override func setDirection(_ direction: LayoutDirection) {
        super.setDirection(direction)
        self.direction = direction
        scroll.setDirection(direction)
    }

    override var directionHolder: WinUIView? { scroll }

    func remeasure(_ item: MountedElement) {
        guard let identity = cells.identity(of: item) else { return }
        stack.remeasure(identity)
    }

    // MARK: - Its room

    override func contentSize(width: Double?) -> LayoutSize {
        LayoutSize(width: width ?? 0, height: 0)
    }

    override var hasNativeProposals: Bool { true }

    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let bounds = Rect(0, 0, width ?? size.width, size.height)
        return [NativeProposal(view: scroll, place: bounds)]
    }

    override func arrange(in bounds: Rect) {
        for proposal in preparedLayoutPlan(in: bounds) {
            proposal.view?.layout(proposal.place)
        }
        applyPendingScrollIfReady()
        stack.viewportMoved()
    }

    var hasPendingScroll: Bool { pendingScrollTarget != nil }

    private func refreshScrollWatch() {
        let needed = pendingScrollTarget != nil && !released
        guard needed != scrollWatchInstalled else { return }
        scrollWatchInstalled = needed
        if needed {
            swiftomniui_winui_scroller_watch_layout(scroll.scroller.handle, number) { number in
                MainActor.assumeIsolated {
                    guard let owner = WinUIView.find(number) as? WinUIItemsView else { return }
                    owner.applyPendingScrollIfReady()
                }
            }
        } else {
            swiftomniui_winui_scroller_watch_layout(scroll.scroller.handle, number, nil)
        }
    }

    func applyPendingScrollIfReady() {
        guard let target = pendingScrollTarget, !released else { return }
        let standing = scroll.scroller.standing
        let hasReach = shape.isAcross ? standing.reach.x > 0 : standing.reach.y > 0
        guard hasReach else { return }
        let kept = ScrollArithmetic.kept(target, reach: standing.reach)
        if !ScrollArithmetic.differs(kept, standing.offset) {
            pendingScrollTarget = nil
            refreshScrollWatch()
            return
        }
        if !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) {
            scroll.scroller.move(to: kept)
        }
    }

    // MARK: - Acts

    func scroll(to identity: String, anchor: ScrollAnchor) {
        guard let offset = stack.offset(of: identity) else { return }
        let target = shape.isAcross ? Point(x: offset, y: 0) : Point(x: 0, y: offset)
        pendingScrollTarget = target
        refreshScrollWatch()
        applyPendingScrollIfReady()
    }

    override func detach() {
        super.detach()
        released = true
        pendingScrollTarget = nil
        refreshScrollWatch()
        stack.releaseAll()
    }

    // MARK: - For the tests

    var selectedForTesting: [String] {
        let chosen = Set(choice.chosen)
        return cells.identities.filter(chosen.contains)
    }

    var styleForTesting: ListStyleKind { style }
    var modeForTesting: SelectionMode { choice.mode }

    func chooseForTesting(_ place: Int) {
        let items = cells.entries.sections.flatMap(\.items)
        guard items.indices.contains(place) else { return }
        stack.handleUserSelection(identity: items[place])
    }

    func activateForTesting(_ identity: String) -> Bool {
        guard cells.holding(of: identity) != nil else { return false }
        cells.userActivated(identity)
        return true
    }

    func scrollForTesting(to target: Point) {
        pendingScrollTarget = target
        refreshScrollWatch()
        applyPendingScrollIfReady()
        stack.viewportMoved()
    }

    var standingForTesting: (offset: Point, reach: Point) {
        scroll.scroller.standing
    }
}

/// Virtualized content stack inside `WinUIItemsView`, powered by `LazyExtents`
/// and `WinUILayoutView`'s viewport-batched GPU `DisplayLayer`.
@MainActor
final class WinUIItemsStack: WinUILayoutView {
    override var canHostFlattenedChildren: Bool { true }
    override var canHostDisplayList: Bool { true }
    override var usesViewportDisplayList: Bool { true }
    override var hasNativeProposals: Bool { true }

    weak var owner: WinUIItemsView?
    let cells: ItemsCells

    var listStyle = ListStyleKind.automatic
    private var across = false
    private var extents = LazyExtents()
    private var mounted: [String: WinUIItemCell] = [:]
    private var cellPool: [WinUIItemCell] = []
    private var mountedOrder: [String] = []
    private var choice = WinUIItemsView.Choice(chosen: [], mode: .none, invokable: false)
    private var lastViewportSpan: Range<Double>?
    private var measureWidth: Double = 0

    init(cells: ItemsCells) {
        self.cells = cells
        super.init()
        hear([.pointer]) { [weak self] heard in
            guard let self, case .pointer(.pointerReleased, let point) = heard else { return }
            self.handleTap(at: point)
        }
    }

    func configure(across: Bool, spacing: Double) {
        self.across = across
        extents.spacing = spacing
        extents.reset()
        invalidateMeasurements()
    }

    func updateChoice(_ next: WinUIItemsView.Choice) {
        choice = next
        invalidateDisplayList()
    }

    func entriesChanged() {
        let ids = cells.identities
        var positions: [String: Int] = [:]
        positions.reserveCapacity(ids.count)
        for (i, id) in ids.enumerated() { positions[id] = i }
        extents.adopt(positions: positions)
        let valid = Set(ids)
        for (id, cell) in mounted where !valid.contains(id) {
            cells.endShowing(in: cell)
            cell.letGo()
            cellPool.append(cell)
            mounted.removeValue(forKey: id)
        }
        lastViewportSpan = nil
        syncVisibleWindow(force: true)
        invalidateMeasurements()
        owner?.scroll.invalidateContentExtent()
    }

    func childrenChanged() {
        measureMountedCells()
        syncMountedNativeChildren()
        invalidateMeasurements()
        owner?.scroll.invalidateContentExtent()
        invalidateDisplayList()
    }

    func remeasure(_ identity: String) {
        guard let cell = mounted[identity] else { return }
        cell.invalidateMeasurements()
        measureCell(identity, cell: cell)
        invalidateMeasurements()
        owner?.scroll.invalidateContentExtent()
        invalidateDisplayList()
    }

    func offset(of identity: String) -> Double? {
        let ids = cells.identities
        guard let place = ids.firstIndex(of: identity) else { return nil }
        return extents.offset(of: place, in: ids)
    }

    func releaseAll() {
        for cell in mounted.values {
            cells.endShowing(in: cell)
            cell.letGo()
        }
        mounted.removeAll()
        cellPool.removeAll()
        mountedOrder.removeAll()
        setChildren([])
    }

    func viewportMoved(to announcedOffset: Point? = nil) {
        syncVisibleWindow(force: false, announcedOffset: announcedOffset)
    }

    // MARK: - Virtualization

    private func currentViewportSpan(announcedOffset: Point? = nil) -> Range<Double>? {
        guard let scroll = owner?.scroll else { return nil }
        let frame = scroll.laidOutFrame
        let offset = announcedOffset ?? scroll.scroller.standing.offset
        let len = across ? frame.width : frame.height
        guard len > 0 else { return nil }
        let start = max(0, across ? offset.x : offset.y)
        return start..<(start + len)
    }

    private func syncVisibleWindow(force: Bool, announcedOffset: Point? = nil) {
        let ids = cells.identities
        guard !ids.isEmpty else {
            if !mounted.isEmpty {
                for cell in mounted.values {
                    cells.endShowing(in: cell)
                    cell.letGo()
                    cellPool.append(cell)
                }
                mounted.removeAll()
                mountedOrder.removeAll()
                syncMountedNativeChildren()
                invalidateDisplayList()
            }
            cells.showing([])
            return
        }
        let span = currentViewportSpan(announcedOffset: announcedOffset) ?? 0..<600
        let viewportLen = max(200, span.upperBound - span.lowerBound)
        if !force, let last = lastViewportSpan,
           abs(last.lowerBound - span.lowerBound) < 4,
           abs(last.upperBound - span.upperBound) < 4 {
            return
        }
        lastViewportSpan = span

        let range = extents.places(in: span, overscan: viewportLen * 0.5, in: ids)
        let wantedIds = Array(ids[range])
        let wantedSet = Set(wantedIds)

        var changed = false
        for (id, cell) in mounted where !wantedSet.contains(id) {
            cells.endShowing(in: cell)
            cell.letGo()
            cellPool.append(cell)
            mounted.removeValue(forKey: id)
            changed = true
        }
        for id in wantedIds where mounted[id] == nil {
            let cell = cellPool.popLast() ?? WinUIItemCell()
            cell.across = across
            cell.owner = owner
            mounted[id] = cell
            cells.hold(id, in: cell)
            changed = true
        }
        if mountedOrder != wantedIds {
            mountedOrder = wantedIds
            changed = true
        }
        cells.showing(wantedIds)
        if changed {
            measureMountedCells()
            syncMountedNativeChildren()
            invalidateMeasurements()
            invalidateDisplayList()
        }
    }

    private func measureMountedCells() {
        let offerWidth = measureWidth > 0 ? measureWidth : (owner?.scroll.laidOutFrame.width ?? 0)
        for id in mountedOrder {
            guard let cell = mounted[id] else { continue }
            measureCell(id, cell: cell, offerWidth: offerWidth)
        }
    }

    private func measureCell(_ id: String, cell: WinUIItemCell, offerWidth: Double? = nil) {
        guard cell.shown != nil else { return }
        let w = offerWidth ?? (measureWidth > 0 ? measureWidth : (owner?.scroll.laidOutFrame.width ?? 0))
        let measured = across
            ? cell.naturalSize(width: nil)
            : cell.naturalSize(width: w > 0 ? w : nil)
        let extent = across ? measured.width : measured.height
        if extent > 0 {
            extents.measure(id, extent: extent)
        }
    }

    private func syncMountedNativeChildren() {
        setChildren(mountedOrder.compactMap { mounted[$0] })
    }

    // MARK: - Layout & Viewport GPU Batching

    override func contentSize(width: Double?) -> LayoutSize {
        if let width, width > 0, abs(width - measureWidth) > 0.5 {
            measureWidth = width
            measureMountedCells()
        }
        let ids = cells.identities
        let total = extents.total(in: ids)
        if across {
            let h = mounted.values.reduce(0.0) { max($0, $1.naturalSize(width: nil).height) }
            return LayoutSize(width: total, height: h)
        }
        return LayoutSize(width: width ?? 0, height: total)
    }

    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let w = width ?? size.width
        if w > 0, abs(w - measureWidth) > 0.5 {
            measureWidth = w
            measureMountedCells()
        }
        let ids = cells.identities
        var positions: [String: Int] = [:]
        positions.reserveCapacity(ids.count)
        for (i, id) in ids.enumerated() { positions[id] = i }

        var proposals: [NativeProposal] = []
        proposals.reserveCapacity(mountedOrder.count)
        for id in mountedOrder {
            guard let cell = mounted[id], let place = positions[id] else { continue }
            let start = extents.offset(of: place, in: ids)
            let len = extents.extent(of: id)
            let rect = across
                ? Rect(x: start, y: 0, width: len, height: size.height)
                : Rect(x: 0, y: start, width: w, height: len)
            proposals.append(NativeProposal(view: cell, place: rect))
        }
        return proposals
    }

    override func arrange(in bounds: Rect) {
        if bounds.width > 0, abs(bounds.width - measureWidth) > 0.5 {
            measureWidth = bounds.width
            measureMountedCells()
        }
        let selectedSet = Set(choice.chosen)
        for proposal in preparedLayoutPlan(in: bounds) {
            if let cell = proposal.view as? WinUIItemCell,
               let id = cell.identity, selectedSet.contains(id),
               Self.activeDisplayList != nil {
                Self.activeDisplayList!.append(.roundedRect(
                    rect: proposal.place,
                    topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6,
                    fill: .solid(0x18808080), stroke: .none, strokeWidth: 0, opacity: 1))
            }
            proposal.view?.layout(proposal.place)
        }
    }

    override func displayListViewport(in bounds: Rect) -> Rect? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for id in mountedOrder {
            guard let cell = mounted[id], let place = cell.placed else { continue }
            minX = min(minX, place.x)
            minY = min(minY, place.y)
            maxX = max(maxX, place.x + place.width)
            maxY = max(maxY, place.y + place.height)
        }
        guard minX.isFinite, minY.isFinite, maxX > minX, maxY > minY else { return nil }
        let x = across ? max(bounds.x, minX.rounded(.down)) : bounds.x
        let y = across ? bounds.y : max(bounds.y, minY.rounded(.down))
        let right = across ? min(bounds.x + bounds.width, maxX.rounded(.up)) : bounds.x + bounds.width
        let bottom = across ? bounds.y + bounds.height : min(bounds.y + bounds.height, maxY.rounded(.up))
        let w = min(right - x, 12288)
        let h = min(bottom - y, 12288)
        guard w > 0, h > 0 else { return nil }
        return Rect(x: x, y: y, width: w, height: h)
    }

    // MARK: - Selection & Activation

    private func handleTap(at point: Point) {
        let coord = across ? point.x : point.y
        for id in mountedOrder {
            guard let cell = mounted[id], let place = cell.placed else { continue }
            let lo = across ? place.x : place.y
            let hi = lo + (across ? place.width : place.height)
            if coord >= lo && coord <= hi {
                handleUserSelection(identity: id)
                if choice.invokable && cells.isItem(id) {
                    cells.userActivated(id)
                }
                return
            }
        }
    }

    func handleUserSelection(identity: String) {
        guard cells.isItem(identity) else { return }
        switch choice.mode {
        case .none:
            break
        case .single:
            cells.userChose([identity])
        case .multiple:
            var next = choice.chosen
            if let idx = next.firstIndex(of: identity) { next.remove(at: idx) }
            else { next.append(identity) }
            cells.userChose(next)
        }
    }
}
