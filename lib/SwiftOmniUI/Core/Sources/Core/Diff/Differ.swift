//
//  Differ.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// The differ: what a render built, walked against the tree the host holds, with
// only the differences packed into a `HostPatch`. Element ids and handler ids
// are allocated here, because both outlive the tree that made them.
// Design: docs/design/core/identity-and-diffing.md#keys

/// Lightweight result returned up the diff recursion — zero heap allocations.
struct DiffResult {
    let node: RenderedNode
    let changed: Bool
    let layoutTransition: HostLayoutMotion?
}

/// Flat child-reconciliation summary returned from `reconcileChildren`.
struct ChildrenDiffResult {
    let children: [RenderedNode]
    let childSlots: [SlotId]
    let idsArranged: Bool
    let anyChildChanged: Bool
    let anyExistingChildChanged: Bool
    let lastLayoutTransition: HostLayoutMotion?
}

/// Walks the authored tree against the rendered one and mutates `arena` in-place.
/// Design: docs/design/core/identity-and-diffing.md#what-a-walk-keeps
final class Differ {
    /// Flat SoA arena holding all live mounted slots and per-frame incremental deltas.
    let arena = SlotArena()

    /// The next element id. Never reset, not even by a resync.
    /// Design: docs/design/core/identity-and-diffing.md#ids-are-never-reused
    private var nextElementId = 1

    /// The next handler id, under the same rule.
    private var nextHandlerId = 1

    /// Which walk this is, so an aim knows one walk from the next.
    private(set) var walkStamp = 0

    /// Whether this walk describes every element in full, for a resync.
    /// Design: docs/design/core/identity-and-diffing.md#a-resync-keeps-matching
    private(set) var describeAll = false

    /// How a changed value animates where its element says nothing else.
    var animation: Animation = .none

    /// The transaction the writes this render answers ran under - what
    /// `withAnimation` and `withTransaction` left for it; nil by default.
    var transaction: Transaction?

    /// The states written since the tree the host holds was built.
    private(set) var changed: Set<ObjectIdentifier> = []
    /// The dirty epoch whose paths this clean walk visits: a node is in the walk
    /// only while its `dirtyEpoch` equals it. Nil walk (a fresh description) sets a
    /// value no node carries, so the walk reaches nothing by that gate.
    /// Design: docs/design/core/incremental-invalidation.md
    private var walkEpoch = -1

    /// What each changed state is called, for `debugInfo()` (Builds.swift).
    var named: [ObjectIdentifier: String] = [:]

    /// The code objects a host pulls by element id - a `CustomLayout`'s
    /// layout box and the `.layoutValue` tags a child carries. They ride the
    /// node, never the wire; the element's number is how the host asks.
    var codeObjects: [ElementId: NodeCode] = [:]

    /// The nearest custom container owns its descendants' layout-value changes.
    /// These sets last one walk and never cause unrelated layouts to rebuild.
    var customLayoutOwners: [ElementId] = []
    var customLayoutsWithChangedValues: Set<ElementId> = []

    func withCustomLayoutOwner<Result>(_ id: ElementId?, _ body: () -> Result) -> Result {
        guard let id else { return body() }
        customLayoutOwners.append(id)
        defer { customLayoutOwners.removeLast() }
        return body()
    }

    /// The handlers this walk found to run - `.onChanged`, `.onAppear` - in order.
    /// Design: docs/design/core/render.md#handlers-in-the-message
    var fired: [EventHandler] = []

    /// The `.onDisappear` handlers of what this walk let go, innermost first.
    private var leaving: [EventHandler] = []

    /// The environments in scope where the walk stands, nearest last.
    var scope: [(key: ObjectIdentifier, object: AnyObject)] = [] {
        didSet { scopeVersion &+= 1 }
    }
    private(set) var scopeVersion = 0
    var cachedScopeVersion = -1
    var cachedScopeSnapshot: ScopeSnapshot = .empty
    var baseScopeSnapshot: ScopeSnapshot?
    var baseScopeVersion = -1

