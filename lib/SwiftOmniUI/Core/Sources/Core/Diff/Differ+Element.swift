//
//  Differ+Element.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

// One element reconciled: its composed views carried or built, its properties,
// events, engines and driven states compared, and the patch that says so.
// Design: docs/design/core/identity-and-diffing.md#carrying-a-view

extension Differ {
    /// Reconciles one element and returns it as it now stands, with the patch that
    /// gets the host there: a composed view carried whole, an element replaced, an
    /// element changed, or one unchanged whose empty patch its parent drops.
    ///
    /// `sizesArrive` says the layout it stands in is measured.
    func element(
        id: ElementId,
        rendered: RenderedNode?,
        node: Node,
        forced: Bool = false,
        sizesArrive: Bool = false,
        wrapFragmentChildren: Bool = false,
        from start: Int = 0,
        hostClaimedIds: HostClaimedIds? = nil
    ) -> DiffResult {
        var pass = ElementPass(
            id: id, rendered: rendered, node: node, forced: forced,
            sizesArrive: sizesArrive, wrapFragmentChildren: wrapFragmentChildren, start: start)
        let outerValues = envValues
        let outerScene = sceneRecord
        let outsideFocusScope = inFocusedScope
        defer {
            if pass.enteredScene { sceneNodes.removeLast() }
            inFocusedScope = outsideFocusScope
            sceneRecord = outerScene
            bodies.removeLast(pass.entered)
            if pass.pushed > 0 { scope.removeLast(pass.pushed) }
            envValues = outerValues
            if pass.inspected { Inspection.leave() }
        }
        if expandElement(&pass), let rendered { return carry(rendered, written: pass.node) }
        distributeToFragmentIfNeeded(&pass)
        if pass.node.type == .fragment {
            let expanded = pass.node.children.flatMap(\.asChildren)
            if pass.wrapFragmentChildren,
               expanded.count != 1 || pass.node.props[.isLayoutDecoration] != nil {
                pass.node.type = .vStack
                pass.node.children = expanded
                prepareElement(&pass)
            } else {
                var strippedFragment = pass.node
                if expanded.count > 1, let rare = strippedFragment.rare {
                    if rare.lazyIdentity != nil { strippedFragment.lazyIdentity = nil }
                    if !rare.preferenceObservers.isEmpty { strippedFragment.preferenceObservers = [] }
                    if !rare.preferenceTransforms.isEmpty { strippedFragment.preferenceTransforms = [] }
                }
                pass.node.children = expanded.map { child in
                    var child = child
                    child.absorbFragmentWrites(of: strippedFragment, environments: false)
                    return child
                }
                if let rendered, rendered.type != .fragment { forget(rendered) }
                pass.previous = rendered?.type == .fragment ? rendered : nil
            }
        } else {
            prepareElement(&pass)
        }
        let activeHostClaimed: HostClaimedIds? = if pass.node.type == .fragment {
            hostClaimedIds ?? Self.enclosingHostClaimedIds(excluding: rendered)
        } else {
            nil
        }
        let childrenResult: ChildrenDiffResult = withCustomLayoutOwner(pass.node.type == .customLayout ? id : nil) {
            // A value gate changes this subtree's transaction for this update,
            // including descendants whose own dimensions changed.
            let outside = transaction
            defer { transaction = outside }
            transaction = pass.transacting ?? transaction
            if !pass.armed.isEmpty, transaction?.disablesAnimations != true {
                var inherited = transaction ?? Transaction()
                inherited.animation = pass.node.animation?.animation(for: .all, armed: pass.armed)?.resolved(against: animation)
                transaction = inherited
            }
            if let prefLayer = pass.node.rare?.preferenceLayer, pass.node.children.count == 1 {
                let (reconciled, watch) = reconcilePreferenceLayerChildren(
                    of: pass.previous, node: pass.node, spec: prefLayer,
                    sizesArrive: pass.node.childSizesArrive,
                    wrapFragmentChildren: pass.node.wrapsFragmentChildren || pass.node.isFrameWrapper,
                    hostClaimedIds: activeHostClaimed)
                pass.preferenceLayer = watch
                return reconciled
            }
            return reconcileChildren(of: pass.previous, node: pass.node,
                              sizesArrive: pass.node.type == .fragment ? sizesArrive : pass.node.childSizesArrive,
                              wrapFragmentChildren: pass.node.type == .fragment
                                  ? pass.wrapFragmentChildren
                                  : (pass.node.wrapsFragmentChildren || pass.node.isFrameWrapper),
                              hostClaimedIds: activeHostClaimed)
        }
        return finishElement(&pass, childrenResult: childrenResult)
    }

