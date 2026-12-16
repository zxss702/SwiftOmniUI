// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// What a host holds (`RenderedNode`) and what it is told next (`HostPatch`).
// Design: docs/design/core/identity-and-diffing.md#keys

/// A background/overlay layer built synchronously from a sibling base child's
/// folded preference for `box.key`, without an intermediate `@State` bounce.
struct PreferenceLayerSpec {
    let box: PreferenceKeyBox
    let over: Bool
    let build: (Any) -> Node
}

/// The active preference layer on a mounted `RenderedNode`, holding its latest
/// folded preference value so `revisit` only rebuilds the layer when it moves.
struct PreferenceLayerWatch {
    var spec: PreferenceLayerSpec
    var last: Any
}

/// An element's key, stable for as long as the element lives.
///
/// `.auto` is a number the differ assigns and `.manual` is what the author
/// passed to `.id()`; the two never collide. An automatic key survives a render
/// while the element is written in the same place in the source, or stands at
/// the same position when put in by hand. A manual one survives anywhere, which
/// is what a collection needs.
public enum ElementId: Hashable, Sendable {
    /// Assigned by the differ, from a counter, never reused. Written as a
    /// number.
    case auto(Int)

    /// Written by the author with `.id()`. Written as text, which is what
    /// keeps the two namespaces from ever colliding.
    case manual(String)

    /// Whether the author named this one - an element matched by its builder path
    /// must not take an author's name.
    var isManual: Bool {
        if case .manual = self { return true }

        return false
    }
}

/// Immutable snapshot of the nearest environment objects in scope, allowing
/// O(1) pointer-identity comparison when a carried view sees the same scope.
final class ScopeSnapshot: Equatable, Sendable {
    static let empty = ScopeSnapshot([:])
    let map: [ObjectIdentifier: ObjectIdentifier]

    init(_ map: [ObjectIdentifier: ObjectIdentifier]) {
        self.map = map
    }

    static func == (lhs: ScopeSnapshot, rhs: ScopeSnapshot) -> Bool {
        lhs === rhs || lhs.map == rhs.map
    }
}

/// One element as it stands on the host - a class, so unchanged parts of one
/// tree are shared into the next.
final class RenderedNode {
    /// The live ownership path used to reach a state's readers without walking
    /// unrelated mounted rows, pages or windows.
    weak var parent: RenderedNode?

    /// The dirty epoch whose marking pass last reached this node up its parent
    /// chain. A clean walk visits a node only while this still names the current
    /// walk's epoch; an unchanged subtree then carries on one integer compare
    /// instead of membership in a set rebuilt from every affected path each frame.
    /// Writes mark it at the renderer's epoch; the walk advances the epoch so the
    /// marks it consumed expire without a sweep. `0` means never marked.
    /// Design: docs/design/core/incremental-invalidation.md
    var dirtyEpoch = 0
    /// Who this element is. Fixed for as long as it stays in the tree.
    let id: ElementId

    /// The kind of control the host made; a change of it replaces the element.
    var type: NodeType

    /// Every property the host has been told about, as it was told.
    var props: [Prop: PropValue]

    /// Event token to the handler id the host quotes back, kept for as long as the
    /// element handles that event.
    var events: [Event: Int]

    /// The builder path the element was written at (`Node.key`).
    var key: String?

    /// Raw manual `.id()` / `ForEach` identity within its immediate fragment before
    /// host-level sibling disambiguation.
    var authoredManualId: String?

    /// The source row this element contributes to its lazy parent's geometry.
    var lazyIdentity: String?

    /// The most recent lazy viewport request represented by this element.
    var lazyRequestGeneration: Int?

    /// A size-dependent canvas's core-side drawing closure and its own state
    /// reads. Body reads stay separate so replacing a drawing does not discard
    /// dependencies the rest of the view still owns.
    var canvas: CanvasBox?
    var shapePath: ((Size) -> [Double])?
    var shapeSize: Size?
    var shapeReads: Set<ObjectIdentifier> = []
    var canvasReads: Set<ObjectIdentifier> = []
    var drawingBodyReads: Set<ObjectIdentifier> = []

