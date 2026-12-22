//
//  Stateful.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

// How `@State` on a composed view survives the view being rebuilt: the view
// enters the tree as a placeholder, and the differ adopts the old boxes'
// storage before it builds the body.
// Design: docs/design/core/identity-and-diffing.md#state-survives-a-rebuild

@_spi(Reflection) import Swift

/// What the differ needs of any state box without knowing its value's type.
protocol StateBox: AnyObject {
    /// Takes over `other`'s storage when it is a box of the same value type.
    func adopt(from other: AnyObject)

    /// The storage this box holds after adoption - what says two boxes are one state.
    var lender: AnyObject { get }

    /// Tells the box the property the author declared it as (Builds.swift).
    func named(_ path: String)
}

extension StateBox {
    /// A borrowed value and an author's own class answer to no name.
    func named(_ path: String) {}
}

/// Marks a wrapper whose state is owned elsewhere - `Binding`. The walk stops at
/// one, so borrowed storage is never adopted as the borrower's own.
protocol BorrowedState {
    /// What the wrapper borrows from: the storage behind a whole `@State` and which
    /// part of it, or nothing for a binding made from closures.
    var lends: (lender: AnyObject?, lent: AnyHashable?) { get }
}

/// A lazy row source owns its models, not child view state. Its current row
/// closure is retained by the lazy container and each requested row is scanned
/// when built; recursively reflecting every offscreen model here is wasted work.
protocol LazyRowStateBoundary {}

/// One stored property of a composed view, as the differ can compare it - what
/// decides, beside its reads, whether the view is built again or carried.
/// Design: docs/design/core/identity-and-diffing.md#what-a-view-was-built-with
enum Input {
    /// A value that says whether it equals another.
    case value(any Equatable)

    /// A proven state-free collection. New rows retain its value without
    /// expanding every model into paths; equality is needed only on reuse.
    case plainCollection(Any)

    /// An object, by identity.
    case reference(ObjectIdentifier)

    /// A state lent to the view: the storage it lends, and which part of it.
    case borrowed(ObjectIdentifier, AnyHashable?)

    /// A state the view owns, compared by the storage it holds - AFTER
    /// adoption, which is when the box knows.
    case box(StateBox)

    /// An `@Environment` slot, compared by what it resolved to.
    case slot(EnvironmentSlot)

    /// How many parts a container of values has.
    case parts(Int)

    /// A closure, a built node, anything nothing can compare.
    case opaque

    /// Whether every input matches its predecessor, path for path.
    static func same(
        _ fresh: [(path: String, input: Input)],
        _ kept: [(path: String, input: Input)]
    ) -> Bool {
        guard fresh.count == kept.count else { return false }

        for (now, then) in zip(fresh, kept) {
            guard now.path == then.path, matches(now.input, then.input) else { return false }
        }

        return true
    }

    /// The first input that does not match, by its property's name - the reason an
    /// inspector gives for a build.
    static func difference(
        _ fresh: [(path: String, input: Input)],
        _ kept: [(path: String, input: Input)]
    ) -> String? {
        guard fresh.count == kept.count else { return "set of properties" }

        for (now, then) in zip(fresh, kept) where now.path != then.path
            || !matches(now.input, then.input) {
            let name = BuildScope.readable(now.path)

            if case .opaque = now.input {
                return "\(name), which cannot be compared"
            }

            return name
        }

        return nil
    }

    /// Whether one input matches its predecessor.
    private static func matches(_ now: Input, _ then: Input) -> Bool {
        switch (now, then) {
        case let (.value(a), .value(b)):
            return equal(a, b)
        case let (.plainCollection(a), .plainCollection(b)):
            return plainEqual(a, b)
        case let (.reference(a), .reference(b)):
            return a == b
        case let (.borrowed(a, partA), .borrowed(b, partB)):
            return a == b && partA == partB
        case let (.box(a), .box(b)):
            return a.lender === b.lender
        case let (.slot(a), .slot(b)):
            return a.same(as: b)
        case let (.parts(a), .parts(b)):
            return a == b
        default:
            return false
        }
    }

    private static func plainEqual(_ a: Any, _ b: Any) -> Bool {
        guard ObjectIdentifier(type(of: a)) == ObjectIdentifier(type(of: b)) else { return false }
        if let a = a as? any Equatable, let b = b as? any Equatable { return equal(a, b) }
        let first = Mirror(reflecting: a), second = Mirror(reflecting: b)
        guard first.displayStyle == second.displayStyle,
              first.children.count == second.children.count else { return false }
        if first.children.isEmpty { return first.displayStyle != nil }
        for (left, right) in zip(first.children, second.children) {
            guard left.label == right.label, plainEqual(left.value, right.value) else { return false }
        }
        return true
    }

    /// Equality across the existential, opened on the first value's type.
    private static func equal(_ a: any Equatable, _ b: any Equatable) -> Bool {
        func open<Value: Equatable>(_ a: Value) -> Bool {
            (b as? Value).map { $0 == a } ?? false
        }

        return open(a)
    }
}

