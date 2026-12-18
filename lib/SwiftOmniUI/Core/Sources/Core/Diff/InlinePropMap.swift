//
//  InlinePropMap.swift
//  SwiftOmniUI
//
//  Zero-heap-allocation inline small-map for `Node.props`, `RenderedNode.props`,
//  `SlotArena.props`, and `MountedElement.properties`.
//  Stores up to 4 `(Prop, PropValue)` entries inline (covering ~95% of SwiftUI nodes
//  with zero heap allocation and zero SipHash overhead), spilling to a CoW
//  `[Prop: PropValue]` dictionary only when a node exceeds 4 properties.
//

public struct InlinePropMap: Sequence, Equatable, Sendable, ExpressibleByDictionaryLiteral {
    // 0..4 = inline count; -1 = spilled to `overflow`
    private var countOrSpill: Int8 = 0
    private var e0: (Prop, PropValue)?
    private var e1: (Prop, PropValue)?
    private var e2: (Prop, PropValue)?
    private var e3: (Prop, PropValue)?
    private var overflow: [Prop: PropValue]?

    @inline(__always)
    public init() {}

    public init(_ dict: [Prop: PropValue]) {
        if dict.isEmpty { return }
        if dict.count <= 4 {
            for (k, v) in dict {
                self[k] = v
            }
        } else {
            countOrSpill = -1
            overflow = dict
        }
    }

    public init(dictionaryLiteral elements: (Prop, PropValue)...) {
        if elements.isEmpty { return }
        if elements.count <= 4 {
            for (k, v) in elements {
                self[k] = v
            }
        } else {
            var dict: [Prop: PropValue] = Dictionary(minimumCapacity: elements.count)
            for (k, v) in elements { dict[k] = v }
            countOrSpill = -1
            overflow = dict
        }
    }

    @inline(__always)
    public var isEmpty: Bool {
        countOrSpill == 0 || (countOrSpill < 0 && (overflow?.isEmpty ?? true))
    }

    @inline(__always)
    public var count: Int {
        countOrSpill >= 0 ? Int(countOrSpill) : (overflow?.count ?? 0)
    }

    @inline(__always)
    public subscript(_ key: Prop) -> PropValue? {
        get {
            let n = countOrSpill
            if n == 0 { return nil }
            if n < 0 { return overflow?[key] }
            let target = key.rawNumber
            if let a = e0, a.0.rawNumber == target { return a.1 }
            if n == 1 { return nil }
            if let b = e1, b.0.rawNumber == target { return b.1 }
            if n == 2 { return nil }
            if let c = e2, c.0.rawNumber == target { return c.1 }
            if n == 3 { return nil }
            if let d = e3, d.0.rawNumber == target { return d.1 }
            return nil
        }
        set {
            guard let newValue else {
                _ = removeValue(forKey: key)
                return
            }
            let n = countOrSpill
            if n < 0 {
                overflow![key] = newValue
                return
            }
            let target = key.rawNumber
            if n >= 1, let a = e0, a.0.rawNumber == target { e0 = (key, newValue); return }
            if n >= 2, let b = e1, b.0.rawNumber == target { e1 = (key, newValue); return }
            if n >= 3, let c = e2, c.0.rawNumber == target { e2 = (key, newValue); return }
            if n >= 4, let d = e3, d.0.rawNumber == target { e3 = (key, newValue); return }
            switch n {
            case 0:
                e0 = (key, newValue)
                countOrSpill = 1
            case 1:
                e1 = (key, newValue)
                countOrSpill = 2
            case 2:
                e2 = (key, newValue)
                countOrSpill = 3
            case 3:
                e3 = (key, newValue)
                countOrSpill = 4
            default:
                var dict: [Prop: PropValue] = Dictionary(minimumCapacity: 8)
                if let a = e0 { dict[a.0] = a.1 }
                if let b = e1 { dict[b.0] = b.1 }
                if let c = e2 { dict[c.0] = c.1 }
                if let d = e3 { dict[d.0] = d.1 }
                dict[key] = newValue
                e0 = nil; e1 = nil; e2 = nil; e3 = nil
                overflow = dict
                countOrSpill = -1
            }
        }
    }

    @discardableResult
    public mutating func removeValue(forKey key: Prop) -> PropValue? {
        let n = countOrSpill
        if n == 0 { return nil }
        if n < 0 { return overflow?.removeValue(forKey: key) }
        let target = key.rawNumber
        if n >= 1, let a = e0, a.0.rawNumber == target {
            let old = a.1
            switch n {
            case 1: e0 = nil
            case 2: e0 = e1; e1 = nil
            case 3: e0 = e2; e2 = nil
            default: e0 = e3; e3 = nil
            }
            countOrSpill = n - 1
            return old
        }
        if n >= 2, let b = e1, b.0.rawNumber == target {
            let old = b.1
            switch n {
            case 2: e1 = nil
            case 3: e1 = e2; e2 = nil
            default: e1 = e3; e3 = nil
            }
            countOrSpill = n - 1
            return old
        }
        if n >= 3, let c = e2, c.0.rawNumber == target {
            let old = c.1
            if n == 3 { e2 = nil } else { e2 = e3; e3 = nil }
            countOrSpill = n - 1
            return old
        }
        if n >= 4, let d = e3, d.0.rawNumber == target {
            let old = d.1
            e3 = nil
            countOrSpill = 3
            return old
        }
        return nil
    }