    /// The composed views this element was built by, outermost first: each one's
    /// type, its state boxes by path, what it was built with, the placeholder node
    /// that held it, and what its own body read.
    /// Design: docs/design/core/identity-and-diffing.md#state-survives-a-rebuild
    var views: [(
        type: String,
        boxes: [(path: String, box: StateBox)],
        inputs: [(path: String, input: Input)],
        placeholder: Node,
        reads: Set<ObjectIdentifier>)]

    /// What stood in for this element's subtree, kept so the clean walk can build it
    /// again without the parent; nil for a leaf.
    /// Design: docs/design/core/identity-and-diffing.md#the-clean-walk
    var placeholder: Node?

    /// The composed view whose body wrote this element, for `debugInfo()` in a bare
    /// container's braces.
    var view: String?

    /// The states this element's builds read. A lazy window can add dependencies
    /// while reusing its source; the renderer counts only the changed readers.
    /// Design: docs/design/core/invalidation.md#live-readers
    var reads: Set<ObjectIdentifier> {
        didSet {
            guard reads != oldValue else { return }
            let added = reads.subtracting(oldValue)
            let removed = oldValue.subtracting(reads)
            if !added.isEmpty { Renderer.shared.reading(added) }
            if !removed.isEmpty { Renderer.shared.unreading(removed) }
            Renderer.shared.index(self, adding: added, removing: removed)
        }
    }

    /// A lazy container's identities and row closures, before materialization.
    /// A data or environment rebuild replaces this with a fresh description.
    var lazySource: Node?

    /// Container/body dependencies kept separately from the current window's row reads.
    var lazySourceReads: Set<ObjectIdentifier> = []

    /// How many times this element has been described, for `debugInfo()`.
    var builds: Int

    /// What this element provided to its subtree, pushed again by the clean walk.
    var provided: [(key: ObjectIdentifier, object: AnyObject)]

    /// The keyed environment this element wrote, overlaid again by the clean walk.
    var environmentValues = EnvironmentValues()

    /// The interaction environment at the composed view's entry, before its
    /// body adds any local modifiers. A parent change must invalidate carries.
    var inputIsEnabled = true

    /// The `.focusedValue` bag this element publishes while the focus stands
    /// in its subtree - what the `FocusedValueStore`'s chain fold reads. Kept
    /// so the clean walk folds the same tree.
    var focusedValues = FocusedValues()

    /// Its `.focusedSceneValue` writes, folded into its scene's answers the
    /// same way.
    var sceneFocusedValues = FocusedValues()

    /// The nearest provided object per type when the composed view here was built,
    /// which a carry compares.
    var seen: ScopeSnapshot

    /// The `.onChanged` values of its last build, in written order - the values
    /// only; the closures belong to their render.
    var watched: [Any]

    /// What `.onDisappear` runs as it leaves: its last build's closures.
    var destroying: [EventHandler] = []

    /// Jobs owned by this element, retained when the authored node is rebuilt.
    var tasks: [MountedTask] = []

    /// What the element holds for its life, where it asked for one.
    var session: AnyObject?

    /// The `.preference` offers this element wrote, kept for the clean walk
    /// which rebuilds the folded answers from them and its children.
    var preferenceSeeds: [PreferenceSeed] = []

    var anchorBoxes: [AnchorBox] = [] {
        didSet {
            guard !oldValue.isEmpty || !anchorBoxes.isEmpty else { return }
            if oldValue.isEmpty && anchorBoxes.count == 1 {
                Renderer.shared.index(self, adding: [anchorBoxes[0].identity], removing: [])
                return
            }
            if anchorBoxes.isEmpty && oldValue.count == 1 {
                Renderer.shared.index(self, adding: [], removing: [oldValue[0].identity])
                return
            }
            let before = Set(oldValue.map(\.identity))
            let after = Set(anchorBoxes.map(\.identity))
            Renderer.shared.index(self, adding: after.subtracting(before), removing: before.subtracting(after))
        }
    }

    /// The `.transformPreference` rewrites of this element's offer, same
    /// keeping.
    var preferenceTransforms: [PreferenceTransform] = []