/// Every state box and `@Environment` slot a view owns, with its inputs, in one
/// walk. Each box comes back under the path the walk reached it by, which pairs
/// it with its predecessor next render.
/// Design: docs/design/core/identity-and-diffing.md#paths-pair-state
@MainActor func stateParts(
    in value: Any
) -> (
    boxes: [(path: String, box: StateBox)],
    slots: [EnvironmentSlot],
    inputs: [(path: String, input: Input)]
) {
    var boxes: [(path: String, box: StateBox)] = []
    var slots: [EnvironmentSlot] = []
    var inputs: [(path: String, input: Input)] = []
    collectStateParts(in: value, at: "", boxes: &boxes, slots: &slots, inputs: &inputs)
    return (boxes, slots, inputs)
}

@MainActor private func collectStateParts(
    in value: Any,
    at path: String,
    boxes: inout [(path: String, box: StateBox)],
    slots: inout [EnvironmentSlot],
    inputs: inout [(path: String, input: Input)]
) {
    // Prove plain collections before probing for class-bound wrappers. Large
    // value collections need neither object conversion nor per-entry paths
    // merely to discover that none of their records owns dynamic properties.
    if let collection = value as? any PlainStateCollection,
       type(of: collection).hasPlainStateMembers {
        let input: Input = (value as? any Equatable).map { .value($0) } ?? .plainCollection(value)
        inputs.append((path: path, input: input))
        return
    }

    // An aim the view was handed is compared by its box and never adopted; one it
    // declares is `@Aim`'s underscored backing property, adopted like any state.
    if let aim = value as? Aiming, !(path.split(separator: ".").last?.hasPrefix("_") ?? false) {
        inputs.append((path: path, input: .borrowed(ObjectIdentifier(aim.box), nil)))
        return
    }

    if let box = value as? StateBox {
        boxes.append((path: path, box: box))
        box.named(path)
        inputs.append((path: path, input: .box(box)))
        return
    }

    if let slot = value as? EnvironmentSlot {
        slots.append(slot)
        inputs.append((path: path, input: .slot(slot)))
        return
    }

    // A borrowed state is compared by what it borrows from.
    if let borrowed = value as? BorrowedState {
        let lends = borrowed.lends
        inputs.append((
            path: path,
            input: lends.lender.map { .borrowed(ObjectIdentifier($0), lends.lent) } ?? .opaque))
        return
    }

    // A built node is interface, never state, and cannot be compared.
    if value is Node {
        inputs.append((path: path, input: .opaque))
        return
    }

    if let carrier = value as? any ModifierContentCarrier {
        inputs.append((path: "\(path).stamp", input: .reference(ObjectIdentifier(carrier.contentStamp))))
        return
    }

    if value is ModifierContentStamp {
        return
    }

    if value is any LazyRowStateBoundary {
        inputs.append((path: path, input: .opaque))
        return
    }

    // A keyed element carries its builder branch, which tells the arms of an `if`
    // apart, and the type of the view inside.
    if let keyed = value as? Keyed {
        collectStateParts(
            in: keyed.raw,
            at: "\(path).\(keyed.segment)\(storedViewType(of: keyed.raw))",
            boxes: &boxes,
            slots: &slots,
            inputs: &inputs)
        return
    }

    // Equality decides whether a view's body can be carried, but it must not hide the dynamic properties the
    // view owns. Their boxes still adopt the previous storage, and environment slots still resolve and compare.
    if let comparable = value as? any Equatable {
        inputs.append((path: path, input: .value(comparable)))
        if value is any View {
            if let plan = StructFieldPlans.plan(for: type(of: value)) {
                if plan.hasDynamicProperties {
                    var members: [(path: String, input: Input)] = []
                    plan.visit(value, at: path, boxes: &boxes, slots: &slots, inputs: &members)
                    for member in members {
                        switch member.input {
                        case .box, .slot: inputs.append(member)
                        default: break
                        }
                    }
                }
            } else {
                var members: [(path: String, input: Input)] = []
                for (offset, child) in Mirror(reflecting: value).children.enumerated() {
                    collectStateParts(
                        in: child.value,
                        at: "\(path).\(child.label ?? String(offset))\(storedViewType(of: child.value))",
                        boxes: &boxes, slots: &slots, inputs: &members)
                }
                inputs.append(contentsOf: members.filter {
                    switch $0.input {
                    case .box, .slot: true
                    default: false
                    }
                })
            }
        }
        return
    }

    if let plan = StructFieldPlans.plan(for: type(of: value)) {
        if plan.fields.isEmpty {
            inputs.append((path: path, input: .parts(0)))
            return
        }
        inputs.append((path: path, input: .parts(plan.fields.count)))
        plan.visit(value, at: path, boxes: &boxes, slots: &slots, inputs: &inputs)
        return
    }

    let mirror = Mirror(reflecting: value)

    // A reference keeps itself alive; as an input it is the object it is.
    if mirror.displayStyle == .class {
        inputs.append((path: path, input: .reference(ObjectIdentifier(value as AnyObject))))
        return
    }

    let children = Array(mirror.children)

    // A leaf the mirror cannot open - a closure, a metatype - counts as changed; an
    // empty struct or enum is the one value it can be.
    if children.isEmpty {
        inputs.append((path: path, input: mirror.displayStyle == nil ? .opaque : .parts(0)))
        return
    }

    inputs.append((path: path, input: .parts(children.count)))

    // A collection's children have no labels, so their position stands in.
    for (offset, child) in children.enumerated() {
        collectStateParts(
            in: child.value,
            at: "\(path).\(child.label ?? String(offset))\(storedViewType(of: child.value))",
            boxes: &boxes,
            slots: &slots,
            inputs: &inputs)
    }
}

