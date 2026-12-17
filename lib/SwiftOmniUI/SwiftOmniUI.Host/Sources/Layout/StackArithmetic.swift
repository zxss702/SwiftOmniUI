//
//  StackArithmetic.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/2.
//

@_spi(Host) import SwiftOmniUICore

/// A stack's arithmetic: its shown children one after another along one axis.
/// Design: docs/design/host/layout.md#stacks
@_spi(Host) public enum StackArithmetic {
    /// The axis a stack runs along.
    public enum Axis: Sendable {
        /// Left to right.
        case horizontal

        /// Top to bottom.
        case vertical
    }

    /// The gap between two children where a stack states none.
    public static let automaticSpacing = 8.0

    /// The gap before each child; hidden children never interrupt adjacency.
    @MainActor
    public static func gaps<Child: LayoutChild>(
        of items: [Child], axis: Axis, spacing: Double?
    ) -> [Double] {
        var shownBefore = false
        return items.map { item in
            guard item.isShown else { return 0 }
            defer { shownBefore = true }
            return shownBefore ? spacing ?? automaticSpacing : 0
        }
    }

    /// The room a stack's shown children take, each measured once for the width offered.
    @MainActor
    public static func size<Child: LayoutChild>(
        of items: [Child], axis: Axis, spacing: Double?, padding: EdgeInsets, width offered: Double?,
        height offeredHeight: Double? = nil
    ) -> LayoutSize {
        var along = 0.0
        var across = 0.0

        switch axis {
        case .vertical:
            let childWidth = offered.map { max(0, $0 - padding.left - padding.right) }
            var visibleCount = 0
            for item in items where item.isShown {
                visibleCount += 1
                let values = item.values
                let margin = values.margin
                let available = childWidth.map { max(0, $0 - margin.left - margin.right) }
                let size = item.size(offered: available)
                along += max(size.height, values.flex ?? 0) + margin.top + margin.bottom
                let scrollsAcross = values.scrollAxes == .horizontal || values.scrollAxes == .both
                let viewport = scrollsAcross && values.width == nil
                    ? values.boundedWidth(available ?? size.width, available: available) : size.width
                across = max(across, viewport + margin.left + margin.right)
            }
            let gaps = visibleCount > 1 ? (spacing ?? automaticSpacing) * Double(visibleCount - 1) : 0
            return LayoutSize(
                width: padding.left + padding.right + across,
                height: padding.top + padding.bottom + gaps + along)

        case .horizontal:
            let allShown = items.allSatisfy(\.isShown)
            let visible = allShown ? items : items.filter(\.isShown)
            guard !visible.isEmpty else {
                return LayoutSize(
                    width: padding.left + padding.right,
                    height: padding.top + padding.bottom)
            }
            let gaps = visible.count > 1 ? (spacing ?? automaticSpacing) * Double(visible.count - 1) : 0
            let availableHeight = offeredHeight.flatMap { $0.isFinite ? max(0, $0 - padding.top - padding.bottom) : nil }
            let ideal = visible.map { item -> LayoutSize in
                guard let availableHeight else { return item.size(offered: nil) }
                let margin = item.values.margin
                return item.size(offered: ProposedViewSize(
                    width: nil, height: max(0, availableHeight - margin.top - margin.bottom)))
            }
            let available = offered.flatMap { $0.isFinite ? max(0, $0 - padding.left - padding.right) : nil }
            let widths = available.map {
                alongs(visible, naturals: ideal, axis: axis, spacing: spacing,
                       in: Rect(0, 0, $0, availableHeight ?? 0), crossFinite: availableHeight != nil)
            }
            var maxAscent = 0.0
            var maxDescent = 0.0
            var hasBaseline = false
            for (index, item) in visible.enumerated() {
                // A row's height belongs to the widths it actually gives its
                // children. In particular, a text column beside an icon and
                // Spacer must wrap during measurement, before placement.
                let values = item.values
                let margin = values.margin
                let size: LayoutSize
                if let widths {
                    let targetW = widths[index]
                    let isPureSpacer = values.flex != nil && values.width == nil && values.height == nil
                        && ideal[index] == .zero && !values.scalesToFit
                        && values.minimumHeight == nil && values.maximumHeight == nil
                    if isPureSpacer {
                        size = LayoutSize(width: targetW, height: 0)
                    } else if targetW == ideal[index].width && !values.scalesToFit
                                && values.expandingAxes == .neither && values.scrollAxes == .neither
                                && (values.width == targetW || (values.width == nil && ideal[index].width > 0)) {
                        size = ideal[index]
                    } else if let availableHeight {
                        size = item.size(offered: ProposedViewSize(
                            width: targetW, height: max(0, availableHeight - margin.top - margin.bottom)))
                    } else {
                        size = item.size(offered: targetW)
                    }
                } else {
                    size = ideal[index]
                }
                along += (widths?[index] ?? max(size.width, values.flex ?? 0)) + margin.left + margin.right
                let slot = values.vertical
                if slot == 4 || slot == 5 {
                    hasBaseline = true
                    let line = guide(values.verticalGuide, in: item, size: size, slot: slot)
                    maxAscent = max(maxAscent, margin.top + line)
                    maxDescent = max(maxDescent, size.height - line + margin.bottom)
                } else {
                    across = max(across, size.height + margin.top + margin.bottom)
                }
            }
            if hasBaseline { across = max(across, maxAscent + maxDescent) }
            return LayoutSize(
                width: padding.left + padding.right + gaps + along,
                height: padding.top + padding.bottom + across)
        }
    }