    /// The keyed environment values in scope where the walk stands - what
    /// `.environment(\.key, _)` wrote on the elements above.
    var envValues = EnvironmentValues()

    /// Whether the walk stands inside a `.focusedValue` publisher - any
    /// element there may be the one holding the keyboard focus, so each
    /// reports the platform's moves to `focusStore`.
    var inFocusedScope = false

    /// The focused element and the values its chain publishes - what
    /// `@FocusedValue` slots resolve from, offered through `scope` like the
    /// standard environment objects (FocusedValueStore.swift).
    let focusStore = FocusedValueStore()

    /// The composed views whose bodies the walk is inside, outermost first.
    var bodies: [String] = []

    /// What every live element's events run, kept between renders.
    /// Design: docs/design/core/identity-and-diffing.md#handlers-and-their-ids
    var handlers: [Int: EventHandler] = [:]

    /// Synchronous engine event handlers invoked inline on the UI thread without a `Task`.
    var syncHandlers: [Int: SyncEventHandler] = [:]

    /// The scene the walk is inside; `Scenes.building` follows it.
    var sceneRecord: SceneRecord? {
        didSet { Scenes.shared.building = sceneRecord }
    }

    /// The `.scene` nodes the walk is inside, innermost last - what a scene's
    /// `.focusedSceneValue` fold reads while the scene is still being built.
    var sceneNodes: [(id: String, node: Node)] = []

    /// Active differ during a reconcile/revisit walk on the UI thread, allowing
    /// lazy containers to resolve `@Environment` on transparent stateless wrappers.
    nonisolated(unsafe) static weak var active: Differ?

    /// The tree this walk was given, where it was given one - what a
    /// `.focusedSceneValue` read folds before the rendered tree lands.
    /// Nil on the clean walk, which folds `lastRendered` instead.
    var authoredRoot: Node?

    /// Reconciles the tree just built directly into `arena` with zero `HostPatch` allocations.
    func reconcileSlot(
        _ rendered: RenderedNode?,
        with tree: Node,
        describeAll: Bool = false,
        changed: Set<ObjectIdentifier> = []
    ) -> RenderedNode {
        let previousActive = Self.active
        Self.active = self
        defer {
            drainPendingPool()
            Self.active = previousActive
        }
        customLayoutOwners.removeAll(keepingCapacity: true)
        customLayoutsWithChangedValues.removeAll(keepingCapacity: true)
        self.describeAll = describeAll
        self.changed = changed
        walkEpoch = -1
        walkStamp += 1
        seedScope()
        authoredRoot = tree

        // The root keeps whatever key it was given until the author states another.
        let id = tree.id.map(ElementId.manual) ?? rendered?.id ?? identity(for: tree)
        let previous = rendered?.id == id ? rendered : nil

        if let rendered = rendered, previous == nil {
            forget(rendered)
        }

        let result = element(id: id, rendered: previous, node: tree)
        lastRendered = result.node
        focusStore.stale()
        return result.node
    }

    /// The clean walk directly into `arena` with zero `HostPatch` allocations.
    func revisitSlot(
        _ rendered: RenderedNode,
        changed: Set<ObjectIdentifier>,
        refreshPreferences: Set<ObjectIdentifier> = []
    ) -> RenderedNode {
        let previousActive = Self.active
        Self.active = self
        defer {
            drainPendingPool()
            Self.active = previousActive
        }
        customLayoutOwners.removeAll(keepingCapacity: true)
        customLayoutsWithChangedValues.removeAll(keepingCapacity: true)
        describeAll = false
        self.changed = changed
        walkEpoch = Renderer.shared.beginWalk()
        walkStamp += 1
        seedScope()
        authoredRoot = nil

        let result = revisitNode(rendered)
        lastRendered = result.node
        focusStore.stale()
        return result.node
    }

