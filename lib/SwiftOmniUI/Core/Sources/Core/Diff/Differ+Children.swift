//
//  Differ+Children.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// An element's children matched against the last render's - by `.id()`, then by
// builder path, then by position - and patched.
// Design: docs/design/core/identity-and-diffing.md#keys

final class HostClaimedIds {
    var used: Set<ElementId> = []
    var variantCounts: [String: Int] = [:]
}

extension Differ {
    static func enclosingHostClaimedIds(excluding target: RenderedNode?) -> HostClaimedIds? {
        guard let target else { return nil }
        var host = target.parent
        while let current = host, current.type == .fragment {
            host = current.parent
        }
        guard let host else { return nil }
        let claimed = HostClaimedIds()
        func collect(_ node: RenderedNode) {
            guard node !== target else { return }
            if node.type == .fragment {
                for child in node.children { collect(child) }
            } else {
                claimed.used.insert(node.id)
            }
        }
        for child in host.children { collect(child) }
        return claimed
    }

    /// Reconciles a synchronous preference-backed ZStack (`base` + derived `layer`):
    /// `base` renders first so its folded preference value is fed directly to `spec.build`
    /// in the same pass, avoiding a `@State` + async `onPreferenceChange` second render.
    func reconcilePreferenceLayerChildren(
        of previous: RenderedNode?,
        node: Node,
        spec: PreferenceLayerSpec,
        into patch: inout HostPatch,
        sizesArrive: Bool,
        wrapFragmentChildren: Bool,
        hostClaimedIds: HostClaimedIds?
    ) -> ([RenderedNode], PreferenceLayerWatch) {
        let prevChildren = previous?.children ?? []
        let prevMountedIds: [ElementId]? = prevChildren.contains(where: { $0.type == .fragment })
            ? mountedIds(of: prevChildren) : nil
        let baseIndex = spec.over ? 0 : 1
        let layerIndex = spec.over ? 1 : 0
        let prevBase: RenderedNode? = prevChildren.count == 2 ? prevChildren[baseIndex] : nil
        let prevLayer: RenderedNode? = prevChildren.count == 2 ? prevChildren[layerIndex] : nil

        let baseNode = node.children[0]
        let baseMatch: RenderedNode? = {
            guard let prevBase else { return nil }
            if let manual = baseNode.id {
                return prevBase.id == .manual(manual) ? prevBase : nil
            }
            return prevBase.id.isManual ? nil : prevBase
        }()
        let baseId = baseMatch?.id ?? identity(for: baseNode)
        let (renderedBase, basePatch) = element(
            id: baseId, rendered: baseMatch, node: baseNode,
            sizesArrive: sizesArrive, wrapFragmentChildren: wrapFragmentChildren,
            hostClaimedIds: hostClaimedIds)
        renderedBase.authoredManualId = baseNode.id

        let answer = renderedBase.preferenceValues[spec.box.key]?.value ?? spec.box.makeDefault()
        let layerNode = spec.build(answer)
        let layerMatch: RenderedNode? = {
            guard let prevLayer else { return nil }
            if let manual = layerNode.id {
                return prevLayer.id == .manual(manual) ? prevLayer : nil
            }
            return prevLayer.id.isManual ? nil : prevLayer
        }()
        var layerId = layerMatch?.id ?? identity(for: layerNode)
        if layerId == renderedBase.id {
            layerId = .auto(allocateElementId())
        }
        let (renderedLayer, layerPatch) = element(
            id: layerId, rendered: layerMatch, node: layerNode,
            sizesArrive: sizesArrive, wrapFragmentChildren: wrapFragmentChildren,
            hostClaimedIds: hostClaimedIds)
        renderedLayer.authoredManualId = layerNode.id

        if !prevChildren.isEmpty {
            let kept: Set<ElementId> = [renderedBase.id, renderedLayer.id]
            for child in prevChildren where !kept.contains(child.id) {
                forget(child)
            }
        }

        let children = spec.over ? [renderedBase, renderedLayer] : [renderedLayer, renderedBase]
        let rawPatches = spec.over ? [basePatch, layerPatch] : [layerPatch, basePatch]
        var patches: [HostPatch] = []
        patches.reserveCapacity(2)
        for (child, childPatch) in zip(children, rawPatches) {
            if child.type == .fragment {
                switch childPatch.children {
                case .arranged(let list):
                    patches.append(contentsOf: list)
                case .changed(let list):
                    let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    patches.append(contentsOf: flattened(of: child.children).map {
                        byID[$0.id] ?? HostPatch(id: $0.id, type: $0.type)
                    })
                case .unchanged:
                    patches.append(contentsOf: flattened(of: child.children).map {
                        HostPatch(id: $0.id, type: $0.type)
                    })
                }
            } else {
                patches.append(childPatch)
            }
        }

        let idsMatch = prevMountedIds.map { sameMountedIds(patches: patches, ids: $0) }
            ?? sameMountedIds(patches: patches, rendered: prevChildren)
        if describeAll || !idsMatch {
            patch.children = .arranged(patches)
        } else {
            let changed = patches.filter { !$0.isEmpty }
            patch.children = changed.isEmpty ? .unchanged : .changed(changed)
        }

        return (children, PreferenceLayerWatch(spec: spec, last: answer))
    }

