//
//  MountedTree.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

/// What presenting an element on a frame asks of the elements around it.
@_spi(Host) public struct FrameImpact: Equatable, Sendable {
    /// The element's own presentation changed.
    public var content: Bool

    /// The element's place in its parent changed, so the parent arranges again.
    public var arrangement: Bool

    /// The window's chrome shows what moved: a window's frame, a bar's colours (`WindowChrome.follows`).
    public var windowChrome: Bool

    /// An impact of the parts named.
    public init(content: Bool = false, arrangement: Bool = false, windowChrome: Bool = false) {
        self.content = content
        self.arrangement = arrangement
        self.windowChrome = windowChrome
    }

    /// No impact at all.
    public static let none = FrameImpact()

    /// What either impact asks.
    public func union(_ other: FrameImpact) -> FrameImpact {
        FrameImpact(
            content: content || other.content,
            arrangement: arrangement || other.arrangement,
            windowChrome: windowChrome || other.windowChrome)
    }
}

/// The toolkit's half of a mounted element: its native view and everything hung on it.
/// Design: docs/design/host/tree.md#the-native-half
@_spi(Host) @MainActor public protocol NativeElement: AnyObject {
    /// Whether the element shows a view of its own; one without is drawn by its parent's.
    var presentsView: Bool { get }

    /// The value `property` stands at natively before a change animates it; nil where the tree's stands.
    func standingValue(_ property: Prop) -> HostValue?

    /// Whether the toolkit animates `property` on this element.
    func animates(_ property: Prop) -> Bool

    /// The patch is in: presents the `changed` properties and arranges; `wasDescribed` is false the first time.
    func applied(changed: Set<Prop>, wasDescribed: Bool)

    /// Fast-path initial mount: avoids allocating a `Set<Prop>` of all initial property keys
    /// when the host iterates `element.properties` directly.
    func appliedInitial(for element: MountedElement)

    /// Unified flat `SlotArena` delta hook implemented by all hosts.
    /// High-performance hosts (WinUI) read compact SoA slots directly without `Set<Prop>` or `Registry.apply`;
    /// other hosts inherit the default bridge to `appliedInitial` / `applied(changed:wasDescribed:)`.
    func appliedSlot(dirty: SlotDirtyMask, in arena: SlotArena, for element: MountedElement, wasDescribed: Bool)

    /// Presents one frame's `changed` properties; what that asks of the elements around it is the host layer's.
    func presentFrame(_ changed: Set<Prop>)

    /// Places the element's children again.
    func arrangeChildren()

    /// The direction the element lays out in, `MountedElement.layoutDirection`, was given or turned: the toolkit's
    /// view takes it.
    func directionChanged()

    /// The element leaves the tree: everything it attached outside the tree lets go of it.
    func leave()

    /// The room the element's view last stood at inside its parent, which a
    /// removal `move` measures its slide by; nil where the host cannot say.
    var departingRoom: Rect? { get }

    /// A removal transition started or reversed; the retained view changes its input eligibility.
    func departureChanged()

    /// Asks the toolkit to own a removal in place of the shared motion engine - a native navigation slide, say,
    /// that the platform plays with its own widget and keeps the leaving view alive through. Returns whether it
    /// took the removal; where it did, it must not run anything yet nor call `finished` on the spot: it calls
    /// `finished` once its own animation lands, and the host layer then closes and leaves the element. The parent's
    /// arrange is what starts the movement, so registering must leave the element standing until then.
    func beginNativeDeparture(_ finished: @escaping () -> Void) -> Bool

    /// The toolkit drops a departure it took at `beginNativeDeparture` - it rode back, or a newer one superseded
    /// it: forget the `finished` so a landing of the old one touches nothing.
    func cancelNativeDeparture()

    /// Whether the toolkit prefers to offload `property` animation to a compositor thread
    /// (e.g. DirectComposition on Windows) instead of per-frame Swift DisplayCycle sampling.
    func prefersCompositorAnimation(for property: Prop, animation: Animation) -> Bool