/// Collection element types are checked once from declared field metadata,
/// never inferred from a sample value: an existential, custom mirror or unknown
/// enum can conceal a different State/Environment payload in the next row.
@MainActor private protocol PlainStateCollection {
    static var hasPlainStateMembers: Bool { get }
}

extension Array: PlainStateCollection {
    fileprivate static var hasPlainStateMembers: Bool { PlainStateTypes.contains(Element.self) }
}

extension Dictionary: PlainStateCollection {
    fileprivate static var hasPlainStateMembers: Bool {
        PlainStateTypes.contains(Key.self) && PlainStateTypes.contains(Value.self)
    }
}

@MainActor private enum PlainStateTypes {
    private struct Probe<Member> { let member: Member }
    private static var known: [ObjectIdentifier: Bool] = [:]

    static func contains(_ type: Any.Type) -> Bool {
        let identity = ObjectIdentifier(type)
        if let kept = known[identity] { return kept }
        // A recursive/unknown metadata path always takes the ordinary walk.
        known[identity] = false
        func inspect<Member>(_ type: Member.Type) -> Bool {
            var result = false
            _forEachField(of: Probe<Member>.self) { _, _, declared, kind in
                switch kind {
                case .struct, .tuple, .enum, .optional:
                    break
                default:
                    return false
                }
                if declared is any View.Type || declared is any StateBox.Type
                    || declared is any BorrowedState.Type || declared is any EnvironmentSlot.Type
                    || declared is any Aiming.Type || declared == Keyed.self
                    || declared is any LazyRowStateBoundary.Type { return false }
                if declared is any Equatable.Type { result = true; return true }
                if let collection = declared as? any PlainStateCollection.Type {
                    result = collection.hasPlainStateMembers
                    return result
                }
                guard kind == .struct || kind == .tuple,
                      !(declared is any CustomReflectable.Type) else { return false }
                result = _forEachField(of: declared) { _, _, field, _ in contains(field) }
                return result
            }
            return result
        }
        let result = _openExistential(type, do: inspect)
        known[identity] = result
        return result
    }
}

/// Per-struct compiled field reflection plan built once from Swift field metadata,
/// avoiding `Mirror(reflecting:)`, temporary child arrays, and repeated path string
/// interpolation on every view instantiation.
@MainActor private enum StructFieldPlans {
    private struct Probe<Member> { let member: Member }

    typealias FieldVisitor = @MainActor (
        UnsafeRawPointer,
        String,
        inout [(path: String, box: StateBox)],
        inout [EnvironmentSlot],
        inout [(path: String, input: Input)]
    ) -> Void

    @MainActor final class Plan {
        let hasDynamicProperties: Bool
        let fields: [FieldVisitor]
        private let openAndVisit: @MainActor (
            Any,
            String,
            inout [(path: String, box: StateBox)],
            inout [EnvironmentSlot],
            inout [(path: String, input: Input)]
        ) -> Void

        init(
            hasDynamicProperties: Bool,
            fields: [FieldVisitor],
            openAndVisit: @escaping @MainActor (
                Any,
                String,
                inout [(path: String, box: StateBox)],
                inout [EnvironmentSlot],
                inout [(path: String, input: Input)]
            ) -> Void
        ) {
            self.hasDynamicProperties = hasDynamicProperties
            self.fields = fields
            self.openAndVisit = openAndVisit
        }

        func visit(
            _ value: Any,
            at path: String,
            boxes: inout [(path: String, box: StateBox)],
            slots: inout [EnvironmentSlot],
            inputs: inout [(path: String, input: Input)]
        ) {
            openAndVisit(value, path, &boxes, &slots, &inputs)
        }
    }

    private static var cache: [ObjectIdentifier: Plan?] = [:]