    @inline(never)
    private func expandElement(_ pass: inout ElementPass, opensModifierContent: Bool = false) -> Bool {
        let (id, rendered, forced) = (pass.id, pass.rendered, pass.forced)
        var node = pass.node

        // Whether an inspector's frame is open for this element
        // (Inspection.swift).
        var inspected = false
        defer { pass.inspected = inspected }

        var views: [(
            type: String,
            boxes: [(path: String, box: StateBox)],
            inputs: [(path: String, input: Input)],
            placeholder: Node,
            reads: Set<ObjectIdentifier>)] = []

        // How many times this element has been described, this time included.
        let builds = (rendered?.builds ?? 0) + 1

        // The builder path belongs to where the element was written, so it is read
        // before any placeholder is unwrapped.
        let key = node.key

        // An aim takes the key this element settled on (Aim.swift).
        let written = node.rare?.aim
        var pushed = 0
        defer { pass.pushed = pushed }
        var session: AnyObject?
        var inputIsEnabled = envValues.isEnabled

        if let rare = node.rare {
            if let written {
                written.attach(id, walk: walkStamp)
            }
            if !rare.environments.isEmpty {
                pushed = rare.environments.count
                scope.append(contentsOf: rare.environments)
            }
            if !rare.environmentValues.isEmpty {
                envValues = envValues.overlaid(with: rare.environmentValues)
                inputIsEnabled = envValues.isEnabled
            }
            if let request = rare.session {
                let same = rendered?.views.first?.type == node.stateful?.viewType
                let object = (same ? rendered?.session : nil) ?? request.make()

                request.object = object
                session = object
                scope.append((key: request.type, object: object))
                pushed += 1
            }
        }

        // And which views this element enters, for the containers under it.
        var entered = 0
        defer { pass.entered = entered }

        // The environments visible at a composed view, which a carry compares.
        // Design: docs/design/core/identity-and-diffing.md#what-a-carry-cannot-see
        var seen: ScopeSnapshot = .empty

        // What the clean walk needs to build this element again without its parent: a
        // composed view keeps its placeholder, a container its node with the content
        // still to run; a leaf keeps nothing.
        // Design: docs/design/core/identity-and-diffing.md#the-clean-walk
        let placeholder = node.stateful != nil || node.producer != nil ? node : nil

        // The node as written, which a leaf wearing a themed value keeps.
        let authored = node

        // Everything the builds below read, recorded against this element.
        var reads: Set<ObjectIdentifier> = []

        // The frame the last body build ran under, for the container content below.
        var frame: BuildScope.Frame?

        if pass.start > 0, let rendered, pass.start < rendered.views.count {
            node = standOutside(
                rendered, through: pass.start, pass: &pass, views: &views, seen: &seen,
                inputIsEnabled: &inputIsEnabled, reads: &reads, pushed: &pushed, session: &session)
        }

        // Unwraps nested placeholders, outermost first, until a real node comes out.
        while true {
            // A composed view: the same key holding the same kind of view keeps its state,
            // adopted before the body reads it.
            // Design: docs/design/core/identity-and-diffing.md#state-survives-a-rebuild
            if let stateful = node.stateful {
                let step = views.count

                if let record = stateful.scene, sceneRecord == nil {
                    sceneRecord = record
                }

                if let rendered = rendered,
                    step < rendered.views.count,
                    rendered.views[step].type == stateful.viewType,
                    !stateful.boxes.isEmpty {
                    let prevBoxes = rendered.views[step].boxes
                    if prevBoxes.count == stateful.boxes.count {
                        var aligned = true
                        for idx in stateful.boxes.indices {
                            if stateful.boxes[idx].path != prevBoxes[idx].path {
                                aligned = false
                                break
                            }
                        }
                        if aligned {
                            for idx in stateful.boxes.indices {
                                stateful.boxes[idx].box.adopt(from: prevBoxes[idx].box)
                            }
                        } else {
                            var kept: [String: StateBox] = Dictionary(minimumCapacity: prevBoxes.count)
                            for (path, box) in prevBoxes where kept[path] == nil {
                                kept[path] = box
                            }
                            for (path, fresh) in stateful.boxes {
                                if let previous = kept[path] {
                                    fresh.adopt(from: previous)
                                }
                            }
                        }
                    } else if !prevBoxes.isEmpty {
                        // By path, not by position.
                        // Design: docs/design/core/identity-and-diffing.md#paths-pair-state
                        var kept: [String: StateBox] = Dictionary(minimumCapacity: prevBoxes.count)
                        for (path, box) in prevBoxes where kept[path] == nil {
                            kept[path] = box
                        }
                        for (path, fresh) in stateful.boxes {
                            if let previous = kept[path] {
                                fresh.adopt(from: previous)
                            }
                        }
                    }
                }

                // A state a scene keeps takes the scene's storage for its key, before the body
                // reads it (SceneRecord.swift).
                if let record = sceneRecord {
                    for (_, box) in stateful.boxes {
                        (box as? SceneClaiming)?.claimScene(record)
                    }
                }

                views.append((
                    type: stateful.viewType, boxes: stateful.boxes, inputs: stateful.inputs,
                    placeholder: node, reads: []))

                // Slots resolve against everything provided so far, before the body builds.
                stateful.resolve(from: scope, under: envValues)

                // A composed view built with the same inputs that read nothing that moved is
                // carried whole; decided on the outermost view alone.
                // Design: docs/design/core/identity-and-diffing.md#carrying-a-view
                if step == 0 {
                    seen = snapshot()

                    if let rendered = rendered, !forced, !describeAll,
                        let kept = rendered.views.first,
                        kept.type == stateful.viewType,
                        rendered.seen == seen,
                        rendered.inputIsEnabled == inputIsEnabled,
                        let wrote = rendered.placeholder,
                        sameWriting(node, as: wrote),
                        Input.same(stateful.inputs, kept.inputs) {
                        if rendered.reads.isDisjoint(with: changed) || onlyLazyWindowChanged(rendered) {
                            if Inspection.recording {
                                inspected = Inspection.enter(
                                    stateful.viewType, .carried, element: id)
                            }

                            pass.node = node
                            return true
                        }

                        // What moved was read by a view inside alone: the walk goes on from it.
                        let start = Self.start(of: rendered, changed: changed)
                        if start > 0, start < rendered.views.count {
                            node = standOutside(
                                rendered, through: start, pass: &pass, views: &views, seen: &seen,
                                inputIsEnabled: &inputIsEnabled, reads: &reads, pushed: &pushed,
                                session: &session)
                            continue
                        }
                    }
                }

                if step == pass.builtFrom, Inspection.recording {
                    inspected = Inspection.enter(
                        stateful.viewType,
                        .built(reason(stateful, node: node, rendered: rendered, seen: seen)),
                        element: id)
                }

                let built = BuildScope.Frame(
                    view: stateful.viewType,
                    builds: builds,
                    read: rendered?.reads ?? [],
                    changed: self.changed,
                    names: self.named,
                    everything: describeAll)

                frame = built
                bodies.append(stateful.viewType)
                entered += 1

                var read: Set<ObjectIdentifier> = []
                node = ReadScope.observed(into: &read) {
                    BuildScope.within(built) { stateful.expand(over: node) }
                }
                reads.formUnion(read)
                views[step].reads = read
                pushed += node.environments.count
                envValues = envValues.overlaid(with: node.environmentValues)
                if !node.environments.isEmpty { scope.append(contentsOf: node.environments) }

                // An expansion can land on a node holding a session of its own -
                // the way a composed view's `NavigationStack` surfaces its
                // `links` only once the placeholder expanded to it. The check
                // above ran on the placeholder, so the session is handed now,
                // ahead of this element's own materialize: the object the same
                // element was rendered with, or the request's first make.
                if let request = node.session {
                    let same = rendered?.type == node.type
                    let object = (same ? rendered?.session : nil) ?? request.make()
                    request.object = object
                    session = session ?? object
                    scope.append((key: request.type, object: object))
                    pushed += 1
                }

                continue
            }

            break
        }

        // A `.focusedValue` written on this element or above it puts the whole
        // subtree in the publishing branch: any element there may be the one
        // holding the keyboard focus, so each reports the platform's moves -
        // which is how the store knows the chain.
        inFocusedScope = inFocusedScope || !node.focusedValues.isEmpty

        // A scene written as a node rather than a scene type - a test's own tree.
        if node.type == .scene, sceneRecord == nil, case .manual(let name) = id {
            sceneRecord = Scenes.shared.record(id: name)
        }

        // A scene's `.focusedSceneValue` fold reads the authored node while
        // the walk stands inside it - what the scene publishes is answered
        // before the rendered element lands.
        let enteredScene = node.type == .scene ? (sceneRecord?.id ?? manualName(of: id)) : nil
        if let name = enteredScene {
            sceneNodes.append((id: name, node: node))
        }
        pass.enteredScene = enteredScene != nil

        // The container's own content runs here, inside this element's read scope and
        // build frame: the reader of a state is the closure that read it.
        // Design: docs/design/core/identity-and-diffing.md#containers-run-their-own-content
        let within = frame ?? bareFrame(for: rendered, builds: builds)

        // A container built again for what its own closure read: an inspector names the
        // view and the container.
        if Inspection.recording, forced, views.isEmpty {
            let owner = Inspection.short(within?.view ?? "a view")

            inspected = Inspection.enter(
                "\(owner) › \(node.type.name)",
                .built("for " + names(of: (rendered?.reads ?? []).intersection(changed))),
                element: id)
        }

        let lazySource = node.lazyWindow != nil ? node : nil
        if node.producer == nil && node.lazyProducer == nil {
            if node.type == .fragment, node.children.count > 1, node.lazyIdentity != nil,
               let row = node.props.removeValue(forKey: .lazyRowStack)?.numbers,
               let axis = row.first {
                let isHorizontal = axis == 1
                let align = row.count > 1 ? AxisAlignment(rawValue: Int32(row[1])) : nil
                node.type = isHorizontal ? .hStack : .vStack
                if let align {
                    node.children = node.children.map { child in
                        var child = child
                        if isHorizontal {
                            if child.props[.verticalAlignment] == nil {
                                child.write(ViewContract.verticalAlignment,
                                            child.props[.maximumHeight]?.number == .infinity ? .fill : align)
                            }
                        } else if child.props[.horizontalAlignment] == nil {
                            child.write(ViewContract.horizontalAlignment,
                                        child.props[.maximumWidth]?.number == .infinity ? .fill : align)
                        }
                        return child
                    }
                }
                node.adoptLazyRowTransition()
                if row.count > 2 { node.write(StackBaseContract.spacing, row[2]) }
            }
        } else {
            let materialize = { () -> Node in
                let shallow = { () -> Node in
                    var made = node
                    made.materialize()
                    if made.type == .fragment, made.children.count > 1, made.lazyIdentity != nil,
                       let row = made.props.removeValue(forKey: .lazyRowStack)?.numbers,
                       let axis = row.first {
                        let isHorizontal = axis == 1
                        let align = row.count > 1 ? AxisAlignment(rawValue: Int32(row[1])) : nil
                        made.type = isHorizontal ? .hStack : .vStack
                        if let align {
                            made.children = made.children.map { child in
                                var child = child
                                if isHorizontal {
                                    if child.props[.verticalAlignment] == nil {
                                        child.write(ViewContract.verticalAlignment,
                                                    child.props[.maximumHeight]?.number == .infinity ? .fill : align)
                                    }
                                } else if child.props[.horizontalAlignment] == nil {
                                    child.write(ViewContract.horizontalAlignment,
                                                child.props[.maximumWidth]?.number == .infinity ? .fill : align)
                                }
                                return child
                            }
                        }
                        made.adoptLazyRowTransition()
                        if row.count > 2 { made.write(StackBaseContract.spacing, row[2]) }
                    }
                    return made
                }

                guard let within else { return shallow() }

                return BuildScope.within(within, shallow)
            }
            // Each lazy row observes its own closure. Observing the complete
            // materialization here would also subscribe the container to every
            // row's models, keeping those subscriptions after the rows leave.
            if lazySource?.lazyProducer != nil {
                node = ReadScope.collect(into: &reads, materialize)
            } else {
                node = ReadScope.observed(into: &reads, materialize)
            }
        }

        // An aim on the root of a composed view's content is the same element.
        // Opening a modifier shell only discovers its child: that child will
        // claim its own aim when reconciled, under its real identity.
        if !opensModifierContent, let inner = node.aim, inner !== written {
            inner.attach(id, walk: walkStamp)
        }

        pass.node = node
        pass.views = views
        pass.key = key
        pass.builds = builds
        pass.placeholder = placeholder
        pass.reads = reads
        pass.session = session
        pass.seen = seen
        pass.within = within
        pass.inputIsEnabled = inputIsEnabled
        pass.lazySource = lazySource
        pass.authored = authored
        return false
    }