    /// Launches a compositor-thread animation for `property` (called after `appliedSlot` commits
    /// the resting target values). Returns `true` if the compositor took ownership.
    func startCompositorAnimation(
        property: Prop,
        standing: HostValue?,
        target: HostValue?,
        animation: Animation
    ) -> Bool

    /// Stops any active compositor-thread animations on this element's visual.
    func stopCompositorAnimations()

    /// Called on a parent element when one of its bypassed flat-leaf child slots updated in `SlotArena`
    /// without allocating a child `MountedElement`, `WinUIElement`, or `WinUIView`.
    func flatLeafSlotChanged(_ slot: SlotId, dirty: SlotDirtyMask, in arena: SlotArena)

    /// The tab the user chose on a tabbed view, which the tree may not say yet; nil where none.
    var chosenTab: Int? { get }

    /// Whether a split view shows its sidebar on screen; nil where the tree's word stands.
    var showsSidebar: Bool? { get }
    var showsContentColumn: Bool? { get }
    var showsDetailColumn: Bool? { get }
}

@_spi(Host) extension NativeElement {
    /// A host that cannot say where a departing view stood.
    public var departingRoom: Rect? { nil }

    /// A departure nothing was said of asks nothing back.
    public func departureChanged() {}

    /// A toolkit that slides nothing by itself leaves the removal to the shared motion engine.
    public func beginNativeDeparture(_ finished: @escaping () -> Void) -> Bool { false }

    /// Nothing was taken, so nothing is dropped.
    public func cancelNativeDeparture() {}

    /// Default hosts run property animations on the shared Swift motion engine.
    public func prefersCompositorAnimation(for property: Prop, animation: Animation) -> Bool { false }

    public func startCompositorAnimation(
        property: Prop,
        standing: HostValue?,
        target: HostValue?,
        animation: Animation
    ) -> Bool { false }

    public func stopCompositorAnimations() {}

    public func flatLeafSlotChanged(_ slot: SlotId, dirty: SlotDirtyMask, in arena: SlotArena) {}

    /// No tab chosen apart from the tree.
    public var chosenTab: Int? { nil }

    /// The sidebar as the tree says.
    public var showsSidebar: Bool? { nil }
    public var showsContentColumn: Bool? { nil }
    public var showsDetailColumn: Bool? { nil }

    /// A view that lays nothing out by direction takes none.
    public func directionChanged() {}

    /// Default initial mount delegates to `applied(changed:wasDescribed:)` for hosts that do not override it.
    public func appliedInitial(for element: MountedElement) {
        let changed = element.properties.isEmpty ? Set<Prop>() : Set(element.properties.keys)
        applied(changed: changed, wasDescribed: false)
    }

    /// Default `SlotArena` bridge for hosts that consume `Set<Prop>` directly (GTK, Android, Web, Conformance).
    public func appliedSlot(dirty: SlotDirtyMask, in arena: SlotArena, for element: MountedElement, wasDescribed: Bool) {
        if !wasDescribed {
            appliedInitial(for: element)
            return
        }
        let slot = element.slot
        guard slot != .none else {
            applied(changed: [], wasDescribed: true)
            return
        }
        let i = Int(slot)
        let added = arena.deltaChangedProps[i]
        let cleared = arena.deltaClearedProps[i]
        if added.isEmpty && cleared.isEmpty {
            applied(changed: [], wasDescribed: true)
            return
        }
        var changed = Set<Prop>(minimumCapacity: added.count + cleared.count)
        for p in added { changed.insert(p) }
        for p in cleared { changed.insert(p) }
        applied(changed: changed, wasDescribed: true)
    }
}