    /// Test helper: reconciles and projects an on-demand `HostPatch` tree from `arena`.
    func reconcile(
        _ rendered: RenderedNode?,
        with tree: Node,
        describeAll: Bool = false,
        changed: Set<ObjectIdentifier> = []
    ) -> (node: RenderedNode, patch: HostPatch) {
        arena.beginFrame()
        let root = reconcileSlot(rendered, with: tree, describeAll: describeAll, changed: changed)
        return (root, arena.projectPatch(slot: root.slot, complete: describeAll))
    }

    /// Test helper: revisits and projects an on-demand `HostPatch` tree from `arena`.
    func revisit(
        _ rendered: RenderedNode,
        changed: Set<ObjectIdentifier>,
        refreshPreferences: Set<ObjectIdentifier> = []
    ) -> (node: RenderedNode, patch: HostPatch) {
        arena.beginFrame()
        let root = revisitSlot(rendered, changed: changed, refreshPreferences: refreshPreferences)
        return (root, arena.projectPatch(slot: root.slot, complete: false))
    }

    /// The root the last walk answered, so a dispatched handler can ask its tree.
    private(set) var lastRendered: RenderedNode?

    /// A parent update and a viewport request can arrive together. When the
    /// inputs match, carry existing rows just as on a window-only clean walk.
    func onlyLazyWindowChanged(_ rendered: RenderedNode) -> Bool {
        guard let source = rendered.lazySource, let window = source.lazyWindow else {
            return false
        }
        let ownChanges = rendered.reads.intersection(changed)
        var allowed: Set<ObjectIdentifier> = [window]
        if let request = source.lazyRequestWindow { allowed.insert(request) }
        return !ownChanges.isEmpty && ownChanges.isSubset(of: allowed)
    }