    static func plan(for type: Any.Type) -> Plan? {
        let key = ObjectIdentifier(type)
        if let cached = cache[key] { return cached }
        // Guard against recursive struct metadata lookups.
        cache[key] = .some(nil)
        if type is any CustomReflectable.Type { return nil }

        func build<T>(_ t: T.Type) -> Plan? {
            var isStruct = false
            _ = _forEachField(of: Probe<T>.self) { _, _, _, kind in
                isStruct = (kind == .struct)
                return false
            }
            guard isStruct else { return nil }

            var visitors: [FieldVisitor] = []
            var hasDynamic = false
            var index = 0
            let completed = _forEachField(of: T.self) { namePtr, offset, declared, kind in
                let rawLabel = String(cString: namePtr)
                let label = rawLabel.isEmpty ? String(index) : rawLabel
                index += 1
                let (visitor, fieldDynamic) = makeVisitor(
                    for: declared,
                    kind: kind,
                    offset: offset,
                    label: label)
                visitors.append(visitor)
                if fieldDynamic { hasDynamic = true }
                return true
            }
            guard completed else { return nil }

            let fieldList = visitors
            return Plan(hasDynamicProperties: hasDynamic, fields: fieldList) { value, path, boxes, slots, inputs in
                let typed = value as! T
                withUnsafePointer(to: typed) { ptr in
                    let raw = UnsafeRawPointer(ptr)
                    for visitor in fieldList {
                        visitor(raw, path, &boxes, &slots, &inputs)
                    }
                }
            }
        }

        let built = _openExistential(type, do: build)
        cache[key] = built
        return built
    }

    private static func makeVisitor(
        for declared: Any.Type,
        kind: _MetadataKind,
        offset: Int,
        label: String
    ) -> (FieldVisitor, Bool) {
        let dotLabel = ".\(label)"
        let isUnderscored = label.hasPrefix("_")

        // Function/closure fields are always `.opaque` and never own dynamic state.
        if kind == .function {
            let visitor: FieldVisitor = { _, path, _, _, inputs in
                let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                inputs.append((path: fieldPath, input: .opaque))
            }
            return (visitor, false)
        }

        func open<F>(_ fieldType: F.Type) -> (FieldVisitor, Bool) {
            if let collectionType = F.self as? any PlainStateCollection.Type,
               collectionType.hasPlainStateMembers {
                let isEquatable = F.self is any Equatable.Type
                let visitor: FieldVisitor = { raw, path, _, _, inputs in
                    let val = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee
                    let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                    if isEquatable, let eq = val as? any Equatable {
                        inputs.append((path: fieldPath, input: .value(eq)))
                    } else {
                        inputs.append((path: fieldPath, input: .plainCollection(val)))
                    }
                }
                return (visitor, false)
            }

            if F.self is any Aiming.Type && !isUnderscored {
                let visitor: FieldVisitor = { raw, path, _, _, inputs in
                    let aim = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee as! Aiming
                    let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                    inputs.append((path: fieldPath, input: .borrowed(ObjectIdentifier(aim.box), nil)))
                }
                return (visitor, false)
            }

            if F.self is any StateBox.Type {
                let visitor: FieldVisitor = { raw, path, boxes, _, inputs in
                    let box = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee as! StateBox
                    let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                    boxes.append((path: fieldPath, box: box))
                    box.named(fieldPath)
                    inputs.append((path: fieldPath, input: .box(box)))
                }
                return (visitor, true)
            }

            if F.self is any EnvironmentSlot.Type {
                let visitor: FieldVisitor = { raw, path, _, slots, inputs in
                    let slot = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee as! EnvironmentSlot
                    let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                    slots.append(slot)
                    inputs.append((path: fieldPath, input: .slot(slot)))
                }
                return (visitor, true)
            }

            if F.self is any BorrowedState.Type {
                let visitor: FieldVisitor = { raw, path, _, _, inputs in
                    let borrowed = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee as! BorrowedState
                    let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                    let lends = borrowed.lends
                    inputs.append((
                        path: fieldPath,
                        input: lends.lender.map { .borrowed(ObjectIdentifier($0), lends.lent) } ?? .opaque))
                }
                return (visitor, false)
            }

            if F.self == Node.self {
                let stored = ElementTypeNames.stored(Node.self)
                let rootPath = "\(dotLabel)\(stored)"
                let visitor: FieldVisitor = { _, path, _, _, inputs in
                    let fieldPath = path.isEmpty ? rootPath : path + rootPath
                    inputs.append((path: fieldPath, input: .opaque))
                }
                return (visitor, false)
            }

            if F.self is any ModifierContentCarrier.Type {
                let stampPath = "\(dotLabel).stamp"
                let visitor: FieldVisitor = { raw, path, _, _, inputs in
                    let carrier = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee as! any ModifierContentCarrier
                    let fieldPath = path.isEmpty ? stampPath : path + stampPath
                    inputs.append((path: fieldPath, input: .reference(ObjectIdentifier(carrier.contentStamp))))
                }
                return (visitor, false)
            }

            if F.self == ModifierContentStamp.self {
                let visitor: FieldVisitor = { _, _, _, _, _ in }
                return (visitor, false)
            }

            if F.self is any LazyRowStateBoundary.Type {
                let visitor: FieldVisitor = { _, path, _, _, inputs in
                    let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                    inputs.append((path: fieldPath, input: .opaque))
                }
                return (visitor, false)
            }

            // Plain Equatable value field (Int, String, Double, Bool, UUID, Color, etc.).
            if let _ = F.self as? any Equatable.Type,
               !(F.self is any View.Type),
               F.self != Keyed.self,
               kind != .existential,
               kind != .class {
                let stored = (F.self is any Element.Type) ? ElementTypeNames.stored(F.self) : ""
                let rootPath = stored.isEmpty ? dotLabel : "\(dotLabel)\(stored)"
                let visitor: FieldVisitor = { raw, path, _, _, inputs in
                    let val = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee as! any Equatable
                    let fieldPath = path.isEmpty ? rootPath : path + rootPath
                    inputs.append((path: fieldPath, input: .value(val)))
                }
                return (visitor, false)
            }

            // Plain class reference (e.g. @Observable model or helper object, not StateBox/Slot/Equatable).
            if kind == .class,
               !(F.self is any Equatable.Type),
               !(F.self is any Element.Type) {
                let visitor: FieldVisitor = { raw, path, _, _, inputs in
                    let obj = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee as AnyObject
                    let fieldPath = path.isEmpty ? dotLabel : path + dotLabel
                    inputs.append((path: fieldPath, input: .reference(ObjectIdentifier(obj))))
                }
                return (visitor, false)
            }

            // Fallback to recursive `collectStateParts` for nested structs, Views, Optionals, Enums, existentials, Keyed.
            let isDynamicType = (kind == .existential)
            let staticStored = (!isDynamicType && (F.self is any Element.Type)) ? ElementTypeNames.stored(F.self) : ""
            let staticRootPath = staticStored.isEmpty ? dotLabel : "\(dotLabel)\(staticStored)"
            let fieldDynamic = !PlainStateTypes.contains(F.self)
            let visitor: FieldVisitor = { raw, path, boxes, slots, inputs in
                let val = raw.advanced(by: offset).assumingMemoryBound(to: F.self).pointee
                let fieldPath: String
                if isDynamicType {
                    fieldPath = "\(path)\(dotLabel)\(storedViewType(of: val))"
                } else {
                    fieldPath = path.isEmpty ? staticRootPath : path + staticRootPath
                }
                collectStateParts(in: val, at: fieldPath, boxes: &boxes, slots: &slots, inputs: &inputs)
            }
            return (visitor, fieldDynamic)
        }

        return _openExistential(declared, do: open)
    }
}