    /// Where each child stands in `bounds`, in order; nil for a hidden one. Right to left, the places
    /// are turned about the middle of `bounds`.
    @MainActor
    public static func places<Child: LayoutChild>(
        of items: [Child], axis: Axis, spacing: Double?, padding: EdgeInsets, in bounds: Rect,
        direction: LayoutDirection
    ) -> [Rect?] {
        let result = leftToRight(of: items, axis: axis, spacing: spacing, padding: padding, in: bounds)
        if direction == .leftToRight { return result }
        return result.map { $0.map { direction.places($0, in: bounds) } }
    }

    /// The places as a layout written left to right has them.
    @MainActor
    private static func leftToRight<Child: LayoutChild>(
        of items: [Child], axis: Axis, spacing: Double?, padding: EdgeInsets, in bounds: Rect
    ) -> [Rect?] {
        guard !items.isEmpty else { return [] }
        let content = bounds.inset(padding)
        let resolvedSpacing = spacing ?? automaticSpacing
        var naturals: [LayoutSize] = []
        naturals.reserveCapacity(items.count)
        for item in items {
            guard item.isShown else {
                naturals.append(.zero)
                continue
            }
            let margin = item.values.margin
            naturals.append(item.size(offered: axis == .vertical ? max(0, content.width - margin.left - margin.right) : nil))
        }
        let extents = alongs(items, naturals: naturals, axis: axis, spacing: spacing, in: content, crossFinite: true)
        var baseline = 0.0
        if axis == .horizontal {
            var maxBaseline = 0.0
            for index in items.indices where items[index].isShown {
                let item = items[index]
                let values = item.values
                let margin = values.margin
                let slot = values.vertical
                let isPureSpacer = values.flex != nil && values.width == nil && values.height == nil
                    && naturals[index] == .zero && !values.scalesToFit
                    && values.minimumHeight == nil && values.maximumHeight == nil
                if isPureSpacer {
                    continue
                }
                if slot != 4 && slot != 5 && values.height != nil {
                    continue
                }
                naturals[index] = item.size(offered: ProposedViewSize(
                    width: extents[index], height: max(0, content.height - margin.top - margin.bottom)))
                if slot == 4 || slot == 5 {
                    let g = guide(values.verticalGuide, in: item, size: naturals[index], slot: slot)
                    if g > maxBaseline { maxBaseline = g }
                }
            }
            baseline = content.y + maxBaseline
        }
        // The row or column stands centered in the room the children do not
        // take - the way SwiftUI's stacks stand, the flexible children's
        // shares already counted in `extents`.
        var visibleCount = 0
        var taken = 0.0
        for index in items.indices where items[index].isShown {
            visibleCount += 1
            let margin = items[index].values.margin
            taken += extents[index] + (axis == .vertical ? margin.top + margin.bottom : margin.left + margin.right)
        }
        if visibleCount > 1 {
            taken += resolvedSpacing * Double(visibleCount - 1)
        }
        let leftover = (axis == .vertical ? content.height : content.width) - taken
        var offset = (axis == .vertical ? content.y : content.x) + max(0, leftover) / 2
        var shownBefore = false
        var places: [Rect?] = []
        places.reserveCapacity(items.count)

        for index in items.indices {
            let item = items[index]
            guard item.isShown else {
                places.append(nil)
                continue
            }
            if shownBefore { offset += resolvedSpacing }
            shownBefore = true
            let natural = naturals[index]
            let along = extents[index]
            let values = item.values
            let margin = values.margin

            switch axis {
            case .vertical:
                offset += margin.top
                let available = max(0, content.width - margin.left - margin.right)
                let expands = values.expandingAxes == .horizontal || values.expandingAxes == .both
                let width = Extent.of(
                    option: expands ? 3 : values.horizontal, stated: values.width, natural: natural.width,
                    available: available, minimum: values.minimumWidth, maximum: values.maximumWidth)
                let x = Extent.start(
                    option: values.horizontal, extent: width, start: content.x + margin.left,
                    available: available,
                    guide: values.horizontalGuide?.slot == values.horizontal
                        ? values.horizontalGuide?.offset : nil)
                places.append(Rect(x: x, y: offset, width: width, height: along))
                offset += along + margin.bottom

            case .horizontal:
                offset += margin.left
                let available = max(0, content.height - margin.top - margin.bottom)
                let expands = values.expandingAxes == .vertical || values.expandingAxes == .both
                let height = Extent.of(
                    option: expands ? 3 : values.vertical, stated: values.height, natural: natural.height,
                    available: available, minimum: values.minimumHeight, maximum: values.maximumHeight)
                let y: Double
                if values.vertical == 4 || values.vertical == 5 {
                    y = baseline - guide(values.verticalGuide, in: item,
                                         size: LayoutSize(width: along, height: height), slot: values.vertical)
                } else {
                    y = Extent.start(
                        option: values.vertical, extent: height, start: content.y + margin.top,
                        available: available,
                        guide: values.verticalGuide?.slot == values.vertical
                            ? values.verticalGuide?.offset : nil)
                }
                places.append(Rect(x: offset, y: y, width: along, height: height))
                offset += along + margin.right
            }
        }
        return places
    }