    /// One kept element: built again from its placeholder when its reads moved - from the outermost of its views
    /// whose own body read what moved, those outside it standing as they were - walked for changed descendants when
    /// they did not.
    /// Design: docs/design/core/identity-and-diffing.md#the-clean-walk
    func revisitNode(
        _ rendered: RenderedNode,
        walking: Bool = true
    ) -> DiffResult {
        if walkEpoch >= 0, rendered.dirtyEpoch != walkEpoch {
            return DiffResult(node: rendered, changed: false, layoutTransition: nil)
        }
        let windowOnly = onlyLazyWindowChanged(rendered)
        let drawingOnly = (rendered.canvas != nil || rendered.shapePath != nil)
            && rendered.drawingBodyReads.isDisjoint(with: changed)
        if let placeholder = rendered.placeholder,
            !rendered.reads.isDisjoint(with: changed), !windowOnly, !drawingOnly {
            return element(
                id: rendered.id,
                rendered: rendered,
                node: placeholder,
                forced: true,
                sizesArrive: rendered.sizesArrive,
                wrapFragmentChildren: rendered.wrapFragmentChildren,
                from: Self.start(of: rendered, changed: changed))
        }

        // A composed view walked past is written down only as the path to something
        // built below it, and not for a view just carried.
        let walked = walking && Inspection.recording && !rendered.views.isEmpty
            && Inspection.enter(rendered.views[0].type, .walked, element: rendered.id)
        defer { if walked { Inspection.leave() } }

        // And the scene it is in, whose record the kept state below is claimed from.
        let outer = sceneRecord
        if rendered.type == .scene, sceneRecord == nil, case .manual(let name) = rendered.id {
            sceneRecord = Scenes.shared.record(id: name)
        }
        defer { sceneRecord = outer }

        let ownsLayoutValues = rendered.type == .customLayout
        if ownsLayoutValues { customLayoutOwners.append(rendered.id) }
        defer { if ownsLayoutValues { customLayoutOwners.removeLast() } }

        var selfChanged = false
        let slot = rendered.slot

        // A Canvas renderer reads state while drawing at its allocated size,
        // outside a view body's build. Recompute only that drawing when one of
        // its own reads changed; ordinary descendants still take the clean
        // walk below. The read index is replaced with the new observation.
        if let canvas = rendered.canvas,
           !rendered.canvasReads.isDisjoint(with: changed),
           let size = canvas.size {
            let drawing = canvas.drawing(at: size, force: true)
            if let reads = drawing.reads {
                rendered.canvasReads = reads
                rendered.reads = rendered.drawingBodyReads.union(reads)
            }
            let value = drawing.commands.propValue
            if renderedProps(rendered)[.drawable] != value {
                if slot != .none {
                    arena.updateSingleProp(slot: slot, key: .drawable, value: value)
                } else {
                    rendered.props[.drawable] = value
                }
                selfChanged = true
            }
        }

        if let path = rendered.shapePath, let size = rendered.shapeSize,
           !rendered.shapeReads.isDisjoint(with: changed) {
            let (commands, reads) = ReadScope.observed { path(size) }
            rendered.shapeReads = reads
            rendered.reads = rendered.drawingBodyReads.union(reads)
            let value = commands.propValue
            if renderedProps(rendered)[PathContract.commands.token] != value {
                if slot != .none {
                    arena.updateSingleProp(slot: slot, key: PathContract.commands.token, value: value)
                } else {
                    rendered.props[PathContract.commands.token] = value
                }
                selfChanged = true
            }
        }

        // What this element provided stays in scope while its children are walked -
        // its keyed writes overlaid the same way `element` found them.
        if !rendered.provided.isEmpty {
            scope.append(contentsOf: rendered.provided)
        }
        let outerValues = envValues
        envValues = envValues.overlaid(with: rendered.environmentValues)
        defer {
            if !rendered.provided.isEmpty { scope.removeLast(rendered.provided.count) }
            envValues = outerValues
        }

        // A kept element's `.focusedValue` writes keep the subtree inside the
        // publishing branch, the way `element` finds them on a fresh node.
        let outsideFocusScope = inFocusedScope
        inFocusedScope = inFocusedScope || !rendered.focusedValues.isEmpty
        defer { inFocusedScope = outsideFocusScope }

        var anyChildChanged = false
        var childSlotsArranged = false
        var lastChildTransition: HostLayoutMotion?

        if windowOnly, var source = rendered.lazySource {
            var reads = rendered.lazySourceReads
            let retained = Dictionary(rendered.children.compactMap { child -> (String, String)? in
                guard case .manual(let id) = child.id else { return nil }
                return (child.lazyIdentity ?? id, id)
            }, uniquingKeysWith: { first, _ in first })
            let frame = BuildScope.Frame(
                view: rendered.view ?? rendered.type.name,
                builds: rendered.builds + 1,
                read: reads, changed: changed, names: named, everything: false)
            ReadScope.collect(into: &reads) {
                BuildScope.within(frame) {
                    if let generation = source.lazyRequestGenerationValue?() {
                        source.lazyRequestGeneration = generation
                    }
                    source.materialize(reusing: retained)
                }
            }
            if rendered.lazyRequestGeneration != source.lazyRequestGeneration {
                rendered.lazyRequestGeneration = source.lazyRequestGeneration
                if slot != .none {
                    arena.touchSlot(slot, mask: .lazy)
                    arena.lazyRequestGeneration[Int(slot)] = source.lazyRequestGeneration
                    arena.deltaLazyRequestGenUpdated[Int(slot)] = true
                }
                selfChanged = true
            }
            rendered.lazySourceReads = reads
            rendered.reads = reads.union(source.lazyRowReadings?.states ?? [])
            rendered.builds += 1
            let childrenResult = reconcileChildren(
                of: rendered, node: source, sizesArrive: rendered.sizesArrive,
                keepingLazyRows: true)
            rendered.children = childrenResult.children
            anyChildChanged = childrenResult.anyChildChanged
            childSlotsArranged = childrenResult.idsArranged
            lastChildTransition = childrenResult.lastLayoutTransition
            if slot != .none {
                arena.setChildren(slot, childrenResult.childSlots, idsArranged: childrenResult.idsArranged)
                if childrenResult.idsArranged { selfChanged = true }
            }
        } else if var layerWatch = rendered.preferenceLayer, rendered.children.count == 2 {
            let held = mountedIds(of: rendered.children)
            let baseIndex = layerWatch.spec.over ? 0 : 1
            let layerIndex = layerWatch.spec.over ? 1 : 0
            let baseResult = revisitNode(rendered.children[baseIndex])
            let answer = baseResult.node.preferenceValues[layerWatch.spec.box.key]?.value
                ?? layerWatch.spec.box.makeDefault()
            let layerResult: DiffResult
            if !layerWatch.spec.box.same(layerWatch.last, answer) {
                layerWatch.last = answer
                rendered.preferenceLayer = layerWatch
                let nextLayerNode = layerWatch.spec.build(answer)
                let prevLayer = rendered.children[layerIndex]
                let layerMatch: RenderedNode? = {
                    if let manual = nextLayerNode.id {
                        return prevLayer.id == .manual(manual) ? prevLayer : nil
                    }
                    return prevLayer.id.isManual ? nil : prevLayer
                }()
                let layerId = layerMatch?.id ?? identity(for: nextLayerNode)
                layerResult = element(
                    id: layerId, rendered: layerMatch, node: nextLayerNode,
                    sizesArrive: rendered.childSizesArrive, wrapFragmentChildren: true)
                layerResult.node.authoredManualId = nextLayerNode.id
                if layerMatch == nil { forget(prevLayer) }
            } else {
                layerResult = revisitNode(rendered.children[layerIndex])
            }
            let children = layerWatch.spec.over ? [baseResult.node, layerResult.node] : [layerResult.node, baseResult.node]
            let results = layerWatch.spec.over ? [baseResult, layerResult] : [layerResult, baseResult]
            rendered.children = children
            for r in results {
                if r.changed { anyChildChanged = true }
                if let lt = r.layoutTransition, !lt.animation.isNothing { lastChildTransition = lt }
            }
            let newIds = mountedIds(of: children)
            let idsMatch = newIds == held
            childSlotsArranged = !idsMatch
            if slot != .none {
                let slots = mountedSlots(of: children)
                arena.setChildren(slot, slots, idsArranged: !idsMatch)
                if !idsMatch { selfChanged = true }
            }
        } else {
            // Fast allocation-free path when no child is a fragment and no child node was replaced.
            let prevCount = rendered.children.count
            var hasFragment = false
            var anyReplaced = false
            for idx in 0..<prevCount {
                let oldChild = rendered.children[idx]
                let oldChildSlot = oldChild.slot
                if oldChild.type == .fragment { hasFragment = true }
                let childResult = revisitNode(oldChild)
                if childResult.node !== oldChild || childResult.node.slot != oldChildSlot {
                    rendered.children[idx] = childResult.node
                    anyReplaced = true
                }
                if childResult.node.type == .fragment { hasFragment = true }
                if childResult.changed { anyChildChanged = true }
                if let lt = childResult.layoutTransition, !lt.animation.isNothing {
                    lastChildTransition = lt
                }
            }
            if hasFragment || anyReplaced {
                let newSlots = mountedSlots(of: rendered.children)
                let oldSlots = slot != .none ? arena.children[Int(slot)] : []
                let idsMatch = newSlots == oldSlots
                    && zip(newSlots, oldSlots).allSatisfy { arena.headers[Int($0)].id == arena.headers[Int($1)].id }
                childSlotsArranged = !idsMatch
                if slot != .none {
                    arena.setChildren(slot, newSlots, idsArranged: !idsMatch)
                    if !idsMatch { selfChanged = true }
                    if idsMatch && anyChildChanged && rendered.lazySource != nil {
                        arena.touchSlot(slot, mask: .lazy)
                        arena.headers[Int(slot)].lazyContentChanged = true
                        selfChanged = true
                    }
                }
            } else if anyChildChanged && rendered.lazySource != nil && slot != .none {
                arena.touchSlot(slot, mask: .lazy)
                arena.headers[Int(slot)].lazyContentChanged = true
                selfChanged = true
            }
        }

        var customLayoutChanged = false
        if customLayoutsWithChangedValues.remove(rendered.id) != nil {
            customLayoutChanged = true
            if slot != .none {
                arena.touchSlot(slot, mask: .customLayout)
                arena.headers[Int(slot)].customLayoutChanged = true
            }
            selfChanged = true
        }

        // Retained layouts participate in a descendant's transaction or value gate
        // without rebuilding their bodies or changing their standing animation.
        var myLayoutTransition: HostLayoutMotion?
        if NodeType.places.contains(rendered.type),
           let transaction = transaction ?? lastChildTransition.map({ Transaction(animation: $0.animation) }),
           anyChildChanged || childSlotsArranged || customLayoutChanged {
            let plan = rendered.placementPlan
            let write = plan?.transaction(under: transaction) ?? transaction
            func law(for values: AnimationValues) -> Animation {
                if write.disablesAnimations || write.isGeometryFeedback { return .none }
                let resolved = (plan?.animation(for: values) ?? .inherited).resolved(against: animation)
                if let override = write.animation, !resolved.isCustom,
                   plan?.animation(for: values)?.isNothing != true { return override }
                return resolved
            }
            var lanes = AnimationLanes.all
            if law(for: .place).isNothing { lanes.subtract(.place) }
            if law(for: .width).isNothing { lanes.subtract(.width) }
            if law(for: .height).isNothing { lanes.subtract(.height) }
            if rendered.childSizesArrive { lanes.subtract([.width, .height]) }
            if write.isGeometryFeedback { lanes = [] }
            let lt = HostLayoutMotion(
                animation: law(for: .place), lanes: lanes, followsPresentation: write.isGeometryFeedback)
            myLayoutTransition = lt
            if slot != .none {
                arena.touchSlot(slot, mask: .layoutTransition)
                arena.layoutTransition[Int(slot)] = lt
                arena.deltaLayoutTransitionUpdated[Int(slot)] = true
            }
            selfChanged = true
        }

        // A kept element folds its subtree's preference answers again - a
        // descendant's write may have moved - and any listener hearing a new
        // answer fires.
        // Design: docs/design/core/identity-and-diffing.md#preferences
        rendered.preferenceValues = foldedPreferences(
            seeds: rendered.preferenceSeeds,
            transforms: rendered.preferenceTransforms,
            children: rendered.children)

        for index in rendered.preferenceWatches.indices {
            let watch = rendered.preferenceWatches[index]
            let answer = rendered.preferenceValues[watch.box.key]?.value ?? watch.box.makeDefault()

            guard !watch.box.same(watch.last, answer) else { continue }

            let heard = watch.last
            rendered.preferenceWatches[index].last = answer
            fire { try await watch.run(heard, answer) }
        }

        let effectiveTransition = myLayoutTransition ?? (rendered.type == .fragment ? lastChildTransition : nil)
        return DiffResult(
            node: rendered,
            changed: selfChanged || anyChildChanged || childSlotsArranged,
            layoutTransition: effectiveTransition)
    }