/// The type of a stored view, in brackets after the property holding it, so one
/// property holding different views gives different paths. Module-qualified.
@MainActor private func storedViewType(of value: Any) -> String {
    value is Element ? ElementTypeNames.stored(type(of: value)) : ""
}

/// Type metadata is process-lifetime data. Repeated file rows share their
/// generic view types; do not repeatedly format/demangle the same large names
/// while scanning each row's stored properties. Cache names, never view values
/// or their state, so identity paths remain exactly the same strings.
@MainActor enum ElementTypeNames {
    private static var names: [ObjectIdentifier: (qualified: String, stored: String)] = [:]

    private static func entry(_ type: Any.Type) -> (qualified: String, stored: String) {
        let key = ObjectIdentifier(type)
        if let cached = names[key] { return cached }
        let name = String(reflecting: type)
        let entry = (qualified: name, stored: "(\(name))")
        names[key] = entry
        return entry
    }

    static func qualified(_ type: Any.Type) -> String { entry(type).qualified }
    static func stored(_ type: Any.Type) -> String { entry(type).stored }
}

extension Node {
    /// A subtree nobody has built yet, and what it takes to build it right.
    final class Stateful {
        /// The composed view's module-qualified type, which decides whose state it keeps.
        let viewType: String

        /// The state boxes the fresh view owns, under the paths the walk found them at.
        let boxes: [(path: String, box: StateBox)]

        /// The `@Environment` slots, filled before the body builds
        /// (Environment.swift).
        let slots: [EnvironmentSlot]

        /// What the view was built with, compared against last render's to decide whether
        /// it is built or carried.
        let inputs: [(path: String, input: Input)]

        /// Builds the subtree - after the boxes have adopted their predecessors' storage.
        let build: () -> Node

        /// The composed body's declared type; lazy containers use it to
        /// recognize deferred sources without trying unrelated stateful bodies.
        let bodyType: Any.Type

        /// The scene this view is, where it is one (SceneRecord.swift).
        let scene: SceneRecord?

        init(
            viewType: String,
            boxes: [(path: String, box: StateBox)],
            slots: [EnvironmentSlot],
            inputs: [(path: String, input: Input)],
            build: @escaping () -> Node,
            bodyType: Any.Type,
            scene: SceneRecord?
        ) {
            self.viewType = viewType
            self.boxes = boxes
            self.slots = slots
            self.inputs = inputs
            self.build = build
            self.bodyType = bodyType
            self.scene = scene
        }

        /// Fills every slot with the nearest provided object of its type, and
        /// every keyed slot from the values above it; a slot nobody provided
        /// for is left for its read to report.
        func resolve(
            from scope: [(key: ObjectIdentifier, object: AnyObject)],
            under values: EnvironmentValues
        ) {
            for slot in slots {
                slot.fill(values: values)
                if let found = scope.last(where: { $0.key == slot.wants }) {
                    slot.fill(found.object)
                }
            }
        }

