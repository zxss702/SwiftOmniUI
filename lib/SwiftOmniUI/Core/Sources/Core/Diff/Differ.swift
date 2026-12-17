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

/// Walks the authored tree against the rendered one and produces the message.
/// Design: docs/design/core/identity-and-diffing.md#what-a-walk-keeps
final class Differ {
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

    /// Reconciles the tree just built against the one the host holds. `describeAll`
    /// makes the patch complete while matching stays as it always is; a nil
    /// `rendered` is only for a first render.
    func reconcile(
        _ rendered: RenderedNode?,
        with tree: Node,
        describeAll: Bool = false,
        changed: Set<ObjectIdentifier> = []
    ) -> (node: RenderedNode, patch: HostPatch) {
        let previousActive = Self.active
        Self.active = self
        defer { Self.active = previousActive }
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
        return result
    }

    /// The clean walk: no fresh tree, and exactly the elements whose reads intersect
    /// `changed` are built again. Sound only when every cause named its state.
    /// Design: docs/design/core/identity-and-diffing.md#the-clean-walk
    func revisit(
        _ rendered: RenderedNode,
        changed: Set<ObjectIdentifier>,
        refreshPreferences: Set<ObjectIdentifier> = []
    ) -> (node: RenderedNode, patch: HostPatch) {
        let previousActive = Self.active
        Self.active = self
        defer { Self.active = previousActive }
        customLayoutOwners.removeAll(keepingCapacity: true)
        customLayoutsWithChangedValues.removeAll(keepingCapacity: true)
        describeAll = false
        self.changed = changed
        // Read the epoch the causes above were marked under; beginWalk advances it
        // so a write after this point - a fired handler's included - lands on the
        // next one. The walk then reaches a node with one integer compare.
        walkEpoch = Renderer.shared.beginWalk()
        walkStamp += 1
        seedScope()
        authoredRoot = nil

        let result = revisit(rendered)
        lastRendered = result.node
        focusStore.stale()
        return result
    }

    /// The root the last walk answered, so a dispatched handler can ask its tree.
    private(set) var lastRendered: RenderedNode?

    /// One kept element: built again from its placeholder when its reads moved - from the outermost of its views
    /// whose own body read what moved, those outside it standing as they were - walked for changed descendants when
    /// they did not.
    /// Design: docs/design/core/identity-and-diffing.md#the-clean-walk
    func revisit(
        _ rendered: RenderedNode,
        walking: Bool = true
    ) -> (node: RenderedNode, patch: HostPatch) {
        if walkEpoch >= 0, rendered.dirtyEpoch != walkEpoch {
            return (rendered, HostPatch(id: rendered.id, type: rendered.type))
        }
        let windowOnly: Bool = {
            guard let source = rendered.lazySource, let window = source.lazyWindow else {
                return false
            }
            let ownChanges = rendered.reads.intersection(changed)
            var allowed: Set<ObjectIdentifier> = [window]
            if let request = source.lazyRequestWindow { allowed.insert(request) }
            return !ownChanges.isEmpty && ownChanges.isSubset(of: allowed)
        }()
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

        var patch = HostPatch(id: rendered.id, type: rendered.type)
        let ownsLayoutValues = rendered.type == .customLayout
        if ownsLayoutValues { customLayoutOwners.append(rendered.id) }
        defer { if ownsLayoutValues { customLayoutOwners.removeLast() } }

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
            if rendered.props[.drawable] != value {
                rendered.props[.drawable] = value
                patch.properties[.drawable] = value
            }
        }