    /// The keyed environment each handler was registered under, by handler id.
    var handlerEnvironments: [Int: EnvironmentValues] = [:]

    func syncHandler(_ id: Int) -> SyncEventHandler? {
        syncHandlers[id]
    }

    /// What an element's event runs - the handler knows its own differ and the
    /// keyed environment it was registered in.
    func handler(_ id: Int) -> EventHandler? {
        if let found = handlers[id] {
            return { [weak self] in
                DispatchContext.differ = self
                DispatchContext.envValues = self?.handlerEnvironments[id]
                defer { DispatchContext.differ = nil; DispatchContext.envValues = nil }
                try await found()
            }
        }
        guard let sync = syncHandlers[id] else { return nil }
        return { [weak self] in
            DispatchContext.differ = self
            DispatchContext.envValues = self?.handlerEnvironments[id]
            defer { DispatchContext.differ = nil; DispatchContext.envValues = nil }
            sync()
        }
    }

    /// A handler queued for the end of a walk, run under the keyed environment
    /// it was registered in.
    func fire(_ handler: @escaping EventHandler) {
        let environment = envValues
        fired.append {
            DispatchContext.envValues = environment
            defer { DispatchContext.envValues = nil }
            try await handler()
        }
    }

    /// Whether the live tree hears `Text.LayoutKey`.
    var watchesTextLayout: Bool {
        lastRendered?.listens(to: ObjectIdentifier(Text.LayoutKey.self)) ?? false
    }