        /// Builds the subtree and lands what the author wrote on the view onto its
        /// root - or onto each of them, when the body is a fragment of several.
        func expand(over written: Node) -> Node {
            var node: Node
            if let layout = written.lazyGridSectionLayout, let section = written.buildLazyGridSection {
                node = section(layout)
            } else {
                node = build()
            }
            if node.type == .fragment { node.materialize() }
            if node.id != nil {
                node = Node(type: .fragment, children: [node])
            }
            if node.type == .fragment, node.children.count > 1, written.lazyIdentity != nil,
               let stack = written.props[.lazyRowStack]?.numbers, !stack.isEmpty {
                let isHorizontal = stack[0] == 1
                let alignRaw = stack.count > 1 ? Int32(stack[1]) : nil
                let align = alignRaw.flatMap(AxisAlignment.init(rawValue:))
                let children = node.asChildren.map { child -> Node in
                    var child = child
                    if let align {
                        if isHorizontal {
                            if child.props[.verticalAlignment] == nil {
                                child.write(ViewContract.verticalAlignment,
                                            child.props[.maximumHeight]?.number == .infinity ? .fill : align)
                            }
                        } else if child.props[.horizontalAlignment] == nil {
                            child.write(ViewContract.horizontalAlignment,
                                        child.props[.maximumWidth]?.number == .infinity ? .fill : align)
                        }
                    }
                    return child
                }
                node.type = isHorizontal ? .hStack : .vStack
                node.children = children
                node.adoptLazyRowTransition()
                if stack.count > 2 { node.write(StackBaseContract.spacing, stack[2]) }
            }
            for (property, member) in written.inheritedMembers {
                node.inherit(property, member: member)
            }
            node.hasExplicitFontBasis = node.hasExplicitFontBasis || written.hasExplicitFontBasis
            node.lazyIdentity = written.lazyIdentity ?? node.lazyIdentity
            if node.type == .composed || node.type == .fragment {
                node.lazyGridSectionLayout = written.lazyGridSectionLayout
            }

            // A fragment keeps no element of its own to write on: what the author
            // wrote on the view lands on each child the body splices in.
            if node.type == .fragment {
                node.environments = written.environments + node.environments
                node.environmentValues = node.environmentValues.overlaid(with: written.environmentValues)
                node.focusedValues = node.focusedValues.overlaid(with: written.focusedValues)
                node.sceneFocusedValues = node.sceneFocusedValues.overlaid(with: written.sceneFocusedValues)

                // A body of one view is that view: it stands in the view's
                // place, taking what the body's root itself carried - a
                // `.verticalAlignment` written on a TupleView - onto the one
                // child, under what the placeholder wrote. A fragment of
                // several stays a fragment: the differ lands its writes on
                // the children when it splices them in.
                if node.children.count == 1, node.children[0].id == nil {
                    var child = node.children[0]
                    child.absorbFragmentWrites(of: node, environments: false)
                    child = landing(child, written: written)
                    if let nodeRare = node.rare {
                        if !nodeRare.environments.isEmpty {
                            child.environments = nodeRare.environments + child.environments
                        }
                        if !nodeRare.environmentValues.isEmpty {
                            child.environmentValues = child.environmentValues.overlaid(with: nodeRare.environmentValues)
                        }
                        if !nodeRare.focusedValues.isEmpty {
                            child.focusedValues = child.focusedValues.overlaid(with: nodeRare.focusedValues)
                        }
                        if !nodeRare.sceneFocusedValues.isEmpty {
                            child.sceneFocusedValues = child.sceneFocusedValues.overlaid(with: nodeRare.sceneFocusedValues)
                        }
                    }
                    node = child
                    return node
                }

                var childWritten = written
                if node.children.count == 1 {
                    // A key in this body belongs to its child. The composed
                    // view itself keeps the identity its parent gave it.
                    node.id = written.id
                    node.key = written.key
                    childWritten.id = nil
                    childWritten.key = nil
                }
                if let src = written.rare {
                    if !src.preferenceObservers.isEmpty {
                        childWritten.preferenceObservers = []
                        node.preferenceObservers += src.preferenceObservers
                    }
                    if !src.preferenceTransforms.isEmpty {
                        childWritten.preferenceTransforms = []
                        node.preferenceTransforms += src.preferenceTransforms
                    }
                }
                node.children = node.children.map { landing($0, written: childWritten) }
                return node
            }

            if !written.props.isEmpty {
                node.props.merge(written.props) { _, wrote in wrote }
            }
            if let src = written.rare {
                if !src.environments.isEmpty {
                    node.environments = src.environments + node.environments
                }
                if !src.environmentValues.isEmpty {
                    node.environmentValues = node.environmentValues.overlaid(with: src.environmentValues)
                }
                if !src.focusedValues.isEmpty {
                    node.focusedValues = node.focusedValues.overlaid(with: src.focusedValues)
                }
                if !src.sceneFocusedValues.isEmpty {
                    node.sceneFocusedValues = node.sceneFocusedValues.overlaid(with: src.sceneFocusedValues)
                }
                if let writtenAnim = src.animation {
                    node.animation = AnimationPlan.merged(node.animation, under: writtenAnim)
                }

                if !src.events.isEmpty {
                    for (name, handler) in src.events.sorted(by: { $0.key < $1.key }) {
                        if name == .tapGesture, !src.tapGestures.isEmpty { continue }
                        node.addHandler(name, handler)
                    }
                }
                if !src.syncEvents.isEmpty {
                    for (name, handler) in src.syncEvents.sorted(by: { $0.key < $1.key }) {
                        node.addSyncHandler(name, handler)
                    }
                }
                if !src.tapGestures.isEmpty {
                    node.mergeTapGestures(src.tapGestures)
                }

                // Its own watches first, then what was written on it - one order every render.
                if !src.watches.isEmpty { node.watches += src.watches }

                // And its lifetime handlers, in the same order (Lifetime.swift).
                if !src.created.isEmpty { node.created += src.created }
                if !src.destroying.isEmpty { node.destroying += src.destroying }
                if !src.tasks.isEmpty { node.tasks += src.tasks }

                // Preferences written on a composed view belong to its body's
                // root, just like its events. Dropping these loses both the
                // Text.LayoutKey reader and the selection anchors above it.
                node.absorbPreferenceWrites(of: written)
            }

            // And slot children written on it - a `.contextMenu` - after its own.
            if !written.children.isEmpty { node.children += written.children }

            if written.id != nil {
                node.id = written.id
                node.isForEachIdentity = written.isForEachIdentity
            }
            node.key = written.key ?? node.key
            return node
        }