        if let path = rendered.shapePath, let size = rendered.shapeSize,
           !rendered.shapeReads.isDisjoint(with: changed) {
            let (commands, reads) = ReadScope.observed { path(size) }
            rendered.shapeReads = reads
            rendered.reads = rendered.drawingBodyReads.union(reads)
            let value = commands.propValue
            if rendered.props[PathContract.commands.token] != value {
                rendered.props[PathContract.commands.token] = value
                patch.properties[PathContract.commands.token] = value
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

        // What the host holds is the sequence the patches address - a
        // fragment mounts nothing of its own, so its children stand in this
        // list directly, exactly as reconcileChildren splices them. The
        // arrangement is sent again when that sequence moved.
        let held = mountedIds(of: rendered.children)
        var addressed: [HostPatch] = []

        if windowOnly, var source = rendered.lazySource {
            // Scrolling changes only the selected identities. Keep the prepared
            // ForEach source and its index; new row reads still join this element.
            var reads = rendered.lazySourceReads
            let retained = Dictionary(rendered.children.compactMap { child -> (String, String)? in
                guard case .manual(let id) = child.id else { return nil }
                return (child.lazyIdentity ?? id, id)
            }, uniquingKeysWith: { first, _ in first })
            let frame = BuildScope.Frame(
                view: rendered.view ?? rendered.type.name,
                builds: rendered.builds + 1,
                read: reads, changed: changed, names: named, everything: false)
            // The source was already observed when it was described. New row
            // closures arm their own observations; a window must not accumulate
            // another container observation token on every scroll notice.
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
                patch.lazyRequestGeneration = source.lazyRequestGeneration
            }
            rendered.lazySourceReads = reads
            rendered.reads = reads.union(source.lazyRowReadings?.states ?? [])
            rendered.builds += 1
            rendered.children = reconcileChildren(
                of: rendered, node: source, into: &patch, sizesArrive: rendered.sizesArrive,
                keepingLazyRows: true)
        } else if var layerWatch = rendered.preferenceLayer, rendered.children.count == 2 {
            let baseIndex = layerWatch.spec.over ? 0 : 1
            let layerIndex = layerWatch.spec.over ? 1 : 0
            let (nextBase, basePatch) = revisit(rendered.children[baseIndex])
            let answer = nextBase.preferenceValues[layerWatch.spec.box.key]?.value
                ?? layerWatch.spec.box.makeDefault()
            let nextLayer: RenderedNode
            let layerPatch: HostPatch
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
                (nextLayer, layerPatch) = element(
                    id: layerId, rendered: layerMatch, node: nextLayerNode,
                    sizesArrive: rendered.childSizesArrive, wrapFragmentChildren: true)
                nextLayer.authoredManualId = nextLayerNode.id
                if layerMatch == nil { forget(prevLayer) }
            } else {
                (nextLayer, layerPatch) = revisit(rendered.children[layerIndex])
            }
            let children = layerWatch.spec.over ? [nextBase, nextLayer] : [nextLayer, nextBase]
            let rawPatches = layerWatch.spec.over ? [basePatch, layerPatch] : [layerPatch, basePatch]
            for (node, childPatch) in zip(children, rawPatches) {
                if node.type == .fragment {
                    let nested: [HostPatch] = switch childPatch.children {
                    case .arranged(let list), .changed(let list): list
                    case .unchanged: []
                    }
                    let byID = Dictionary(
                        nested.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    addressed.append(contentsOf: flattened(of: node.children).map {
                        byID[$0.id] ?? HostPatch(id: $0.id, type: $0.type)
                    })
                } else {
                    addressed.append(childPatch)
                }
            }
            rendered.children = children

            let idsMatch = addressed.count == held.count
                && zip(addressed, held).allSatisfy { $0.id == $1 }
            if !idsMatch {
                patch.children = .arranged(addressed)
            } else if addressed.contains(where: { !$0.isEmpty }) {
                patch.children = .changed(addressed.filter { !$0.isEmpty })
            }
        } else {
            var children: [RenderedNode] = []
            children.reserveCapacity(rendered.children.count)
            for child in rendered.children {
                let (node, childPatch) = revisit(child)
                children.append(node)

                if node.type == .fragment {
                    let nested: [HostPatch] = switch childPatch.children {
                    case .arranged(let list), .changed(let list): list
                    case .unchanged: []
                    }
                    let byID = Dictionary(
                        nested.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    addressed.append(contentsOf: flattened(of: node.children).map {
                        byID[$0.id] ?? HostPatch(id: $0.id, type: $0.type)
                    })
                } else {
                    addressed.append(childPatch)
                }
            }
            rendered.children = children

            let idsMatch = addressed.count == held.count
                && zip(addressed, held).allSatisfy { $0.id == $1 }
            if !idsMatch {
                patch.children = .arranged(addressed)
            } else if addressed.contains(where: { !$0.isEmpty }) {
                patch.children = .changed(addressed.filter { !$0.isEmpty })
                if rendered.lazySource != nil { patch.lazyContentChanged = true }
            }

        }

        if customLayoutsWithChangedValues.remove(rendered.id) != nil {
            patch.customLayoutChanged = true
        }

        // Retained layouts participate in a descendant's transaction or value gate
        // without rebuilding their bodies or changing their standing animation.
        let descendant = patch.children.last(where: { $0.layoutTransition?.animation.isNothing == false })?.layoutTransition
        if NodeType.places.contains(rendered.type), patch.layoutTransition == nil,
           let transaction = transaction ?? descendant.map({ Transaction(animation: $0.animation) }),
           patch.children.hasChange || patch.customLayoutChanged {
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
            patch.layoutTransition = HostLayoutMotion(
                animation: law(for: .place), lanes: lanes, followsPresentation: write.isGeometryFeedback)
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

        return (rendered, patch)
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
        owner.props[.drawable] = drawing.commands.propValue
        return drawing.commands
    }

    /// Native allocation computes a custom shape before the first paint. The
    /// path and its state reads become the next diff's baseline immediately.
    func shapePath(for id: ElementId, size: Size) -> [Double]? {
        guard let owner = codeObjects[id]?.shapeOwner, let path = owner.shapePath else { return nil }
        if owner.shapeSize == size { return owner.props[PathContract.commands.token]?.numbers }
        let (commands, reads) = ReadScope.observed { path(size) }
        owner.shapeSize = size
        owner.shapeReads = reads
        owner.reads = owner.drawingBodyReads.union(reads)
        owner.props[PathContract.commands.token] = commands.propValue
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

        for child in node.children {
            forget(child)
        }

        node.tasks.forEach(stopTask)

        // Its `.onDisappear`, once its subtree's is booked - innermost first.
        leaving.append(contentsOf: node.destroying)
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