    /// The code objects the element of `id` lent its host, or nothing.
    func codeObjects(for id: ElementId) -> NodeCode? {
        codeObjects[id]
    }

    /// The native canvas asks during allocation, after the first tree patch.
    /// Single source of truth for a `RenderedNode`'s properties: reads directly from `SlotArena`
    /// for all slotted nodes, avoiding duplicate `InlinePropMap` retention on `RenderedNode`.
    @inline(__always)
    func renderedProps(_ rendered: RenderedNode) -> InlinePropMap {
        rendered.slot != .none ? arena.props[Int(rendered.slot)] : rendered.props
    }

    /// Keep that first drawing in the diff baseline and index exactly the
    /// states its renderer read, without rebuilding the enclosing view.
    func canvasDrawing(for id: ElementId, size: Size) -> [DrawCommand]? {
        guard let canvas = codeObjects[id]?.canvas,
              let owner = canvas.owner else { return nil }
        let drawing = canvas.drawing(at: size)
        if let reads = drawing.reads {
            owner.canvasReads = reads
            owner.reads = owner.drawingBodyReads.union(reads)
        }
        if owner.slot != .none {
            arena.props[Int(owner.slot)][.drawable] = drawing.commands.propValue
        } else {
            owner.props[.drawable] = drawing.commands.propValue
        }
        return drawing.commands
    }

