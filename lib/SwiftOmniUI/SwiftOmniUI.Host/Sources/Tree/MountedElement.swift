//
//  MountedElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

#if canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#elseif canImport(CRT)
import CRT
#endif

/// One element of the mounted tree: the runtime's live instance of a described node.
/// Design: docs/design/host/tree.md#the-mounted-tree
@_spi(Host) @MainActor public final class MountedElement {
    /// The element's key.
    public let id: ElementId

    /// The element's node type.
    public let type: NodeType

    /// The element's instance number, which its animations are filed under.
    public let mount: UInt64

    /// Dense slot index in `MountedTree.arena` (`.none` only for synthetic unit-test `HostPatch` elements).
    public internal(set) var slot: SlotId = .none

    /// Direct child slots bypassed as pure-arena flat leaves (zero `MountedElement`/native allocation).
    public private(set) var flatLeafSlots: Set<SlotId> = []

    /// Active `SlotArena` backing this mounted element, if any.
    @inline(__always)
    public var slotArena: SlotArena? { tree?.arena }

    @inline(__always)
    private var canBypassFlatLeafChildren: Bool {
        guard tree?.supportsFlatSlotLeaves == true,
              parent != nil,
              animation == nil else {
            return false
        }
        switch type {
        case .vStack, .hStack:
            return true
        case .grid:
            return !isSafeAreaBoundary && !isGeometryReader
        case .zStack:
            return safeAreaInsetEdge == nil && !isSafeAreaBoundary
        default:
            return false
        }
    }

    /// Last `SlotArena.currentDirtyEpoch` applied to this element (prevents double-apply during post-order flat pass).
    internal var lastAppliedEpoch: UInt32 = 0
    private var notifiedSerial: UInt64 = 0
    private var childArrangeSerial: UInt64 = 0
    private var childOrderSerial: UInt64 = 0

    /// The element that holds this one.
    public private(set) weak var parent: MountedElement?

    /// The elements this one holds, in order - a grid's and a ZStack's in the order they are drawn, by
    /// `zIndex`, ties in the order written.
    public private(set) var children: [MountedElement] = [] {
        didSet { invalidateContentArrangement() }
    }

    // Page-path lookup depends on child topology, not text, paint, or scroll
    // offsets. Cache absence as well: ordinary lazy rows contain no pages.
    var hasCachedContentArrangement = false
    weak var cachedContentArrangement: MountedElement?

    /// Whether the last patch changed this element's children - the first counts.
    public private(set) var childrenChanged = false

    /// Direct child membership/order changed in this patch. A sparse descendant
    /// paint patch changes `childrenChanged`, but not a native layout's inputs.
    public private(set) var childOrderChanged = false
    /// A direct child changed something its parent reads for measurement or
    /// placement. A sparse paint-only patch leaves this false.
    public private(set) var childrenNeedArranging = false
    private var departureArrangementPending = false

    /// A content rebuild updates mounted lazy rows; their own measurement
    /// revisions decide which geometry must be measured again.
    public private(set) var lazyContentRevision = 0
    /// Echo of this element's last mounted lazy-window request.
    public private(set) var lazyRequestGeneration = 0
    /// Only a changed identity property advances this. Row and viewport patches
    /// must not make a host read and compare the complete source again.
    public private(set) var lazyItemsRevision = 0
    /// Custom code and its child tags changed, independently of child identity.
    public private(set) var customLayoutRevision = 0
    /// A lazy parent's data identity, kept separately from the view's explicit `.id()`.
    public private(set) var lazyIdentity: String?
    /// Shared with the renderer; hosts do not reconstruct this index from properties.
    public private(set) var lazyRows: HostLazySource?
    private var lazyIdentities: Set<String> = []

    /// The child the host keeps for this element as one its parent's view draws - a map's marker - the same object
    /// for as long as the element lives (`asChild`).
    var keptChild: HostChild?

    /// Each child's place in the order the last arrangement wrote them - known before the children are made.
    private(set) var writingOrder: [ElementId: Int] = [:]

    /// Backing property map ONLY for synthetic unit-test `HostPatch` elements (`slot == .none`).
    /// Live `SlotArena` elements read directly from `tree?.arena?.props[Int(slot)]` with zero mirroring.
    private var legacyProperties: InlinePropMap = [:]

    /// The properties the patches described. Live `SlotArena` elements read directly from the arena
    /// without duplicating `InlinePropMap` storage onto `MountedElement`.
    @inline(__always)
    public var properties: InlinePropMap {
        if slot != .none, let arena = tree?.arena {
            return arena.props[Int(slot)]
        }
        return legacyProperties
    }

    /// The handlers of the events the tree listens to, by event.
    public private(set) var events: [Event: Int32] = [:]
    public private(set) var eventsChanged = false

    /// How this element's children animate, as its patches said; nil while it says nothing.
    public var animation: HostLayoutMotion? { placementTransition ?? configuredAnimation }
    private var configuredAnimation: HostLayoutMotion?
    private var placementTransition: HostLayoutMotion?
    private var placementTransitionPending = false
    public private(set) var departureStartedAt: Double?

    /// Marks the pending placement transition as consumed by its layout pass.
    public func consumePlacementTransition() {
        placementTransitionPending = false
        departureStartedAt = nil
    }

    /// Whether this element or a descendant has an external frame feed that requires immediate placement.
    public private(set) var framesRead = false
    /// Last passive drawing size, independent of the full coordinate report.
    var reportedDrawingSize: Size?

    /// Whether this element's manual identity came from `ForEach` rather than explicit `.id(...)`.
    public private(set) var isForEachIdentity = false

    /// Whether this page tree is shown, as its phases last told.
    public internal(set) var isPagePresented = false

    /// Whether the element fades out on its way to being hidden, which it still stands shown for.
    public internal(set) var isLeaving = false

    /// Whether the element rides a removal transition - kept in its parent's
    /// children and shown while it goes.
    public internal(set) var isDeparting = false {
        didSet { if isDeparting != oldValue { parent?.invalidateContentArrangement() } }
    }

    /// Which departure is in flight: a landing of an old one - reversed, or
    /// left behind by a newer - touches nothing.
    var departureSerial = 0

    var cachedTransition: AnyTransition?
    var transitionDecoded = false
    var activeTransitionPivot: UnitPoint?

    /// The frame report this element last said, which a report the same says again to nobody.
    var reportedFrame: [Double] = []
    var reportedScrollGeometry: [Double] = []
    var reportedSafeAreaInsets: EdgeInsets?

    /// The named spaces the element last reported enclosing it.
    var reportedNamedFrames: [NamedSpaceFrame] = []

    /// The text layout this element last said, which a report the same says again to nobody.
    var reportedTextLayout: TextLayoutReport?

    /// Where the states a press dragged carries stood as it began.
    var dragStart = Point(x: 0, y: 0)

    /// Sizing properties whose intermediate changes re-run enclosing layout; deferred when layout itself animates.
    private static let layoutTransitionInputs: Set<Prop> = [
        .width, .height, .minimumWidth, .maximumWidth, .minimumHeight, .maximumHeight, .padding,
    ]

    /// The toolkit's half of the element.
    public private(set) var native: (any NativeElement)!

    private(set) weak var tree: MountedTree?
    private let insideLazyRun: Bool
    private let insideChromeSubtree: Bool
    public let insideContextMenu: Bool
    private var insideLayoutDecoration: Bool
    private var hasChromeInSubtree = false
    private var cachedLayoutDirection: LayoutDirection = .leftToRight
    private var inheritsLocaleDirection = false
    private var created = false
    private var pendingCreation = false
    private var described = false

    private static let chromeSubtreeRoots: Set<NodeType> = [
        .titleBar, .toolbarItems, .toolbarItem, .toolbarSpacer, .titleView,
        .leadingContent, .trailingContent, .content, .menuBar, .menu, .menuItem,
    ]
    private static let chromeNodeTypes: Set<NodeType> = chromeSubtreeRoots.union([
        .windowScene, .navigationStack, .tabView, .navigationSplitView, .page, .modalStack, .overlay,
    ])
    private static let chromeProperties: Set<Prop> = [
        .title, .titleKey, .subtitle, .subtitleKey, .document,
        .windowBackground, .toolbarVisibility, .toolbarBackground,
        .barBackgroundColor, .barForegroundColor, .backButtonTitle, .badge,
        .safeAreaInsetEdge, .hiddenSafeBarBackground, .isVisible, .clipsContent,
        .preferredColumnWidth, .presentationDetents, .interactiveDismissDisabled,
    ]

    /// Direct flat `SlotArena` initial mount — zero `HostPatch` or `Set<Prop>` allocations.
    init(slot: SlotId, arena: SlotArena, epoch: UInt32, tree: MountedTree, parent: MountedElement?) {
        let i = Int(slot)
        let header = arena.headers[i]
        self.slot = slot
        self.id = header.id
        self.type = header.type
        self.isForEachIdentity = header.isForEachIdentity
        self.tree = tree
        self.parent = parent
        self.insideLazyRun = parent.map { $0.insideLazyRun || $0.isLazyRun } ?? false
        self.insideChromeSubtree = (parent?.insideChromeSubtree == true) || Self.chromeSubtreeRoots.contains(header.type)
        self.insideContextMenu = (parent?.insideContextMenu == true) || header.type == .contextMenu
        self.insideLayoutDecoration = (parent?.insideLayoutDecoration == true) || arena.layout[i].isLayoutDecoration
        self.mount = tree.allocateMount()

        let slotEvents = arena.events[i]
        let hasCreatedHandler = header.type != .windowScene && slotEvents[.created] != nil
        if hasCreatedHandler {
            pendingCreation = true
            var ancestor = parent
            while let each = ancestor, !each.pendingCreation {
                each.pendingCreation = true
                ancestor = each.parent
            }
        } else {
            created = true
        }

        let slotProps = arena.props[i]
        let resolvedDir = Self.resolveLayoutDirection(
            properties: slotProps, parent: parent, tree: tree)
        cachedLayoutDirection = resolvedDir.direction
        inheritsLocaleDirection = resolvedDir.fromLocale
        native = nil
        native = tree.makeNative(self)
        tree.remember(self)
        tree.registerSlot(self)
        tree.tally?.made += 1
        if !insideLazyRun, !isLazyRun,
           insideChromeSubtree || Self.chromeNodeTypes.contains(type)
            || safeAreaInsetEdge != nil
            || header.dirtyMask.contains(.chrome) {
            markChromeInSubtree()
            tree.chromeMayChange = true
        }
        applySlotInitial(arena: arena, epoch: epoch)
    }