    /// Matches this render's children against the last one's and patches each. An
    /// unchanged key sequence sends only the children with something to say; a
    /// changed one sends the complete list in order.
    /// Design: docs/design/core/identity-and-diffing.md#keys
    func reconcileChildren(
        of previous: RenderedNode?,
        node: Node,
        into patch: inout HostPatch,
        sizesArrive: Bool,
        keepingLazyRows: Bool = false,
        wrapFragmentChildren: Bool = false,
        hostClaimedIds: HostClaimedIds? = nil
    ) -> [RenderedNode] {
        let rendered = previous?.children ?? []
        if node.children.isEmpty && rendered.isEmpty {
            return []
        }

        // Zero-allocation fast path for single-child containers (every `.frame`,
        // `ScrollView`, `Button`, `NavigationStack`, single-child wrapper).
        if !keepingLazyRows && hostClaimedIds == nil && node.children.count == 1 && rendered.count <= 1 {
            let childNode = node.children[0]
            let prev = rendered.first
            let prevMountedIds: [ElementId]? = prev?.type == .fragment ? mountedIds(of: rendered) : nil
            let match: RenderedNode?
            if let prev {
                if let manual = childNode.id {
                    let prevManual: String?
                    if let raw = prev.authoredManualId { prevManual = raw }
                    else if case .manual(let key) = prev.id { prevManual = key }
                    else { prevManual = nil }
                    match = prevManual == manual ? prev : nil
                } else if let key = childNode.key {
                    match = (!prev.id.isManual && prev.key == key) ? prev : nil
                } else {
                    match = (!prev.id.isManual && prev.key == nil) ? prev : nil
                }
            } else {
                match = nil
            }
            let id = match?.id ?? identity(for: childNode)
            let (child, childPatch) = element(
                id: id, rendered: match, node: childNode,
                sizesArrive: sizesArrive, wrapFragmentChildren: wrapFragmentChildren,
                hostClaimedIds: nil)
            child.authoredManualId = childNode.id
            if let prev, match == nil {
                forget(prev)
            }
            if child.type == .fragment {
                let patches: [HostPatch]
                switch childPatch.children {
                case .arranged(let list):
                    patches = list
                case .changed(let list):
                    let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    patches = flattened(of: child.children).map {
                        byID[$0.id] ?? HostPatch(id: $0.id, type: $0.type)
                    }
                case .unchanged:
                    patches = flattened(of: child.children).map {
                        HostPatch(id: $0.id, type: $0.type)
                    }
                }
                let idsMatch = prevMountedIds.map { sameMountedIds(patches: patches, ids: $0) }
                    ?? sameMountedIds(patches: patches, rendered: rendered)
                if describeAll || !idsMatch {
                    patch.children = .arranged(patches)
                } else {
                    let changed = patches.filter { !$0.isEmpty }
                    patch.children = changed.isEmpty ? .unchanged : .changed(changed)
                }
            } else if describeAll || prev == nil || (prevMountedIds.map { !sameMountedIds(patches: [childPatch], ids: $0) } ?? (prev!.id != child.id)) {
                patch.children = .arranged([childPatch])
            } else {
                patch.children = childPatch.isEmpty ? .unchanged : .changed([childPatch])
            }
            return [child]
        }

        let prevMountedIds: [ElementId]? = rendered.contains(where: { $0.type == .fragment })
            ? mountedIds(of: rendered) : nil
        var hostClaimed: HostClaimedIds? = hostClaimedIds
        var byManualId: [String: RenderedNode] = [:]
        var byKey: [String: RenderedNode] = [:]
        var lazyRowsById: [ElementId: RenderedNode] = [:]
        var unkeyed: [RenderedNode] = []
        let trackUsed = !rendered.isEmpty || node.children.count > 1 || hostClaimed != nil
        var used: Set<ElementId> = []
        if trackUsed && !rendered.isEmpty && !node.children.isEmpty { used.reserveCapacity(node.children.count) }

        if !rendered.isEmpty {
            if keepingLazyRows { lazyRowsById.reserveCapacity(rendered.count) }
            for child in rendered {
                if keepingLazyRows, child.lazyIdentity != nil {
                    // A new row can enter before a retained row in source order.
                    // Reserve the old rows' mounted ids before building any new row.
                    // A transparent fragment's children share this same host.
                    let hc = hostClaimed ?? { let created = HostClaimedIds(); hostClaimed = created; return created }()
                    if child.type == .fragment {
                        used.insert(child.id)
                        hc.used.formUnion(mountedIds(of: [child]))
                    } else {
                        hc.used.insert(child.id)
                    }
                    lazyRowsById[child.id] = child
                    continue
                }
                if let raw = child.authoredManualId {
                    if byManualId[raw] == nil { byManualId[raw] = child }
                } else if case .manual(let key) = child.id {
                    byManualId[key] = child
                }

                // First wins, so two elements claiming one path behave like a repeated `.id()`.
                if let key = child.key, byKey[key] == nil {
                    byKey[key] = child
                }
                if child.key == nil { unkeyed.append(child) }
            }
        }

        var children: [RenderedNode] = []
        var patches: [HostPatch] = []
        var claimed: Set<ElementId> = []
        if !node.children.isEmpty {
            children.reserveCapacity(node.children.count)
            patches.reserveCapacity(node.children.count)
            if !rendered.isEmpty { claimed.reserveCapacity(min(rendered.count, node.children.count)) }
        }
        var unkeyedSoFar = 0
        var manualSeen: [String: Int] = [:]

        for (index, childNode) in node.children.enumerated() {
            let isWindowRow = keepingLazyRows && childNode.lazyIdentity != nil
            // The lazy producer's placeholders carry the old mounted id. The
            // source identity also has to match, in case a new row authored that id.
            let retainedRow = lazyRowsById.isEmpty ? nil : childNode.id.flatMap { lazyRowsById[.manual($0)] }.flatMap {
                $0.lazyIdentity == childNode.lazyIdentity ? $0 : nil
            }
            if let retainedRow, claimed.contains(retainedRow.id) { continue }

            // A repeated `.id()` takes a stable variant: the id, a NUL, its occurrence.
            // Design: docs/design/core/identity-and-diffing.md#repeated-ids
            var childNode = childNode
            let localAuthoredId: String?
            if let retainedRow {
                localAuthoredId = retainedRow.authoredManualId
            } else if let rawId = childNode.id {
                let occurrence = manualSeen[rawId, default: 0]
                manualSeen[rawId] = occurrence + 1

                if occurrence > 0 {
                    let disambiguated = "\(rawId)\u{0}\(occurrence)"
                    childNode.id = disambiguated
                    localAuthoredId = disambiguated
                } else {
                    localAuthoredId = rawId
                }
            } else {
                localAuthoredId = nil
            }

            let match: RenderedNode? = if rendered.isEmpty {
                nil
            } else if isWindowRow {
                retainedRow
            } else {
                self.match(
                    childNode,
                    at: childNode.key == nil ? unkeyedSoFar : index,
                    rendered: unkeyed,
                    byManualId: byManualId,
                    byKey: byKey,
                    claimed: claimed)
            }

            if !rendered.isEmpty, childNode.key == nil, !isWindowRow {
                unkeyedSoFar += 1
            }

            if let match {
                claimed.insert(match.id)
            }

            var id: ElementId
            if let retainedRow {
                id = retainedRow.id
            } else if let match, !used.contains(match.id), hostClaimed?.used.contains(match.id) != true {
                id = match.id
            } else {
                id = identity(for: childNode)
                let taken = (trackUsed && used.contains(id)) || hostClaimed?.used.contains(id) == true
                if taken {
                    if case .manual(let base) = id {
                        let hc = hostClaimed ?? { let created = HostClaimedIds(); hostClaimed = created; return created }()
                        var step = hc.variantCounts[base, default: 1]
                        var candidate = ElementId.manual("\(base)\u{0}\(step)")
                        while used.contains(candidate) || hc.used.contains(candidate) {
                            step += 1
                            candidate = .manual("\(base)\u{0}\(step)")
                        }
                        hc.variantCounts[base] = step + 1
                        id = candidate
                    } else {
                        id = .auto(allocateElementId())
                    }
                }
            }

            if trackUsed { used.insert(id) }

            let (child, childPatch) = if let retainedRow {
                // Only the viewport moved. Keep the retained row's description,
                // while still visiting any state changes inside its subtree.
                revisit(retainedRow, walking: false)
            } else {
                element(id: id, rendered: match, node: childNode,
                        sizesArrive: sizesArrive, wrapFragmentChildren: wrapFragmentChildren,
                        hostClaimedIds: hostClaimed)
            }
            child.authoredManualId = localAuthoredId

            // A fragment anchors its subtree here but mounts no element of its
            // own: its children are patched into this list directly - every one
            // of them, an unchanged child as an empty patch, since an arranged
            // list the host reads as complete cannot silently drop a seat.
            if child.type == .fragment {
                let hc: HostClaimedIds
                if let existing = hostClaimed {
                    hc = existing
                } else {
                    hc = HostClaimedIds()
                    for prev in children where prev.type != .fragment { hc.used.insert(prev.id) }
                    hostClaimed = hc
                }
                for mountedId in mountedIds(of: [child]) { hc.used.insert(mountedId) }
                children.append(child)
                switch childPatch.children {
                case .arranged(let list):
                    patches.append(contentsOf: list)
                case .changed(let list):
                    let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    patches.append(contentsOf: flattened(of: child.children).map {
                        byID[$0.id] ?? HostPatch(id: $0.id, type: $0.type)
                    })
                case .unchanged:
                    patches.append(contentsOf: flattened(of: child.children).map {
                        HostPatch(id: $0.id, type: $0.type)
                    })
                }
            } else {
                hostClaimed?.used.insert(child.id)
                children.append(child)
                patches.append(childPatch)
            }
        }

        if !rendered.isEmpty {
            for child in rendered where !claimed.contains(child.id) {
                forget(child)
            }
        }

        // The arrangement is sent only when it changed - and what the host
        // arranges is the PATCH list: a fragment's children stand in it
        // directly, so the sequence to compare is the one the host was last
        // told, not the one `children` keeps (which holds the fragments).
        let idsMatch = prevMountedIds.map { sameMountedIds(patches: patches, ids: $0) }
            ?? sameMountedIds(patches: patches, rendered: rendered)
        if describeAll || !idsMatch {
            patch.children = .arranged(patches)
        } else {
            let changed = patches.filter { !$0.isEmpty }
            patch.children = changed.isEmpty ? .unchanged : .changed(changed)
        }

        return children
    }