        /// `written` landed on one child of a fragment: the same merge `expand`
        /// runs on a single root, except the view's key scopes the child's.
        private func landing(_ child: Node, written: Node) -> Node {
            var child = child
            if !written.props.isEmpty {
                child.props.merge(written.props) { _, wrote in wrote }
            }
            if let src = written.rare {
                if let writtenAnim = src.animation {
                    child.animation = AnimationPlan.merged(child.animation, under: writtenAnim)
                }

                if !src.events.isEmpty {
                    for (name, handler) in src.events.sorted(by: { $0.key < $1.key }) {
                        if name == .tapGesture, !src.tapGestures.isEmpty { continue }
                        child.addHandler(name, handler)
                    }
                }
                if !src.syncEvents.isEmpty {
                    for (name, handler) in src.syncEvents.sorted(by: { $0.key < $1.key }) {
                        child.addSyncHandler(name, handler)
                    }
                }
                if !src.tapGestures.isEmpty {
                    child.mergeTapGestures(src.tapGestures)
                }

                if !src.watches.isEmpty { child.watches += src.watches }
                if !src.created.isEmpty { child.created += src.created }
                if !src.destroying.isEmpty { child.destroying += src.destroying }
                if !src.tasks.isEmpty { child.tasks += src.tasks }
                child.absorbPreferenceWrites(of: written)
                if let lazyId = src.lazyIdentity { child.lazyIdentity = lazyId }
                if child.session == nil, let session = src.session { child.session = session }
            }
            if !written.children.isEmpty { child.children += written.children }
            if child.type == .composed || child.type == .fragment {
                let gridLayout = written.rare?.lazyGridSectionLayout
                if gridLayout != nil || child.rare?.lazyGridSectionLayout != nil {
                    child.lazyGridSectionLayout = gridLayout
                }
            }
            if written.id != nil {
                child.id = written.id
                child.isForEachIdentity = written.isForEachIdentity
            }
            child.key = written.key.map { scope in
                child.key.map { "\(scope).\($0)" } ?? scope
            } ?? child.key
            return child
        }
    }

    /// This node with every placeholder built, recursively, with no state carried
    /// over - for tests that read a tree structurally, resolving the standard
    /// environment as a render does.
    var built: Node { built(within: StandardEnvironment.scope, under: EnvironmentValues()) }

    /// The same, resolving `@Environment` from `scope` and `values` as a render
    /// at this place would.
    func built(
        within scope: [(key: ObjectIdentifier, object: AnyObject)],
        under values: EnvironmentValues
    ) -> Node {
        var node = self
        var scope = scope
        var values = values.overlaid(with: node.environmentValues)
        scope.append(contentsOf: node.environments)
        var kept: [Stateful] = []

        while true {
            if let stateful = node.stateful {
                stateful.resolve(from: scope, under: values)
                kept.append(stateful)
                node = stateful.expand(over: node)
                values = values.overlaid(with: node.environmentValues)
                scope.append(contentsOf: node.environments)
                continue
            }

            break
        }

        node.keptState = kept
        node.materialize()
        node.resolveEnabled(in: values)
        node.resolveControlStyle(in: scope)
        node.children = node.children.map { $0.built(within: scope, under: values) }
        return node
    }