    /// What this element's subtree answers each key that asked, folded - the
    /// parents read from it; kept for the clean walk.
    var preferenceValues: [ObjectIdentifier: FoldedPreference] = [:]

    /// The `.onPreferenceChange` listeners of its last build, with the answer
    /// each last heard; the clean walk fires them, the full build compares
    /// them.
    var preferenceWatches: [PreferenceWatch] = []

    /// Synchronous background/overlay preference layer attached to this element.
    var preferenceLayer: PreferenceLayerWatch?

    /// A text's layout box as this element last held it, so a rebuilt text
    /// under it takes the last report over (`TextLayoutBox.inherit`).
    var textLayoutBox: TextLayoutBox? {
        didSet {
            guard oldValue !== textLayoutBox else { return }
            let before = oldValue.map { Set([$0.preferenceIdentity]) } ?? []
            let after = textLayoutBox.map { Set([$0.preferenceIdentity]) } ?? []
            Renderer.shared.index(self, adding: after.subtracting(before), removing: before.subtracting(after))
        }
    }

    /// Whether this element or one under it watches `key` - what a pushed
    /// report checks before it asks for a render.
    func listens(to key: ObjectIdentifier) -> Bool {
        preferenceWatches.contains { $0.box.key == key }
            || preferenceLayer?.spec.box.key == key
            || children.contains { $0.listens(to: key) }
    }

    /// The numbers its engines are registered under, in written order; the closures
    /// live on the board.
    var engines: [Int] = []

    /// Whether its sizes arrive at once because its layout is measured - kept for
    /// the clean walk.
    var sizesArrive = false

    /// Whether a single-slot parent wraps `.fragment` children in an implicit stack.
    var wrapFragmentChildren = false

    /// Distributing wrappers peeled outside each view expansion when distributing to a fragment.
    var distributedWrappers: [(beforeView: Int, node: Node)] = []

    /// The properties driven to a state, as the host was told them.
    var driven: [Prop: StateEntry] = [:]

    /// The readings `.samples` asked for here, held - which is how long one lives.
    /// Design: docs/design/core/journeys.md#readings
    let readings: [Sampling]

    /// The elements under it, in the order the host has them.
    var children: [RenderedNode] {
        didSet { for child in children { child.parent = self } }
    }

    /// How its children were last told to animate; nil until said.
    var animation: Animation?

    /// And which parts of a child's place animated.
    var lanes: AnimationLanes = .all

    /// Keep the unresolved rules for a descendant-only transaction. The last
    /// standing lane mask may be empty merely because the application is idle.
    var placementPlan: AnimationPlan?
    var childSizesArrive = false

    /// The values `.animation(_:value:)` watched last render, for arming.
    var gates: [AnyEquatableValue] = []

    /// What the user is doing to it that its visual states follow, and the state it is in; nil for an element that
    /// declares none.
    var visualInput: VisualInput?
    var visualState: String?

    /// One element as the host has it. Made by the differ.
    init(
        id: ElementId,
        type: NodeType,
        props: [Prop: PropValue],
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
        engines: [Int] = [],
        driven: [Prop: StateEntry] = [:],
        readings: [Sampling] = [],
        children: [RenderedNode]
    ) {
        self.animation = animation
        self.lanes = lanes
        self.gates = gates
        self.views = views
        self.placeholder = placeholder
        self.view = view
        self.reads = reads
        self.builds = builds
        self.provided = provided
        self.seen = seen
        self.watched = watched
        self.engines = engines
        self.driven = driven
        self.readings = readings
        self.id = id
        self.type = type
        self.props = props
        self.events = events
        self.key = key
        self.children = children
        for child in children { child.parent = self }

        // A reader of what it read for as long as it lives; an element that read
        // nothing skips the lock.
        if !reads.isEmpty {
            Renderer.shared.attachReader(self, reading: reads)
        }

        // And one of the living, for the tally's `alive`.
        Renderer.shared.nodeBorn()
    }

    deinit {
        if !reads.isEmpty || textLayoutBox != nil || !anchorBoxes.isEmpty {
            Renderer.shared.detachReader(
                self,
                reading: reads,
                textPreference: textLayoutBox?.preferenceIdentity,
                anchorPreferences: anchorBoxes.isEmpty ? [] : anchorBoxes.map(\.identity))
        }

        Renderer.shared.nodeGone()
    }
}