    private func applySlotInitial(arena: SlotArena, epoch: UInt32) {
        guard let tree else { return }
        let i = Int(slot)
        let header = arena.headers[i]
        let dirty = header.dirtyMask
        lastAppliedEpoch = epoch
        childOrderChanged = false
        childrenNeedArranging = false
        eventsChanged = true

        let sceneBegan: ContinuousClock.Instant? = tree.tally != nil && type == .scene ? .now : nil
        tree.tally?.nodes += 1
        defer {
            if let sceneBegan { tree.tally?.scenes[id, default: .zero] += ContinuousClock.now - sceneBegan }
        }

        if header.lazyContentChanged { lazyContentRevision += 1 }
        if header.customLayoutChanged { customLayoutRevision &+= 1 }
        if let gen = arena.lazyRequestGeneration[i] { lazyRequestGeneration = gen }
        if let ident = arena.lazyIdentity[i] { lazyIdentity = ident }

        let slotEvents = arena.events[i]
        if !slotEvents.isEmpty {
            self.events = slotEvents
        }
        if let anim = arena.animation[i] {
            configuredAnimation = anim
            if type == .app { tree.layoutMotion.applicationMotion = anim.animation }
        }
        if header.dirtyEpoch == epoch && arena.deltaLayoutTransitionUpdated[i],
           let trans = arena.layoutTransition[i] {
            placementTransition = trans
            placementTransitionPending = true
        }

        let childSlots = arena.children[i]
        let hasChildren = !childSlots.isEmpty
        childrenChanged = hasChildren || header.lazyContentChanged || arena.lazyRows[i] != nil

        let lazy = type == .lazyVStack || type == .lazyHStack || type == .lazyVGrid || type == .lazyHGrid
        if !insideLazyRun, !lazy {
            if hasChildren || !properties.isEmpty {
                let touchesChrome = insideChromeSubtree || Self.chromeNodeTypes.contains(type)
                    || safeAreaInsetEdge != nil
                    || dirty.contains(.chrome)
                if touchesChrome {
                    markChromeInSubtree()
                    tree.chromeMayChange = true
                } else if hasChildren && hasChromeInSubtree {
                    tree.chromeMayChange = true
                }
                if !insideLayoutDecoration, !tree.windowSizingMayChange,
                   hasChildren || dirty.contains(.measured) {
                    tree.windowSizingMayChange = true
                }
            }
        }
        if lazy, let source = arena.lazyRows[i] {
            if lazyRows !== source { lazyItemsRevision &+= 1 }
            lazyRows = source
            lazyIdentities = []
        } else if lazy {
            lazyItemsRevision &+= 1
            lazyRows = nil
            lazyIdentities = Set(value(.items)?.strings ?? [])
        }
        if hasChildren {
            childOrderChanged = true
            if Self.layered.contains(type) || type == .navigationSplitView {
                var order: [ElementId: Int] = Dictionary(minimumCapacity: childSlots.count)
                for (idx, cs) in childSlots.enumerated() {
                    let cid = arena.headers[Int(cs)].id
                    if order[cid] == nil { order[cid] = idx }
                }
                writingOrder = order
            }
            if canBypassFlatLeafChildren {
                var mountedChildren: [MountedElement] = []
                mountedChildren.reserveCapacity(childSlots.count)
                for cs in childSlots {
                    if arena.isFlatLeaf(cs) {
                        flatLeafSlots.insert(cs)
                    } else {
                        mountedChildren.append(MountedElement(slot: cs, arena: arena, epoch: epoch, tree: tree, parent: self))
                    }
                }
                children = mountedChildren
            } else {
                children = childSlots.map { MountedElement(slot: $0, arena: arena, epoch: epoch, tree: tree, parent: self) }
            }
        }
        if restack() { childOrderChanged = true }
        if arena.layout[i].has(CompactLayoutSlot.bitDirection) {
            updateLayoutDirection()
            directionTurned(arrangingItself: false)
        } else if cachedLayoutDirection != .leftToRight {
            native.directionChanged()
        }
        framesRead = events[.frameChanged] != nil || children.contains { $0.framesRead }
        native.appliedSlot(dirty: dirty, in: arena, for: self, wasDescribed: false)
        described = true
        reconcilePresentation(from: [])
    }

    /// Flat incremental `SlotArena` update — runs in O(1) per dirty slot with zero tree-walk or dictionary copy.
    func applySlotDelta(
        arena: SlotArena,
        epoch: UInt32,
        serial: UInt64,
        notifyParents: inout [MountedElement]
    ) {
        guard let tree else { return }
        let i = Int(slot)
        let header = arena.headers[i]
        let dirty = header.dirtyMask
        lastAppliedEpoch = epoch
        childOrderChanged = (childOrderSerial == serial)
        childrenNeedArranging = (childArrangeSerial == serial)
        eventsChanged = false
        if isDeparting { revive() }

        let sceneBegan: ContinuousClock.Instant? = tree.tally != nil && type == .scene ? .now : nil
        tree.tally?.nodes += 1
        defer {
            if let sceneBegan { tree.tally?.scenes[id, default: .zero] += ContinuousClock.now - sceneBegan }
        }

        if header.lazyContentChanged { lazyContentRevision += 1 }
        if header.customLayoutChanged { customLayoutRevision &+= 1 }
        if arena.deltaLazyRequestGenUpdated[i], let gen = arena.lazyRequestGeneration[i] {
            lazyRequestGeneration = gen
        }
        if arena.deltaLazyIdentityUpdated[i], let ident = arena.lazyIdentity[i] {
            lazyIdentity = ident
        }
        let previouslyShown = isPagePresented ? shownChildren : []

        let changedProps = arena.deltaChangedProps[i]
        let clearedProps = arena.deltaClearedProps[i]
        let transitions = arena.deltaTransitions[i]
        let hasPropertyChange = !changedProps.isEmpty || !clearedProps.isEmpty

        // Capture standing values using `arena.deltaPrevTransitionValues[i]` (populated ONLY for
        // animated transition keys, zero mirroring on static elements).
        var standing: [Prop: HostValue] = [:]
        if !transitions.isEmpty {
            standing.reserveCapacity(transitions.count)
            let nextProps = arena.props[i]
            let prevTransitionProps = arena.deltaPrevTransitionValues[i]
            for property in transitions.keys {
                if let s = standingValue(
                    property,
                    target: nextProps[property],
                    previousValue: prevTransitionProps[property]
                ) {
                    standing[property] = s
                }
            }
        }

        if hasPropertyChange {
            if changedProps.contains(.transition) || clearedProps.contains(.transition) {
                transitionDecoded = false
                cachedTransition = nil
            }
        }

        if arena.deltaEventsUpdated[i] {
            self.events = arena.events[i]
            eventsChanged = true
        }
        if arena.deltaAnimationUpdated[i], let anim = arena.animation[i] {
            configuredAnimation = anim
            if type == .app { tree.layoutMotion.applicationMotion = anim.animation }
        }
        if arena.deltaLayoutTransitionUpdated[i], let trans = arena.layoutTransition[i] {
            if !trans.followsPresentation || !placementTransitionPending {
                placementTransition = trans
                placementTransitionPending = true
            }
        } else if !isLazyRun || header.lazyContentChanged || arena.deltaLazyRowsUpdated[i]
            || changedProps.contains(.items) || clearedProps.contains(.items) {
            let isArranged = dirty.contains(.children)
            let realizesSameSource = isLazyRun && arena.deltaLazyRequestGenUpdated[i]
                && !arena.deltaLazyRowsUpdated[i]
                && !changedProps.contains(.items) && !clearedProps.contains(.items)
                && !header.customLayoutChanged && !hasPropertyChange
            if !placementTransitionPending || (!realizesSameSource
                && (isLazyRun || isArranged || hasPropertyChange
                    || header.customLayoutChanged || header.lazyContentChanged || arena.deltaLazyRowsUpdated[i])) {
                placementTransition = nil
                placementTransitionPending = false
            }
        }

        let lazy = type == .lazyVStack || type == .lazyHStack || type == .lazyVGrid || type == .lazyHGrid
        childrenChanged = childrenNeedArranging || childOrderChanged
            || dirty.contains(.children) || header.lazyContentChanged || arena.deltaLazyRowsUpdated[i]

        if !insideLazyRun, !lazy {
            let arranged = dirty.contains(.children)
            if arranged || hasPropertyChange {
                let touchesChrome = insideChromeSubtree || Self.chromeNodeTypes.contains(type)
                    || safeAreaInsetEdge != nil
                    || dirty.contains(.chrome)
                if touchesChrome {
                    markChromeInSubtree()
                    tree.chromeMayChange = true
                } else if arranged && hasChromeInSubtree {
                    tree.chromeMayChange = true
                }
                if !insideLayoutDecoration, !tree.windowSizingMayChange,
                   arranged || dirty.contains(.measured) {
                    tree.windowSizingMayChange = true
                }
            }
        }
        if lazy, arena.deltaLazyRowsUpdated[i], let source = arena.lazyRows[i] {
            if lazyRows !== source { lazyItemsRevision &+= 1 }
            lazyRows = source
            lazyIdentities = []
        } else if lazy, changedProps.contains(.items) || clearedProps.contains(.items) {
            lazyItemsRevision &+= 1
            lazyRows = nil
            lazyIdentities = Set(value(.items)?.strings ?? [])
        }

        if dirty.contains(.children) {
            let childSlots = arena.children[i]
            if Self.layered.contains(type) || type == .navigationSplitView {
                var order: [ElementId: Int] = Dictionary(minimumCapacity: childSlots.count)
                for (idx, cs) in childSlots.enumerated() {
                    let cid = arena.headers[Int(cs)].id
                    if order[cid] == nil { order[cid] = idx }
                }
                writingOrder = order
            }
            arrangeSlots(childSlots, arena: arena, epoch: epoch, tree: tree, virtualized: lazy)
        }

        var pendingCompositorAnimations: [(Prop, HostValue?, HostValue?, Animation)] = []
        if !transitions.isEmpty || tree.hasPropertyMotions(on: mount) {
            let isLazyParent = parent?.type == .lazyVStack || parent?.type == .lazyHStack
                || parent?.type == .lazyVGrid || parent?.type == .lazyHGrid
            let layoutAnimatedAbove = parent?.animation != nil && !isLazyParent
                && (parent?.parent?.animation != nil || (parent?.type != .zStack && (parent?.children.count ?? 0) > 1))
            let reducesMotion = tree.currentReducesMotion
            var motionProps: [Prop] = []
            motionProps.reserveCapacity(changedProps.count + clearedProps.count)
            motionProps.append(contentsOf: changedProps)
            motionProps.append(contentsOf: clearedProps)
            if motionProps.count > 1 { motionProps.sort() }
            for property in motionProps {
                let defersToLayout = layoutAnimatedAbove && Self.layoutTransitionInputs.contains(property)
                let expandsTransitioningReader = (property == .width || property == .height)
                    && wrapsTransitioningGeometryReader
                    && (resolvedValue(property)?.number ?? 0) > (standing[property]?.number ?? .infinity)
                let anim: Animation? = defersToLayout || expandsTransitioningReader || !native.animates(property)
                    ? nil
                    : transitions[property]?.animation
                let target = resolvedValue(property)
                if let anim, !reducesMotion, native.prefersCompositorAnimation(for: property, animation: anim) {
                    // Cancel any existing Swift-driven motion on this property; launch DWM
                    // compositor animation immediately AFTER `appliedSlot` commits resting state.
                    if tree.hasPropertyMotions(on: mount) {
                        tree.receiveProperty(
                            mount: mount,
                            property: property,
                            standing: nil,
                            target: target,
                            animation: nil)
                    }
                    pendingCompositorAnimations.append((property, standing[property], target, anim))
                } else {
                    tree.receiveProperty(
                        mount: mount,
                        property: property,
                        standing: standing[property],
                        target: target,
                        animation: anim)
                }
            }
        }

        if restack() { childOrderChanged = true }
        if dirty.contains(.direction) {
            updateLayoutDirection()
            directionTurned(arrangingItself: false)
        }
        let prevFramesRead = framesRead
        framesRead = events[.frameChanged] != nil || children.contains { $0.framesRead }

        native.appliedSlot(dirty: dirty, in: arena, for: self, wasDescribed: true)

        if !pendingCompositorAnimations.isEmpty {
            for (property, fromVal, toVal, anim) in pendingCompositorAnimations {
                if !native.startCompositorAnimation(
                    property: property,
                    standing: fromVal,
                    target: toVal,
                    animation: anim
                ) {
                    tree.receiveProperty(
                        mount: mount,
                        property: property,
                        standing: fromVal,
                        target: toVal,
                        animation: anim)
                }
            }
        }
        reconcilePresentation(from: previouslyShown)

        // Propagate parent notification when a child changed measured/structural/zIndex/non-presenting state
        // and the parent itself wasn't dirtied directly in this frame.
        if let parent {
            let needsParentArrange = dirty.contains(.measured)
                || dirty.contains(.replaced)
                || dirty.contains(.animation)
                || dirty.contains(.layoutTransition)
                || dirty.contains(.customLayout)
                || dirty.contains(.lazy)
                || (NodeType.pageTypes.contains(type) && hasPropertyChange)
                || !native.presentsView
            let zIndexChanged = Self.layered.contains(parent.type)
                && (changedProps.contains(.zIndex) || clearedProps.contains(.zIndex))
            if needsParentArrange || zIndexChanged || framesRead != prevFramesRead {
                if needsParentArrange {
                    parent.childrenNeedArranging = true
                    parent.childArrangeSerial = serial
                }
                if zIndexChanged {
                    parent.childOrderChanged = true
                    parent.childOrderSerial = serial
                }
                parent.childrenChanged = true
                if parent.notifiedSerial != serial && parent.lastAppliedEpoch != epoch {
                    parent.notifiedSerial = serial
                    notifyParents.append(parent)
                }
            }
        }
    }