/// The runtime's mounted tree: its root, its elements' numbers, and the animations its patches start.
/// Design: docs/design/host/tree.md#the-mounted-tree
@_spi(Host) @MainActor public final class MountedTree {
    /// The mounted root; nil before the first message.
    public private(set) var root: MountedElement?

    /// Where a page's or a window's phase goes: the runtime's handlers, each rendered in its turn.
    var tellPhase: (Int32) -> Void = { _ in }

    /// The runtime's line to the core.
    public let core: CoreLink

    /// The intake whose messages the tree applies; it hears of a drift.
    public let intake: PatchIntake

    /// The animations the patches describe.
    public let describedMotion: DescribedMotion

    /// The animations of the layouts' places.
    public let layoutMotion: LayoutMotion

    /// What a lookup key resolves to in the toolkit's tables - the host sets
    /// it where the platform keeps strings; nil's answer leaves the key's own
    /// fallback drawn.
    public var localization: (LocalizedStringKey) -> String? = { _ in nil }

    /// Called when a property animation starts, so the frame clock is held while it runs.
    public var onAnimation: () -> Void = {}

    var arrangementChanged = false

    private let now: () -> Double
    private let reducesMotion: () -> Bool
    let makeNative: (MountedElement) -> any NativeElement
    private var nextMount: UInt64 = 0
    private var patchTime: Double?
    var motionTime: Double { layoutMotion.insertionStartedAt ?? patchTime ?? now() }
    var currentReducesMotion: Bool { patchReducesMotion ?? reducesMotion() }
    private(set) var languageDirection: LayoutDirection?
    private var patchReducesMotion: Bool?

    private struct MountedReference {
        weak var element: MountedElement?
    }
    private var mounted: [UInt64: MountedReference] = [:]

    /// Live `SlotArena` backing all elements mounted from `HostRender`.
    public private(set) var arena: SlotArena?
    /// Dense O(1) lookup table from `SlotId` to its mounted element.
    private var slotElements: [MountedElement?] = []
    /// Monotonically increasing stamp used to deduplicate parent notifications during a flat delta pass.
    private var applySerial: UInt64 = 0

    /// Whether a render since the windows last composed their chrome touched anything that can change chrome or
    /// window presentation. The host clears it once its windows have updated.
    public var chromeMayChange = true

    /// Whether a render since the windows last checked content bounds touched any measured property or structure
    /// outside lazy runs' rows.
    public var windowSizingMayChange = true

    /// What the message being applied costs, while an inspector records; nil otherwise.
    var tally: RenderTally?

    /// A tree whose elements' native halves `makeNative` makes, on `now`'s time.
    public init(
        core: CoreLink,
        intake: PatchIntake,
        describedMotion: DescribedMotion,
        layoutMotion: LayoutMotion,
        now: @escaping () -> Double,
        reducesMotion: @escaping () -> Bool,
        makeNative: @escaping (MountedElement) -> any NativeElement
    ) {
        self.core = core
        self.intake = intake
        self.describedMotion = describedMotion
        self.layoutMotion = layoutMotion
        self.now = now
        self.reducesMotion = reducesMotion
        self.makeNative = makeNative
    }

    /// When enabled by a host (e.g. WinUI), pure visual leaf slots (`SlotArena.isFlatLeaf`)
    /// inside non-animated stacks bypass `MountedElement` + native element/view allocation completely.
    public var supportsFlatSlotLeaves = false