    /// Which of `rendered`'s views a walk for `changed` builds from: the outermost whose own body read what moved; the
    /// innermost, where none did - the content a container runs, the values it wears.
    /// Design: docs/design/core/identity-and-diffing.md#the-clean-walk
    static func start(of rendered: RenderedNode, changed: Set<ObjectIdentifier>) -> Int {
        rendered.views.firstIndex { !$0.reads.isDisjoint(with: changed) } ?? max(rendered.views.count - 1, 0)
    }

    /// The views of `rendered` outside its view `start` standing as they were built - their state, what they read,
    /// and the environments they provided: the node the walk goes on from, the one holding that view.
    /// Design: docs/design/core/identity-and-diffing.md#the-clean-walk
    private func standOutside(
        _ rendered: RenderedNode,
        through start: Int,
        pass: inout ElementPass,
        views: inout [(
            type: String,
            boxes: [(path: String, box: StateBox)],
            inputs: [(path: String, input: Input)],
            placeholder: Node,
            reads: Set<ObjectIdentifier>)],
        seen: inout ScopeSnapshot,
        inputIsEnabled: inout Bool,
        reads: inout Set<ObjectIdentifier>,
        pushed: inout Int,
        session: inout AnyObject?
    ) -> Node {
        views = Array(rendered.views.prefix(start))
        seen = rendered.seen
        inputIsEnabled = rendered.inputIsEnabled
        pass.builtFrom = start
        reads = []
        for view in views {
            reads.formUnion(view.reads)
            if let record = view.placeholder.stateful?.scene, sceneRecord == nil { sceneRecord = record }
        }
        for view in rendered.views[1...start] {
            pushed += view.placeholder.environments.count
            envValues = envValues.overlaid(with: view.placeholder.environmentValues)
            if !view.placeholder.environments.isEmpty { scope.append(contentsOf: view.placeholder.environments) }
            if let request = view.placeholder.session {
                let object = rendered.session ?? request.make()
                request.object = object
                session = session ?? object
                scope.append((key: request.type, object: object))
                pushed += 1
            }
        }
        return rendered.views[start].placeholder
    }