    /// Each shown child's extent along `axis`: flexible children accept the
    /// remaining room before intrinsic siblings give up their natural sizes.
    @MainActor
    private static func alongs<Child: LayoutChild>(
        _ items: [Child], naturals: [LayoutSize], axis: Axis, spacing: Double?, in content: Rect,
        crossFinite: Bool = true
    ) -> [Double] {
        let count = items.count
        let isVertical = axis == .vertical
        var extents = [Double](repeating: 0, count: count)
        var visibleCount = 0
        var taken = 0.0
        var flexCount = 0
        var singleFlexIndex = -1
        var singleFlexMax = 0.0
        var allFlexUnbounded = true
        var allFlexFillers = !isVertical
        var uniformFlexPriority = true
        var firstFlexPriority = 0.0
        var flexExtentSum = 0.0
        var maxFlexFloor = 0.0

        for index in 0..<count {
            let item = items[index]
            guard item.isShown else { continue }
            visibleCount += 1
            let values = item.values
            let minimum = isVertical ? values.minimumHeight : values.minimumWidth
            let minVal = max(max(0, minimum ?? 0), values.flex ?? 0)
            let maximum = isVertical ? values.maximumHeight : values.maximumWidth
            let scrolls = values.scrollAxes == .both
                || (isVertical ? values.scrollAxes == .vertical : values.scrollAxes == .horizontal)
            let expands = values.expandingAxes == .both
                || (isVertical ? values.expandingAxes == .vertical : values.expandingAxes == .horizontal)
            let bounded = isVertical ? values.maximumHeight != nil : values.maximumWidth != nil
            let maxVal: Double
            if crossFinite && values.scalesToFit
                && values.flex == nil && !bounded && !scrolls && !expands {
                let fitted: Double
                if isVertical {
                    fitted = naturals[index].height
                } else {
                    let margin = values.margin
                    fitted = item.size(offered: ProposedViewSize(
                        width: content.width, height: max(0, content.height - margin.top - margin.bottom))).width
                }
                maxVal = max(minVal, min(maximum ?? .greatestFiniteMagnitude, fitted))
            } else {
                maxVal = max(minVal, maximum ?? .greatestFiniteMagnitude)
            }
            let stated = isVertical ? values.height : values.width
            let natural = isVertical ? naturals[index].height : naturals[index].width
            let ext = Extent.bounded(stated ?? natural, minimum: minVal, maximum: maxVal)
            if stated == nil && (values.flex != nil || bounded || scrolls || expands || values.scalesToFit) {
                if flexCount == 0 {
                    firstFlexPriority = values.priority
                } else if values.priority != firstFlexPriority {
                    uniformFlexPriority = false
                }
                flexCount += 1
                singleFlexIndex = index
                singleFlexMax = maxVal
                flexExtentSum += ext
                if ext > maxFlexFloor { maxFlexFloor = ext }
                if maxVal < .greatestFiniteMagnitude {
                    allFlexUnbounded = false
                }
                if allFlexFillers {
                    let isFiller = (values.expandingAxes == .horizontal || values.expandingAxes == .both)
                        && values.flex == nil && values.scrollAxes != .horizontal && values.scrollAxes != .both
                        && (values.maximumWidth == nil || values.maximumWidth == .infinity)
                    if !isFiller { allFlexFillers = false }
                }
            }
            extents[index] = ext
            let margin = values.margin
            taken += ext + (isVertical ? margin.top + margin.bottom : margin.left + margin.right)
        }

        if visibleCount > 1 {
            taken += (spacing ?? automaticSpacing) * Double(visibleCount - 1)
        }
        let room = (isVertical ? content.height : content.width) - taken

        // Fast path: exact fit or surplus with no flexible children (common for VStack).
        if room >= 0 && (room == 0 || flexCount == 0) {
            return extents
        }
        // Fast path: surplus with a single flexible child (e.g. HStack with one Spacer).
        if room > 0 && flexCount == 1 {
            let grown = extents[singleFlexIndex] + room
            extents[singleFlexIndex] = min(singleFlexMax, grown)
            return extents
        }
        // Fast path: surplus shared across multiple unbounded flexible children.
        if room > 0 && flexCount > 1 && allFlexUnbounded {
            if isVertical {
                let share = room / Double(flexCount)
                for index in 0..<count {
                    let item = items[index]
                    guard item.isShown else { continue }
                    let values = item.values
                    guard values.height == nil else { continue }
                    let bounded = values.maximumHeight != nil
                    let scrolls = values.scrollAxes == .both || values.scrollAxes == .vertical
                    let expands = values.expandingAxes == .both || values.expandingAxes == .vertical
                    if values.flex != nil || bounded || scrolls || expands || values.scalesToFit {
                        extents[index] += share
                    }
                }
                return extents
            }
            if room.isFinite && allFlexFillers && uniformFlexPriority {
                let equalWidth = (flexExtentSum + room) / Double(flexCount)
                if maxFlexFloor <= equalWidth {
                    for index in 0..<count {
                        let item = items[index]
                        guard item.isShown else { continue }
                        let values = item.values
                        guard values.width == nil else { continue }
                        if values.expandingAxes == .horizontal || values.expandingAxes == .both {
                            extents[index] = equalWidth
                        }
                    }
                    return extents
                }
            }
        }

        var minima = [Double](repeating: 0, count: count)
        var maxima = [Double](repeating: 0, count: count)
        var isFlexible = [Bool](repeating: false, count: count)
        var flexible: [Int] = []
        if flexCount > 0 { flexible.reserveCapacity(flexCount) }

        for index in 0..<count {
            let item = items[index]
            let values = item.values
            let minimum = isVertical ? values.minimumHeight : values.minimumWidth
            let minVal = max(max(0, minimum ?? 0), values.flex ?? 0)
            minima[index] = minVal

            let maximum = isVertical ? values.maximumHeight : values.maximumWidth
            let scrolls = values.scrollAxes == .both
                || (isVertical ? values.scrollAxes == .vertical : values.scrollAxes == .horizontal)
            let expands = values.expandingAxes == .both
                || (isVertical ? values.expandingAxes == .vertical : values.expandingAxes == .horizontal)
            let bounded = isVertical ? values.maximumHeight != nil : values.maximumWidth != nil
            let maxVal: Double
            if item.isShown && crossFinite && values.scalesToFit
                && values.flex == nil && !bounded && !scrolls && !expands {
                let fitted: Double
                if isVertical {
                    fitted = naturals[index].height
                } else {
                    let margin = values.margin
                    fitted = item.size(offered: ProposedViewSize(
                        width: content.width, height: max(0, content.height - margin.top - margin.bottom))).width
                }
                maxVal = max(minVal, min(maximum ?? .greatestFiniteMagnitude, fitted))
            } else {
                maxVal = max(minVal, maximum ?? .greatestFiniteMagnitude)
            }
            maxima[index] = maxVal

            guard item.isShown else { continue }
            let stated = isVertical ? values.height : values.width
            if stated == nil && (values.flex != nil || bounded || scrolls || expands || values.scalesToFit) {
                isFlexible[index] = true
                flexible.append(index)
            }
        }

        // Each iteration either reaches the requested amount or removes at
        // least one child at its bound. A saturated child gives its unused
        // share to the remaining children in the same group.
        func distribute(_ indices: [Int], amount: Double, growing: Bool) -> Double {
            guard !indices.isEmpty else { return amount }
            @inline(__always) func capacity(_ index: Int) -> Double {
                growing ? maxima[index] - extents[index] : extents[index] - minima[index]
            }
            var active = indices.filter { capacity($0) > 0 }
            var remaining = amount
            while remaining > 0, !active.isEmpty {
                let share = remaining / Double(active.count)
                var anySaturated = false
                for index in active where capacity(index) <= share {
                    anySaturated = true
                    remaining = max(0, remaining - capacity(index))
                    extents[index] = growing ? maxima[index] : minima[index]
                }
                if !anySaturated {
                    for index in active { extents[index] += growing ? share : -share }
                    return 0
                }
                active.removeAll { capacity($0) <= 0 }
            }
            return remaining
        }

        // For intrinsic horizontal children, share the available width rather
        // than subtracting an equal deficit from every ideal width. A short
        // label accepts its ideal size first and returns the unused share to
        // longer siblings. Equal subtraction erases markers beside paragraphs.
        func compressIntrinsicRow(_ indices: [Int], amount: Double) -> Double {
            guard !indices.isEmpty else { return amount }
            var minimum = 0.0
            var total = 0.0
            for index in indices {
                minimum += minima[index]
                total += extents[index]
            }
            var budget = max(minimum, total - amount)
            var active = indices
            while !active.isEmpty {
                let share = budget / Double(active.count)
                var anyConstrained = false
                for index in active where minima[index] >= share {
                    anyConstrained = true
                    break
                }
                var removedAny = false
                var nextActive: [Int] = []
                nextActive.reserveCapacity(active.count)
                for index in active {
                    let hit = anyConstrained ? (minima[index] >= share) : (extents[index] <= share)
                    if hit {
                        let extent = minima[index] >= share ? minima[index] : extents[index]
                        extents[index] = extent
                        budget -= extent
                        removedAny = true
                    } else {
                        nextActive.append(index)
                    }
                }
                if !removedAny {
                    for index in active { extents[index] = share }
                    break
                }
                active = nextActive
            }
            var finalTotal = 0.0
            for index in indices { finalTotal += extents[index] }
            return max(0, amount - (total - finalTotal))
        }

        // Lower priorities give up room first. Within one priority, an input,
        // scroller or spacer accepts a smaller slot before an intrinsic button
        // or label does. Explicit sizes and all declared minima remain intact.
        if room < 0 {
            var shown: [Int] = []
            shown.reserveCapacity(visibleCount)
            var firstPriority: Double?
            var uniformPriority = true
            for index in 0..<count where items[index].isShown {
                if (isVertical ? items[index].values.height == nil : items[index].values.width == nil) {
                    shown.append(index)
                    let p = items[index].values.priority
                    if let first = firstPriority {
                        if p != first { uniformPriority = false }
                    } else {
                        firstPriority = p
                    }
                }
            }
            if !isVertical {
                // A padded fixed frame can have no width on its outer node,
                // yet still refuse a zero-width proposal. Respect that answer
                // before priorities distribute the deficit. Otherwise an icon
                // gets a zero slot while its fixed inner frame paints over the
                // higher-priority text beside it. Only constrained rows need
                // this probe; hosts cache it with their other size proposals.
                for index in shown where !isFlexible[index] && extents[index] > minima[index] {
                    let minimum = items[index].size(offered: 0).width
                    if minimum.isFinite {
                        minima[index] = max(minima[index], min(extents[index], max(0, minimum)))
                    }
                }
            }
            var deficit = -room
            func processGroup(_ group: [Int]) {
                var flexGroup: [Int] = []
                var intrinsic: [Int] = []
                for index in group {
                    if isFlexible[index] { flexGroup.append(index) }
                    else { intrinsic.append(index) }
                }
                deficit = distribute(flexGroup, amount: deficit, growing: false)
                if !isVertical {
                    deficit = compressIntrinsicRow(intrinsic, amount: deficit)
                } else if deficit > 0, !intrinsic.isEmpty {
                    let originalMinima = intrinsic.map { minima[$0] }
                    for index in intrinsic {
                        minima[index] = max(minima[index], min(extents[index], items[index].preferredMinimumHeight))
                    }
                    deficit = distribute(intrinsic, amount: deficit, growing: false)
                    for (index, minimum) in zip(intrinsic, originalMinima) { minima[index] = minimum }
                    if deficit > 0 { deficit = distribute(intrinsic, amount: deficit, growing: false) }
                }
            }
            if uniformPriority {
                processGroup(shown)
            } else {
                for priority in Set(shown.map { items[$0].values.priority }).sorted() {
                    guard deficit > 0 else { break }
                    processGroup(shown.filter { items[$0].values.priority == priority })
                }
            }
            return extents
        }

        if room > 0, !flexible.isEmpty {
            // Filling peers share their combined horizontal allocation, not just
            // its surplus: an empty frame and a frame around a label can stand
            // in the same column. Keep each one's ideal size as a floor.
            var fillers: [(index: Int, width: Double)] = []
            if !isVertical && room.isFinite && flexible.count > 1 {
                for index in flexible {
                    let values = items[index].values
                    if (values.expandingAxes == .horizontal || values.expandingAxes == .both)
                        && values.flex == nil && values.scrollAxes != .horizontal && values.scrollAxes != .both
                        && (values.maximumWidth == nil || values.maximumWidth == .infinity) {
                        fillers.append((index, extents[index]))
                    }
                }
            }
            _ = distribute(flexible, amount: room, growing: true)
            if fillers.count > 1 {
                let floors = Dictionary(grouping: fillers) { items[$0.index].values.priority }
                for peers in floors.values where peers.count > 1 {
                    var budget = peers.reduce(0.0) { $0 + extents[$1.index] }
                    for (offset, floor) in peers.sorted(by: { $0.width > $1.width }).enumerated() {
                        let width = max(floor.width, budget / Double(peers.count - offset))
                        extents[floor.index] = width
                        budget -= width
                    }
                }
            }
        }
        return extents
    }

