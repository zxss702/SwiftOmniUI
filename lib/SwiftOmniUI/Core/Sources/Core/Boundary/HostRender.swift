//
//  HostRender.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/13.
//  Update by 知阳 on 2026/12/17.
//

/// One renderer result delivered directly to a native Swift host via the flat `SlotArena` delta.
@_spi(Host) public struct HostRender: @unchecked Sendable {
    /// The generation the host should retain after applying this result.
    public let generation: Int32

    /// Whether the host must mount or resync the complete tree from `rootSlot`.
    public let complete: Bool

    /// The root element's live slot in `arena`.
    public let rootSlot: SlotId

    /// The flat Structure-of-Arrays arena holding all live element state and per-frame deltas.
    public let arena: SlotArena

    /// The exact flat list of slots mutated during this render generation (in post-order).
    public let dirtySlots: [SlotId]

    /// The `SlotArena.currentDirtyEpoch` stamped onto every slot in `dirtySlots`.
    public let dirtyEpoch: UInt32

    /// Whether no slot changed in this render generation.
    public let isEmpty: Bool

    public init(
        generation: Int32,
        complete: Bool,
        rootSlot: SlotId,
        arena: SlotArena,
        dirtySlots: [SlotId],
        dirtyEpoch: UInt32,
        isEmpty: Bool
    ) {
        self.generation = generation
        self.complete = complete
        self.rootSlot = rootSlot
        self.arena = arena
        self.dirtySlots = dirtySlots
        self.dirtyEpoch = dirtyEpoch
        self.isEmpty = isEmpty
    }

    /// On-demand `HostPatch` projection for Core/Host unit tests and diagnostic inspection.
    /// Never called by the live host runtime pipeline (`Pump`, `MountedTree`, WinUI, GTK, Android, Web).
    public var root: HostPatch {
        arena.projectPatch(slot: rootSlot, complete: complete)
    }
}