    /// Distributes enclosing modifier wrappers (`padding`, `frame`, `background`,
    /// `overlay`, `clipShape`, ...) onto every child when their content — after
    /// expanding any intervening composed views — evaluates to a `.fragment`.
    private func distributeToFragmentIfNeeded(_ pass: inout ElementPass) {
        let seeded = pass.builtFrom > 0
            ? (pass.rendered?.distributedWrappers.filter { $0.beforeView <= pass.builtFrom } ?? [])
            : []
        guard pass.node.fragmentContentIndex != nil || !seeded.isEmpty else { return }

        // Fast zero-allocation check: when there are no seeded wrappers, walk down
        // `fragmentContentIndex` without copying `Node`s, CoW-mutating `props`, or
        // allocating `shells`. If the chain ends at a concrete non-fragment,
        // non-stateful leaf (the common case for `.padding`, `.frame`, `.clipShape`),
        // nothing needs distribution.
        if seeded.isEmpty {
            var probe = pass.node
            var needsWork = false
            while true {
                if let index = probe.fragmentContentIndex, probe.children.indices.contains(index) {
                    probe = probe.children[index]
                    continue
                }
                if probe.type == .fragment || (probe.stateful != nil && !probe.stopsFragmentDistribution) {
                    needsWork = true
                }
                break
            }
            if !needsWork { return }
        }

        let savedEnv = envValues
        let savedPushed = pass.pushed
        let outerId = pass.authored.id
        let outerForEachId = pass.authored.isForEachIdentity
        let outerKey = pass.authored.key
        let outerLazyIdentity = pass.authored.lazyIdentity
        let outerLazyRowStack = pass.authored.props[.lazyRowStack]?.numbers
        var shells = seeded
        var current = pass.node
        // A rebuild that starts inside a kept wrapper skips opening it below.
        // Keep its keyed writes in the result so a later descendant-only walk
        // can still resolve them, with the rebuilt content's writes nearest.
        var accumulatedEnv = EnvironmentValues()
        for (_, shell) in seeded {
            accumulatedEnv = accumulatedEnv.overlaid(with: shell.environmentValues)
        }
        accumulatedEnv = accumulatedEnv.overlaid(with: current.environmentValues)

        while true {
            if let index = current.fragmentContentIndex,
               current.children.indices.contains(index) {
                var shell = current
                shell.props.removeValue(forKey: .lazyRowStack)
                shells.append((beforeView: pass.views.count, node: shell))
                if !current.environments.isEmpty { scope.append(contentsOf: current.environments) }
                pass.pushed += current.environments.count
                envValues = envValues.overlaid(with: current.environmentValues)
                accumulatedEnv = accumulatedEnv.overlaid(with: current.environmentValues)
                if current.props[.isEnabled]?.bool == false { envValues.isEnabled = false }
                current = current.children[index]
                continue
            }
            if current.stateful != nil, !current.stopsFragmentDistribution {
                let offset = pass.views.count
                let slice: RenderedNode? = pass.rendered.flatMap { previous in
                    guard previous.views.count > offset else { return nil }
                    let kept = RenderedNode(
                        id: previous.id,
                        type: previous.type,
                        props: renderedProps(previous),
                        events: previous.events,
                        key: previous.key,
                        views: Array(previous.views.dropFirst(offset)),
                        placeholder: nil,
                        view: previous.view,
                        reads: [],
                        builds: previous.builds,
                        provided: previous.provided,
                        seen: previous.seen,
                        children: [])
                    kept.inputIsEnabled = previous.inputIsEnabled
                    kept.session = previous.session
                    return kept
                }
                var subPass = ElementPass(
                    id: pass.id,
                    rendered: slice,
                    node: current,
                    forced: true,
                    sizesArrive: pass.sizesArrive,
                    wrapFragmentChildren: pass.wrapFragmentChildren,
                    start: 0)
                subPass.seen = pass.seen
                subPass.inputIsEnabled = pass.inputIsEnabled
                subPass.session = pass.session
                _ = expandElement(&subPass, opensModifierContent: true)
                pass.views.append(contentsOf: subPass.views)
                pass.pushed += subPass.pushed
                pass.entered += subPass.entered
                if subPass.enteredScene {
                    if pass.enteredScene { sceneNodes.removeLast() }
                    else { pass.enteredScene = true }
                }
                if subPass.inspected {
                    if pass.inspected { Inspection.leave() }
                    else { pass.inspected = true }
                }
                pass.reads.formUnion(subPass.reads)
                // Both counts derive from the same previous build count: summing them
                // doubled the counter on every re-render until it overflowed.
                pass.builds = max(pass.builds, subPass.builds)
                pass.seen = subPass.seen
                pass.inputIsEnabled = subPass.inputIsEnabled
                pass.session = pass.session ?? subPass.session
                if pass.within == nil { pass.within = subPass.within }
                accumulatedEnv = accumulatedEnv.overlaid(with: subPass.node.environmentValues)
                current = subPass.node
                continue
            }
            break
        }

        guard current.type == .fragment else {
            if pass.views.isEmpty && seeded.isEmpty {
                let delta = pass.pushed - savedPushed; if delta > 0 { scope.removeLast(delta) }
                pass.pushed = savedPushed
                envValues = savedEnv
                return
            }
            var rebuilt = Self.wrapLeaf(current, in: shells)
            rebuilt.id = outerId
            rebuilt.isForEachIdentity = outerForEachId
            rebuilt.key = outerKey
            rebuilt.lazyIdentity = outerLazyIdentity
            rebuilt.environmentValues = accumulatedEnv
            pass.node = rebuilt
            if rebuilt.lazyWindow == nil { pass.lazySource = nil }
            pass.key = outerKey
            pass.placeholder = pass.placeholder ?? pass.authored
            pass.distributedWrappers = shells
            return
        }

        let wrapped = Self.expandedFragmentLeaves(of: current).enumerated().map { index, leaf in
            Self.wrapLeaf(leaf, in: shells, cloneShells: index > 0)
        }

        if let stack = outerLazyRowStack, !stack.isEmpty, outerLazyIdentity != nil, wrapped.count > 1 {
            let isHorizontal = stack[0] == 1
            let align = stack.count > 1 ? AxisAlignment(rawValue: Int32(stack[1])) : nil
            let alignedChildren = wrapped.map { child -> Node in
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
            var row = Node(type: isHorizontal ? .hStack : .vStack, children: alignedChildren)
            row.adoptLazyRowTransition()
            if stack.count > 2 { row.write(StackBaseContract.spacing, stack[2]) }
            row.id = outerId
            row.isForEachIdentity = outerForEachId
            row.key = outerKey
            row.lazyIdentity = outerLazyIdentity
            row.environmentValues = accumulatedEnv
            pass.node = row
        } else {
            var fragment = Node(type: .fragment, children: wrapped)
            fragment.id = outerId
            fragment.isForEachIdentity = outerForEachId
            fragment.key = outerKey
            fragment.lazyIdentity = outerLazyIdentity
            fragment.environmentValues = accumulatedEnv
            pass.node = fragment
        }
        pass.key = outerKey
        pass.placeholder = pass.placeholder ?? pass.authored
        pass.distributedWrappers = shells
    }

    private static func expandedFragmentLeaves(of fragment: Node) -> [Node] {
        var materialized = fragment
        materialized.materialize()
        return materialized.children.flatMap(\.asChildren).flatMap { rawChild -> [Node] in
            var dressed = rawChild
            for (property, member) in materialized.inheritedMembers {
                dressed.inherit(property, member: member)
            }
            dressed.absorbFragmentWrites(of: materialized)
            if dressed.type == .fragment {
                return expandedFragmentLeaves(of: dressed)
            }
            return [dressed]
        }
    }

    private static func wrapLeaf(
        _ leaf: Node,
        in shells: [(beforeView: Int, node: Node)],
        cloneShells: Bool = false
    ) -> Node {
        let leafId = leaf.id
        let leafForEachId = leaf.isForEachIdentity
        let leafKey = leaf.key
        let leafLazy = leaf.lazyIdentity
        var wrapped = leaf
        wrapped.id = nil
        wrapped.isForEachIdentity = false
        wrapped.key = nil
        for (_, shell) in shells.reversed() {
            var node = cloneShells ? shell.clonedForDistributedSibling() : shell
            node.id = nil
            node.isForEachIdentity = false
            node.key = nil
            node.lazyIdentity = nil
            if let index = node.fragmentContentIndex, node.children.indices.contains(index) {
                node.children[index] = wrapped
                for (property, member) in node.inheritedMembers {
                    node.children[index].inherit(property, member: member)
                }
            }
            wrapped = node
        }
        wrapped.id = leafId
        wrapped.isForEachIdentity = leafForEachId
        wrapped.key = leafKey
        wrapped.lazyIdentity = leafLazy
        return wrapped
    }

    @inline(never)
    private func prepareElement(_ pass: inout ElementPass) {
        let (id, rendered, sizesArrive) = (pass.id, pass.rendered, pass.sizesArrive)
        var node = pass.node
        let views = pass.views
        let authored = pass.authored
        var placeholder = pass.placeholder
        var reads = pass.reads
        node.resolveEnabled(in: envValues)
        node.resolveControlStyle(in: scope)
        node.resolveShapeFill()

        // 继承订阅已确定，仅为读取 LayoutKey 的文本建立布局偏好和回调。
        if node.type == .text, node.props[TextContract.reportsLayout.token]?.bool == true {
            let box = node.textLayoutBox ?? TextLayoutBox()
            node.textLayoutBox = box
            let anchorBox = AnchorBox()
            node.anchorBoxes.append(anchorBox)
            node.addSyncHandler(.textFrameChanged) {
                guard let numbers = EventBuffer.current.first?.numbers,
                    let report = FrameReport(numbers)
                else { return }
                if anchorBox.update(report) {
                    box.version &+= 1
                    Renderer.shared.setNeedsTextPreferenceRender(for: box)
                }
            }
            node.preferenceSeeds.append(PreferenceSeed(
                box: PreferenceKeyBox(Text.LayoutKey.self), lazy: { [box, anchorBox] in
                    [Text.Layout(box: box, anchorBox: anchorBox)]
                }))
            node.addSyncHandler(TextContract.textLayoutChanged.token) {
                guard let report = EventBuffer.textLayout ?? MemberValues.carried(
                    EventBuffer.current, by: TextContract.textLayoutChanged.name,
                    as: TextLayoutReport.self)
                else { return }
                box.fill(report)
                Renderer.shared.setNeedsTextPreferenceRender(for: box)
            }
        }

        // Inside a publishing branch any element may be the one holding the
        // focus - it reports the platform's moves, which is how the store
        // knows what the chain publishes now.
        if inFocusedScope {
            let store = focusStore
            node.addSyncHandler(.isFocusedChanged) {
                store.focusChanged(id, within: EventBuffer.current.first?.bool ?? false)
            }
        }

        // Themed values are picked here, which makes this element the color scheme's reader - the scheme its own
        // environment says, so `.colorScheme(.dark)` on a subtree darkens the colors under it as it does in SwiftUI.
        // Design: docs/design/core/identity-and-diffing.md#themes
        if !node.props.isEmpty && node.props.values.contains(where: \.isThemed) {
            node.props = ReadScope.collect(into: &reads) {
                let scheme = envValues.colorScheme
                return node.props.mapValues { $0.isThemed ? $0.resolvingColorScheme(in: scheme) : $0 }
            }

            if placeholder == nil {
                placeholder = authored
            }
        }

        // A subtree set to a color scheme other than the host's has no native theme behind it, so text nobody
        // colored would keep the host's default - black on a `.colorScheme(.dark)` overlay over a dark page. It takes
        // that scheme's primary, as SwiftUI's default foreground does.
        if node.type == .text, node.props[.foregroundStyle] == nil, envValues.hasEntry(ColorSchemeKey.self) {
            let scheme: ColorScheme? = ReadScope.collect(into: &reads) {
                let own = envValues.colorScheme
                return own == StandardEnvironment.appInfo.colorScheme ? nil : own
            }
            if let scheme {
                node.props[.foregroundStyle] = Color.primary.propValue.resolvingColorScheme(in: scheme)
                if placeholder == nil {
                    placeholder = authored
                }
            }
        }

        // A Canvas is mounted before its size is known. On a later rebuild,
        // reuse only the old allocation, then run the newest renderer at that
        // size. Its own reads are indexed separately from the view body's.
        var canvasReads: Set<ObjectIdentifier> = []
        if let canvas = node.canvas, node.props[.drawable] == nil {
            canvas.inheritSize(from: rendered?.type == node.type ? rendered?.canvas : nil)
            if let size = canvas.size {
                let drawing = canvas.drawing(at: size, force: true)
                node.props[.drawable] = drawing.commands.propValue
                canvasReads = drawing.reads ?? []
            }
        } else {
            // An explicitly supplied drawable is the source of the Canvas.
            node.canvas = nil
        }

        var shapeReads: Set<ObjectIdentifier> = []
        let shapeSize = rendered?.type == node.type ? rendered?.shapeSize : nil
        if let path = node.shapePath, let size = shapeSize {
            let (commands, reads) = ReadScope.observed { path(size) }
            node.props[PathContract.commands.token] = commands.propValue
            shapeReads = reads
        }

        // Properties described last render and not now are named for the host to clear.
        // Design: docs/design/core/identity-and-diffing.md#properties-no-longer-described
        var lost: [Prop] = []
        let replace: Bool
        if let rendered {
            let prevProps = renderedProps(rendered)
            if !prevProps.isEmpty {
                for key in prevProps.keys where node.props[key] == nil { lost.append(key) }
                if lost.count > 1 { lost.sort() }
            }
            let outerViewChanged = rendered.views.first?.type != views.first?.type
            replace = rendered.type != node.type || outerViewChanged
                || (!lost.isEmpty && lost.contains { !$0.facts.cleared })
        } else {
            replace = false
        }

        // Nothing to build on: the element is new, or cannot become what is described.
        let previous = replace ? nil : rendered

        if replace, let rendered = rendered {
            forget(rendered)
        }

        pass.replace = replace
        pass.fresh = describeAll || previous == nil
        pass.isForEachIdentity = node.isForEachIdentity
        if pass.fresh || node.lazyIdentity != previous?.lazyIdentity {
            pass.lazyIdentity = node.lazyIdentity
            pass.lazyIdentityChanged = node.lazyIdentity != nil || previous?.lazyIdentity != nil
        }
        if pass.fresh || node.lazyRequestGeneration != previous?.lazyRequestGeneration {
            pass.lazyRequestGeneration = node.lazyRequestGeneration
            pass.lazyRequestGenChanged = node.lazyRequestGeneration != nil || previous?.lazyRequestGeneration != nil
        }

        // How this element's values animate: its own plan, or the application's.
        let plan = node.animation
        let standing = animation

        // The `.animation(_:value:)` gates whose watched value moved this render.
        let armed: Set<Int> = { () -> Set<Int> in
            guard let plan, let previous, previous.gates.count == plan.gates.count else {
                return []
            }

            return Set(plan.gates.indices.filter { !(previous.gates[$0] == plan.gates[$0].value) })
        }()

        // The transaction this render's writes ran under, with this element's
        // `.transaction(_:)` rewrites over it.
        let transacting = plan?.transaction(under: transaction) ?? transaction

        // Nothing is cleared on an element described from scratch.
        pass.clearedProps = replace ? [] : lost

        // `.onChanged` against what this continuing element carried last time; a
        // different count starts over.
        // Design: docs/design/core/identity-and-diffing.md#watching-values
        if let previous = previous, let watches = node.rare?.watches, !watches.isEmpty, previous.watched.count == watches.count {
            for (index, watch) in watches.enumerated() {
                let old = previous.watched[index]

                // Nil: the stored value is of another type, and the slot starts over.
                if watch.matches(old) == false {
                    let new = watch.value
                    fire { try await watch.run(old, new) }
                }
            }
        }

        // `.onAppear` for an element that was not here.
        // Design: docs/design/core/identity-and-diffing.md#created-and-destroying
        if previous == nil, let created = node.rare?.created, !created.isEmpty {
            created.forEach(fire)
        }

        let nodeTasks = node.rare?.tasks
        let tasks = (nodeTasks?.isEmpty ?? true) && (previous?.tasks.isEmpty ?? true)
            ? []
            : reconcileTasks(nodeTasks ?? [], previous: previous?.tasks ?? [])

        // Collect only changed keys for continuing elements; fresh/resync commits `node.props` directly.
        if !describeAll, let was = previous {
            let prevProps = renderedProps(was)
            var changedKeys: [Prop] = []
            for (key, value) in node.props {
                if prevProps[key] != value {
                    changedKeys.append(key)
                }
            }
            pass.changedProps = changedKeys
        }

        // Fast path for brand-new un-animated nodes (e.g. newly materialized lazy rows):
        // avoid allocating `animating`/`travel` closures and redundant lane math.
        if previous == nil && plan == nil && standing.isNothing && transacting == nil && !describeAll {
            if NodeType.saysMotion.contains(node.type) {
                pass.animation = HostLayoutMotion(
                    animation: node.type == .app ? standing : .inherited, lanes: [])
            }
        } else {
            let animating = { (values: AnimationValues) -> Animation in
                if transacting?.disablesAnimations == true { return .none }
                if transacting?.isGeometryFeedback == true,
                   !values.isDisjoint(with: [.size, .place, .transform, .spacing]) { return .none }

                let selected = plan?.animation(for: values, armed: armed) ?? .inherited
                let resolved = selected.resolved(against: standing)

                if !armed.isEmpty, !selected.isInherited { return resolved }
                if let override = transacting?.animation, !resolved.isCustom { return override }

                return resolved
            }

            let travel = { (values: AnimationValues) in
                (plan?.animation(for: values) ?? .inherited).resolved(against: standing)
            }

            if NodeType.saysMotion.contains(node.type)
                || plan?.base != nil {
                let mine = node.type == .app
                    ? animation
                    : (plan?.animation(for: .place).map { $0.isInherited ? .inherited : $0 }
                        ?? .inherited)

                let was: Animation? = node.type == .app
                    ? (describeAll ? nil : previous?.animation)
                    : (describeAll ? .inherited : (previous?.animation ?? .inherited))

                var lanes = AnimationLanes.all

                if travel(.place).isNothing { lanes.subtract(.place) }
                if travel(.width).isNothing { lanes.subtract(.width) }
                if travel(.height).isNothing { lanes.subtract(.height) }

                if node.childSizesArrive { lanes.subtract([.width, .height]) }
                let stood = describeAll ? AnimationLanes.all : (previous?.lanes ?? .all)

                if was != mine || stood != lanes {
                    pass.animation = HostLayoutMotion(animation: mine, lanes: lanes)
                }
                if node.type != .app, transacting != nil || !armed.isEmpty {
                    var moving = AnimationLanes.all
                    if animating(.place).isNothing { moving.subtract(.place) }
                    if animating(.width).isNothing { moving.subtract(.width) }
                    if animating(.height).isNothing { moving.subtract(.height) }
                    if node.childSizesArrive { moving.subtract([.width, .height]) }
                    if transacting?.isGeometryFeedback == true { moving = [] }
                    pass.layoutTransition = HostLayoutMotion(
                        animation: animating(.place), lanes: moving,
                        followsPresentation: transacting?.isGeometryFeedback == true)
                }
            }

            if !describeAll, !replace, previous != nil, !pass.changedProps.isEmpty {
                let travels = travel(.all)
                if plan != nil || !travels.isNothing || transacting != nil {
                    let measured = sizesArrive || node.reportsFrame
                    for property in pass.changedProps {
                        guard let value = node.props[property],
                              value.moves && property.facts.travels,
                              pass.transitions[property] == nil else { continue }
                        if measured, !property.facts.moves.isDisjoint(with: [.width, .height]) { continue }

                        let moves = animating(value.kind.union(property.facts.moves))
                        if moves.isNothing { continue }

                        pass.transitions[property] = HostTransition(animation: moves)
                    }
                }
            }
        }

        // Handler ids are kept per event, assigned in name order.
        // Design: docs/design/core/identity-and-diffing.md#handlers-and-their-ids
        var events: [Event: Int] = [:]
        let nodeEvents = node.rare?.events
        let nodeSyncEvents = node.rare?.syncEvents
        let asyncCount = nodeEvents?.count ?? 0
        let syncCount = nodeSyncEvents?.count ?? 0
        let totalEvents = asyncCount + syncCount
        if totalEvents > 0 {
            events.reserveCapacity(totalEvents)
            if totalEvents == 1 {
                if let (name, handler) = nodeEvents?.first {
                    let handlerId = previous?.events[name] ?? allocateHandlerId()
                    events[name] = handlerId
                    handlers[handlerId] = handler
                    syncHandlers.removeValue(forKey: handlerId)
                    handlerEnvironments[handlerId] = envValues
                } else if let (name, handler) = nodeSyncEvents?.first {
                    let handlerId = previous?.events[name] ?? allocateHandlerId()
                    events[name] = handlerId
                    syncHandlers[handlerId] = handler
                    handlers.removeValue(forKey: handlerId)
                    handlerEnvironments[handlerId] = envValues
                }
            } else if syncCount == 0, let nodeEvents {
                for (name, handler) in nodeEvents.sorted(by: { $0.key < $1.key }) {
                    let handlerId = previous?.events[name] ?? allocateHandlerId()
                    events[name] = handlerId
                    handlers[handlerId] = handler
                    syncHandlers.removeValue(forKey: handlerId)
                    handlerEnvironments[handlerId] = envValues
                }
            } else if asyncCount == 0, let nodeSyncEvents {
                for (name, handler) in nodeSyncEvents.sorted(by: { $0.key < $1.key }) {
                    let handlerId = previous?.events[name] ?? allocateHandlerId()
                    events[name] = handlerId
                    syncHandlers[handlerId] = handler
                    handlers.removeValue(forKey: handlerId)
                    handlerEnvironments[handlerId] = envValues
                }
            } else {
                var allKeys: [Event] = []
                allKeys.reserveCapacity(totalEvents)
                if let nodeEvents { allKeys.append(contentsOf: nodeEvents.keys) }
                if let nodeSyncEvents { allKeys.append(contentsOf: nodeSyncEvents.keys) }
                allKeys.sort()
                for name in allKeys {
                    let handlerId = previous?.events[name] ?? allocateHandlerId()
                    events[name] = handlerId
                    if let handler = nodeEvents?[name] {
                        handlers[handlerId] = handler
                        syncHandlers.removeValue(forKey: handlerId)
                    } else if let handler = nodeSyncEvents?[name] {
                        syncHandlers[handlerId] = handler
                        handlers.removeValue(forKey: handlerId)
                    }
                    handlerEnvironments[handlerId] = envValues
                }
            }
        }

        if let previous = previous, !previous.events.isEmpty {
            // An event this element no longer handles takes its id with it.
            for (name, handlerId) in previous.events where events[name] == nil {
                handlers.removeValue(forKey: handlerId)
                syncHandlers.removeValue(forKey: handlerId)
                handlerEnvironments.removeValue(forKey: handlerId)
            }
        }

        // Sent when the handled set changed; an empty map only for a continuing element.
        let eventsChanged: Bool
        if describeAll || previous == nil {
            eventsChanged = !events.isEmpty
        } else {
            let prevEvents = previous!.events
            eventsChanged = events.count != prevEvents.count
                || (!events.isEmpty && events.keys.contains { prevEvents[$0] == nil })
        }

        if eventsChanged {
            pass.eventsChanged = true
            pass.hostEvents = events.mapValues { Int32($0) }
        }

        pass.node = node
        pass.placeholder = placeholder
        pass.reads = reads
        pass.canvasReads = canvasReads
        pass.shapeReads = shapeReads
        pass.shapeSize = shapeSize
        pass.previous = previous
        pass.armed = armed
        pass.transacting = transacting
        pass.tasks = tasks
        pass.events = events
    }

    @inline(never)
    private func finishElement(_ pass: inout ElementPass, childrenResult: ChildrenDiffResult) -> DiffResult {
        let children = childrenResult.children
        let id = pass.id
        let node = pass.node
        let previous = pass.previous
        let plan = node.animation
        let armed = pass.armed
        let transacting = pass.transacting
        let lazySource = pass.lazySource
        let key = pass.key
        let views = pass.views
        let placeholder = pass.placeholder
        let within = pass.within
        var reads = pass.reads
        let builds = pass.builds
        let pushed = pass.pushed
        let seen = pass.seen
        let inputIsEnabled = pass.inputIsEnabled
        let session = pass.session

        if node.type == .fragment {
            let result: RenderedNode
            if let existing = previous {
                existing.props = [:]
                existing.events = [:]
                existing.key = key
                existing.views = views
                existing.placeholder = placeholder
                existing.view = within?.view
                existing.reads = reads
                existing.builds = builds
                existing.provided = pushed == 0 ? [] : Array(scope.suffix(pushed))
                existing.seen = seen
                existing.children = children
                result = existing
            } else {
                result = makeRenderedNode(
                    id: id,
                    type: .fragment,
                    props: [:],
                    events: [:],
                    key: key,
                    views: views,
                    placeholder: placeholder,
                    view: within?.view,
                    reads: reads,
                    builds: builds,
                    provided: pushed == 0 ? [] : Array(scope.suffix(pushed)),
                    seen: seen,
                    children: children)
            }
            result.slot = .none
            result.environmentValues = node.environmentValues
            result.inputIsEnabled = inputIsEnabled
            result.lazyIdentity = node.lazyIdentity
            result.wrapFragmentChildren = pass.wrapFragmentChildren
            result.distributedWrappers = pass.distributedWrappers
            let fragmentTransforms = children.count > 1 ? node.preferenceTransforms : []
            let folded = foldedPreferences(seeds: [], transforms: fragmentTransforms, children: children)
            result.preferenceTransforms = fragmentTransforms
            result.preferenceValues = folded
            if children.count > 1, !node.preferenceObservers.isEmpty {
                result.preferenceWatches = node.preferenceObservers.enumerated().map { index, observer in
                    let answer = folded[observer.box.key]?.value ?? observer.box.makeDefault()
                    if previous?.preferenceWatches.count == node.preferenceObservers.count,
                       let heard = previous?.preferenceWatches[index].last {
                        if !observer.box.same(heard, answer) {
                            fire { try await observer.run(heard, answer) }
                        }
                    } else {
                        fire { try await observer.run(answer, answer) }
                    }
                    return PreferenceWatch(box: observer.box, last: answer, run: observer.run)
                }
            }
            result.session = session
            return DiffResult(
                node: result,
                changed: childrenResult.anyChildChanged || childrenResult.idsArranged,
                layoutTransition: childrenResult.lastLayoutTransition)
        }

        // A child's value gate can start a layout animation without an ambient
        // transaction. Rebuilt enclosing frames must carry the same placement.
        var layoutTransition = pass.layoutTransition
        if NodeType.places.contains(node.type), armed.isEmpty,
           plan?.base?.isNothing != true, transacting?.disablesAnimations != true,
           transacting?.isGeometryFeedback != true,
           layoutTransition?.animation.isNothing != false,
           let descendant = childrenResult.lastLayoutTransition {
            var pending = transaction ?? Transaction()
            if pending.animation == nil { pending.animation = descendant.animation }
            let write = plan?.transaction(under: pending) ?? pending
            let timing = write.disablesAnimations ? Animation.none : write.animation ?? descendant.animation
            var lanes = AnimationLanes.all
            if plan?.animation(for: .place)?.isNothing == true { lanes.subtract(.place) }
            if plan?.animation(for: .width)?.isNothing == true { lanes.subtract(.width) }
            if plan?.animation(for: .height)?.isNothing == true { lanes.subtract(.height) }
            if node.childSizesArrive { lanes.subtract([.width, .height]) }
            layoutTransition = HostLayoutMotion(animation: timing, lanes: lanes)
        }

        var lazyRows: HostLazySource?
        var lazyContentChanged = false
        if let source = lazySource {
            if describeAll || source.lazyRows !== previous?.lazySource?.lazyRows {
                lazyRows = source.lazyRows
            }
            var contentReads = (previous?.reads ?? []).subtracting(source.lazyWindow.map { [$0] } ?? [])
            if let request = source.lazyRequestWindow { contentReads.remove(request) }
            lazyContentChanged = previous == nil
                || lazyRows != nil
                || previous.flatMap { renderedProps($0)[.items] } != node.props[.items]
                || !contentReads.isDisjoint(with: self.changed)
                || childrenResult.anyExistingChildChanged
        }

        if let previous, previous.anchorBoxes.count == node.anchorBoxes.count {
            for (box, before) in zip(node.anchorBoxes, previous.anchorBoxes) where box !== before {
                box.inherit(from: before)
            }
        }

        if let box = node.textLayoutBox,
            let before = previous?.textLayoutBox, box !== before {
            box.inherit(from: before)
        }

        let folded: [ObjectIdentifier: FoldedPreference]
        if node.rare == nil && (children.isEmpty || children.allSatisfy({ $0.preferenceValues.isEmpty })) {
            folded = [:]
        } else {
            folded = foldedPreferences(
                seeds: node.preferenceSeeds,
                transforms: node.preferenceTransforms,
                children: children)
        }

        let preferenceWatches: [PreferenceWatch] = (node.rare?.preferenceObservers.isEmpty ?? true)
            ? []
            : node.preferenceObservers.enumerated().map { index, observer in
                let answer = folded[observer.box.key]?.value ?? observer.box.makeDefault()

                if previous?.preferenceWatches.count == node.preferenceObservers.count,
                    let heard = previous?.preferenceWatches[index].last {
                    if !observer.box.same(heard, answer) {
                        fire { try await observer.run(heard, answer) }
                    }
                } else {
                    fire { try await observer.run(answer, answer) }
                }

                return PreferenceWatch(box: observer.box, last: answer, run: observer.run)
            }

        let sourceReads = reads
        if let rowStates = lazySource?.lazyRowReadings?.states, !rowStates.isEmpty {
            reads.formUnion(rowStates)
        }
        let drawingBodyReads = reads
        if !pass.canvasReads.isEmpty { reads.formUnion(pass.canvasReads) }
        if !pass.shapeReads.isEmpty { reads.formUnion(pass.shapeReads) }
        let result: RenderedNode
        if let existing = previous {
            // Slotted nodes store their canonical props solely in `SlotArena.props[slot]`.
            if existing.slot == .none { existing.props = node.props }
            existing.events = pass.events
            existing.animation = pass.animation?.animation ?? existing.animation ?? .inherited
            existing.lanes = pass.animation?.lanes ?? existing.lanes
            existing.gates = (node.animation?.gates.isEmpty ?? true) ? [] : node.animation!.gates.map(\.value)
            existing.key = key
            existing.views = views
            existing.placeholder = placeholder
            existing.view = within?.view
            existing.reads = reads
            existing.builds = builds
            existing.provided = pushed == 0 ? [] : Array(scope.suffix(pushed))
            existing.seen = seen
            existing.watched = (node.rare?.watches.isEmpty ?? true) ? [] : node.watches.map { $0.value }
            existing.children = children
            result = existing
        } else {
            result = makeRenderedNode(
                id: id,
                type: node.type,
                props: [:],
                events: pass.events,
                animation: pass.animation?.animation ?? .inherited,
                lanes: pass.animation?.lanes ?? .all,
                gates: (node.animation?.gates.isEmpty ?? true) ? [] : node.animation!.gates.map(\.value),
                key: key,
                views: views,
                placeholder: placeholder,
                view: within?.view,
                reads: reads,
                builds: builds,
                provided: pushed == 0 ? [] : Array(scope.suffix(pushed)),
                seen: seen,
                watched: (node.rare?.watches.isEmpty ?? true) ? [] : node.watches.map { $0.value },
                children: children
            )
            result.slot = arena.allocate(id: id, type: node.type)
        }
        result.environmentValues = node.environmentValues
        result.inputIsEnabled = inputIsEnabled
        result.placementPlan = node.animation
        result.childSizesArrive = node.childSizesArrive
        result.lazySource = lazySource
        result.lazySourceReads = sourceReads
        result.lazyIdentity = node.lazyIdentity
        result.lazyRequestGeneration = node.lazyRequestGeneration
        result.distributedWrappers = pass.distributedWrappers
        result.shapePath = node.shapePath
        result.shapeSize = pass.shapeSize
        result.shapeReads = pass.shapeReads
        result.canvas = node.canvas
        result.canvasReads = pass.canvasReads
        result.drawingBodyReads = drawingBodyReads
        node.canvas?.owner = result
        result.sizesArrive = pass.sizesArrive
        result.wrapFragmentChildren = pass.wrapFragmentChildren
        result.preferenceSeeds = node.preferenceSeeds
        result.anchorBoxes = node.anchorBoxes
        result.preferenceTransforms = node.preferenceTransforms
        result.preferenceValues = folded
        result.preferenceWatches = preferenceWatches
        result.preferenceLayer = pass.preferenceLayer
        result.textLayoutBox = node.textLayoutBox
        result.focusedValues = node.focusedValues
        result.sceneFocusedValues = node.sceneFocusedValues

        let hasNodeCode = node.customLayout != nil || !node.layoutValues.isEmpty || node.canvas != nil || node.shapePath != nil
        let existingCode = codeObjects.isEmpty ? nil : codeObjects[id]
        if previous != nil, existingCode != nil || !node.layoutValues.isEmpty,
           !NodeCode.sameLayoutValues(existingCode?.values ?? [:], node.layoutValues),
           let owner = customLayoutOwners.last {
            customLayoutsWithChangedValues.insert(owner)
        }
        let childLayoutValuesChanged = !customLayoutsWithChangedValues.isEmpty && customLayoutsWithChangedValues.remove(id) != nil
        let layoutObjectChanged = previous != nil && node.customLayout !== existingCode?.layout
        let customLayoutChanged = layoutObjectChanged || childLayoutValuesChanged
        if hasNodeCode {
            codeObjects[id] = NodeCode(layout: node.customLayout, values: node.layoutValues, canvas: node.canvas,
                                       shapeOwner: node.shapePath == nil ? nil : result)
        } else if existingCode != nil {
            codeObjects.removeValue(forKey: id)
        }

        result.destroying = node.destroying
        result.tasks = pass.tasks
        result.session = session

        // Commit directly into `SlotArena` in strict post-order (children already committed above).
        if pass.fresh || previous == nil {
            if result.slot == .none {
                result.slot = arena.allocate(id: id, type: node.type)
            }
            arena.commitInitial(
                slot: result.slot,
                allProps: node.props,
                events: pass.hostEvents,
                eventsChanged: pass.eventsChanged,
                animation: pass.animation,
                layoutTransition: layoutTransition,
                lazyRows: lazyRows,
                lazyIdentity: pass.lazyIdentity,
                lazyRequestGeneration: pass.lazyRequestGeneration,
                isForEachIdentity: pass.isForEachIdentity,
                lazyContentChanged: lazyContentChanged,
                customLayoutChanged: customLayoutChanged,
                replaced: pass.replace,
                childSlots: childrenResult.childSlots,
                arrangedChildren: childrenResult.idsArranged)
        } else {
            arena.commitUpdate(
                slot: result.slot,
                allProps: node.props,
                changedProps: pass.changedProps,
                clearedProps: pass.clearedProps,
                transitions: pass.transitions,
                events: pass.eventsChanged ? pass.hostEvents : nil,
                animation: pass.animation,
                layoutTransition: layoutTransition,
                lazyRows: lazyRows,
                lazyIdentity: pass.lazyIdentity,
                lazyIdentityChanged: pass.lazyIdentityChanged,
                lazyRequestGeneration: pass.lazyRequestGeneration,
                lazyRequestGenChanged: pass.lazyRequestGenChanged,
                isForEachIdentity: pass.isForEachIdentity,
                lazyContentChanged: lazyContentChanged,
                customLayoutChanged: customLayoutChanged,
                childSlots: childrenResult.childSlots,
                childrenArranged: childrenResult.idsArranged)
        }

        let slotDirty = arena.isDirtyInCurrentFrame(result.slot)
        return DiffResult(
            node: result,
            changed: slotDirty || childrenResult.anyChildChanged,
            layoutTransition: layoutTransition)
    }

    /// An element id's author-given name, where it has one.
    private func manualName(of id: ElementId) -> String? {
        if case .manual(let name) = id { return name }

        return nil
    }

    /// The frame a bare container's content runs under: the view the walk is in,
    /// with this element's own count and reads.
    private func bareFrame(for rendered: RenderedNode?, builds: Int) -> BuildScope.Frame? {
        guard let view = bodies.last ?? rendered?.view else { return nil }

        return BuildScope.Frame(
            view: view,
            builds: builds,
            read: rendered?.reads ?? [],
            changed: changed,
            names: named,
            everything: describeAll)
    }

    /// Why a composed view is built rather than carried, in words - the carry's
    /// questions in the carry's order. Asked only while an inspector records.
    private func reason(
        _ stateful: Node.Stateful,
        node: Node,
        rendered: RenderedNode?,
        seen: ScopeSnapshot
    ) -> String {
        guard let rendered else { return "first time" }

        let causes = rendered.reads.intersection(changed)

        if !causes.isEmpty {
            return "for " + names(of: causes)
        }

        if describeAll {
            return "the whole tree"
        }

        guard let kept = rendered.views.first, kept.type == stateful.viewType else {
            return "a different view here"
        }

        if rendered.seen != seen {
            return "an environment it sees was replaced"
        }

        if let wrote = rendered.placeholder, !sameWriting(node, as: wrote) {
            return "its parent wrote it differently"
        }

        if let input = Input.difference(stateful.inputs, kept.inputs) {
            return "built with a new \(input)"
        }

        return "with its parent"
    }

    /// States by the names their authors gave them, in name order.
    private func names(of states: Set<ObjectIdentifier>) -> String {
        states.map { named[$0] ?? "state" }.sorted().joined(separator: ", ")
    }

    /// Whether the parent wrote the same things on a composed view as last render.
    /// Design: docs/design/core/identity-and-diffing.md#what-the-parent-wrote
    private func sameWriting(_ node: Node, as kept: Node) -> Bool {
        guard node.props == kept.props,
            NodeCode.sameLayoutValues(node.layoutValues, kept.layoutValues),
            node.inheritedMembers == kept.inheritedMembers,
            node.hasExplicitFontBasis == kept.hasExplicitFontBasis,
            node.lazyIdentity == kept.lazyIdentity,
            node.lazyGridSectionLayout == kept.lazyGridSectionLayout,
            node.animation == kept.animation,
            node.children.isEmpty, kept.children.isEmpty,
            node.sameEventKeys(as: kept),
            node.watches.count == kept.watches.count,
            node.created.count == kept.created.count,
            node.destroying.count == kept.destroying.count,
            node.tasks.count == kept.tasks.count,
            node.environments.count == kept.environments.count,
            node.preferenceSeeds.count == kept.preferenceSeeds.count,
            node.preferenceObservers.map(\.box.key) == kept.preferenceObservers.map(\.box.key),
            node.preferenceTransforms.isEmpty, kept.preferenceTransforms.isEmpty,
            node.focusedValues.same(as: kept.focusedValues),
            node.sceneFocusedValues.same(as: kept.sceneFocusedValues)
        else { return false }

        // A preference written on a composed view is part of its description.
        // In particular, a Color background may publish a new Text.Layout
        // generation while every visual property stays the same. Keeping its
        // old seed would leave selection readers with the initial empty layout.
        for (fresh, old) in zip(node.preferenceSeeds, kept.preferenceSeeds) {
            guard fresh.box.key == old.box.key,
                  fresh.box.same(fresh.value(), old.value()) else { return false }
        }

        for (fresh, old) in zip(node.watches, kept.watches)
        where fresh.matches(old.value) != true {
            return false
        }

        for (fresh, old) in zip(node.tasks, kept.tasks)
        where !fresh.matches(old.value) {
            return false
        }

        for (fresh, old) in zip(node.environments, kept.environments)
        where fresh.key != old.key || fresh.object !== old.object {
            return false
        }

        return true
    }

    /// Carries a composed element whose inputs, reads and writing all held: nothing
    /// under it is built, and the handlers the parent wrote on it are taken fresh.
    /// Design: docs/design/core/identity-and-diffing.md#what-the-parent-wrote
    private func carry(
        _ rendered: RenderedNode,
        written node: Node
    ) -> DiffResult {
        if let nodeEvents = node.rare?.events {
            for (name, handler) in nodeEvents {
                if let id = rendered.events[name] {
                    handlers[id] = handler
                }
            }
        }
        if let nodeSyncEvents = node.rare?.syncEvents {
            for (name, handler) in nodeSyncEvents {
                if let id = rendered.events[name] {
                    syncHandlers[id] = handler
                }
            }
        }

        if rendered.preferenceWatches.count == node.preferenceObservers.count {
            for index in node.preferenceObservers.indices {
                rendered.preferenceWatches[index].run = node.preferenceObservers[index].run
            }
        }

        // Its `.onDisappear`: its body's last ones, then the parent's, taken fresh.
        rendered.destroying =
            Array(rendered.destroying.dropLast(node.destroying.count)) + node.destroying

        rendered.placeholder = node

        return revisitNode(rendered, walking: false)
    }

    /// The nearest provided object per type, by identity - what a carry compares.
    private func snapshot() -> ScopeSnapshot {
        if cachedScopeVersion == scopeVersion {
            return cachedScopeSnapshot
        }
        var seenMap: [ObjectIdentifier: ObjectIdentifier] = Dictionary(minimumCapacity: scope.count)

        for entry in scope {
            seenMap[entry.key] = ObjectIdentifier(entry.object)
        }

        let snap = ScopeSnapshot(seenMap)
        cachedScopeSnapshot = snap
        cachedScopeVersion = scopeVersion
        return snap
    }
}

/// Values passed between the element's stages. Preparation and completion return
/// before the next subtree is entered, keeping temporary work off the recursive stack.
private struct ElementPass {
    let id: ElementId
    let rendered: RenderedNode?
    var node: Node
    let forced: Bool
    let sizesArrive: Bool
    let wrapFragmentChildren: Bool
    let start: Int
    var builtFrom: Int
    var inspected = false
    var pushed = 0
    var entered = 0
    var enteredScene = false
    var views: [(
        type: String,
        boxes: [(path: String, box: StateBox)],
        inputs: [(path: String, input: Input)],
        placeholder: Node,
        reads: Set<ObjectIdentifier>)] = []
    var key: String?
    var builds = 0
    var placeholder: Node?
    var reads: Set<ObjectIdentifier> = []
    var session: AnyObject?
    var seen: ScopeSnapshot = .empty
    var within: BuildScope.Frame?
    var inputIsEnabled = true
    var lazySource: Node?
    var authored: Node
    var canvasReads: Set<ObjectIdentifier> = []
    var shapeReads: Set<ObjectIdentifier> = []
    var shapeSize: Size?
    var previous: RenderedNode?
    var replace = false
    var fresh = false
    var isForEachIdentity = false
    var lazyIdentity: String?
    var lazyIdentityChanged = false
    var lazyRequestGeneration: Int?
    var lazyRequestGenChanged = false
    var changedProps: [Prop] = []
    var clearedProps: [Prop] = []
    var transitions: [Prop: HostTransition] = [:]
    var eventsChanged = false
    var hostEvents: [Event: Int32] = [:]
    var animation: HostLayoutMotion?
    var layoutTransition: HostLayoutMotion?
    var armed: Set<Int> = []
    var transacting: Transaction?
    var tasks: [MountedTask] = []
    var events: [Event: Int] = [:]
    var distributedWrappers: [(beforeView: Int, node: Node)] = []
    var preferenceLayer: PreferenceLayerWatch?

    init(
        id: ElementId, rendered: RenderedNode?, node: Node, forced: Bool,
        sizesArrive: Bool, wrapFragmentChildren: Bool, start: Int
    ) {
        self.id = id
        self.rendered = rendered
        self.node = node
        self.forced = forced
        self.sizesArrive = sizesArrive
        self.wrapFragmentChildren = wrapFragmentChildren
        self.start = start
        builtFrom = start
        authored = node
    }
}