    /// Reconciles `children` against `childSlots` in `arena`, matching existing elements in O(1) by `SlotId`.
    private func arrangeSlots(
        _ childSlots: [SlotId],
        arena: SlotArena,
        epoch: UInt32,
        tree: MountedTree,
        virtualized: Bool
    ) {
        childOrderChanged = true
        guard !children.isEmpty else {
            flatLeafSlots.removeAll(keepingCapacity: true)
            if canBypassFlatLeafChildren {
                var mountedChildren: [MountedElement] = []
                mountedChildren.reserveCapacity(childSlots.count)
                for cs in childSlots {
                    if arena.isFlatLeaf(cs) {
                        flatLeafSlots.insert(cs)
                    } else {
                        mountedChildren.append(MountedElement(slot: cs, arena: arena, epoch: epoch, tree: tree, parent: self))
                    }
                }
                children = mountedChildren
            } else {
                children = childSlots.map { MountedElement(slot: $0, arena: arena, epoch: epoch, tree: tree, parent: self) }
            }
            return
        }
        let before = children
        var bySlot: [SlotId: MountedElement] = Dictionary(minimumCapacity: before.count)
        for child in before where child.slot != .none {
            bySlot[child.slot] = child
        }

        var staying = Set<ObjectIdentifier>(minimumCapacity: childSlots.count)
        var matched: [MountedElement?] = []
        matched.reserveCapacity(childSlots.count)
        for cs in childSlots {
            let hdr = arena.headers[Int(cs)]
            if let existing = bySlot[cs], existing.type == hdr.type, !(hdr.dirtyEpoch == epoch && hdr.replaced) {
                staying.insert(ObjectIdentifier(existing))
                matched.append(existing)
            } else {
                matched.append(nil)
            }
        }

        var departingRooms: [ObjectIdentifier: Rect] = [:]
        for child in before where !staying.contains(ObjectIdentifier(child)) && !child.isDeparting {
            if case .manual(let identity) = child.id, virtualized {
                let key = child.lazyIdentity ?? identity
                if lazyRows.map({ $0.position(of: key) != nil }) ?? lazyIdentities.contains(key) { continue }
            }
            if let room = child.native.departingRoom {
                departingRooms[ObjectIdentifier(child)] = room
            }
        }

        var arranged: [MountedElement] = []
        arranged.reserveCapacity(childSlots.count)
        let bypassFlat = canBypassFlatLeafChildren
        var nextFlatSlots: Set<SlotId> = []
        var anyNeedsArrange = false
        for idx in childSlots.indices {
            let cs = childSlots[idx]
            if let existing = matched[idx] {
                existing.parent = self
                // Already updated in post-order by `MountedTree.apply` if dirty; only check departing revive.
                if existing.isDeparting { existing.revive() }
                arranged.append(existing)
            } else if bypassFlat && arena.isFlatLeaf(cs) {
                nextFlatSlots.insert(cs)
                if !flatLeafSlots.contains(cs) { anyNeedsArrange = true }
            } else {
                arranged.append(MountedElement(slot: cs, arena: arena, epoch: epoch, tree: tree, parent: self))
                anyNeedsArrange = true
            }
        }
        if nextFlatSlots != flatLeafSlots {
            flatLeafSlots = nextFlatSlots
            anyNeedsArrange = true
        }
        if anyNeedsArrange { childrenNeedArranging = true }

        var leaving: [MountedElement] = []
        for child in before where !staying.contains(ObjectIdentifier(child)) {
            let recycling: Bool
            if case .manual(let identity) = child.id, virtualized {
                let key = child.lazyIdentity ?? identity
                recycling = lazyRows.map { $0.position(of: key) != nil } ?? lazyIdentities.contains(key)
            } else {
                recycling = false
            }
            if recycling {
                leaving.append(child)
                continue
            }
            if child.isDeparting {
                arranged.append(child)
            } else if child.depart(
                room: departingRooms[ObjectIdentifier(child)], under: placementTransition, closed: { [weak self] in
                    self?.departed(child)
                }
            ) {
                departureStartedAt = tree.motionTime
                arranged.append(child)
            } else {
                leaving.append(child)
            }
        }
        children = arranged
        for child in leaving {
            child.leave()
        }
    }

    /// Promotes a previously bypassed flat-leaf child slot into a full `MountedElement` when it
    /// gains events, transitions, non-flat properties, or is queried via `first(type:)`.
    @discardableResult
    func promoteFlatLeafSlot(_ childSlot: SlotId, arena: SlotArena, epoch: UInt32, tree: MountedTree) -> MountedElement {
        flatLeafSlots.remove(childSlot)
        let child = MountedElement(slot: childSlot, arena: arena, epoch: epoch, tree: tree, parent: self)
        children.append(child)
        childOrderChanged = true
        childrenNeedArranging = true
        native.arrangeChildren()
        return child
    }

    /// Completes a parent that was NOT dirty itself, when one of its direct children had a measured/zIndex/viewless change.
    func finishNotifiedChildren(arena: SlotArena) {
        // This parent did not enter applySlotDelta. Only its current children's
        // notifications can carry an arrangement or order change into this pass.
        childOrderChanged = childOrderSerial == notifiedSerial
        childrenNeedArranging = childArrangeSerial == notifiedSerial
        let previouslyShown = isPagePresented ? shownChildren : []
        if restack() { childOrderChanged = true }
        framesRead = events[.frameChanged] != nil || children.contains { $0.framesRead }
        native.appliedSlot(dirty: [], in: arena, for: self, wasDescribed: true)
        reconcilePresentation(from: previouslyShown)
    }

    init(_ patch: HostPatch, tree: MountedTree, parent: MountedElement?) {
        id = patch.id
        type = patch.type
        isForEachIdentity = patch.isForEachIdentity
        self.tree = tree
        self.parent = parent
        self.insideLazyRun = parent.map { $0.insideLazyRun || $0.isLazyRun } ?? false
        self.insideChromeSubtree = (parent?.insideChromeSubtree == true) || Self.chromeSubtreeRoots.contains(patch.type)
        self.insideContextMenu = (parent?.insideContextMenu == true) || patch.type == .contextMenu
        self.insideLayoutDecoration = (parent?.insideLayoutDecoration == true) || patch.properties[.isLayoutDecoration]?.bool == true
        mount = tree.allocateMount()
        // Only mark the ancestor chain for `takeCreatedHandlers()` when this
        // element actually registers a `.created` handler.
        let hasCreatedHandler: Bool = {
            guard patch.type != .windowScene, case .replace(let ev) = patch.events else { return false }
            return ev[.created] != nil
        }()
        if hasCreatedHandler {
            pendingCreation = true
            var ancestor = parent
            while let each = ancestor, !each.pendingCreation {
                each.pendingCreation = true
                ancestor = each.parent
            }
        } else {
            created = true
        }
        // The native half is made knowing what describes the element - a host picks its control by the
        // properties - so they stand while it is made; `apply` describes the element itself.
        legacyProperties = InlinePropMap(patch.properties)
        let resolvedDir = Self.resolveLayoutDirection(
            properties: legacyProperties, parent: parent, tree: tree)
        cachedLayoutDirection = resolvedDir.direction
        inheritsLocaleDirection = resolvedDir.fromLocale
        native = nil
        native = tree.makeNative(self)
        tree.remember(self)
        tree.tally?.made += 1
        if !insideLazyRun, !isLazyRun,
           insideChromeSubtree || Self.chromeNodeTypes.contains(type)
            || safeAreaInsetEdge != nil
            || properties.keys.contains(where: { Self.chromeProperties.contains($0) }) {
            markChromeInSubtree()
            tree.chromeMayChange = true
        }
        apply(patch)
    }

