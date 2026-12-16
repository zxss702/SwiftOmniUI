// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// A body type that promises deferred `LazyRows` without building row closures eagerly.
@MainActor protocol LazyRowsSource {
    static var providesLazyRows: Bool { get }
}

/// A view that can name its children without building them - what a lazy
/// container asks of its content before anything is made. `ForEach` is the
/// one: it keeps its items and the row closure, so a lazy stack learns every
/// identity up front and runs the closure only for the ones a scroller's
/// window asks for. Transparent fragments and their node modifiers retain
/// this source; other content is lazy in mounting, not in building.
protocol LazyRows: Element, LazyRowsSource {
    /// The rows' nodes, all of them - the eager reading, for a container that
    /// does not ask lazily.
    var lazyChildren: [Node] { get }

    /// How many rows there are.
    var lazyRowCount: Int { get }

    /// The identity `index`'s row carries - `nil` for one with none.
    func lazyRowIdentity(at index: Int) -> String?

    /// Hashable identity, kept as a value until a new host token is needed.
    func lazyRowID(at index: Int) -> AnyHashable?

    /// Preserve structural scope when a reader supplies a public ForEach ID.
    func lazyScrollIdentity(_ id: String) -> String

    /// Whether a fresh source can reuse the previous source's identity index.
    /// Row builders are always refreshed, even when this answers true.
    func hasSameLazyIdentities(as other: any LazyRows) -> Bool

    /// Compare two sources without erasing every unchanged ID. `nil` means
    /// the sources cannot use a typed comparison and need the generic path.
    func changedLazyIdentityRanges(comparedTo other: any LazyRows)
        -> (before: Range<Int>, after: Range<Int>)?

    /// The row at `index`, built only when asked.
    func lazyRow(at index: Int) -> any Element
}

extension LazyRows {
    static var providesLazyRows: Bool { true }
    func lazyScrollIdentity(_ id: String) -> String { id }
    func lazyRowID(at index: Int) -> AnyHashable? { lazyRowIdentity(at: index).map(AnyHashable.init) }
    func changedLazyIdentityRanges(comparedTo other: any LazyRows)
        -> (before: Range<Int>, after: Range<Int>)? { nil }
}

/// UI-thread-owned dependencies of the currently requested row closures.
/// Dropping a row drops these reads as well as its rendered subtree.
final class LazyRowReadings {
    var rows: [String: Set<ObjectIdentifier>] = [:]
    var states: Set<ObjectIdentifier> {
        rows.values.reduce(into: Set<ObjectIdentifier>()) { $0.formUnion($1) }
    }
}

/// State of a transparent row-source owner, keyed by its structural path in
/// the lazy container. Its lifetime is the source's, not any mounted row's.
@MainActor final class LazySourceOwners {
    private struct Owner {
        let namespace: Int
        let boxes: [String: StateBox]
    }
    private var previous: [[String]: Owner] = [:]
    private var next: [[String]: Owner] = [:]
    private var serial = 0

    func restore(_ source: Node.Stateful, at path: [String]) -> Int {
        let kept = previous[path]
        var boxes: [String: StateBox] = [:]
        for (name, fresh) in source.boxes {
            if let old = kept?.boxes[name] { fresh.adopt(from: old) }
            if let scene = Differ.active?.sceneRecord { (fresh as? SceneClaiming)?.claimScene(scene) }
            boxes[name] = fresh
        }
        if kept == nil { serial += 1 }
        let namespace = kept?.namespace ?? serial
        next[path] = Owner(namespace: namespace, boxes: boxes)
        return namespace
    }

    func finish() {
        previous = next
        next = [:]
    }
}

extension Node {
    /// Layout modifiers on a transparent group belong to each view it emits.
    /// Keep row sources deferred so padding a ForEach does not build its rows
    /// or turn them into overlapping children of one frame's grid cell.
    @MainActor func mappingLayoutLeaves(_ change: @escaping @MainActor (inout Node) -> Void) -> Node {
        guard type == .fragment else {
            var result = self
            change(&result)
            return result
        }
        var result = Node(type: .fragment)
        result.id = id
        result.key = key
        if let elements = lazyElements {
            let mapped: [Element] = elements.map { element in
                if let rows = element as? any LazyRows {
                    return LayoutModifiedRows(rows: rows, change: change)
                }
                return LayoutModifiedElement(element: element, change: change)
            }
            result.lazyContent = .elements(mapped)
            result.producer = { mapped.flatMap { $0.node.asChildren } }
        } else {
            let source = self
            result.producer = {
                source.asChildren.map { $0.mappingLayoutLeaves(change) }
            }
        }
        return result
    }