    /// Native allocation computes a custom shape before the first paint. The
    /// path and its state reads become the next diff's baseline immediately.
    func shapePath(for id: ElementId, size: Size) -> [Double]? {
        guard let owner = codeObjects[id]?.shapeOwner, let path = owner.shapePath else { return nil }
        if owner.shapeSize == size { return renderedProps(owner)[PathContract.commands.token]?.numbers }
        let (commands, reads) = ReadScope.observed { path(size) }
        owner.shapeSize = size
        owner.shapeReads = reads
        owner.reads = owner.drawingBodyReads.union(reads)
        if owner.slot != .none {
            arena.props[Int(owner.slot)][PathContract.commands.token] = commands.propValue
        } else {
            owner.props[PathContract.commands.token] = commands.propValue
        }
        return commands
    }

    /// The handlers the last walk found - what left first, then the rest - taken so
    /// each runs once.
    func takeFired() -> [EventHandler] {
        let taken = leaving + fired
        leaving.removeAll(keepingCapacity: true)
        fired.removeAll(keepingCapacity: true)
        return taken
    }

    /// Retire immediately, but invoke cancellation handlers only after the walk,
    /// before any newly declared jobs start. Cancellation can write app state.
    func stopTask(_ task: MountedTask) {
        task.retire()
        leaving.append { task.cancel() }
    }

    /// Recycled `RenderedNode` slab pool: eliminates per-node heap allocations when scrolling
    /// virtualized rows or replacing subtrees. Nodes forgotten in the current walk are staged in
    /// `pendingPoolNodes` and only recycled after the walk completes so live `rendered` arrays
    /// and identity comparisons during the same pass can never alias a revived node.
    private var renderedNodePool: [RenderedNode] = []
    private var pendingPoolNodes: [RenderedNode] = []

    private func drainPendingPool() {
        guard !pendingPoolNodes.isEmpty else { return }
        for node in pendingPoolNodes {
            node.prepareForPool()
            if renderedNodePool.count < 4096 {
                renderedNodePool.append(node)
            }
        }
        pendingPoolNodes.removeAll(keepingCapacity: true)
    }