extension HostPatch {
    /// Whether this patch says nothing beyond naming the element, so its parent
    /// leaves it out. A changed driven set counts, an emptied one included.
    /// Design: docs/design/core/identity-and-diffing.md#merging-patches
    @_spi(Host) public var isEmpty: Bool {
        !replace
            && !lazyContentChanged
            && !customLayoutChanged
            && lazyRows == nil
            && lazyIdentity == nil
            && lazyRequestGeneration == nil
            && animation == nil
            && layoutTransition == nil
            && properties.isEmpty
            && clearedProperties.isEmpty
            && events == nil
            && driven == nil
            && !children.hasChange
    }

    /// This patch followed by a later one about the same element, as one message.
    /// Design: docs/design/core/identity-and-diffing.md#merging-patches
    func merging(_ later: HostPatch) -> HostPatch {
        // Built again, and complete when it says so.
        if later.replace {
            return later
        }

        var merged = self

        // An element this message brings arrives at its values: no transition, nothing
        // cleared.
        for (prop, value) in later.properties {
            merged.properties[prop] = value
            merged.transitions[prop] = fresh ? nil : later.transitions[prop]
            merged.clearedProperties.removeAll { $0 == prop }
        }

        for prop in later.clearedProperties {
            merged.properties[prop] = nil
            merged.transitions[prop] = nil

            if !fresh, !merged.clearedProperties.contains(prop) {
                merged.clearedProperties.append(prop)
            }
        }

        merged.clearedProperties.sort()

        merged.lazyContentChanged = lazyContentChanged || later.lazyContentChanged
        merged.customLayoutChanged = customLayoutChanged || later.customLayoutChanged
        merged.lazyRows = later.lazyRows ?? lazyRows
        merged.lazyIdentity = later.lazyIdentity ?? lazyIdentity
        merged.lazyRequestGeneration = later.lazyRequestGeneration ?? lazyRequestGeneration
        merged.animation = later.animation ?? animation
        // Feedback in a settling pass can update the target while the authored
        // movement is still waiting for its first native arrangement.
        if let next = later.layoutTransition,
           !next.followsPresentation || layoutTransition == nil {
            merged.layoutTransition = next
        }
        merged.driven = later.driven ?? driven
        merged.events = later.events ?? events
        merged.children = HostChildrenUpdate.merging(children, with: later.children)

        return merged
    }
}

extension HostChildrenUpdate {
    /// Whether this carries any child update; an empty arrangement removes every child.
    var hasChange: Bool {
        switch self {
        case .unchanged:
            false
        case .changed(let patches):
            !patches.isEmpty
        case .arranged:
            true
        }
    }

    /// The child patches, sparse or arranged.
    var patches: [HostPatch] {
        switch self {
        case .unchanged:
            []
        case .changed(let patches), .arranged(let patches):
            patches
        }
    }

    /// The children of two patches about one element: the later list where it is
    /// arranged, each child merged; otherwise the earlier list, the later merged in.
    fileprivate static func merging(
        _ earlier: HostChildrenUpdate,
        with later: HostChildrenUpdate
    ) -> HostChildrenUpdate {
        switch later {
        case .unchanged:
            return earlier

        case .arranged(let laterPatches):
            let earlierPatches = earlier.patches
            let byID = Dictionary(earlierPatches.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return .arranged(laterPatches.map { child in
                byID[child.id].map { $0.merging(child) } ?? child
            })

        case .changed(let laterPatches):
            var merged = earlier.patches
            var places = Dictionary(merged.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })

            for child in laterPatches {
                if let at = places[child.id] {
                    merged[at] = merged[at].merging(child)
                } else {
                    // A sparse list names only children that stand.
                    if case .arranged = earlier {
                        assertionFailure(
                            "a later patch names a child the earlier arrangement has not got")
                    }
                    places[child.id] = merged.count
                    merged.append(child)
                }
            }

            if case .arranged = earlier {
                return .arranged(merged)
            }

            return .changed(merged)
        }
    }
}