    /// A placeholder for a composed view, expanded by the differ before anything is
    /// sent.
    ///
    /// - Parameter scene: the scene this view is, where it is one.
    @MainActor static func composed(
        _ view: Any,
        type: String,
        scene: SceneRecord? = nil,
        bodyType: Any.Type = Never.self,
        build: @escaping () -> Node
    ) -> Node {
        var node = Node(type: .composed)
        let parts = stateParts(in: view)
        node.stateful = Stateful(
            viewType: type,
            boxes: parts.boxes,
            slots: parts.slots,
            inputs: parts.inputs,
            build: build,
            bodyType: bodyType,
            scene: scene)
        return node
    }
}

extension NodeType {
    /// The differ's placeholder for a composed view. It never crosses to a host, so
    /// no contract declares it.
    static let composed = NodeType("Composed")

    /// A transparent group - a `TupleView`, `Group`, `ForEach` or `EmptyView`: the
    /// differ splices its children into the parent element's own, so it never
    /// crosses to a host either.
    static let fragment = NodeType("Fragment")
}

extension Node {
    /// This node spliced into a parent's child list: a fragment's children
    /// with the fragment's per-child writes landed on each, any other node
    /// itself. The spread recurses, so a fragment among the children hands
    /// its own writes on down rather than dropping them.
    var asChildren: [Node] {
        guard type == .fragment else { return [self] }

        var fragment = self
        fragment.materialize()
        return fragment.children.flatMap { child -> [Node] in
            var child = child
            child.absorbFragmentWrites(of: fragment)
            return child.asChildren
        }
    }

    /// What a fragment writes on each child it stands for. A fragment keeps
    /// no element of its own, so a modifier on it lands on the children it
    /// splices in - the fragment's own answer winning where both wrote the
    /// same thing, the child's where it wrote alone. `environments` spreads
    /// the fragment's scopes onto the child too; false where the differ has
    /// them in scope already.
    mutating func absorbFragmentWrites(of fragment: Node, environments: Bool = true) {
        if fragment.hasExplicitFontBasis { hasExplicitFontBasis = true }
        if !fragment.props.isEmpty {
            props.merge(fragment.props) { _, wrote in wrote }
        }
        guard let src = fragment.rare else { return }
        if let lazyId = src.lazyIdentity { lazyIdentity = lazyId }
        if (type == .composed || type == .fragment), let gridLayout = src.lazyGridSectionLayout {
            lazyGridSectionLayout = gridLayout
        }
        if let fragAnim = src.animation {
            animation = AnimationPlan.merged(animation, under: fragAnim)
        }

        if !src.events.isEmpty {
            for (name, handler) in src.events.sorted(by: { $0.key < $1.key }) {
                if name == .tapGesture, !src.tapGestures.isEmpty { continue }
                addHandler(name, handler)
            }
        }
        if !src.syncEvents.isEmpty {
            for (name, handler) in src.syncEvents.sorted(by: { $0.key < $1.key }) {
                addSyncHandler(name, handler)
            }
        }
        if !src.tapGestures.isEmpty {
            mergeTapGestures(src.tapGestures)
        }

        if !src.watches.isEmpty { watches += src.watches }
        if !src.created.isEmpty { created += src.created }
        if !src.destroying.isEmpty { destroying += src.destroying }
        if !src.tasks.isEmpty { tasks += src.tasks }

        // Its published bags too: a fragment owns no element, so a
        // `.focusedValue` written through it lands on the children it stands
        // for.
        if !src.focusedValues.isEmpty {
            focusedValues = focusedValues.overlaid(with: src.focusedValues)
        }
        if !src.sceneFocusedValues.isEmpty {
            sceneFocusedValues = sceneFocusedValues.overlaid(with: src.sceneFocusedValues)
        }

        absorbPreferenceWrites(of: fragment)
        if !src.layoutValues.isEmpty {
            layoutValues.merge(src.layoutValues) { _, wrote in wrote }
        }
        if !src.destinations.isEmpty {
            destinations.merge(src.destinations) { _, wrote in wrote }
        }
        if itemDestination == nil, let dest = src.itemDestination { itemDestination = dest }
        if textRenderer == nil, let renderer = src.textRenderer { textRenderer = renderer }
        if customLayout == nil, let layout = src.customLayout { customLayout = layout }

        if environments {
            if !src.environments.isEmpty {
                self.environments = src.environments + self.environments
            }
            if !src.environmentValues.isEmpty {
                environmentValues = environmentValues.overlaid(with: src.environmentValues)
            }
        }

        if session == nil, let fragSession = src.session { session = fragSession }
        if aim == nil, let fragAim = src.aim { aim = fragAim }
    }

    /// Preference metadata follows the same root as the modifier's frame
    /// handlers, through both composed views and transparent fragments.
    mutating func absorbPreferenceWrites(of written: Node) {
        guard let src = written.rare else { return }
        if !src.preferenceSeeds.isEmpty {
            preferenceSeeds = src.preferenceSeeds + preferenceSeeds
        }
        if !src.anchorBoxes.isEmpty {
            anchorBoxes = src.anchorBoxes + anchorBoxes
        }
        if !src.preferenceObservers.isEmpty {
            preferenceObservers += src.preferenceObservers
        }
        if !src.preferenceTransforms.isEmpty {
            preferenceTransforms += src.preferenceTransforms
        }
    }
}