    /// Opens transparent composition without expanding a row source. The fragment's
    /// writes are retained on each piece, including content added as a slot.
    @MainActor var lazyElements: [Element]? {
        guard type == .fragment, let lazyContent else { return nil }
        var writes = self
        writes.lazyContent = nil
        writes.producer = nil
        writes.children = []

        func dressed(_ node: Node) -> Node {
            var node = node
            for (property, member) in writes.inheritedMembers { node.inherit(property, member: member) }
            node.absorbFragmentWrites(of: writes)
            return node
        }

        var elements: [Element]
        switch lazyContent {
        case .rows(let rows):
            elements = [ModifiedLazyRows(rows: rows, writes: writes)]
        case .elements(let source):
            elements = source.flatMap { element -> [Element] in
                let child = dressed(element.node)
                return child.lazyElements ?? child.asChildren.map { $0 as Element }
            }
        }
        elements += children.flatMap { child -> [Element] in
            let child = dressed(child)
            return child.lazyElements ?? child.asChildren.map { $0 as Element }
        }
        return elements
    }

    /// Opens transparent composition without materializing the row bodies.
    /// A stateful wrapper can participate when its body type promises a row
    /// source. Its own boxes are installed before building the source once.
    @MainActor func unwrappedLazyElements(
        owners: LazySourceOwners,
        path: [String],
        scope baseScope: [(key: ObjectIdentifier, object: AnyObject)]? = nil,
        values baseValues: EnvironmentValues? = nil
    ) -> [Element]? {
        if let direct = lazyElements { return direct }
        let startScope = baseScope ?? Differ.active?.scope ?? []
        let startValues = baseValues ?? Differ.active?.envValues ?? EnvironmentValues()
        if type == .fragment {
            var fragment = self
            fragment.materialize()
            let curScope = startScope + fragment.environments
            let curValues = startValues.overlaid(with: fragment.environmentValues)
            return fragment.children.enumerated().flatMap { index, raw -> [Element] in
                var child = raw
                for (property, member) in fragment.inheritedMembers { child.inherit(property, member: member) }
                child.absorbFragmentWrites(of: fragment)
                return child.unwrappedLazyElements(owners: owners, path: path + ["fragment:\(index)"],
                                                   scope: curScope, values: curValues)
                    ?? child.asChildren.map { $0 as Element }
            }
        }
        guard type == .composed, !stopsFragmentDistribution,
              let stateful = self.stateful, stateful.scene == nil else {
            return nil
        }
        let ownsState = !stateful.boxes.isEmpty
        let promisesLazyRows = stateful.bodyType is any LazyRows.Type
            || (stateful.bodyType as? any LazyRowsSource.Type)?.providesLazyRows == true
        guard !ownsState || (promisesLazyRows && id == nil && session == nil) else { return nil }
        let ownerPath = path + ["key:\(key ?? "")", "body:\(stateful.viewType)"]
        let namespace = ownsState ? owners.restore(stateful, at: ownerPath) : nil
        let curScope = startScope + environments
        let curValues = startValues.overlaid(with: environmentValues)
        stateful.resolve(from: curScope, under: curValues)
        var built = stateful.build()
        var writes = self
        writes.stateful = nil
        for (property, member) in writes.inheritedMembers { built.inherit(property, member: member) }
        built.absorbFragmentWrites(of: writes)
        if let lazy = built.lazyElements {
            return lazy.enumerated().flatMap { index, element -> [Element] in
                if let rows = element as? any LazyRows {
                    // A replacement owner must not inherit another wrapper's
                    // rows just because its model IDs compare equal.
                    if let namespace {
                        return [LazyKeyed(segment: "$source\(namespace)", rows: rows)]
                    }
                    return [rows]
                }
                let child = element.node
                return child.unwrappedLazyElements(owners: owners, path: ownerPath + ["source:\(index)"],
                                                   scope: curScope, values: curValues) ?? [element]
            }
        }
        if built.type == .composed || built.type == .fragment {
            return built.unwrappedLazyElements(owners: owners, path: ownerPath,
                                               scope: curScope, values: curValues)
        }
        return nil
    }
}

private struct LayoutModifiedElement: Element {
    let element: any Element
    let change: @MainActor (inout Node) -> Void

    var node: Node { element.node.mappingLayoutLeaves(change) }
}

/// Retains the original identity index; only requested rows gain the wrapper.
private struct LayoutModifiedRows: LazyRows {
    let rows: any LazyRows
    let change: @MainActor (inout Node) -> Void

    var node: Node {
        var node = Node(type: .fragment)
        node.lazyContent = .rows(self)
        node.producer = { self.lazyChildren }
        return node
    }

    var lazyChildren: [Node] {
        rows.lazyChildren.flatMap { $0.mappingLayoutLeaves(change).asChildren }
    }
    var lazyRowCount: Int { rows.lazyRowCount }
    func lazyRowIdentity(at index: Int) -> String? { rows.lazyRowIdentity(at: index) }
    func lazyRowID(at index: Int) -> AnyHashable? { rows.lazyRowID(at: index) }
    func lazyScrollIdentity(_ id: String) -> String { rows.lazyScrollIdentity(id) }