    /// Applies a flat `SlotArena` render delta directly in O(dirtyCount) without walking unchanged subtrees.
    public func apply(_ render: HostRender) {
        let previousPatchTime = patchTime
        let previousPatchReducesMotion = patchReducesMotion
        let previousTally = tally
        if patchTime == nil { patchTime = now() }
        if patchReducesMotion == nil { patchReducesMotion = reducesMotion() }
        let inspecting = core.inspecting
        tally = inspecting ? RenderTally() : nil
        defer {
            if let tally {
                if inspecting, let generation = intake.generationBeingApplied {
                    core.inspected(tally, generation: generation)
                }
            }
            patchTime = previousPatchTime
            patchReducesMotion = previousPatchReducesMotion
            tally = previousTally
        }

        let arena = render.arena
        self.arena = arena
        let rootSlot = render.rootSlot
        guard rootSlot != .none else { return }
        let rootHeader = arena.headers[Int(rootSlot)]
        let epoch = render.dirtyEpoch
        applySerial &+= 1
        let serial = applySerial

        if render.complete || root == nil || root?.slot != rootSlot
            || root?.id != rootHeader.id || root?.type != rootHeader.type
            || (rootHeader.dirtyEpoch == epoch && rootHeader.replaced) {
            root?.leave()
            slotElements.removeAll(keepingCapacity: true)
            root = MountedElement(slot: rootSlot, arena: arena, epoch: epoch, tree: self, parent: nil)
            return
        }

        guard !render.dirtySlots.isEmpty else { return }

        var parentsToNotify: [MountedElement] = []
        for slot in render.dirtySlots {
            let idx = Int(slot)
            guard arena.headers[idx].alive, arena.headers[idx].dirtyEpoch == epoch else { continue }
            if idx < slotElements.count, let element = slotElements[idx],
               element.id == arena.headers[idx].id,
               element.type == arena.headers[idx].type,
               !arena.headers[idx].fresh {
                guard element.lastAppliedEpoch != epoch else { continue }
                element.applySlotDelta(
                    arena: arena, epoch: epoch, serial: serial, notifyParents: &parentsToNotify)
            } else if supportsFlatSlotLeaves {
                let parentSlot = arena.headers[idx].parent
                if parentSlot != .none, Int(parentSlot) < slotElements.count,
                   let parentElement = slotElements[Int(parentSlot)],
                   parentElement.flatLeafSlots.contains(slot) {
                    if arena.isFlatLeaf(slot) {
                        parentElement.native.flatLeafSlotChanged(
                            slot, dirty: arena.headers[idx].dirtyMask, in: arena)
                    } else {
                        parentElement.promoteFlatLeafSlot(slot, arena: arena, epoch: epoch, tree: self)
                    }
                }
            }
        }

        if !parentsToNotify.isEmpty {
            for parent in parentsToNotify {
                guard parent.lastAppliedEpoch != epoch else { continue }
                parent.finishNotifiedChildren(arena: arena)
            }
        }
    }

    func registerSlot(_ element: MountedElement) {
        let slot = element.slot
        guard slot != .none else { return }
        let idx = Int(slot)
        if idx >= slotElements.count {
            slotElements.append(contentsOf: repeatElement(nil, count: idx - slotElements.count + 1))
        }
        slotElements[idx] = element
    }

    func unregisterSlot(_ element: MountedElement) {
        let slot = element.slot
        guard slot != .none else { return }
        let idx = Int(slot)
        if idx < slotElements.count, slotElements[idx] === element {
            slotElements[idx] = nil
        }
    }

    /// Applies a message's root `patch`, at one time for the whole message; a new root when `complete`.
    /// While an inspector records, it is told what the apply cost.
    /// Design: docs/design/host/patches.md#what-a-message-costs
    public func apply(_ patch: HostPatch, complete: Bool) {
        let previousPatchTime = patchTime
        let previousPatchReducesMotion = patchReducesMotion
        let previousTally = tally
        if patchTime == nil { patchTime = now() }
        if patchReducesMotion == nil { patchReducesMotion = reducesMotion() }
        let inspecting = core.inspecting
        tally = inspecting ? RenderTally() : nil
        defer {
            if let tally {
                if inspecting, let generation = intake.generationBeingApplied {
                    core.inspected(tally, generation: generation)
                }
            }
            patchTime = previousPatchTime
            patchReducesMotion = previousPatchReducesMotion
            tally = previousTally
        }

        if let root, root.id == patch.id, root.type == patch.type, !patch.replace {
            root.apply(patch)
        } else if root == nil || complete || patch.replace {
            root?.leave()
            root = MountedElement(patch, tree: self, parent: nil)
        } else {
            intake.drifted("a sparse message describes a root '\(patch.id)' the tree does not hold")
        }
    }