    private func markChromeInSubtree() {
        var cursor: MountedElement? = self
        while let each = cursor, !each.hasChromeInSubtree {
            each.hasChromeInSubtree = true
            cursor = each.parent
        }
    }

    /// Whether this element is a lazy run, building its rows as its window asks.
    var isLazyRun: Bool {
        type == .lazyVStack || type == .lazyHStack || type == .lazyVGrid || type == .lazyHGrid
    }

    /// Applies a patch of this element.
    public func apply(_ patch: HostPatch) {
        guard let tree else { return }
        childOrderChanged = false
        childrenNeedArranging = false
        eventsChanged = !described
        // A patch re-described a departing element: its removal turns around.
        if isDeparting { revive() }

        let sceneBegan: ContinuousClock.Instant? = tree.tally != nil && patch.type == .scene ? .now : nil
        tree.tally?.nodes += 1
        defer {
            if let sceneBegan { tree.tally?.scenes[patch.id, default: .zero] += ContinuousClock.now - sceneBegan }
        }

        if patch.lazyContentChanged { lazyContentRevision += 1 }
        if patch.customLayoutChanged { customLayoutRevision &+= 1 }
        if let generation = patch.lazyRequestGeneration { lazyRequestGeneration = generation }
        if let identity = patch.lazyIdentity { lazyIdentity = identity }
        let previouslyShown = isPagePresented ? shownChildren : []

        // Fast zero-Set<Prop> initial mount path (cold load & newly scrolled-in lazy rows):
        // brand-new elements have no prior properties, no clearedProperties, and no property transitions.
        if !described && patch.clearedProperties.isEmpty && patch.transitions.isEmpty {
            if case .replace(let events) = patch.events {
                self.events = events
                eventsChanged = true
            }
            if let animation = patch.animation {
                configuredAnimation = animation
                if type == .app { tree.layoutMotion.applicationMotion = animation.animation }
            }
            if let transition = patch.layoutTransition {
                placementTransition = transition
                placementTransitionPending = true
            }
            if case .unchanged = patch.children {
                childrenChanged = patch.lazyContentChanged || patch.lazyRows != nil
            } else { childrenChanged = true }

            let lazy = type == .lazyVStack || type == .lazyHStack || type == .lazyVGrid || type == .lazyHGrid
            if !insideLazyRun, !lazy {
                let arranged: Bool = { if case .arranged = patch.children { return true }; return false }()
                if arranged || !properties.isEmpty {
                    let touchesChrome = insideChromeSubtree || Self.chromeNodeTypes.contains(type)
                        || safeAreaInsetEdge != nil
                        || (!properties.isEmpty && properties.keys.contains(where: { Self.chromeProperties.contains($0) }))
                    if touchesChrome {
                        markChromeInSubtree()
                        tree.chromeMayChange = true
                    } else if arranged && hasChromeInSubtree {
                        tree.chromeMayChange = true
                    }
                    if !insideLayoutDecoration, !tree.windowSizingMayChange,
                       arranged || properties.keys.contains(where: { !Self.unmeasuredProperties.contains($0) }) {
                        tree.windowSizingMayChange = true
                    }
                }
            }
            if lazy, let source = patch.lazyRows {
                if lazyRows !== source { lazyItemsRevision &+= 1 }
                lazyRows = source
                lazyIdentities = []
            } else if lazy {
                lazyItemsRevision &+= 1
                lazyRows = nil
                lazyIdentities = Set(value(.items)?.strings ?? [])
            }
            switch patch.children {
            case .unchanged:
                break
            case .arranged(let childPatches):
                childOrderChanged = true
                if Self.layered.contains(type) || type == .navigationSplitView {
                    writingOrder = Dictionary(childPatches.enumerated().map { ($1.id, $0) }) { first, _ in first }
                }
                arrange(childPatches, tree: tree, virtualized: lazy)
            case .changed(let childPatches):
                for childPatch in childPatches {
                    tree.intake.drifted("a patch names child '\(childPatch.id)' that '\(id)' does not have")
                }
            }
            if restack() { childOrderChanged = true }
            if properties[.layoutDirection] != nil {
                updateLayoutDirection()
                directionTurned(arrangingItself: false)
            } else if cachedLayoutDirection != .leftToRight {
                native.directionChanged()
            }
            framesRead = events[.frameChanged] != nil
                || children.contains { $0.framesRead }
            native.appliedInitial(for: self)
            described = true
            reconcilePresentation(from: previouslyShown)
            return
        }

        var changed: Set<Prop>
        if patch.clearedProperties.isEmpty {
            changed = patch.properties.isEmpty ? [] : Set(patch.properties.keys)
        } else {
            changed = Set<Prop>(minimumCapacity: patch.clearedProperties.count + patch.properties.count)
            changed.formUnion(patch.clearedProperties)
            changed.formUnion(patch.properties.keys)
        }

        let standing: [Prop: HostValue] = if patch.transitions.isEmpty {
            [:]
        } else {
            Dictionary(uniqueKeysWithValues: changed.compactMap { property -> (Prop, HostValue)? in
                guard patch.transitions[property] != nil else { return nil }
                return standingValue(property, target: patch.properties[property]).map { (property, $0) }
            })
        }

        // The initializer already exposes this exact property table to the
        // native factory. Rewriting it on first apply only copies its shared
        // Dictionary storage. Later sparse patches still merge normally.
        if described {
            if changed.contains(.transition) {
                transitionDecoded = false
                cachedTransition = nil
            }
            for property in patch.clearedProperties {
                legacyProperties[property] = nil
            }
            for (property, value) in patch.properties {
                legacyProperties[property] = value
            }
        }

        // A value written on its own leaves the key it was found by behind: the lookup key shadowing it lifts,
        // its own standing alone.
        if described, !patch.properties.isEmpty {
            for property in patch.properties.keys {
                if let keyProp = Self.keyProperty(for: property),
                   patch.properties[keyProp] == nil, legacyProperties[keyProp] != nil {
                    legacyProperties[keyProp] = nil
                }
            }
        }

        if case .replace(let events) = patch.events {
            self.events = events
            eventsChanged = true
        }

        if let animation = patch.animation {
            configuredAnimation = animation
            // The application says its animation once; every layout that says none animates under it.
            if type == .app { tree.layoutMotion.applicationMotion = animation.animation }
        }
        if let transition = patch.layoutTransition {
            // A measurement can arrive before the layout has placed the authored change.
            if !transition.followsPresentation || !placementTransitionPending {
                placementTransition = transition
                placementTransitionPending = true
            }
        } else if !isLazyRun || patch.lazyContentChanged || patch.lazyRows != nil || changed.contains(.items) {
            let replacesChild: Bool = {
                if case .changed(let childPatches) = patch.children { return childPatches.contains { $0.replace } }
                return false
            }()
            let isArrangedPatch: Bool = {
                if case .arranged = patch.children { return true }
                return false
            }()
            // Acknowledging a lazy window can rebuild retained row content too.
            // The row source still belongs to the edit that requested this window.
            let realizesSameSource = isLazyRun && patch.lazyRequestGeneration != nil
                && patch.lazyRows == nil && !changed.contains(.items)
                && !patch.customLayoutChanged && patch.properties.isEmpty && patch.clearedProperties.isEmpty
            // A descendant-only state turn (such as List.realizedChanged during Measure)
            // walks through an unarranged ancestor with a forwarding patch. Keep an
            // unconsumed placement transition until this layout's own arrange pass runs.
            if !placementTransitionPending || (!realizesSameSource
                && (isLazyRun || isArrangedPatch || replacesChild
                || !patch.properties.isEmpty || !patch.clearedProperties.isEmpty
                || patch.customLayoutChanged || patch.lazyContentChanged || patch.lazyRows != nil
                || changed.contains(.items))) {
                // A deferred lazy realization completes the same data change. Keep
                // its timing until that data is replaced, rather than losing it in
                // the intervening viewport-only render.
                placementTransition = nil
                placementTransitionPending = false
            }
        }

        if case .unchanged = patch.children {
            childrenChanged = patch.lazyContentChanged || patch.lazyRows != nil
        } else { childrenChanged = true }

        let lazy = type == .lazyVStack || type == .lazyHStack || type == .lazyVGrid || type == .lazyHGrid
        // What a lazy run builds or lets go - its rows and the run itself - names no page's chrome.
        if !insideLazyRun, !lazy {
            let arranged: Bool = { if case .arranged = patch.children { return true }; return false }()
            if arranged || !changed.isEmpty {
                let touchesChrome = insideChromeSubtree || Self.chromeNodeTypes.contains(type)
                    || safeAreaInsetEdge != nil
                    || (!changed.isEmpty && !changed.isDisjoint(with: Self.chromeProperties))
                if touchesChrome {
                    markChromeInSubtree()
                    tree.chromeMayChange = true
                } else if arranged && hasChromeInSubtree {
                    tree.chromeMayChange = true
                }
                if !insideLayoutDecoration, !tree.windowSizingMayChange,
                   arranged || changed.contains(where: { !Self.unmeasuredProperties.contains($0) }) {
                    tree.windowSizingMayChange = true
                }
            }
        }
        if lazy, let source = patch.lazyRows {
            if lazyRows !== source { lazyItemsRevision &+= 1 }
            lazyRows = source
            lazyIdentities = []
        } else if lazy, changed.contains(.items) || !described {
            lazyItemsRevision &+= 1
            lazyRows = nil
            lazyIdentities = Set(value(.items)?.strings ?? [])
        }
        switch patch.children {
        case .unchanged:
            break

        case .arranged(let childPatches):
            childOrderChanged = true
            // Only overlapping layouts need authored order to break z-index
            // ties. Split navigation also uses it to identify its sidebar.
            if Self.layered.contains(type) || type == .navigationSplitView {
                writingOrder = Dictionary(childPatches.enumerated().map { ($1.id, $0) }) { first, _ in first }
            }
            arrange(childPatches, tree: tree, virtualized: lazy)

        case .changed(let childPatches):
            // Each child patch finds its child by id: one table for a long list, not a search a patch.
            let places = childPatches.count > 4
                ? Dictionary(children.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first }) : nil
            for childPatch in childPatches {
                // A new child arrives only in an arranged list; a sparse list naming a stranger drifted.
                guard let index = places?[childPatch.id] ?? children.firstIndex(where: { $0.id == childPatch.id }) else {
                    tree.intake.drifted(
                        "a patch names child '\(childPatch.id)' that '\(id)' does not have")
                    continue
                }
                let child = children[index]

                if child.type == childPatch.type, !childPatch.replace {
                    child.apply(childPatch)
                } else if childPatch.replace {
                    childOrderChanged = true
                    child.leave()
                    children[index] = MountedElement(childPatch, tree: tree, parent: self)
                } else {
                    tree.intake.drifted(
                        "a patch describes '\(childPatch.id)' as \(childPatch.type) where '\(id)' holds \(child.type)")
                }
                // Reuse the child already found for this patch; drawing-only
                // updates do not change its parent's measurement or placement.
                let ownValues = !childPatch.properties.isEmpty || !childPatch.clearedProperties.isEmpty
                childrenNeedArranging = childrenNeedArranging || childPatch.replace
                    || childPatch.animation != nil
                    || childPatch.layoutTransition != nil || childPatch.customLayoutChanged
                    || childPatch.lazyContentChanged || childPatch.lazyRows != nil
                    || NodeType.pageTypes.contains(childPatch.type) && ownValues
                    || !children[index].native.presentsView
                    || childPatch.properties.keys.contains { !Self.unmeasuredProperties.contains($0) }
                    || childPatch.clearedProperties.contains { !Self.unmeasuredProperties.contains($0) }
            }
        }