    func makeRenderedNode(
        id: ElementId,
        type: NodeType,
        props: InlinePropMap,
        events: [Event: Int],
        animation: Animation? = nil,
        lanes: AnimationLanes = .all,
        gates: [AnyEquatableValue] = [],
        key: String? = nil,
        views: [(
            type: String,
            boxes: [(path: String, box: StateBox)],
            inputs: [(path: String, input: Input)],
            placeholder: Node,
            reads: Set<ObjectIdentifier>)] = [],
        placeholder: Node? = nil,
        view: String? = nil,
        reads: Set<ObjectIdentifier> = [],
        builds: Int = 1,
        provided: [(key: ObjectIdentifier, object: AnyObject)] = [],
        seen: ScopeSnapshot = .empty,
        watched: [Any] = [],
        children: [RenderedNode]
    ) -> RenderedNode {
        if let recycled = renderedNodePool.popLast() {
            recycled.revive(
                id: id, type: type, props: props, events: events,
                animation: animation, lanes: lanes, gates: gates, key: key,
                views: views, placeholder: placeholder, view: view,
                reads: reads, builds: builds, provided: provided,
                seen: seen, watched: watched, children: children)
            return recycled
        }
        return RenderedNode(
            id: id, type: type, props: props, events: events,
            animation: animation, lanes: lanes, gates: gates, key: key,
            views: views, placeholder: placeholder, view: view,
            reads: reads, builds: builds, provided: provided,
            seen: seen, watched: watched, children: children)
    }

    /// Drops the handlers and engines of an element that left the tree, and of
    /// everything under it, and books its `.onDisappear`.
    func forget(_ node: RenderedNode) {
        for id in node.events.values {
            handlers.removeValue(forKey: id)
            syncHandlers.removeValue(forKey: id)
            handlerEnvironments.removeValue(forKey: id)
        }

        // Its code objects: no host asks of an element that left.
        codeObjects.removeValue(forKey: node.id)

        if node.slot != .none {
            arena.free(node.slot)
            node.slot = .none
        }

        for child in node.children {
            forget(child)
        }

        node.tasks.forEach(stopTask)

        // Its `.onDisappear`, once its subtree's is booked - innermost first.
        leaving.append(contentsOf: node.destroying)

        pendingPoolNodes.append(node)
    }

    /// Starts a walk's scope with the standard providers, so any view resolves them
    /// and an app's own `.environment()` below is nearer (StandardEnvironment.swift).
    private func seedScope() {
        scope.removeAll(keepingCapacity: true)
        scope.append(contentsOf: StandardEnvironment.scope)
        focusStore.differ = self
        scope.append((key: ObjectIdentifier(FocusedValueStore.self), object: focusStore))
        if let base = baseScopeSnapshot {
            cachedScopeSnapshot = base
            cachedScopeVersion = scopeVersion
            baseScopeVersion = scopeVersion
        } else {
            var map: [ObjectIdentifier: ObjectIdentifier] = Dictionary(minimumCapacity: scope.count)
            for entry in scope {
                map[entry.key] = ObjectIdentifier(entry.object)
            }
            let base = ScopeSnapshot(map)
            baseScopeSnapshot = base
            cachedScopeSnapshot = base
            cachedScopeVersion = scopeVersion
            baseScopeVersion = scopeVersion
        }
    }

    // MARK: - Identity

    /// A new element's key: the author's, or a fresh number.
    func identity(for node: Node) -> ElementId {
        node.id.map(ElementId.manual) ?? .auto(allocateElementId())
    }

    /// The next element id. Never reused.
    func allocateElementId() -> Int {
        let id = nextElementId
        nextElementId += 1
        return id
    }

    /// The next handler id. Never reused.
    func allocateHandlerId() -> Int {
        let id = nextHandlerId
        nextHandlerId += 1
        return id
    }
}