    /// Lays the whole tree out again where the language's direction turned since the tree last followed it.
    /// Design: docs/design/host/layout.md#right-to-left
    public func followTheLanguagesDirection() {
        let direction = core.languageDirection
        guard direction != languageDirection else { return }
        languageDirection = direction
        root?.directionTurned(arrangingItself: true)
    }

    /// Presents one frame's affected branches, every write in it the program's.
    /// Design: docs/design/host/patches.md#program-write
    @discardableResult
    public func present(properties: [UInt64: Set<Prop>]) -> FrameImpact {
        let impact = ProgramWrite.perform { root?.applyFrame(properties: properties) ?? .none }
        guard arrangementChanged else { return impact }
        arrangementChanged = false
        return impact.union(FrameImpact(arrangement: true, windowChrome: true))
    }

    /// Starts, retargets or cuts short the animation of `property` on the element `mount`.
    @discardableResult
    public func receiveProperty(
        mount: UInt64,
        property: Prop,
        standing: HostValue?,
        target: HostValue?,
        animation: Animation?,
        retainingTarget: Bool = false,
        landed: (() -> Void)? = nil
    ) -> Bool {
        let wasActive = describedMotion.isActive
        let started = describedMotion.receive(
            key: DescribedKey(mount: mount, property: property),
            standing: standing,
            target: target,
            animation: animation,
            landed: landed,
            retainingTarget: retainingTarget,
            now: motionTime,
            reducesMotion: patchReducesMotion ?? reducesMotion())
        // A static property write does not change the frame subscription.
        // Checking the cycle board for every font, frame and image property
        // makes mounting rows repeatedly scan all carried states in the app.
        // A running transition can also be cancelled by this write.
        if started || wasActive { onAnimation() }
        return started
    }

    /// The value a running animation draws for `property` on the element `mount`.
    public func presentedPropertyValue(mount: UInt64, property: Prop) -> HostValue? {
        describedMotion.presentedValue(for: DescribedKey(mount: mount, property: property))
    }

    /// The scalar number a running animation draws for `property` on the element `mount`.
    public func presentedPropertyNumber(mount: UInt64, property: Prop) -> Double? {
        describedMotion.presentedNumber(for: DescribedKey(mount: mount, property: property))
    }

    func presentedPropertyNumberUnchecked(mount: UInt64, property: Prop) -> Double? {
        describedMotion.presentedNumberUnchecked(for: DescribedKey(mount: mount, property: property))
    }

    func hasPropertyMotions(on mount: UInt64) -> Bool { describedMotion.hasProperties(on: mount) }

    func allocateMount() -> UInt64 {
        precondition(nextMount < .max, "the mounted tree ran out of numbers")
        nextMount += 1
        return nextMount
    }

    func remember(_ element: MountedElement) {
        mounted[element.mount] = MountedReference(element: element)
    }

    func forget(_ element: MountedElement) {
        mounted[element.mount] = nil
    }

    /// Find the changed elements and their ancestry without inspecting unrelated subtrees.
    func frameMounts(properties: [UInt64: Set<Prop>]) -> Set<UInt64> {
        let direct = Set(properties.keys)
        var affected: Set<UInt64> = []
        for mount in direct {
            var element = mounted[mount]?.element
            while let each = element, affected.insert(each.mount).inserted { element = each.parent }
        }
        return affected
    }

    /// Drops the animations of an element that leaves: its properties' and its place's.
    func removeMotions(mount: UInt64) {
        describedMotion.remove(mount: mount)
        layoutMotion.remove(mount: mount)
    }
}