    func hasSameLazyIdentities(as other: any LazyRows) -> Bool {
        guard let other = other as? Self else { return false }
        return rows.hasSameLazyIdentities(as: other.rows)
    }

    func changedLazyIdentityRanges(comparedTo other: any LazyRows)
        -> (before: Range<Int>, after: Range<Int>)? {
        guard let other = other as? Self else { return nil }
        return rows.changedLazyIdentityRanges(comparedTo: other.rows)
    }

    func lazyRow(at index: Int) -> any Element {
        rows.lazyRow(at: index).node.mappingLayoutLeaves(change)
    }
}

/// Node modifiers describe a fragment once; each requested row takes those writes
/// when it is built. Modifier values change builders, never the identity index.
private struct ModifiedLazyRows: LazyRows {
    let rows: any LazyRows
    let writes: Node

    var node: Node {
        var node = Node(type: .fragment)
        node.lazyContent = .rows(self)
        node.producer = { self.lazyChildren }
        return node
    }

    var lazyChildren: [Node] { rows.lazyChildren.flatMap { dressed($0).asChildren } }
    var lazyRowCount: Int { rows.lazyRowCount }

    func lazyRowIdentity(at index: Int) -> String? { rows.lazyRowIdentity(at: index) }
    func lazyRowID(at index: Int) -> AnyHashable? { rows.lazyRowID(at: index) }
    func lazyScrollIdentity(_ id: String) -> String { rows.lazyScrollIdentity(id) }

    func hasSameLazyIdentities(as other: any LazyRows) -> Bool {
        guard let other = other as? Self else { return false }
        return rows.hasSameLazyIdentities(as: other.rows)
    }

    func changedLazyIdentityRanges(comparedTo other: any LazyRows)
        -> (before: Range<Int>, after: Range<Int>)? {
        guard let other = other as? Self else { return nil }
        return rows.changedLazyIdentityRanges(comparedTo: other.rows)
    }

    func lazyRow(at index: Int) -> any Element { dressed(rows.lazyRow(at: index).node) }

    private func dressed(_ node: Node) -> Node {
        var node = node
        for (property, member) in writes.inheritedMembers { node.inherit(property, member: member) }
        node.absorbFragmentWrites(of: writes)
        return node
    }
}

/// A `LazyRows` under one more path segment - a statement's number, or a
/// branch's name, on the front of every row's key.
struct LazyKeyed: LazyRows {
    let segment: String
    let rows: any LazyRows

    var node: Node {
        var node = Node(type: .fragment)
        node.lazyContent = .rows(self)
        node.producer = { self.lazyChildren }
        return node
    }

    var lazyChildren: [Node] {
        rows.lazyChildren.map { child in
            var child = child
            child.key = child.key.map { "\(segment).\($0)" } ?? segment
            return child
        }
    }

    var lazyRowCount: Int { rows.lazyRowCount }

    func lazyRowIdentity(at index: Int) -> String? {
        rows.lazyRowIdentity(at: index).map { "\(segment).\($0)" }
    }

    func lazyRowID(at index: Int) -> AnyHashable? {
        rows.lazyRowID(at: index).map { AnyHashable(ScopedLazyID(segment: segment, value: $0)) }
    }

    func lazyScrollIdentity(_ id: String) -> String { "\(segment).\(rows.lazyScrollIdentity(id))" }

    func hasSameLazyIdentities(as other: any LazyRows) -> Bool {
        guard let other = other as? Self, segment == other.segment else { return false }
        return rows.hasSameLazyIdentities(as: other.rows)
    }

    func changedLazyIdentityRanges(comparedTo other: any LazyRows)
        -> (before: Range<Int>, after: Range<Int>)? {
        guard let other = other as? Self, segment == other.segment else { return nil }
        return rows.changedLazyIdentityRanges(comparedTo: other.rows)
    }

    /// The row under this segment - the key gains it; a `manual` id is the
    /// author's own name and keeps it.
    func lazyRow(at index: Int) -> any Element {
        SegmentKeyed(segment: segment, raw: rows.lazyRow(at: index))
    }
}

private struct ScopedLazyID: Hashable, CustomStringConvertible {
    let segment: String
    let value: AnyHashable
    var description: String { "\(segment).\(String(describing: value.base))" }
}

/// A lazy row under one more path segment, as `LazyKeyed.lazyRow` wraps it.
private struct SegmentKeyed: Element {
    let segment: String
    let raw: Element

    var node: Node {
        var node = raw.node
        if node.type == .fragment {
            node.materialize()
            node.children = node.children.map { child in
                var child = child
                child.key = child.key.map { "\(segment).\($0)" } ?? segment
                return child
            }
        } else {
            node.key = node.key.map { "\(segment).\($0)" } ?? segment
        }
        return node
    }
}