    private func sameMountedIds(patches: [HostPatch], ids: [ElementId]) -> Bool {
        guard patches.count == ids.count else { return false }
        for index in patches.indices where patches[index].id != ids[index] {
            return false
        }
        return true
    }

    /// Allocation-free check of whether `patches.map(\.id) == mountedIds(of: rendered)`.
    private func sameMountedIds(patches: [HostPatch], rendered: [RenderedNode]) -> Bool {
        var index = 0
        func check(_ nodes: [RenderedNode]) -> Bool {
            for node in nodes {
                if node.type == .fragment {
                    if !check(node.children) { return false }
                } else {
                    if index >= patches.count || patches[index].id != node.id { return false }
                    index += 1
                }
            }
            return true
        }
        return check(rendered) && index == patches.count
    }

    /// The ids a host was told this list holds: a fragment mounts nothing of
    /// its own, so its children answer in its place - recursively, a fragment
    /// inside one standing in it the same way.
    func mountedIds(of rendered: [RenderedNode]) -> [ElementId] {
        flattened(of: rendered).map(\.id)
    }

    /// The children as the host holds them: fragments lifted out, their own
    /// children standing in their place however deep the nesting.
    func flattened(of rendered: [RenderedNode]) -> [RenderedNode] {
        var mounted: [RenderedNode] = []
        mounted.reserveCapacity(rendered.count)
        func append(_ nodes: [RenderedNode]) {
            for node in nodes {
                if node.type == .fragment {
                    append(node.children)
                } else {
                    mounted.append(node)
                }
            }
        }
        append(rendered)
        return mounted
    }

    /// The rendered element a node continues: by the author's `.id()`, then by the
    /// builder path, then by position - three ways that never meet.
    /// Design: docs/design/core/identity-and-diffing.md#keys
    private func match(
        _ node: Node,
        at index: Int,
        rendered: [RenderedNode],
        byManualId: [String: RenderedNode],
        byKey: [String: RenderedNode],
        claimed: Set<ElementId>
    ) -> RenderedNode? {
        if let id = node.id {
            let match = byManualId[id]
            return match.flatMap { claimed.contains($0.id) ? nil : $0 }
        }

        if let key = node.key {
            let match = byKey[key]
            return match.flatMap {
                claimed.contains($0.id) || $0.id.isManual ? nil : $0
            }
        }

        guard index < rendered.count else { return nil }

        let candidate = rendered[index]

        guard case .auto = candidate.id, !claimed.contains(candidate.id) else {
            return nil
        }

        return candidate
    }
}