    /// The point a child answers `slot` with: its explicit guide where
    /// `.alignmentGuide` named one for it, its measured baseline where the
    /// host reads one, its extent's far edge for a last baseline.
    @MainActor
    private static func guide<Child: LayoutChild>(
        _ explicit: AlignmentGuide?, in child: Child, size: LayoutSize, slot: Int32
    ) -> Double {
        if let explicit, explicit.slot == slot { return explicit.offset }
        switch slot {
        case 4: return child.firstBaseline(in: size) ?? size.height
        case 5: return child.lastBaseline(in: size) ?? size.height
        default: return size.height / 2
        }
    }
}

extension LayoutDirection {
    /// Where a place worked out left to right stands in `room` laid out this way: right to left, turned
    /// about the room's middle, so a row fills from the right and padding and margins swap sides.
    /// Design: docs/design/host/layout.md#right-to-left
    @_spi(Host) public func places(_ place: Rect, in room: Rect) -> Rect {
        guard self == .rightToLeft else { return place }
        return Rect(x: room.x + room.width - (place.x - room.x) - place.width, y: place.y,
                    width: place.width, height: place.height)
    }
}

extension Rect {
    /// This rectangle with `insets` taken off each side, never below no room.
    func inset(_ insets: EdgeInsets) -> Rect {
        Rect(
            x: x + insets.left,
            y: y + insets.top,
            width: max(0, width - insets.left - insets.right),
            height: max(0, height - insets.top - insets.bottom))
    }
}