        // Most newly realized Text/Image properties are static. Only a patch
        // carrying transitions or an existing mount's motion needs this walk.
        let isLazyParent = parent?.type == .lazyVStack || parent?.type == .lazyHStack
            || parent?.type == .lazyVGrid || parent?.type == .lazyHGrid
        let layoutAnimatedAbove = parent?.animation != nil && !isLazyParent
            && (parent?.parent?.animation != nil || (parent?.type != .zStack && (parent?.children.count ?? 0) > 1))
        let motionProperties = patch.transitions.isEmpty && !tree.hasPropertyMotions(on: mount)
            ? [] : changed.sorted()
        for property in motionProperties {
            let defersToLayout = layoutAnimatedAbove && Self.layoutTransitionInputs.contains(property)
            let expandsTransitioningReader = (property == .width || property == .height)
                && wrapsTransitioningGeometryReader
                && (resolvedValue(property)?.number ?? 0) > (standing[property]?.number ?? .infinity)
            tree.receiveProperty(
                mount: mount,
                property: property,
                standing: standing[property],
                target: resolvedValue(property),
                animation: defersToLayout || expandsTransitioningReader || !native.animates(property)
                    ? nil
                    : patch.transitions[property]?.animation)
        }

        if restack() { childOrderChanged = true }
        if changed.contains(.layoutDirection) {
            updateLayoutDirection()
            directionTurned(arrangingItself: false)
        } else if !described {
            if cachedLayoutDirection != .leftToRight {
                native.directionChanged()
            }
        }
        framesRead = events[.frameChanged] != nil
            || children.contains { $0.framesRead }
        native.applied(changed: changed, wasDescribed: described)
        described = true
        reconcilePresentation(from: previouslyShown)
    }

    /// Tells the element's handler of `event` as a phase, rendered in its turn before what comes after it.
    func tellPhase(_ event: Event) {
        guard let handler = handler(event) else { return }
        tree?.tellPhase(handler)
    }

    /// Reconciles a complete child arrangement by key.
    private func arrange(_ patches: [HostPatch], tree: MountedTree, virtualized: Bool) {
        if patches.count > 1 {
            var addressed: Set<ElementId> = []
            addressed.reserveCapacity(patches.count)
            for patch in patches where !addressed.insert(patch.id).inserted {
                // Reusing a live child twice would hand the same native view to
                // two slots. Keep the current arrangement until intake resyncs.
                tree.intake.drifted("an arrangement names child '\(patch.id)' twice under '\(id)'")
                return
            }
        }
        // First realization has no identities to reconcile or departures to
        // retain. Compound lazy rows take this path for every nested wrapper.
        guard !children.isEmpty else {
            children = patches.map { MountedElement($0, tree: tree, parent: self) }
            return
        }
        let before = children
        // A replacement can share a key with the outgoing element. Match the
        // current element first while the older one finishes its transition.
        var previous: [ElementId: MountedElement] = Dictionary(minimumCapacity: before.count)
        for child in before {
            if let existing = previous[child.id] {
                if existing.isDeparting { previous[child.id] = child }
            } else {
                previous[child.id] = child
            }
        }

        // Identify staying children first so departing rooms are captured only for
        // genuinely departing children before sibling patches arrange.
        var staying = Set<ObjectIdentifier>(minimumCapacity: patches.count)
        var matched: [MountedElement?] = []
        matched.reserveCapacity(patches.count)
        for patch in patches {
            if let child = previous[patch.id], child.type == patch.type, !patch.replace {
                staying.insert(ObjectIdentifier(child))
                matched.append(child)
            } else {
                matched.append(nil)
            }
        }
        var departingRooms: [ObjectIdentifier: Rect] = [:]
        for child in before where !staying.contains(ObjectIdentifier(child)) && !child.isDeparting {
            if case .manual(let identity) = child.id, virtualized {
                let key = child.lazyIdentity ?? identity
                if lazyRows.map({ $0.position(of: key) != nil }) ?? lazyIdentities.contains(key) { continue }
            }
            if let room = child.native.departingRoom {
                departingRooms[ObjectIdentifier(child)] = room
            }
        }

        var arranged: [MountedElement] = []
        arranged.reserveCapacity(patches.count)
        for index in patches.indices {
            let patch = patches[index]
            if let child = matched[index] {
                child.parent = self
                // A lazy window's complete arrangement includes unchanged seats.
                // Their native properties, effects and descendants need no update.
                if !virtualized || !patch.isEmpty || child.isDeparting {
                    child.apply(patch)
                }
                arranged.append(child)
            } else {
                arranged.append(MountedElement(patch, tree: tree, parent: self))
            }
        }
        // A child the patch drops begins its removal transition here where it
        // has one, and keeps its seat - and its view - until the last component
        // lands.
        var leaving: [MountedElement] = []
        for child in before where !staying.contains(ObjectIdentifier(child)) {
            let recycling: Bool
            if case .manual(let identity) = child.id, virtualized {
                let key = child.lazyIdentity ?? identity
                recycling = lazyRows.map { $0.position(of: key) != nil } ?? lazyIdentities.contains(key)
            } else {
                recycling = false
            }
            if recycling {
                leaving.append(child)
                continue
            }
            if child.isDeparting {
                arranged.append(child)
            } else if child.depart(
                room: departingRooms[ObjectIdentifier(child)], under: placementTransition, closed: { [weak self] in
                    self?.departed(child)
                }
            ) {
                departureStartedAt = tree.motionTime
                arranged.append(child)
            } else {
                leaving.append(child)
            }
        }
        children = arranged
        for child in leaving {
            child.leave()
        }
    }

    /// Puts a grid's or a ZStack's children in the order they are drawn: by `zIndex`, ties in the order
    /// written. Answers whether the order moved.
    /// Design: docs/design/host/layout.md#drawing-order
    @discardableResult
    private func restack() -> Bool {
        guard Self.layered.contains(type), children.count > 1 else { return false }

        let drawnBefore = { (lhs: MountedElement, rhs: MountedElement) -> Bool in
            let (lower, upper) = (lhs.zIndex, rhs.zIndex)
            if lower != upper { return lower < upper }
            return (self.writingOrder[lhs.id] ?? .max) < (self.writingOrder[rhs.id] ?? .max)
        }
        guard zip(children, children.dropFirst()).contains(where: { drawnBefore($1, $0) }) else { return false }
        children.sort(by: drawnBefore)
        return true
    }

    /// The direction this element lays out in turned: it and every layout under it that inherits the direction
    /// arrange their children again, the element itself when its patch will not.
    /// Design: docs/design/host/layout.md#right-to-left
    func directionTurned(arrangingItself: Bool) {
        updateLayoutDirection()
        native.directionChanged()
        if arrangingItself, !children.isEmpty { native.arrangeChildren() }
        for child in children where child.inheritsDirection {
            child.directionTurned(arrangingItself: true)
        }
    }

    /// Whether this element says no direction of its own.
    private var inheritsDirection: Bool {
        LayoutDirection(rawValue: value(.layoutDirection)?.enumeration ?? 0).map { $0 == .inherited } ?? true
    }

    /// Where this element is drawn among its overlapping siblings, higher nearer the front.
    private var zIndex: Double { number(.zIndex) ?? 0 }

    /// The layouts whose children can overlap, drawn in `zIndex` order.
    private static let layered: Set<NodeType> = [.grid, .zStack]

    /// A departure that landed: the child leaves, and its parent's layout drops
    /// its view.
    private func departed(_ child: MountedElement) {
        children.removeAll { $0 === child }
        tree?.arrangementChanged = true
        guard !departureArrangementPending else { return }
        departureArrangementPending = true
        // All landings in this frame remove their children before the native
        // layout collects them once, rather than after each individual row.
        ProgramWrite.afterWrites { [weak self] in
            guard let self, self.departureArrangementPending else { return }
            self.departureArrangementPending = false
            self.native.arrangeChildren()
            // An element with no view passes its children to the nearest holder.
            if !self.native.presentsView {
                var holder = self.parent
                while let each = holder, !each.native.presentsView { holder = each.parent }
                holder?.native.arrangeChildren()
            }
        }
    }

    /// Snapshots arena properties into `legacyProperties` and detaches `slot` when
    /// an element enters a multi-frame removal transition so subsequent `SlotArena`
    /// slot recycling can never overwrite the departing element's properties.
    func detachSlotsForDeparture() {
        if !flatLeafSlots.isEmpty, slot != .none, let arena = tree?.arena, let tree {
            let epoch = arena.currentDirtyEpoch
            let childSlots = arena.children[Int(slot)]
            var bySlot: [SlotId: MountedElement] = Dictionary(minimumCapacity: children.count)
            for child in children where child.slot != .none { bySlot[child.slot] = child }
            var rebuilt: [MountedElement] = []
            rebuilt.reserveCapacity(childSlots.count)
            for cs in childSlots {
                if flatLeafSlots.remove(cs) != nil {
                    rebuilt.append(MountedElement(slot: cs, arena: arena, epoch: epoch, tree: tree, parent: self))
                } else if let existing = bySlot.removeValue(forKey: cs) {
                    rebuilt.append(existing)
                }
            }
            for remaining in children where remaining.slot == .none || bySlot[remaining.slot] != nil {
                rebuilt.append(remaining)
            }
            flatLeafSlots.removeAll(keepingCapacity: false)
            children = rebuilt
            native.arrangeChildren()
        } else if !flatLeafSlots.isEmpty {
            flatLeafSlots.removeAll(keepingCapacity: false)
        }
        if slot != .none, let arena = tree?.arena {
            legacyProperties = arena.props[Int(slot)]
            tree?.unregisterSlot(self)
            slot = .none
        }
        for child in children {
            child.detachSlotsForDeparture()
        }
    }

    /// Detaches this element and everything under it from the runtime as it leaves the tree.
    /// Design: docs/design/host/tree.md#leaving
    public func leave() {
        departureArrangementPending = false
        if let tree {
            if !insideLazyRun && !isLazyRun && hasChromeInSubtree {
                tree.chromeMayChange = true
            }
            tree.forget(self)
            tree.unregisterSlot(self)
            tree.removeMotions(mount: mount)
        }
        activeTransitionPivot = nil
        isLeaving = false
        native.leave()
        for child in children { child.leave() }
        isDeparting = false
    }

    /// The first element of `type` in this subtree, this one first.
    public func first(type sought: NodeType) -> MountedElement? {
        if type == sought { return self }

        if !flatLeafSlots.isEmpty, slot != .none, let arena = tree?.arena, let tree {
            for cs in arena.children[Int(slot)] where flatLeafSlots.contains(cs) {
                if arena.headers[Int(cs)].type == sought {
                    return promoteFlatLeafSlot(cs, arena: arena, epoch: arena.currentDirtyEpoch, tree: tree)
                }
            }
        }

        for child in children {
            if let found = child.first(type: sought) { return found }
        }

        return nil
    }

    /// The nearest element of `type` holding this one, this one first.
    public func enclosing(type sought: NodeType) -> MountedElement? {
        var element: MountedElement? = self
        while let each = element, each.type != sought { element = each.parent }
        return element
    }

    /// The window elements in this subtree, in the tree's order; a window holds none.
    public var windows: [MountedElement] {
        type == .windowScene ? [self] : children.flatMap(\.windows)
    }

    /// Native ownership is an explicit floating-tool policy. A named window
    /// or a value-backed group still belongs to its scene for lifetime and
    /// restoration, but is otherwise an independent platform window.
    public var ownerWindow: MountedElement? {
        guard type == .windowScene, id != .manual("main"), value(.floatsOnTop)?.bool == true else { return nil }

        return enclosing(type: .scene)?.windows.first { $0.id == .manual("main") }
    }

    /// The first element with key `sought` in this subtree, this one first.
    public func first(id sought: ElementId) -> MountedElement? {
        if id == sought { return self }

        for child in children {
            if let found = child.first(id: sought) { return found }
        }

        return nil
    }

    /// Every element with key `sought` in this subtree.
    public func all(id sought: ElementId) -> [MountedElement] {
        var found = id == sought ? [self] : []
        for child in children {
            found.append(contentsOf: child.all(id: sought))
        }
        return found
    }

    /// The handlers of `created` raised by no render yet, in tree order; a window raises its own.
    public func takeCreatedHandlers() -> [Int32] {
        guard pendingCreation else { return [] }
        pendingCreation = false
        var handlers: [Int32] = []

        if !created {
            created = true
            if type != .windowScene, let handler = events[.created] {
                handlers.append(handler)
            }
        }

        for child in children {
            handlers.append(contentsOf: child.takeCreatedHandlers())
        }

        return handlers
    }

    /// Drops the first element in this subtree that `matches`, as a runtime that lost part of its tree would.
    public func forgetForTesting(where matches: (MountedElement) -> Bool) {
        if let index = children.firstIndex(where: matches) {
            children[index].leave()
            children.remove(at: index)
            return
        }
        for child in children { child.forgetForTesting(where: matches) }
    }

    /// Presents one frame's affected branches: moved properties, each parent arranged once.
    /// Design: docs/design/host/runtime.md#one-frame
    @discardableResult
    public func applyFrame(
        properties propertiesByMount: [UInt64: Set<Prop>]
    ) -> FrameImpact {
        let affected = tree?.frameMounts(properties: propertiesByMount) ?? []
        return applyFrame(properties: propertiesByMount, affected: affected).impact
    }

    private func applyFrame(
        properties propertiesByMount: [UInt64: Set<Prop>],
        affected: Set<UInt64>
    ) -> (impact: FrameImpact, zIndexChanged: Bool) {
        guard affected.contains(mount) else { return (.none, false) }
        let changed = propertiesByMount[mount] ?? []

        let own = changed.isEmpty ? FrameImpact.none : presentFrame(changed)
        var descendants = FrameImpact.none
        var childZIndexChanged = false

        for child in children where affected.contains(child.mount) {
            let result = child.applyFrame(properties: propertiesByMount, affected: affected)
            descendants = descendants.union(result.impact)
            childZIndexChanged = childZIndexChanged || result.zIndexChanged
        }

        // Only a direct child's z-index can change which siblings draw over it.
        let restacked = childZIndexChanged && restack()
        // Opacity and drawing transforms already reach the native view in presentFrame.
        // Reassembling its children here would turn every transition tick into a layout update.
        let arrangesOwn = own.content && (!native.presentsView || !changed.isSubset(of: Self.drawingFrameProperties))
        if arrangesOwn || descendants.arrangement || restacked { native.arrangeChildren() }
        if native.presentsView { descendants.arrangement = false }
        return (own.union(descendants), changed.contains(.zIndex))
    }

    /// Properties presented directly by native views on animation ticks without per-type registry lookup or layout.
    public static let fastDrawingFrameProperties: Set<Prop> = Set<Prop>([.opacity, .blur]).union(transformProperties)

    private static let drawingFrameProperties = fastDrawingFrameProperties.union([.renderTransform])

    /// Presents `changed` on a frame and says what that asks around the element, the same on every host: its own
    /// presentation; its parent's arrangement where it moved in its slot or shows no view of its own, being drawn
    /// by its parent's; the window's chrome where the chrome shows what moved.
    /// Design: docs/design/host/runtime.md#one-frame
    private func presentFrame(_ changed: Set<Prop>) -> FrameImpact {
        native.presentFrame(changed)
        return FrameImpact(
            content: true,
            arrangement: !native.presentsView
                || (!changed.isSubset(of: Self.drawingFrameProperties)
                    && !changed.isDisjoint(with: Self.arrangedProperties)),
            windowChrome: WindowChrome.follows(type, changing: changed))
    }

    /// The value `property` presents: a running animation's, else the described one -
    /// and where the element carries the property's lookup key, what the host's tables answer it.
    public func value(_ property: Prop) -> HostValue? {
        let presented = tree?.presentedPropertyValue(mount: mount, property: property) ?? properties[property]
        if let keyProp = Self.keyProperty(for: property),
           let key = resolvedValue(keyProp).flatMap(LocalizedStringKey.init(propValue:)),
           let resolved = tree?.localization(key) {
            return .string(resolved)
        }
        return presented
    }

    /// The `*Key` property shadowing each one it looks its value up by.
    @inline(__always)
    private static func keyProperty(for property: Prop) -> Prop? {
        switch property {
        case .text: return .textKey
        case .title: return .titleKey
        case .subtitle: return .subtitleKey
        case .placeholder: return .placeholderKey
        case .hint: return .hintKey
        default: return nil
        }
    }

    /// The text value of `property`.
    public func string(_ property: Prop) -> String? { value(property)?.string }

    /// The name value of `property`.
    public func name(_ property: Prop) -> String? { value(property)?.name }

    /// The number value of `property`.
    public func number(_ property: Prop) -> Double? {
        if let presented = tree?.presentedPropertyNumber(mount: mount, property: property) {
            return presented
        }
        if slot != .none, let arena = tree?.arena {
            return arena.numberValue(at: Int(slot), property: property)
        }
        return legacyProperties[property]?.number
    }

    /// The Boolean value of `property`.
    public func bool(_ property: Prop) -> Bool? {
        if let presented = tree?.presentedPropertyValue(mount: mount, property: property) {
            return presented.bool
        }
        if slot != .none, let arena = tree?.arena {
            return arena.boolValue(at: Int(slot), property: property)
        }
        return legacyProperties[property]?.bool
    }

    /// The four sides `property` gives - leading, top, trailing, bottom - or nothing all round where it gives none.
    public func insets(_ property: Prop) -> EdgeInsets {
        guard let sides = value(property)?.numbers, sides.count >= 4 else { return EdgeInsets(0) }
        return EdgeInsets(sides[0], sides[1], sides[2], sides[3])
    }

    /// The handler of `event`, when the tree listens to it.
    public func handler(_ event: Event) -> Int32? { events[event] }

    /// The direction this element lays out in: its own, or where it inherits, its parent's - the
    /// language's at the root, as the host reported the locale.
    /// Design: docs/design/host/layout.md#right-to-left
    public var layoutDirection: LayoutDirection {
        inheritsLocaleDirection ? (tree?.core.languageDirection ?? .leftToRight) : cachedLayoutDirection
    }

    private static func resolveLayoutDirection(
        properties: InlinePropMap, parent: MountedElement?, tree: MountedTree?
    ) -> (direction: LayoutDirection, fromLocale: Bool) {
        switch properties[.layoutDirection]?.enumeration.flatMap(LayoutDirection.init(rawValue:)) {
        case .leftToRight?: return (.leftToRight, false)
        case .rightToLeft?: return (.rightToLeft, false)
        default:
            if let parent {
                return (parent.layoutDirection, parent.inheritsLocaleDirection)
            }
            return (tree?.core.languageDirection ?? .leftToRight, true)
        }
    }

    private func updateLayoutDirection() {
        switch value(.layoutDirection)?.enumeration.flatMap(LayoutDirection.init(rawValue:)) {
        case .leftToRight?:
            cachedLayoutDirection = .leftToRight
            inheritsLocaleDirection = false
        case .rightToLeft?:
            cachedLayoutDirection = .rightToLeft
            inheritsLocaleDirection = false
        default:
            if let parent {
                cachedLayoutDirection = parent.layoutDirection
                inheritsLocaleDirection = parent.inheritsLocaleDirection
            } else {
                cachedLayoutDirection = tree?.core.languageDirection ?? .leftToRight
                inheritsLocaleDirection = true
            }
        }
    }

    /// What a layout reads of this element as its child.
    /// Design: docs/design/host/layout.md#the-layout-arithmetic
    public var layoutValues: LayoutValues {
        layoutValues(readingChildren: { $0.layoutValues })
    }

    /// Hosts with dependency-tracked layout inputs can reuse each child's
    /// resolved values instead of recursively describing the subtree again.
    public func layoutValues(readingChildren readChild: (MountedElement) -> LayoutValues) -> LayoutValues {
        let direct = (tree?.hasPropertyMotions(on: mount) ?? false) == false
        var values = LayoutValues()
        let hasProps = !direct || !properties.isEmpty

        var hAlign: Int32?
        var hAlignDefault: Int32?
        var vAlign: Int32?
        var vAlignDefault: Int32?
        var rawMinW: Double?
        var rawMinH: Double?
        var rawMaxW: Double?
        var rawMaxH: Double?
        var imageResizable = false
        var imageAspect: Int32?
        var orientationRaw: Int32?
        var itemsLayoutRaw: PropValue?
        var isAspectFit = false

        if direct, slot != .none, let arena = tree?.arena {
            let ls = arena.layout[Int(slot)]
            let pm = ls.presenceMask
            if pm != 0 {
                if (pm & CompactLayoutSlot.bitPadding) != 0 {
                    values.margin = EdgeInsets(ls.paddingLeft, ls.paddingTop, ls.paddingRight, ls.paddingBottom)
                }
                if (pm & CompactLayoutSlot.bitFlex) != 0 { values.flex = ls.flex }
                if (pm & CompactLayoutSlot.bitFrameContent) != 0 { values.isFrameContent = ls.isFrameContent }
                if (pm & CompactLayoutSlot.bitLayoutDecoration) != 0 { values.isLayoutDecoration = ls.isLayoutDecoration }
                if (pm & CompactLayoutSlot.bitHAlign) != 0 { hAlign = ls.hAlign }
                if (pm & CompactLayoutSlot.bitHAlignDefault) != 0 { hAlignDefault = ls.hAlignDefault }
                if (pm & CompactLayoutSlot.bitVAlign) != 0 { vAlign = ls.vAlign }
                if (pm & CompactLayoutSlot.bitVAlignDefault) != 0 { vAlignDefault = ls.vAlignDefault }
                if (pm & CompactLayoutSlot.bitWidth) != 0 { values.width = ls.width }
                if (pm & CompactLayoutSlot.bitHeight) != 0 { values.height = ls.height }
                if (pm & CompactLayoutSlot.bitMinWidth) != 0 { rawMinW = ls.minWidth }
                if (pm & CompactLayoutSlot.bitMinHeight) != 0 { rawMinH = ls.minHeight }
                if (pm & CompactLayoutSlot.bitMaxWidth) != 0 { rawMaxW = ls.maxWidth }
                if (pm & CompactLayoutSlot.bitMaxHeight) != 0 { rawMaxH = ls.maxHeight }
                if (pm & CompactLayoutSlot.bitGridRow) != 0 { values.row = Int(ls.gridRow) }
                if (pm & CompactLayoutSlot.bitGridColumn) != 0 { values.column = Int(ls.gridColumn) }
                if (pm & CompactLayoutSlot.bitPriority) != 0 { values.priority = ls.priority }
                if (pm & CompactLayoutSlot.bitHGuide) != 0 {
                    values.horizontalGuide = AlignmentGuide(slot: ls.hGuideSlot, offset: ls.hGuideOffset)
                }
                if (pm & CompactLayoutSlot.bitVGuide) != 0 {
                    values.verticalGuide = AlignmentGuide(slot: ls.vGuideSlot, offset: ls.vGuideOffset)
                }
                if (pm & CompactLayoutSlot.bitGridRowSpan) != 0 { values.rowSpan = Int(ls.gridRowSpan) }
                if (pm & CompactLayoutSlot.bitGridColumnSpan) != 0 { values.columnSpan = Int(ls.gridColumnSpan) }
                if (pm & CompactLayoutSlot.bitArea) != 0, let val = properties[.area] {
                    values.area = Area(propValue: val)
                }
                if (pm & CompactLayoutSlot.bitImageResizable) != 0 { imageResizable = ls.imageResizable }
                if (pm & CompactLayoutSlot.bitImageAspect) != 0 { imageAspect = ls.imageAspect }
                if (pm & CompactLayoutSlot.bitOrientation) != 0 { orientationRaw = ls.orientation }
                if (pm & CompactLayoutSlot.bitItemsLayout) != 0 { itemsLayoutRaw = properties[.itemsLayout] }
                if (pm & CompactLayoutSlot.bitAspectFit) != 0 { isAspectFit = ls.aspectFit }
            }
        } else if direct {
            if !properties.isEmpty {
                for (prop, val) in properties {
                    switch prop {
                    case .padding:
                        if let sides = val.numbers, sides.count >= 4 {
                            values.margin = EdgeInsets(sides[0], sides[1], sides[2], sides[3])
                        }
                    case .flex:
                        if let v = val.number, v.isFinite, v >= 0 { values.flex = v }
                    case .isFrameContent:
                        values.isFrameContent = val.bool ?? false
                    case .isLayoutDecoration:
                        values.isLayoutDecoration = val.bool ?? false
                    case .horizontalAlignment:
                        hAlign = val.enumeration
                    case .horizontalAlignmentDefault:
                        hAlignDefault = val.enumeration
                    case .verticalAlignment:
                        vAlign = val.enumeration
                    case .verticalAlignmentDefault:
                        vAlignDefault = val.enumeration
                    case .width:
                        if let v = val.number, v.isFinite, v >= 0 { values.width = v }
                    case .height:
                        if let v = val.number, v.isFinite, v >= 0 { values.height = v }
                    case .minimumWidth:
                        if let v = val.number, v.isFinite, v >= 0 { rawMinW = v }
                    case .minimumHeight:
                        if let v = val.number, v.isFinite, v >= 0 { rawMinH = v }
                    case .maximumWidth:
                        if let v = val.number, v >= 0 { rawMaxW = v }
                    case .maximumHeight:
                        if let v = val.number, v >= 0 { rawMaxH = v }
                    case .gridRow:
                        if let v = val.number { values.row = Int(v) }
                    case .gridColumn:
                        if let v = val.number { values.column = Int(v) }
                    case .layoutPriority:
                        if let v = val.number, v.isFinite, v >= 0 { values.priority = v }
                    case .horizontalGuide:
                        if let guide = val.numbers, guide.count >= 2 {
                            values.horizontalGuide = AlignmentGuide(slot: Int32(guide[0]), offset: guide[1])
                        }
                    case .verticalGuide:
                        if let guide = val.numbers, guide.count >= 2 {
                            values.verticalGuide = AlignmentGuide(slot: Int32(guide[0]), offset: guide[1])
                        }
                    case .gridRowSpan:
                        if let v = val.number { values.rowSpan = max(Int(v), 1) }
                    case .gridColumnSpan:
                        if let v = val.number { values.columnSpan = max(Int(v), 1) }
                    case .area:
                        values.area = Area(propValue: val)
                    case ImageContract.isResizable.token:
                        imageResizable = val.bool == true
                    case ImageElementContract.aspect.token:
                        imageAspect = val.enumeration
                    case .orientation:
                        orientationRaw = val.enumeration
                    case .itemsLayout:
                        itemsLayoutRaw = val
                    case .aspectFit:
                        isAspectFit = val.bool == true
                    default:
                        break
                    }
                }
            }
        } else {
            @inline(__always) func raw(_ property: Prop) -> PropValue? { value(property) }
            @inline(__always) func rawNumber(_ property: Prop) -> Double? { number(property) }
            @inline(__always) func rawBool(_ property: Prop) -> Bool? { bool(property) }
            @inline(__always) func rawStated(_ property: Prop) -> Double? {
                guard let v = rawNumber(property), v.isFinite, v >= 0 else { return nil }
                return v
            }
            @inline(__always) func rawWhole(_ property: Prop) -> Int? {
                guard let v = rawNumber(property) else { return nil }
                return Int(v)
            }
            if let sides = raw(.padding)?.numbers, sides.count >= 4 {
                values.margin = EdgeInsets(sides[0], sides[1], sides[2], sides[3])
            }
            values.flex = rawStated(.flex)
            values.isFrameContent = rawBool(.isFrameContent) ?? false
            values.isLayoutDecoration = rawBool(.isLayoutDecoration) ?? false
            hAlign = raw(.horizontalAlignment)?.enumeration
            hAlignDefault = raw(.horizontalAlignmentDefault)?.enumeration
            vAlign = raw(.verticalAlignment)?.enumeration
            vAlignDefault = raw(.verticalAlignmentDefault)?.enumeration
            values.width = rawStated(.width)
            values.height = rawStated(.height)
            rawMinW = rawStated(.minimumWidth)
            rawMinH = rawStated(.minimumHeight)
            rawMaxW = rawNumber(.maximumWidth).flatMap { $0 >= 0 ? $0 : nil }
            rawMaxH = rawNumber(.maximumHeight).flatMap { $0 >= 0 ? $0 : nil }
            values.row = rawWhole(.gridRow) ?? 0
            values.column = rawWhole(.gridColumn) ?? 0
            values.priority = rawStated(.layoutPriority) ?? 0
            if let guide = raw(.horizontalGuide)?.numbers, guide.count >= 2 {
                values.horizontalGuide = AlignmentGuide(slot: Int32(guide[0]), offset: guide[1])
            }
            if let guide = raw(.verticalGuide)?.numbers, guide.count >= 2 {
                values.verticalGuide = AlignmentGuide(slot: Int32(guide[0]), offset: guide[1])
            }
            values.rowSpan = max(rawWhole(.gridRowSpan) ?? 1, 1)
            values.columnSpan = max(rawWhole(.gridColumnSpan) ?? 1, 1)
            values.area = raw(.area).flatMap(Area.init(propValue:))
            if type == .image {
                imageResizable = raw(ImageContract.isResizable.token)?.bool == true
                if imageResizable { imageAspect = raw(ImageElementContract.aspect.token)?.enumeration }
            } else if type == .scrollView {
                orientationRaw = raw(.orientation)?.enumeration
            } else if type == .list {
                itemsLayoutRaw = raw(.itemsLayout)
            } else if type == .customLayout {
                isAspectFit = rawBool(.aspectFit) == true
            }
        }

        switch type {
        case _ where isGeometryReader:
            // Its content cannot change the reader's ideal size or scroll axes.
            values.expandingAxes = .both
        case .rectangle, .ellipse, .path, .canvas:
            if values.flex == nil { values.expandingAxes = .both }
        case .image:
            if imageResizable {
                let aspect = imageAspect.flatMap(ContentMode.init(rawValue:)) ?? .stretch
                if aspect == .fit {
                    values.scalesToFit = true
                } else {
                    values.expandingAxes = .both
                }
            }
        case .textField, .searchField:
            values.expandingAxes = .horizontal
        case .textEditor:
            values.expandingAxes = .both
        case .scrollView:
            values.scrollAxes = orientationRaw.flatMap(Axis.init(rawValue:)) ?? .vertical
            values.expandingAxes = values.scrollAxes == .vertical ? .both : values.scrollAxes
        case .list:
            // A native list consumes a viewport even with no realized rows.
            // Its cells must not supply the enclosing stack's ideal height.
            if case .row? = itemsLayoutRaw.flatMap(ItemsLayout.init(propValue:)) {
                values.scrollAxes = .horizontal
            } else {
                values.scrollAxes = .vertical
            }
            values.expandingAxes = .both
        case .webView:
            values.scrollAxes = .both
        case .page, .navigationStack, .tabView, .navigationSplitView:
            // An arrangement is a viewport: it takes the room it is given and
            // lays out its own pages and bars inside it.
            values.expandingAxes = .both
        case .customLayout where isAspectFit:
            var horizontal = false, vertical = false, scalesToFit = false
            for child in currentChildren {
                let childValues = readChild(child)
                guard !childValues.isLayoutDecoration else { continue }
                let axes = childValues.scrollAxes
                scalesToFit = scalesToFit || childValues.scalesToFit
                    || childValues.expandingAxes != .neither || childValues.flex != nil
                horizontal = horizontal || (childValues.width == nil && (axes == .horizontal || axes == .both))
                vertical = vertical || (childValues.height == nil && (axes == .vertical || axes == .both))
            }
            values.scrollAxes = horizontal && vertical ? .both : horizontal ? .horizontal
                : vertical ? .vertical : .neither
            values.scalesToFit = scalesToFit
        case .hStack, .vStack, .zStack, .grid, .gridRow, .lazyHStack, .lazyVStack,
             .lazyHGrid, .lazyVGrid, .customLayout, .masked:
            var horizontal = false, vertical = false
            var expandsAcross = false, expandsDown = false, scalesToFit = false
            for child in currentChildren {
                let childValues = readChild(child)
                guard !childValues.isLayoutDecoration else { continue }
                let axes = childValues.scrollAxes
                let expands = childValues.expandingAxes
                expandsAcross = expandsAcross || expands == .horizontal || expands == .both
                    || (childValues.flex != nil && childValues.width == nil && type != .vStack && type != .lazyVStack)
                expandsDown = expandsDown || expands == .vertical || expands == .both
                    || (childValues.flex != nil && childValues.height == nil
                        && type != .hStack && type != .lazyHStack && type != .gridRow)
                scalesToFit = scalesToFit || childValues.scalesToFit
                horizontal = horizontal || (childValues.width == nil && (axes == .horizontal || axes == .both))
                vertical = vertical || (childValues.height == nil && (axes == .vertical || axes == .both))
            }
            values.scrollAxes = horizontal && vertical ? .both : horizontal ? .horizontal
                : vertical ? .vertical : .neither
            values.expandingAxes = expandsAcross && expandsDown ? .both : expandsAcross ? .horizontal
                : expandsDown ? .vertical : .neither
            values.scalesToFit = scalesToFit
        case .progressBar:
            // A linear indicator uses the available width but keeps its native height.
            values.expandingAxes = .horizontal
        case .button, .menuButton:
            // A control that wears a face is laid out as the face asks: the first child is what the native
            // button draws (`GTKElement+Layout.arrangeChildren`, `WinUIElement+Layout.arrangeChildren`), so a
            // label bounding its own width - `.frame(maxWidth: .infinity)` - fills the button's room and the
            // button takes the share its stack gives, as SwiftUI's does. A face that bounds neither way, or
            // one the control itself bounds, leaves the control's own values alone.
            // Design: docs/design/host/layout.md#a-control-and-its-face
            var expandsAcross = false, expandsDown = false, scalesToFit = false
            for child in currentChildren {
                let childValues = readChild(child)
                guard !childValues.isLayoutDecoration else { continue }
                expandsAcross = expandsAcross || childValues.expandingAxes == .horizontal
                    || childValues.expandingAxes == .both
                expandsDown = expandsDown || childValues.expandingAxes == .vertical
                    || childValues.expandingAxes == .both
                scalesToFit = scalesToFit || childValues.scalesToFit
            }
            values.expandingAxes = expandsAcross && expandsDown ? .both : expandsAcross ? .horizontal
                : expandsDown ? .vertical : .neither
            values.scalesToFit = scalesToFit
        default:
            break
        }
        if values.scrollAxes != .neither { values.safeBarSizingAxes = safeBarSizingAxes }
        if hasProps {
            values.horizontal = hAlign ?? hAlignDefault ?? 3
            values.vertical = vAlign ?? vAlignDefault ?? 3
            if isLayoutDivider {
                values.expandingAxes = dividerAxis
                values.scalesToFit = false
                if dividerAxis == .vertical { values.width = values.width ?? 1 }
                else { values.height = values.height ?? 1 }
            }
            let across = values.margin.left + values.margin.right
            let down = values.margin.top + values.margin.bottom
            values.minimumWidth = rawMinW.map { max(0, $0 - across) }
            values.minimumHeight = rawMinH.map { max(0, $0 - down) }
            values.maximumWidth = rawMaxW.map { max(0, $0 - across) }
            values.maximumHeight = rawMaxH.map { max(0, $0 - down) }
            if values.width != nil || values.height != nil
                || (values.maximumWidth.map { $0 < .infinity } ?? false)
                || (values.maximumHeight.map { $0 < .infinity } ?? false) {
                values.scalesToFit = false
            }
            let expandsAcross = values.width == nil && (values.maximumWidth == .infinity
                || hAlign == AxisAlignment.fill.rawValue
                || values.expandingAxes == .horizontal || values.expandingAxes == .both
                || values.scrollAxes == .horizontal || values.scrollAxes == .both)
            let expandsDown = values.height == nil && (values.maximumHeight == .infinity
                || vAlign == AxisAlignment.fill.rawValue
                || values.expandingAxes == .vertical || values.expandingAxes == .both
                || values.scrollAxes == .vertical || values.scrollAxes == .both)
            values.expandingAxes = expandsAcross && expandsDown ? .both : expandsAcross ? .horizontal
                : expandsDown ? .vertical : .neither
        } else {
            values.horizontal = 3
            values.vertical = 3
            if isLayoutDivider {
                values.expandingAxes = dividerAxis
                values.scalesToFit = false
                if dividerAxis == .vertical { values.width = 1 }
                else { values.height = 1 }
            }
            let expandsAcross = values.expandingAxes == .horizontal || values.expandingAxes == .both
                || values.scrollAxes == .horizontal || values.scrollAxes == .both
            let expandsDown = values.expandingAxes == .vertical || values.expandingAxes == .both
                || values.scrollAxes == .vertical || values.scrollAxes == .both
            values.expandingAxes = expandsAcross && expandsDown ? .both : expandsAcross ? .horizontal
                : expandsDown ? .vertical : .neither
        }
        return values
    }

    /// A size the element states for itself; a negative one asks to be measured.
    private func stated(_ property: Prop) -> Double? {
        guard let value = number(property), value.isFinite, value >= 0 else { return nil }
        return value
    }

    private func whole(_ property: Prop) -> Int? {
        guard let number = value(property)?.number, number.isFinite else { return nil }
        return Int(number.rounded())
    }

    /// The value `property` settles at: the described one.
    public func resolvedValue(_ property: Prop) -> HostValue? {
        properties[property]
    }

    /// Where `property` stands before a change animates it.
    /// Design: docs/design/host/tree.md#standing-values
    private func standingValue(
        _ property: Prop,
        target: HostValue?,
        previousValue: HostValue? = nil
    ) -> HostValue? {
        if let presented = tree?.presentedPropertyValue(mount: mount, property: property) {
            return presented
        }
        if let native = native.standingValue(property) { return native }
        if let previousValue { return previousValue }
        if slot == .none, let value = resolvedValue(property) { return value }
        guard native.animates(property) else { return nil }

        switch property {
        case .padding, .contentPadding:
            return .numbers([0, 0, 0, 0])
        case .spacing, .rowSpacing, .columnSpacing:
            return .number(0)
        case .strokeWidth:
            return .number(1)
        case .strokeDashOffset:
            return .number(0)
        case .strokeMiterLimit:
            return .number(10)
        case .cornerRadius:
            if target?.number != nil {
                return .number(0)
            }
            if let radii = target?.numbers, radii.count == 4 {
                return .numbers(Array(repeating: 0, count: radii.count))
            }
            return nil
        case .rotation, .translationX, .translationY:
            return .number(0)
        case .scale:
            return .number(1)
        case .scaleX, .scaleY:
            return .number(resolvedValue(.scale)?.number ?? 1)
        case .renderTransform:
            return .values([
                .number(1), .number(0), .number(0),
                .number(1), .number(0), .number(0),
            ])
        default:
            return nil
        }
    }

    /// A bound state's lanes as the value `property` carries.
    private func value(_ property: Prop, lanes: [Double]) -> HostValue? {
        guard !lanes.isEmpty else { return nil }

        if Self.colorProperties.contains(property), lanes.count >= 4 {
            func channel(_ value: Double) -> UInt8 {
                UInt8(min(max((value * 255).rounded(), 0), 255))
            }

            return .color(
                red: channel(lanes[0]),
                green: channel(lanes[1]),
                blue: channel(lanes[2]),
                alpha: channel(lanes[3]))
        }

        if Self.booleanProperties.contains(property) {
            return .bool(lanes[0] != 0)
        }

        if Self.enumerationProperties.contains(property) {
            return .enumeration(Int32(lanes[0].rounded()))
        }

        return lanes.count == 1 ? .number(lanes[0]) : .numbers(lanes)
    }

    private static let colorProperties: Set<Prop> = [
        .background, .barBackgroundColor, .barForegroundColor, .color,
        .placeholderColor, .foregroundStyle, .tint,
    ]

    private static let booleanProperties: Set<Prop> = [
        .allowDrop, .hidesWhenInactive, .canDrag, .floatsOnTop, .growsWithText, .ignoresInput,
        .alwaysOnTop, .ignoresMouseEvents, .excludesFromCapture, .isTransparent,
        .isAnimating, .clipsContent, .isDestructive,
        .isEnabled, .isMaximizable, .isMinimizable, .isTranslucent,
        .isOpen, .isPassword, .isSidebarVisible, .isReadOnly,
        .isRunning, .isScrollEnabled,
        .showsUserLocation, .isSpellCheckEnabled, .isTextPredictionEnabled,
        .isOn, .isTrafficEnabled, .isVisible, .isZoomEnabled, .letsInputThrough,
        .showsClearButton,
    ]

    private static let enumerationProperties: Set<Prop> = [
        .aspect, .buttonStyle, .layoutDirection, .fontAttributes, .fontTextStyle, .fontDesign,
        .horizontalAlignment, .horizontalScrollIndicators,
        .multilineTextAlignment, .textContentType,
        .lineBreak, .orientation, .submitLabel, .textDecorations, .textCase, .textFieldStyle,
        .verticalAlignment, .verticalScrollIndicators, .verticalTextAlignment,
    ]
}