    public mutating func removeAll(keepingCapacity: Bool = false) {
        countOrSpill = 0
        e0 = nil; e1 = nil; e2 = nil; e3 = nil
        if !keepingCapacity { overflow = nil } else { overflow?.removeAll(keepingCapacity: true) }
    }

    public func mapValues(_ transform: (PropValue) throws -> PropValue) rethrows -> InlinePropMap {
        let n = countOrSpill
        if n == 0 { return InlinePropMap() }
        if n < 0 {
            var copy = InlinePropMap()
            copy.countOrSpill = -1
            copy.overflow = try overflow?.mapValues(transform)
            return copy
        }
        var copy = InlinePropMap()
        copy.countOrSpill = n
        if let a = e0 { copy.e0 = (a.0, try transform(a.1)) }
        if let b = e1 { copy.e1 = (b.0, try transform(b.1)) }
        if let c = e2 { copy.e2 = (c.0, try transform(c.1)) }
        if let d = e3 { copy.e3 = (d.0, try transform(d.1)) }
        return copy
    }

    public mutating func merge(
        _ other: InlinePropMap,
        uniquingKeysWith combine: (PropValue, PropValue) throws -> PropValue
    ) rethrows {
        for (k, v) in other {
            if let existing = self[k] {
                self[k] = try combine(existing, v)
            } else {
                self[k] = v
            }
        }
    }

    public mutating func merge(
        _ other: [Prop: PropValue],
        uniquingKeysWith combine: (PropValue, PropValue) throws -> PropValue
    ) rethrows {
        for (k, v) in other {
            if let existing = self[k] {
                self[k] = try combine(existing, v)
            } else {
                self[k] = v
            }
        }
    }

    public func asDictionary() -> [Prop: PropValue] {
        let n = countOrSpill
        if n == 0 { return [:] }
        if n < 0 { return overflow ?? [:] }
        var dict: [Prop: PropValue] = Dictionary(minimumCapacity: Int(n))
        if let a = e0 { dict[a.0] = a.1 }
        if let b = e1 { dict[b.0] = b.1 }
        if let c = e2 { dict[c.0] = c.1 }
        if let d = e3 { dict[d.0] = d.1 }
        return dict
    }

    // MARK: - Sequence, Keys, Values

    public struct Iterator: IteratorProtocol {
        private let map: InlinePropMap
        private var index: Int8 = 0
        private var dictIter: Dictionary<Prop, PropValue>.Iterator?

        init(_ map: InlinePropMap) {
            self.map = map
            if map.countOrSpill < 0 {
                self.dictIter = map.overflow?.makeIterator()
            }
        }

        public mutating func next() -> (key: Prop, value: PropValue)? {
            if map.countOrSpill < 0 {
                return dictIter?.next()
            }
            guard index < map.countOrSpill else { return nil }
            let cur = index
            index += 1
            switch cur {
            case 0: return map.e0.map { (key: $0.0, value: $0.1) }
            case 1: return map.e1.map { (key: $0.0, value: $0.1) }
            case 2: return map.e2.map { (key: $0.0, value: $0.1) }
            case 3: return map.e3.map { (key: $0.0, value: $0.1) }
            default: return nil
            }
        }
    }

    public func makeIterator() -> Iterator { Iterator(self) }

    public struct Keys: Sequence {
        private let map: InlinePropMap
        init(_ map: InlinePropMap) { self.map = map }

        public struct Iterator: IteratorProtocol {
            private var inner: InlinePropMap.Iterator
            init(_ map: InlinePropMap) { self.inner = map.makeIterator() }
            public mutating func next() -> Prop? { inner.next()?.key }
        }

        public func makeIterator() -> Iterator { Iterator(map) }
        public var count: Int { map.count }
        public var isEmpty: Bool { map.isEmpty }
        public func contains(_ key: Prop) -> Bool { map[key] != nil }
    }

    public struct Values: Sequence {
        private let map: InlinePropMap
        init(_ map: InlinePropMap) { self.map = map }

        public struct Iterator: IteratorProtocol {
            private var inner: InlinePropMap.Iterator
            init(_ map: InlinePropMap) { self.inner = map.makeIterator() }
            public mutating func next() -> PropValue? { inner.next()?.value }
        }

        public func makeIterator() -> Iterator { Iterator(map) }
        public var count: Int { map.count }
        public var isEmpty: Bool { map.isEmpty }
    }

    public var keys: Keys { Keys(self) }
    public var values: Values { Values(self) }

    public var first: (key: Prop, value: PropValue)? {
        var it = makeIterator()
        return it.next()
    }

    // MARK: - Equatable

    public static func == (lhs: InlinePropMap, rhs: InlinePropMap) -> Bool {
        if lhs.count != rhs.count { return false }
        if lhs.isEmpty { return true }
        if lhs.countOrSpill < 0 && rhs.countOrSpill < 0 {
            return lhs.overflow == rhs.overflow
        }
        for (k, v) in lhs {
            if rhs[k] != v { return false }
        }
        return true
    }
}
