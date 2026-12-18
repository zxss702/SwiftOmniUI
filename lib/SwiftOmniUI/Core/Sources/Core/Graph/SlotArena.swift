//
//  SlotArena.swift
//  SwiftOmniUI
//
//  Flat Structure-of-Arrays (SoA) incremental element graph shared directly between
//  SwiftOmniUICore's Differ/Renderer and SwiftOmniUIHost's MountedTree across ALL hosts.
//

/// Dense 32-bit handle identifying a live element slot inside `SlotArena`.
@_spi(Host) public typealias SlotId = UInt32

@_spi(Host) public extension SlotId {
    /// Sentinel indicating no slot (e.g. root's parent or transparent `.fragment` nodes).
    static let none: SlotId = .max
}

/// Bitmask describing which compact domains of a slot changed during the current render frame.
@_spi(Host) public struct SlotDirtyMask: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let created          = SlotDirtyMask(rawValue: 1 << 0)
    public static let replaced         = SlotDirtyMask(rawValue: 1 << 1)
    public static let layout           = SlotDirtyMask(rawValue: 1 << 2)
    public static let visual           = SlotDirtyMask(rawValue: 1 << 3)
    public static let transform        = SlotDirtyMask(rawValue: 1 << 4)
    public static let text             = SlotDirtyMask(rawValue: 1 << 5)
    public static let extra            = SlotDirtyMask(rawValue: 1 << 6)
    public static let cleared          = SlotDirtyMask(rawValue: 1 << 7)
    public static let transitions      = SlotDirtyMask(rawValue: 1 << 8)
    public static let events           = SlotDirtyMask(rawValue: 1 << 9)
    public static let children         = SlotDirtyMask(rawValue: 1 << 10)
    public static let animation        = SlotDirtyMask(rawValue: 1 << 11)
    public static let layoutTransition = SlotDirtyMask(rawValue: 1 << 12)
    public static let lazy             = SlotDirtyMask(rawValue: 1 << 13)
    public static let customLayout     = SlotDirtyMask(rawValue: 1 << 14)
    /// Precomputed flag: at least one changed or cleared property can affect layout measurement.
    public static let measured         = SlotDirtyMask(rawValue: 1 << 15)
    /// Precomputed flag: at least one changed or cleared property is in `arrangedProperties`.
    public static let arranged         = SlotDirtyMask(rawValue: 1 << 16)
    /// Precomputed flag: at least one changed or cleared property affects layout direction.
    public static let direction        = SlotDirtyMask(rawValue: 1 << 17)
    /// Precomputed flag: at least one changed or cleared property affects window chrome.
    public static let chrome           = SlotDirtyMask(rawValue: 1 << 18)

    public static let anyProperty: SlotDirtyMask = [.layout, .visual, .transform, .text, .extra, .cleared]
}

/// Compact inline layout properties for zero-dictionary layout resolution.
@_spi(Host) public struct CompactLayoutSlot: Sendable {
    // Presence bit constants
    public static let bitWidth: UInt32            = 1 << 0
    public static let bitHeight: UInt32           = 1 << 1
    public static let bitMinWidth: UInt32         = 1 << 2
    public static let bitMaxWidth: UInt32         = 1 << 3
    public static let bitMinHeight: UInt32        = 1 << 4
    public static let bitMaxHeight: UInt32        = 1 << 5
    public static let bitSpacing: UInt32          = 1 << 6
    public static let bitFlex: UInt32             = 1 << 7
    public static let bitPriority: UInt32         = 1 << 8
    public static let bitPadding: UInt32          = 1 << 9
    public static let bitContentPadding: UInt32   = 1 << 10
    public static let bitHAlign: UInt32           = 1 << 11
    public static let bitVAlign: UInt32           = 1 << 12
    public static let bitHAlignDefault: UInt32    = 1 << 13
    public static let bitVAlignDefault: UInt32    = 1 << 14
    public static let bitGridRow: UInt32          = 1 << 15
    public static let bitGridColumn: UInt32       = 1 << 16
    public static let bitGridRowSpan: UInt32      = 1 << 17
    public static let bitGridColumnSpan: UInt32   = 1 << 18
    public static let bitZIndex: UInt32           = 1 << 19
    public static let bitDirection: UInt32        = 1 << 20
    public static let bitOrientation: UInt32      = 1 << 21
    public static let bitFrameContent: UInt32     = 1 << 22
    public static let bitLayoutDecoration: UInt32 = 1 << 23
    public static let bitAspectFit: UInt32        = 1 << 24
    public static let bitImageResizable: UInt32   = 1 << 25
    public static let bitImageAspect: UInt32      = 1 << 26
    public static let bitHGuide: UInt32           = 1 << 27
    public static let bitVGuide: UInt32           = 1 << 28
    public static let bitArea: UInt32             = 1 << 29
    public static let bitItemsLayout: UInt32      = 1 << 30
    public static let bitGeometryReader: UInt32   = 1 << 31

    public var presenceMask: UInt32 = 0
    public var width: Double = .nan
    public var height: Double = .nan
    public var minWidth: Double = .nan
    public var maxWidth: Double = .nan
    public var minHeight: Double = .nan
    public var maxHeight: Double = .nan
    public var spacing: Double = .nan
    public var flex: Double = .nan
    public var priority: Double = 0
    public var paddingLeft: Double = 0
    public var paddingTop: Double = 0
    public var paddingRight: Double = 0
    public var paddingBottom: Double = 0
    public var contentPaddingLeft: Double = 0
    public var contentPaddingTop: Double = 0
    public var contentPaddingRight: Double = 0
    public var contentPaddingBottom: Double = 0
    public var hAlign: Int32 = 0
    public var vAlign: Int32 = 0
    public var hAlignDefault: Int32 = 0
    public var vAlignDefault: Int32 = 0
    public var gridRow: Int32 = 0
    public var gridColumn: Int32 = 0
    public var gridRowSpan: Int32 = 1
    public var gridColumnSpan: Int32 = 1
    public var zIndex: Double = 0
    public var layoutDirection: Int32 = 0
    public var orientation: Int32 = 0
    public var imageAspect: Int32 = 0
    public var hGuideSlot: Int32 = 0
    public var hGuideOffset: Double = 0
    public var vGuideSlot: Int32 = 0
    public var vGuideOffset: Double = 0
    public var isFrameContent: Bool = false
    public var isLayoutDecoration: Bool = false
    public var aspectFit: Bool = false
    public var imageResizable: Bool = false
    public var isGeometryReader: Bool = false

    public init() {}

    @inline(__always)
    public func has(_ bit: UInt32) -> Bool { (presenceMask & bit) != 0 }
}

/// Compact inline visual/paint properties for zero-dictionary style application.
@_spi(Host) public struct CompactVisualSlot: Sendable {
    public static let bitOpacity: UInt32         = 1 << 0
    public static let bitBlur: UInt32            = 1 << 1
    public static let bitBlendMode: UInt32       = 1 << 2
    public static let bitIsVisible: UInt32       = 1 << 3
    public static let bitIsEnabled: UInt32       = 1 << 4
    public static let bitIgnoresInput: UInt32    = 1 << 5
    public static let bitClipsContent: UInt32    = 1 << 6
    public static let bitAllowDrop: UInt32       = 1 << 7
    public static let bitPointerStyle: UInt32    = 1 << 8
    public static let bitBackground: UInt32      = 1 << 9
    public static let bitForegroundStyle: UInt32 = 1 << 10
    public static let bitFill: UInt32            = 1 << 11
    public static let bitStroke: UInt32          = 1 << 12
    public static let bitStrokeWidth: UInt32     = 1 << 13
    public static let bitCornerRadius: UInt32    = 1 << 14
    public static let bitShape: UInt32           = 1 << 15

    public var presenceMask: UInt32 = 0
    public var opacity: Double = 1
    public var blur: Double = 0
    public var blendMode: Int32 = 0
    public var pointerStyle: Int32 = -1
    public var isVisible: Bool = true
    public var isEnabled: Bool = true
    public var ignoresInput: Bool = false
    public var clipsContent: Bool = false
    public var allowDrop: Bool = false
    public var background: HostValue?
    public var foregroundStyle: HostValue?
    public var fill: HostValue?
    public var stroke: HostValue?
    public var strokeWidth: Double = .nan
    public var cornerRadius: HostValue?
    public var shape: HostValue?

    public init() {}

    @inline(__always)
    public func has(_ bit: UInt32) -> Bool { (presenceMask & bit) != 0 }
}

/// Compact inline 2D/3D render transform properties for zero-dictionary transform updates.
@_spi(Host) public struct CompactTransformSlot: Sendable {
    public static let bitTranslationX: UInt16 = 1 << 0
    public static let bitTranslationY: UInt16 = 1 << 1
    public static let bitRotation: UInt16     = 1 << 2
    public static let bitRotationX: UInt16    = 1 << 3
    public static let bitRotationY: UInt16    = 1 << 4
    public static let bitScale: UInt16        = 1 << 5
    public static let bitScaleX: UInt16       = 1 << 6
    public static let bitScaleY: UInt16       = 1 << 7
    public static let bitPivotX: UInt16       = 1 << 8
    public static let bitPivotY: UInt16       = 1 << 9

    public var presenceMask: UInt16 = 0
    public var translationX: Double = 0
    public var translationY: Double = 0
    public var rotation: Double = 0
    public var rotationX: Double = 0
    public var rotationY: Double = 0
    public var scale: Double = 1
    public var scaleX: Double = 1
    public var scaleY: Double = 1
    public var pivotX: Double = 0.5
    public var pivotY: Double = 0.5

    public init() {}

    @inline(__always)
    public var isIdentity: Bool { presenceMask == 0 }

    @inline(__always)
    public func has(_ bit: UInt16) -> Bool { (presenceMask & bit) != 0 }
}

/// Compact inline text styling properties for fast text mounting & streaming updates.
@_spi(Host) public struct CompactTextSlot: Sendable {
    public static let bitText: UInt32             = 1 << 0
    public static let bitFontSize: UInt32         = 1 << 1
    public static let bitFontWeight: UInt32       = 1 << 2
    public static let bitFontDesign: UInt32       = 1 << 3
    public static let bitFontAttributes: UInt32   = 1 << 4
    public static let bitFontFamily: UInt32       = 1 << 5
    public static let bitLineLimit: UInt32        = 1 << 6
    public static let bitTextAlignment: UInt32    = 1 << 7
    public static let bitLineBreak: UInt32        = 1 << 8
    public static let bitLineSpacing: UInt32      = 1 << 9
    public static let bitLineHeight: UInt32       = 1 << 10
    public static let bitCharSpacing: UInt32      = 1 << 11
    public static let bitSelectable: UInt32       = 1 << 12
    public static let bitReportsLayout: UInt32    = 1 << 13
    public static let bitTextCase: UInt32         = 1 << 14
    public static let bitTextDecorations: UInt32  = 1 << 15
    public static let bitMinScaleFactor: UInt32   = 1 << 16
    public static let bitVTextAlignment: UInt32   = 1 << 17

    public var presenceMask: UInt32 = 0
    public var text: String?
    public var fontFamily: String?
    public var fontSize: Double = .nan
    public var lineSpacing: Double = .nan
    public var lineHeight: Double = .nan
    public var characterSpacing: Double = .nan
    public var minimumScaleFactor: Double = .nan
    public var fontWeight: Int32 = 0
    public var fontDesign: Int32 = 0
    public var fontAttributes: Int32 = 0
    public var lineLimit: Int32 = 0
    public var multilineTextAlignment: Int32 = 0
    public var verticalTextAlignment: Int32 = 0
    public var lineBreak: Int32 = 0
    public var textCase: Int32 = 0
    public var textDecorations: Int32 = 0
    public var selectable: Bool = false
    public var reportsLayout: Bool = false

    public init() {}

    @inline(__always)
    public func has(_ bit: UInt32) -> Bool { (presenceMask & bit) != 0 }
}

/// Per-slot control header stored contiguously in `SlotArena.headers`.
@_spi(Host) public struct SlotHeader: Sendable {
    public var id: ElementId
    public var type: NodeType
    public var parent: SlotId
    public var dirtyMask: SlotDirtyMask
    public var dirtyEpoch: UInt32
    public var isForEachIdentity: Bool
    public var lazyContentChanged: Bool
    public var customLayoutChanged: Bool
    public var replaced: Bool
    public var fresh: Bool
    public var alive: Bool

    public init(id: ElementId, type: NodeType, parent: SlotId) {
        self.id = id
        self.type = type
        self.parent = parent
        self.dirtyMask = []
        self.dirtyEpoch = 0
        self.isForEachIdentity = false
        self.lazyContentChanged = false
        self.customLayoutChanged = false
        self.replaced = false
        self.fresh = true
        self.alive = true
    }
}

/// Flat Structure-of-Arrays (SoA) arena holding every live mounted element's state and
/// per-frame incremental delta list. Owned by `Differ` and read directly by `MountedTree`
/// and all native hosts without intermediate `HostPatch` tree allocations.
@_spi(Host) public final class SlotArena: @unchecked Sendable {
    public var headers: [SlotHeader] = []
    public var slotRevision: [UInt32] = []
    public var children: [[SlotId]] = []
    public var layout: [CompactLayoutSlot] = []
    public var visual: [CompactVisualSlot] = []
    public var transform: [CompactTransformSlot] = []
    public var text: [CompactTextSlot] = []
    public var props: [InlinePropMap] = []
    public var events: [[Event: Int32]] = []
    public var animation: [HostLayoutMotion?] = []
    public var layoutTransition: [HostLayoutMotion?] = []
    public var lazyRows: [HostLazySource?] = []
    public var lazyIdentity: [String?] = []
    public var lazyRequestGeneration: [Int?] = []

    // Per-frame delta records (valid for slots whose `headers[i].dirtyEpoch == currentDirtyEpoch`)
    public var deltaChangedProps: [[Prop]] = []
    public var deltaClearedProps: [[Prop]] = []
    public var deltaTransitions: [[Prop: HostTransition]] = []
    /// Previous values for animated transition keys ONLY (zero cost when `transitions.isEmpty`).
    public var deltaPrevTransitionValues: [InlinePropMap] = []
    public var deltaLayoutBits: [UInt32] = []
    public var deltaVisualBits: [UInt32] = []
    public var deltaTransformBits: [UInt16] = []
    public var deltaTextBits: [UInt32] = []
    public var deltaLazyRowsUpdated: [Bool] = []
    public var deltaLazyIdentityUpdated: [Bool] = []
    public var deltaLazyRequestGenUpdated: [Bool] = []
    public var deltaAnimationUpdated: [Bool] = []
    public var deltaLayoutTransitionUpdated: [Bool] = []
    public var deltaEventsUpdated: [Bool] = []
    public var deltaChildrenArranged: [Bool] = []

    public private(set) var currentDirtyEpoch: UInt32 = 1
    public private(set) var dirtySlots: [SlotId] = []

    private var freeSlots: [SlotId] = []
    private var pendingFreeSlots: [SlotId] = []

    public init() {}

    /// Advances the arena to a fresh render frame, recycling slots freed in the previous frame
    /// so no freed `SlotId` is ever reused within the same frame that removed it.
    public func beginFrame() {
        currentDirtyEpoch &+= 1
        if currentDirtyEpoch == 0 { currentDirtyEpoch = 1 }
        dirtySlots.removeAll(keepingCapacity: true)
        if !pendingFreeSlots.isEmpty {
            for slot in pendingFreeSlots {
                let i = Int(slot)
                children[i].removeAll(keepingCapacity: false)
                props[i] = [:]
                events[i] = [:]
                visual[i] = CompactVisualSlot()
                text[i] = CompactTextSlot()
                lazyRows[i] = nil
                lazyIdentity[i] = nil
                deltaChangedProps[i].removeAll(keepingCapacity: false)
                deltaClearedProps[i].removeAll(keepingCapacity: false)
                deltaTransitions[i].removeAll(keepingCapacity: false)
                deltaPrevTransitionValues[i] = [:]
            }
            freeSlots.append(contentsOf: pendingFreeSlots)
            pendingFreeSlots.removeAll(keepingCapacity: true)
        }
    }

    /// Allocates a new live slot (recycling from `freeSlots` when available).
    public func allocate(id: ElementId, type: NodeType, parent: SlotId = .none) -> SlotId {
        if let reused = freeSlots.popLast() {
            let i = Int(reused)
            headers[i] = SlotHeader(id: id, type: type, parent: parent)
            slotRevision[i] &+= 1
            children[i].removeAll(keepingCapacity: true)
            layout[i] = CompactLayoutSlot()
            visual[i] = CompactVisualSlot()
            transform[i] = CompactTransformSlot()
            text[i] = CompactTextSlot()
            props[i] = [:]
            events[i] = [:]
            animation[i] = nil
            layoutTransition[i] = nil
            lazyRows[i] = nil
            lazyIdentity[i] = nil
            lazyRequestGeneration[i] = nil
            deltaChangedProps[i].removeAll(keepingCapacity: true)
            deltaClearedProps[i].removeAll(keepingCapacity: true)
            deltaTransitions[i].removeAll(keepingCapacity: true)
            deltaPrevTransitionValues[i] = [:]
            deltaLayoutBits[i] = 0
            deltaVisualBits[i] = 0
            deltaTransformBits[i] = 0
            deltaTextBits[i] = 0
            deltaLazyRowsUpdated[i] = false
            deltaLazyIdentityUpdated[i] = false
            deltaLazyRequestGenUpdated[i] = false
            deltaAnimationUpdated[i] = false
            deltaLayoutTransitionUpdated[i] = false
            deltaEventsUpdated[i] = false
            deltaChildrenArranged[i] = false
            return reused
        }
        let slot = SlotId(headers.count)
        headers.append(SlotHeader(id: id, type: type, parent: parent))
        slotRevision.append(1)
        children.append([])
        layout.append(CompactLayoutSlot())
        visual.append(CompactVisualSlot())
        transform.append(CompactTransformSlot())
        text.append(CompactTextSlot())
        props.append([:])
        events.append([:])
        animation.append(nil)
        layoutTransition.append(nil)
        lazyRows.append(nil)
        lazyIdentity.append(nil)
        lazyRequestGeneration.append(nil)
        deltaChangedProps.append([])
        deltaClearedProps.append([])
        deltaTransitions.append([:])
        deltaPrevTransitionValues.append([:])
        deltaLayoutBits.append(0)
        deltaVisualBits.append(0)
        deltaTransformBits.append(0)
        deltaTextBits.append(0)
        deltaLazyRowsUpdated.append(false)
        deltaLazyIdentityUpdated.append(false)
        deltaLazyRequestGenUpdated.append(false)
        deltaAnimationUpdated.append(false)
        deltaLayoutTransitionUpdated.append(false)
        deltaEventsUpdated.append(false)
        deltaChildrenArranged.append(false)
        return slot
    }

    /// Marks `slot` dead; storage is retained through the current frame's `MountedTree.apply`
    /// so departing/leaving elements (e.g. `matchedGeometry` sources) can still read their
    /// properties, then cleared and recycled at the start of the next `beginFrame()`.
    public func free(_ slot: SlotId) {
        guard slot != .none else { return }
        let i = Int(slot)
        guard i < headers.count, headers[i].alive else { return }
        headers[i].alive = false
        pendingFreeSlots.append(slot)
    }

    @inline(__always)
    public func isDirtyInCurrentFrame(_ slot: SlotId) -> Bool {
        guard slot != .none else { return false }
        let i = Int(slot)
        return i < headers.count && headers[i].dirtyEpoch == currentDirtyEpoch && !headers[i].dirtyMask.isEmpty
    }

    /// Prepares per-frame delta state for `slot` if not yet touched in `currentDirtyEpoch`.
    @inline(__always)
    func touchSlot(_ slot: SlotId, mask: SlotDirtyMask) {
        let i = Int(slot)
        if headers[i].dirtyEpoch != currentDirtyEpoch {
            headers[i].dirtyEpoch = currentDirtyEpoch
            headers[i].dirtyMask = mask
            headers[i].lazyContentChanged = false
            headers[i].customLayoutChanged = false
            headers[i].replaced = false
            headers[i].fresh = false
            deltaChangedProps[i].removeAll(keepingCapacity: true)
            deltaClearedProps[i].removeAll(keepingCapacity: true)
            deltaTransitions[i].removeAll(keepingCapacity: true)
            deltaPrevTransitionValues[i] = [:]
            deltaLayoutBits[i] = 0
            deltaVisualBits[i] = 0
            deltaTransformBits[i] = 0
            deltaTextBits[i] = 0
            deltaLazyRowsUpdated[i] = false
            deltaLazyIdentityUpdated[i] = false
            deltaLazyRequestGenUpdated[i] = false
            deltaAnimationUpdated[i] = false
            deltaLayoutTransitionUpdated[i] = false
            deltaEventsUpdated[i] = false
            deltaChildrenArranged[i] = false
            dirtySlots.append(slot)
        } else {
            headers[i].dirtyMask.formUnion(mask)
        }
    }

    /// Appends `slot` to `dirtySlots` only if its epoch is not yet stamped, preserving post-order.
    @inline(__always)
    public func markDirty(_ slot: SlotId, mask: SlotDirtyMask) {
        guard slot != .none, !mask.isEmpty else { return }
        touchSlot(slot, mask: mask)
    }

    /// Updates a slot's child list; marks `.children` dirty whenever the `SlotId` sequence changes.
    public func setChildren(_ slot: SlotId, _ childSlots: [SlotId], idsArranged: Bool) {
        let i = Int(slot)
        for child in childSlots {
            headers[Int(child)].parent = slot
        }
        let slotsChanged = idsArranged || children[i] != childSlots
        children[i] = childSlots
        if slotsChanged {
            touchSlot(slot, mask: .children)
            if idsArranged { deltaChildrenArranged[i] = true }
        }
    }

    // MARK: - Compact Slot Packing (Zero-Hash Embedded Prop.compactTag Dispatch)

    @inline(__always)
    private static func baseDirtyMask(for flags: CompactPropFlags) -> SlotDirtyMask {
        var raw: UInt32 = 0
        if flags.contains(.measured) { raw |= SlotDirtyMask.measured.rawValue }
        if flags.contains(.arranged) { raw |= SlotDirtyMask.arranged.rawValue }
        if flags.contains(.chrome) { raw |= SlotDirtyMask.chrome.rawValue }
        if flags.contains(.direction) { raw |= SlotDirtyMask.direction.rawValue }
        return SlotDirtyMask(rawValue: raw)
    }

    @inline(__always)
    private func recordDeltaBit(index i: Int, tag: CompactPropTag) {
        let raw = tag.rawValue
        if raw == 0 { return }
        if raw <= 32 {
            deltaLayoutBits[i] |= (UInt32(1) &<< (raw &- 1))
        } else if raw <= 48 {
            deltaVisualBits[i] |= (UInt32(1) &<< (raw &- 33))
        } else if raw <= 58 {
            deltaTransformBits[i] |= (UInt16(1) &<< (raw &- 49))
        } else {
            deltaTextBits[i] |= (UInt32(1) &<< (raw &- 59))
        }
    }

    /// Applies one property write into the slot's compact SoA fields using direct 1-byte jump-table dispatch.
    @inline(__always)
    private func applyCompactProp(index i: Int, key: Prop, value: HostValue) -> SlotDirtyMask {
        var mask = Self.baseDirtyMask(for: key.compactFlags)
        let tag = key.compactTag
        recordDeltaBit(index: i, tag: tag)
        switch tag {
        case .extra:
            mask.insert(.extra)
        case .width:
            if let v = value.number, v.isFinite, v >= 0 {
                layout[i].width = v; layout[i].presenceMask |= CompactLayoutSlot.bitWidth
            } else {
                layout[i].width = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitWidth
            }
            mask.insert(.layout)
        case .height:
            if let v = value.number, v.isFinite, v >= 0 {
                layout[i].height = v; layout[i].presenceMask |= CompactLayoutSlot.bitHeight
            } else {
                layout[i].height = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitHeight
            }
            mask.insert(.layout)
        case .minWidth:
            if let v = value.number, v.isFinite, v >= 0 {
                layout[i].minWidth = v; layout[i].presenceMask |= CompactLayoutSlot.bitMinWidth
            } else {
                layout[i].minWidth = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMinWidth
            }
            mask.insert(.layout)
        case .maxWidth:
            if let v = value.number, v >= 0 {
                layout[i].maxWidth = v; layout[i].presenceMask |= CompactLayoutSlot.bitMaxWidth
            } else {
                layout[i].maxWidth = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMaxWidth
            }
            mask.insert(.layout)
        case .minHeight:
            if let v = value.number, v.isFinite, v >= 0 {
                layout[i].minHeight = v; layout[i].presenceMask |= CompactLayoutSlot.bitMinHeight
            } else {
                layout[i].minHeight = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMinHeight
            }
            mask.insert(.layout)
        case .maxHeight:
            if let v = value.number, v >= 0 {
                layout[i].maxHeight = v; layout[i].presenceMask |= CompactLayoutSlot.bitMaxHeight
            } else {
                layout[i].maxHeight = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMaxHeight
            }
            mask.insert(.layout)
        case .spacing:
            if let v = value.number {
                layout[i].spacing = v; layout[i].presenceMask |= CompactLayoutSlot.bitSpacing
            } else {
                layout[i].spacing = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitSpacing
            }
            mask.insert(.layout)
        case .flex:
            if let v = value.number, v.isFinite, v >= 0 {
                layout[i].flex = v; layout[i].presenceMask |= CompactLayoutSlot.bitFlex
            } else {
                layout[i].flex = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitFlex
            }
            mask.insert(.layout)
        case .layoutPriority:
            if let v = value.number, v.isFinite, v >= 0 {
                layout[i].priority = v; layout[i].presenceMask |= CompactLayoutSlot.bitPriority
            } else {
                layout[i].priority = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitPriority
            }
            mask.insert(.layout)
        case .padding:
            if let s = value.numbers, s.count >= 4 {
                layout[i].paddingLeft = s[0]; layout[i].paddingTop = s[1]
                layout[i].paddingRight = s[2]; layout[i].paddingBottom = s[3]
                layout[i].presenceMask |= CompactLayoutSlot.bitPadding
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitPadding
            }
            mask.insert(.layout)
        case .contentPadding:
            if let s = value.numbers, s.count >= 4 {
                layout[i].contentPaddingLeft = s[0]; layout[i].contentPaddingTop = s[1]
                layout[i].contentPaddingRight = s[2]; layout[i].contentPaddingBottom = s[3]
                layout[i].presenceMask |= CompactLayoutSlot.bitContentPadding
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitContentPadding
            }
            mask.insert(.layout)
        case .hAlign:
            if let e = value.enumeration {
                layout[i].hAlign = e; layout[i].presenceMask |= CompactLayoutSlot.bitHAlign
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitHAlign
            }
            mask.insert(.layout)
        case .vAlign:
            if let e = value.enumeration {
                layout[i].vAlign = e; layout[i].presenceMask |= CompactLayoutSlot.bitVAlign
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitVAlign
            }
            mask.insert(.layout)
        case .hAlignDefault:
            if let e = value.enumeration {
                layout[i].hAlignDefault = e; layout[i].presenceMask |= CompactLayoutSlot.bitHAlignDefault
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitHAlignDefault
            }
            mask.insert(.layout)
        case .vAlignDefault:
            if let e = value.enumeration {
                layout[i].vAlignDefault = e; layout[i].presenceMask |= CompactLayoutSlot.bitVAlignDefault
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitVAlignDefault
            }
            mask.insert(.layout)
        case .gridRow:
            layout[i].gridRow = Int32(value.number ?? 0)
            layout[i].presenceMask |= CompactLayoutSlot.bitGridRow
            mask.insert(.layout)
        case .gridColumn:
            layout[i].gridColumn = Int32(value.number ?? 0)
            layout[i].presenceMask |= CompactLayoutSlot.bitGridColumn
            mask.insert(.layout)
        case .gridRowSpan:
            layout[i].gridRowSpan = max(Int32(value.number ?? 1), 1)
            layout[i].presenceMask |= CompactLayoutSlot.bitGridRowSpan
            mask.insert(.layout)
        case .gridColumnSpan:
            layout[i].gridColumnSpan = max(Int32(value.number ?? 1), 1)
            layout[i].presenceMask |= CompactLayoutSlot.bitGridColumnSpan
            mask.insert(.layout)
        case .zIndex:
            layout[i].zIndex = value.number ?? 0
            layout[i].presenceMask |= CompactLayoutSlot.bitZIndex
            mask.insert(.layout)
        case .layoutDirection:
            layout[i].layoutDirection = value.enumeration ?? 0
            layout[i].presenceMask |= CompactLayoutSlot.bitDirection
            mask.insert(.layout)
        case .orientation:
            if let e = value.enumeration {
                layout[i].orientation = e; layout[i].presenceMask |= CompactLayoutSlot.bitOrientation
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitOrientation
            }
            mask.insert(.layout)
        case .isFrameContent:
            layout[i].isFrameContent = value.bool ?? false
            layout[i].presenceMask |= CompactLayoutSlot.bitFrameContent
            mask.insert(.layout)
        case .isLayoutDecoration:
            layout[i].isLayoutDecoration = value.bool ?? false
            layout[i].presenceMask |= CompactLayoutSlot.bitLayoutDecoration
            mask.insert(.layout)
        case .aspectFit:
            layout[i].aspectFit = value.bool ?? false
            layout[i].presenceMask |= CompactLayoutSlot.bitAspectFit
            mask.insert(.layout)
        case .isResizable:
            layout[i].imageResizable = value.bool ?? false
            layout[i].presenceMask |= CompactLayoutSlot.bitImageResizable
            mask.insert(.layout)
        case .imageAspect:
            if let e = value.enumeration {
                layout[i].imageAspect = e; layout[i].presenceMask |= CompactLayoutSlot.bitImageAspect
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitImageAspect
            }
            mask.insert(.layout)
        case .hGuide:
            if let g = value.numbers, g.count >= 2 {
                layout[i].hGuideSlot = Int32(g[0]); layout[i].hGuideOffset = g[1]
                layout[i].presenceMask |= CompactLayoutSlot.bitHGuide
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitHGuide
            }
            mask.insert(.layout)
        case .vGuide:
            if let g = value.numbers, g.count >= 2 {
                layout[i].vGuideSlot = Int32(g[0]); layout[i].vGuideOffset = g[1]
                layout[i].presenceMask |= CompactLayoutSlot.bitVGuide
            } else {
                layout[i].presenceMask &= ~CompactLayoutSlot.bitVGuide
            }
            mask.insert(.layout)
        case .area:
            layout[i].presenceMask |= CompactLayoutSlot.bitArea
            mask.insert(.layout)
        case .itemsLayout:
            layout[i].presenceMask |= CompactLayoutSlot.bitItemsLayout
            mask.insert(.layout)
        case .isGeometryReader:
            layout[i].isGeometryReader = value.bool ?? false
            layout[i].presenceMask |= CompactLayoutSlot.bitGeometryReader
            mask.insert(.layout)

        case .opacity:
            visual[i].opacity = value.number ?? 1
            visual[i].presenceMask |= CompactVisualSlot.bitOpacity
            mask.insert(.visual)
        case .blur:
            visual[i].blur = value.number ?? 0
            visual[i].presenceMask |= CompactVisualSlot.bitBlur
            mask.insert(.visual)
        case .blendMode:
            visual[i].blendMode = value.enumeration ?? 0
            visual[i].presenceMask |= CompactVisualSlot.bitBlendMode
            mask.insert(.visual)
        case .isVisible:
            visual[i].isVisible = value.bool ?? true
            visual[i].presenceMask |= CompactVisualSlot.bitIsVisible
            mask.insert(.visual)
        case .isEnabled:
            visual[i].isEnabled = value.bool ?? true
            visual[i].presenceMask |= CompactVisualSlot.bitIsEnabled
            mask.insert(.visual)
        case .ignoresInput:
            visual[i].ignoresInput = value.bool ?? false
            visual[i].presenceMask |= CompactVisualSlot.bitIgnoresInput
            mask.insert(.visual)
        case .clipsContent:
            visual[i].clipsContent = value.bool ?? false
            visual[i].presenceMask |= CompactVisualSlot.bitClipsContent
            mask.insert(.visual)
        case .allowDrop:
            visual[i].allowDrop = value.bool ?? false
            visual[i].presenceMask |= CompactVisualSlot.bitAllowDrop
            mask.insert(.visual)
        case .pointerStyle:
            visual[i].pointerStyle = value.enumeration ?? -1
            visual[i].presenceMask |= CompactVisualSlot.bitPointerStyle
            mask.insert(.visual)
        case .background:
            visual[i].background = value
            visual[i].presenceMask |= CompactVisualSlot.bitBackground
            mask.insert(.visual)
        case .foregroundStyle:
            visual[i].foregroundStyle = value
            visual[i].presenceMask |= CompactVisualSlot.bitForegroundStyle
            mask.insert(.visual)
        case .fill:
            visual[i].fill = value
            visual[i].presenceMask |= CompactVisualSlot.bitFill
            mask.insert(.visual)
        case .stroke:
            visual[i].stroke = value
            visual[i].presenceMask |= CompactVisualSlot.bitStroke
            mask.insert(.visual)
        case .strokeWidth:
            visual[i].strokeWidth = value.number ?? .nan
            visual[i].presenceMask |= CompactVisualSlot.bitStrokeWidth
            mask.insert(.visual)
        case .cornerRadius:
            visual[i].cornerRadius = value
            visual[i].presenceMask |= CompactVisualSlot.bitCornerRadius
            mask.insert(.visual)
        case .shape:
            visual[i].shape = value
            visual[i].presenceMask |= CompactVisualSlot.bitShape
            mask.insert(.visual)

        case .translationX:
            transform[i].translationX = value.number ?? 0
            transform[i].presenceMask |= CompactTransformSlot.bitTranslationX
            mask.insert(.transform)
        case .translationY:
            transform[i].translationY = value.number ?? 0
            transform[i].presenceMask |= CompactTransformSlot.bitTranslationY
            mask.insert(.transform)
        case .rotation:
            transform[i].rotation = value.number ?? 0
            transform[i].presenceMask |= CompactTransformSlot.bitRotation
            mask.insert(.transform)
        case .rotationX:
            transform[i].rotationX = value.number ?? 0
            transform[i].presenceMask |= CompactTransformSlot.bitRotationX
            mask.insert(.transform)
        case .rotationY:
            transform[i].rotationY = value.number ?? 0
            transform[i].presenceMask |= CompactTransformSlot.bitRotationY
            mask.insert(.transform)
        case .scale:
            transform[i].scale = value.number ?? 1
            transform[i].presenceMask |= CompactTransformSlot.bitScale
            mask.insert(.transform)
        case .scaleX:
            transform[i].scaleX = value.number ?? 1
            transform[i].presenceMask |= CompactTransformSlot.bitScaleX
            mask.insert(.transform)
        case .scaleY:
            transform[i].scaleY = value.number ?? 1
            transform[i].presenceMask |= CompactTransformSlot.bitScaleY
            mask.insert(.transform)
        case .pivotX:
            transform[i].pivotX = value.number ?? 0.5
            transform[i].presenceMask |= CompactTransformSlot.bitPivotX
            mask.insert(.transform)
        case .pivotY:
            transform[i].pivotY = value.number ?? 0.5
            transform[i].presenceMask |= CompactTransformSlot.bitPivotY
            mask.insert(.transform)

        case .text:
            text[i].text = value.string
            text[i].presenceMask |= CompactTextSlot.bitText
            mask.insert(.text)
        case .fontSize:
            text[i].fontSize = value.number ?? .nan
            text[i].presenceMask |= CompactTextSlot.bitFontSize
            mask.insert(.text)
        case .fontWeight:
            text[i].fontWeight = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitFontWeight
            mask.insert(.text)
        case .fontDesign:
            text[i].fontDesign = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitFontDesign
            mask.insert(.text)
        case .fontAttributes:
            text[i].fontAttributes = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitFontAttributes
            mask.insert(.text)
        case .fontFamily:
            text[i].fontFamily = value.name ?? value.string
            text[i].presenceMask |= CompactTextSlot.bitFontFamily
            mask.insert(.text)
        case .lineLimit:
            text[i].lineLimit = Int32(value.number ?? 0)
            text[i].presenceMask |= CompactTextSlot.bitLineLimit
            mask.insert(.text)
        case .multilineTextAlignment:
            text[i].multilineTextAlignment = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitTextAlignment
            mask.insert(.text)
        case .verticalTextAlignment:
            text[i].verticalTextAlignment = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitVTextAlignment
            mask.insert(.text)
        case .lineBreak:
            text[i].lineBreak = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitLineBreak
            mask.insert(.text)
        case .lineSpacing:
            text[i].lineSpacing = value.number ?? .nan
            text[i].presenceMask |= CompactTextSlot.bitLineSpacing
            mask.insert(.text)
        case .lineHeight:
            text[i].lineHeight = value.number ?? .nan
            text[i].presenceMask |= CompactTextSlot.bitLineHeight
            mask.insert(.text)
        case .characterSpacing:
            text[i].characterSpacing = value.number ?? .nan
            text[i].presenceMask |= CompactTextSlot.bitCharSpacing
            mask.insert(.text)
        case .selectable:
            text[i].selectable = value.bool ?? false
            text[i].presenceMask |= CompactTextSlot.bitSelectable
            mask.insert(.text)
        case .reportsLayout:
            text[i].reportsLayout = value.bool ?? false
            text[i].presenceMask |= CompactTextSlot.bitReportsLayout
            mask.insert(.text)
        case .textCase:
            text[i].textCase = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitTextCase
            mask.insert(.text)
        case .textDecorations:
            text[i].textDecorations = value.enumeration ?? 0
            text[i].presenceMask |= CompactTextSlot.bitTextDecorations
            mask.insert(.text)
        case .minimumScaleFactor:
            text[i].minimumScaleFactor = value.number ?? .nan
            text[i].presenceMask |= CompactTextSlot.bitMinScaleFactor
            mask.insert(.text)
        }
        return mask
    }

    /// Clears one property from the slot's compact SoA fields using direct 1-byte jump-table dispatch.
    @inline(__always)
    private func clearCompactProp(index i: Int, key: Prop) -> SlotDirtyMask {
        var mask = Self.baseDirtyMask(for: key.compactFlags).union(.cleared)
        let tag = key.compactTag
        recordDeltaBit(index: i, tag: tag)
        switch tag {
        case .extra: mask.insert(.extra)
        case .width: layout[i].width = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitWidth; mask.insert(.layout)
        case .height: layout[i].height = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitHeight; mask.insert(.layout)
        case .minWidth: layout[i].minWidth = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMinWidth; mask.insert(.layout)
        case .maxWidth: layout[i].maxWidth = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMaxWidth; mask.insert(.layout)
        case .minHeight: layout[i].minHeight = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMinHeight; mask.insert(.layout)
        case .maxHeight: layout[i].maxHeight = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitMaxHeight; mask.insert(.layout)
        case .spacing: layout[i].spacing = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitSpacing; mask.insert(.layout)
        case .flex: layout[i].flex = .nan; layout[i].presenceMask &= ~CompactLayoutSlot.bitFlex; mask.insert(.layout)
        case .layoutPriority: layout[i].priority = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitPriority; mask.insert(.layout)
        case .padding: layout[i].paddingLeft = 0; layout[i].paddingTop = 0; layout[i].paddingRight = 0; layout[i].paddingBottom = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitPadding; mask.insert(.layout)
        case .contentPadding: layout[i].contentPaddingLeft = 0; layout[i].contentPaddingTop = 0; layout[i].contentPaddingRight = 0; layout[i].contentPaddingBottom = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitContentPadding; mask.insert(.layout)
        case .hAlign: layout[i].presenceMask &= ~CompactLayoutSlot.bitHAlign; mask.insert(.layout)
        case .vAlign: layout[i].presenceMask &= ~CompactLayoutSlot.bitVAlign; mask.insert(.layout)
        case .hAlignDefault: layout[i].presenceMask &= ~CompactLayoutSlot.bitHAlignDefault; mask.insert(.layout)
        case .vAlignDefault: layout[i].presenceMask &= ~CompactLayoutSlot.bitVAlignDefault; mask.insert(.layout)
        case .gridRow: layout[i].gridRow = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitGridRow; mask.insert(.layout)
        case .gridColumn: layout[i].gridColumn = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitGridColumn; mask.insert(.layout)
        case .gridRowSpan: layout[i].gridRowSpan = 1; layout[i].presenceMask &= ~CompactLayoutSlot.bitGridRowSpan; mask.insert(.layout)
        case .gridColumnSpan: layout[i].gridColumnSpan = 1; layout[i].presenceMask &= ~CompactLayoutSlot.bitGridColumnSpan; mask.insert(.layout)
        case .zIndex: layout[i].zIndex = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitZIndex; mask.insert(.layout)
        case .layoutDirection: layout[i].layoutDirection = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitDirection; mask.insert(.layout)
        case .orientation: layout[i].orientation = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitOrientation; mask.insert(.layout)
        case .isFrameContent: layout[i].isFrameContent = false; layout[i].presenceMask &= ~CompactLayoutSlot.bitFrameContent; mask.insert(.layout)
        case .isLayoutDecoration: layout[i].isLayoutDecoration = false; layout[i].presenceMask &= ~CompactLayoutSlot.bitLayoutDecoration; mask.insert(.layout)
        case .aspectFit: layout[i].aspectFit = false; layout[i].presenceMask &= ~CompactLayoutSlot.bitAspectFit; mask.insert(.layout)
        case .isResizable: layout[i].imageResizable = false; layout[i].presenceMask &= ~CompactLayoutSlot.bitImageResizable; mask.insert(.layout)
        case .imageAspect: layout[i].imageAspect = 0; layout[i].presenceMask &= ~CompactLayoutSlot.bitImageAspect; mask.insert(.layout)
        case .hGuide: layout[i].presenceMask &= ~CompactLayoutSlot.bitHGuide; mask.insert(.layout)
        case .vGuide: layout[i].presenceMask &= ~CompactLayoutSlot.bitVGuide; mask.insert(.layout)
        case .area: layout[i].presenceMask &= ~CompactLayoutSlot.bitArea; mask.insert(.layout)
        case .itemsLayout: layout[i].presenceMask &= ~CompactLayoutSlot.bitItemsLayout; mask.insert(.layout)
        case .isGeometryReader: layout[i].isGeometryReader = false; layout[i].presenceMask &= ~CompactLayoutSlot.bitGeometryReader; mask.insert(.layout)

        case .opacity: visual[i].opacity = 1; visual[i].presenceMask &= ~CompactVisualSlot.bitOpacity; mask.insert(.visual)
        case .blur: visual[i].blur = 0; visual[i].presenceMask &= ~CompactVisualSlot.bitBlur; mask.insert(.visual)
        case .blendMode: visual[i].blendMode = 0; visual[i].presenceMask &= ~CompactVisualSlot.bitBlendMode; mask.insert(.visual)
        case .isVisible: visual[i].isVisible = true; visual[i].presenceMask &= ~CompactVisualSlot.bitIsVisible; mask.insert(.visual)
        case .isEnabled: visual[i].isEnabled = true; visual[i].presenceMask &= ~CompactVisualSlot.bitIsEnabled; mask.insert(.visual)
        case .ignoresInput: visual[i].ignoresInput = false; visual[i].presenceMask &= ~CompactVisualSlot.bitIgnoresInput; mask.insert(.visual)
        case .clipsContent: visual[i].clipsContent = false; visual[i].presenceMask &= ~CompactVisualSlot.bitClipsContent; mask.insert(.visual)
        case .allowDrop: visual[i].allowDrop = false; visual[i].presenceMask &= ~CompactVisualSlot.bitAllowDrop; mask.insert(.visual)
        case .pointerStyle: visual[i].pointerStyle = -1; visual[i].presenceMask &= ~CompactVisualSlot.bitPointerStyle; mask.insert(.visual)
        case .background: visual[i].background = nil; visual[i].presenceMask &= ~CompactVisualSlot.bitBackground; mask.insert(.visual)
        case .foregroundStyle: visual[i].foregroundStyle = nil; visual[i].presenceMask &= ~CompactVisualSlot.bitForegroundStyle; mask.insert(.visual)
        case .fill: visual[i].fill = nil; visual[i].presenceMask &= ~CompactVisualSlot.bitFill; mask.insert(.visual)
        case .stroke: visual[i].stroke = nil; visual[i].presenceMask &= ~CompactVisualSlot.bitStroke; mask.insert(.visual)
        case .strokeWidth: visual[i].strokeWidth = .nan; visual[i].presenceMask &= ~CompactVisualSlot.bitStrokeWidth; mask.insert(.visual)
        case .cornerRadius: visual[i].cornerRadius = nil; visual[i].presenceMask &= ~CompactVisualSlot.bitCornerRadius; mask.insert(.visual)
        case .shape: visual[i].shape = nil; visual[i].presenceMask &= ~CompactVisualSlot.bitShape; mask.insert(.visual)

        case .translationX: transform[i].translationX = 0; transform[i].presenceMask &= ~CompactTransformSlot.bitTranslationX; mask.insert(.transform)
        case .translationY: transform[i].translationY = 0; transform[i].presenceMask &= ~CompactTransformSlot.bitTranslationY; mask.insert(.transform)
        case .rotation: transform[i].rotation = 0; transform[i].presenceMask &= ~CompactTransformSlot.bitRotation; mask.insert(.transform)
        case .rotationX: transform[i].rotationX = 0; transform[i].presenceMask &= ~CompactTransformSlot.bitRotationX; mask.insert(.transform)
        case .rotationY: transform[i].rotationY = 0; transform[i].presenceMask &= ~CompactTransformSlot.bitRotationY; mask.insert(.transform)
        case .scale: transform[i].scale = 1; transform[i].presenceMask &= ~CompactTransformSlot.bitScale; mask.insert(.transform)
        case .scaleX: transform[i].scaleX = 1; transform[i].presenceMask &= ~CompactTransformSlot.bitScaleX; mask.insert(.transform)
        case .scaleY: transform[i].scaleY = 1; transform[i].presenceMask &= ~CompactTransformSlot.bitScaleY; mask.insert(.transform)
        case .pivotX: transform[i].pivotX = 0.5; transform[i].presenceMask &= ~CompactTransformSlot.bitPivotX; mask.insert(.transform)
        case .pivotY: transform[i].pivotY = 0.5; transform[i].presenceMask &= ~CompactTransformSlot.bitPivotY; mask.insert(.transform)

        case .text: text[i].text = nil; text[i].presenceMask &= ~CompactTextSlot.bitText; mask.insert(.text)
        case .fontSize: text[i].fontSize = .nan; text[i].presenceMask &= ~CompactTextSlot.bitFontSize; mask.insert(.text)
        case .fontWeight: text[i].fontWeight = 0; text[i].presenceMask &= ~CompactTextSlot.bitFontWeight; mask.insert(.text)
        case .fontDesign: text[i].fontDesign = 0; text[i].presenceMask &= ~CompactTextSlot.bitFontDesign; mask.insert(.text)
        case .fontAttributes: text[i].fontAttributes = 0; text[i].presenceMask &= ~CompactTextSlot.bitFontAttributes; mask.insert(.text)
        case .fontFamily: text[i].fontFamily = nil; text[i].presenceMask &= ~CompactTextSlot.bitFontFamily; mask.insert(.text)
        case .lineLimit: text[i].lineLimit = 0; text[i].presenceMask &= ~CompactTextSlot.bitLineLimit; mask.insert(.text)
        case .multilineTextAlignment: text[i].multilineTextAlignment = 0; text[i].presenceMask &= ~CompactTextSlot.bitTextAlignment; mask.insert(.text)
        case .verticalTextAlignment: text[i].verticalTextAlignment = 0; text[i].presenceMask &= ~CompactTextSlot.bitVTextAlignment; mask.insert(.text)
        case .lineBreak: text[i].lineBreak = 0; text[i].presenceMask &= ~CompactTextSlot.bitLineBreak; mask.insert(.text)
        case .lineSpacing: text[i].lineSpacing = .nan; text[i].presenceMask &= ~CompactTextSlot.bitLineSpacing; mask.insert(.text)
        case .lineHeight: text[i].lineHeight = .nan; text[i].presenceMask &= ~CompactTextSlot.bitLineHeight; mask.insert(.text)
        case .characterSpacing: text[i].characterSpacing = .nan; text[i].presenceMask &= ~CompactTextSlot.bitCharSpacing; mask.insert(.text)
        case .selectable: text[i].selectable = false; text[i].presenceMask &= ~CompactTextSlot.bitSelectable; mask.insert(.text)
        case .reportsLayout: text[i].reportsLayout = false; text[i].presenceMask &= ~CompactTextSlot.bitReportsLayout; mask.insert(.text)
        case .textCase: text[i].textCase = 0; text[i].presenceMask &= ~CompactTextSlot.bitTextCase; mask.insert(.text)
        case .textDecorations: text[i].textDecorations = 0; text[i].presenceMask &= ~CompactTextSlot.bitTextDecorations; mask.insert(.text)
        case .minimumScaleFactor: text[i].minimumScaleFactor = .nan; text[i].presenceMask &= ~CompactTextSlot.bitMinScaleFactor; mask.insert(.text)
        }
        return mask
    }

    /// Commits a brand-new or fully described slot into the arena in a single pass.
    public func commitInitial(
        slot: SlotId,
        allProps: InlinePropMap,
        events: [Event: Int32],
        eventsChanged: Bool,
        animation: HostLayoutMotion?,
        layoutTransition: HostLayoutMotion?,
        lazyRows: HostLazySource?,
        lazyIdentity: String?,
        lazyRequestGeneration: Int?,
        isForEachIdentity: Bool,
        lazyContentChanged: Bool,
        customLayoutChanged: Bool,
        replaced: Bool,
        childSlots: [SlotId],
        arrangedChildren: Bool
    ) {
        let i = Int(slot)
        var mask: SlotDirtyMask = replaced ? [.created, .replaced] : [.created]
        layout[i] = CompactLayoutSlot()
        visual[i] = CompactVisualSlot()
        transform[i] = CompactTransformSlot()
        text[i] = CompactTextSlot()
        props[i] = allProps
        for (k, v) in allProps {
            mask.formUnion(applyCompactProp(index: i, key: k, value: v))
        }
        if eventsChanged {
            self.events[i] = events
            mask.insert(.events)
        }
        if let animation {
            self.animation[i] = animation
            mask.insert(.animation)
        }
        if let layoutTransition {
            self.layoutTransition[i] = layoutTransition
            mask.insert(.layoutTransition)
        }
        if let lazyRows {
            self.lazyRows[i] = lazyRows
            mask.insert(.lazy)
        }
        if let lazyIdentity {
            self.lazyIdentity[i] = lazyIdentity
            mask.insert(.lazy)
        }
        if let lazyRequestGeneration {
            self.lazyRequestGeneration[i] = lazyRequestGeneration
            mask.insert(.lazy)
        }
        if lazyContentChanged { mask.insert(.lazy) }
        if customLayoutChanged { mask.insert(.customLayout) }
        for child in childSlots { headers[Int(child)].parent = slot }
        children[i] = childSlots
        if arrangedChildren || !childSlots.isEmpty { mask.insert(.children) }

        touchSlot(slot, mask: mask)
        headers[i].isForEachIdentity = isForEachIdentity
        headers[i].lazyContentChanged = headers[i].lazyContentChanged || lazyContentChanged
        headers[i].customLayoutChanged = headers[i].customLayoutChanged || customLayoutChanged
        headers[i].replaced = headers[i].replaced || replaced
        headers[i].fresh = true
        if eventsChanged { deltaEventsUpdated[i] = true }
        if animation != nil { deltaAnimationUpdated[i] = true }
        if layoutTransition != nil { deltaLayoutTransitionUpdated[i] = true }
        if lazyRows != nil { deltaLazyRowsUpdated[i] = true }
        if lazyIdentity != nil { deltaLazyIdentityUpdated[i] = true }
        if lazyRequestGeneration != nil { deltaLazyRequestGenUpdated[i] = true }
        if arrangedChildren || !childSlots.isEmpty { deltaChildrenArranged[i] = true }
    }

    /// Commits an incremental delta onto an existing slot in-place; coalesces cleanly across settle passes.
    public func commitUpdate(
        slot: SlotId,
        allProps: InlinePropMap,
        changedProps: [Prop],
        clearedProps: [Prop],
        transitions: [Prop: HostTransition],
        events: [Event: Int32]?,
        animation: HostLayoutMotion?,
        layoutTransition: HostLayoutMotion?,
        lazyRows: HostLazySource?,
        lazyIdentity: String?,
        lazyIdentityChanged: Bool,
        lazyRequestGeneration: Int?,
        lazyRequestGenChanged: Bool,
        isForEachIdentity: Bool,
        lazyContentChanged: Bool,
        customLayoutChanged: Bool,
        childSlots: [SlotId],
        childrenArranged: Bool
    ) {
        let i = Int(slot)
        slotRevision[i] &+= 1
        var mask: SlotDirtyMask = []

        // Capture pre-update values ONLY for animated transition keys (zero cost on 99.9% static updates).
        var capturedPrevTransitions: InlinePropMap = [:]
        if !transitions.isEmpty {
            let oldProps = props[i]
            for key in transitions.keys {
                if let oldVal = oldProps[key] {
                    capturedPrevTransitions[key] = oldVal
                }
            }
        }

        let alreadyTouched = headers[i].dirtyEpoch == currentDirtyEpoch
        if !alreadyTouched {
            // Reset per-frame delta bits BEFORE `applyCompactProp`/`clearCompactProp` record them!
            deltaLayoutBits[i] = 0
            deltaVisualBits[i] = 0
            deltaTransformBits[i] = 0
            deltaTextBits[i] = 0
        }

        if !changedProps.isEmpty || !clearedProps.isEmpty {
            props[i] = allProps
            for k in clearedProps {
                mask.formUnion(clearCompactProp(index: i, key: k))
            }
            for k in changedProps {
                if let v = allProps[k] {
                    mask.formUnion(applyCompactProp(index: i, key: k, value: v))
                }
            }
        }
        if !transitions.isEmpty { mask.insert(.transitions) }
        if let events {
            self.events[i] = events
            mask.insert(.events)
        }
        if let animation {
            self.animation[i] = animation
            mask.insert(.animation)
        }
        if let layoutTransition {
            self.layoutTransition[i] = layoutTransition
            mask.insert(.layoutTransition)
        }
        if let lazyRows {
            self.lazyRows[i] = lazyRows
            mask.insert(.lazy)
        }
        if lazyIdentityChanged {
            self.lazyIdentity[i] = lazyIdentity
            mask.insert(.lazy)
        }
        if lazyRequestGenChanged {
            self.lazyRequestGeneration[i] = lazyRequestGeneration
            mask.insert(.lazy)
        }
        if lazyContentChanged { mask.insert(.lazy) }
        if customLayoutChanged { mask.insert(.customLayout) }

        let childrenOrderChanged = childrenArranged || children[i] != childSlots
        if childrenOrderChanged {
            for child in childSlots { headers[Int(child)].parent = slot }
            children[i] = childSlots
            mask.insert(.children)
        }

        guard !mask.isEmpty else { return }

        let savedLayoutBits = deltaLayoutBits[i]
        let savedVisualBits = deltaVisualBits[i]
        let savedTransformBits = deltaTransformBits[i]
        let savedTextBits = deltaTextBits[i]
        touchSlot(slot, mask: mask)
        deltaLayoutBits[i] = savedLayoutBits
        deltaVisualBits[i] = savedVisualBits
        deltaTransformBits[i] = savedTransformBits
        deltaTextBits[i] = savedTextBits
        headers[i].isForEachIdentity = isForEachIdentity
        headers[i].lazyContentChanged = headers[i].lazyContentChanged || lazyContentChanged
        headers[i].customLayoutChanged = headers[i].customLayoutChanged || customLayoutChanged

        if !alreadyTouched {
            deltaChangedProps[i] = changedProps
            deltaClearedProps[i] = clearedProps
            deltaTransitions[i] = transitions
            if !capturedPrevTransitions.isEmpty {
                deltaPrevTransitionValues[i] = capturedPrevTransitions
            }
        } else {
            // Settle-pass coalescing: union changed/cleared props without losing earlier pass updates.
            if !clearedProps.isEmpty {
                for k in clearedProps {
                    if let idx = deltaChangedProps[i].firstIndex(of: k) {
                        deltaChangedProps[i].remove(at: idx)
                    }
                    if !headers[i].fresh && !deltaClearedProps[i].contains(k) {
                        deltaClearedProps[i].append(k)
                    }
                    deltaTransitions[i].removeValue(forKey: k)
                }
            }
            if !changedProps.isEmpty {
                for k in changedProps {
                    if let idx = deltaClearedProps[i].firstIndex(of: k) {
                        deltaClearedProps[i].remove(at: idx)
                    }
                    if !deltaChangedProps[i].contains(k) {
                        deltaChangedProps[i].append(k)
                    }
                }
            }
            for (k, v) in transitions {
                deltaTransitions[i][k] = v
                if deltaPrevTransitionValues[i][k] == nil, let prevVal = capturedPrevTransitions[k] {
                    deltaPrevTransitionValues[i][k] = prevVal
                }
            }
        }
        if events != nil { deltaEventsUpdated[i] = true }
        if animation != nil { deltaAnimationUpdated[i] = true }
        if layoutTransition != nil { deltaLayoutTransitionUpdated[i] = true }
        if lazyRows != nil { deltaLazyRowsUpdated[i] = true }
        if lazyIdentityChanged { deltaLazyIdentityUpdated[i] = true }
        if lazyRequestGenChanged { deltaLazyRequestGenUpdated[i] = true }
        if childrenArranged { deltaChildrenArranged[i] = true }
    }

    /// O(1) direct SoA number lookup by embedded `CompactPropTag` (zero `InlinePropMap` scan for hot keys).
    @inline(__always)
    public func numberValue(at i: Int, property: Prop) -> Double? {
        switch property.compactTag {
        case .spacing:
            return layout[i].has(CompactLayoutSlot.bitSpacing) ? layout[i].spacing : nil
        case .layoutPriority:
            return layout[i].has(CompactLayoutSlot.bitPriority) ? layout[i].priority : nil
        case .zIndex:
            return layout[i].has(CompactLayoutSlot.bitZIndex) ? layout[i].zIndex : nil
        case .width:
            return layout[i].has(CompactLayoutSlot.bitWidth) ? layout[i].width : props[i][property]?.number
        case .height:
            return layout[i].has(CompactLayoutSlot.bitHeight) ? layout[i].height : props[i][property]?.number
        case .minWidth:
            return layout[i].has(CompactLayoutSlot.bitMinWidth) ? layout[i].minWidth : props[i][property]?.number
        case .maxWidth:
            return layout[i].has(CompactLayoutSlot.bitMaxWidth) ? layout[i].maxWidth : props[i][property]?.number
        case .minHeight:
            return layout[i].has(CompactLayoutSlot.bitMinHeight) ? layout[i].minHeight : props[i][property]?.number
        case .maxHeight:
            return layout[i].has(CompactLayoutSlot.bitMaxHeight) ? layout[i].maxHeight : props[i][property]?.number
        case .flex:
            return layout[i].has(CompactLayoutSlot.bitFlex) ? layout[i].flex : props[i][property]?.number
        case .opacity:
            return visual[i].has(CompactVisualSlot.bitOpacity) ? visual[i].opacity : nil
        case .blur:
            return visual[i].has(CompactVisualSlot.bitBlur) ? visual[i].blur : nil
        case .strokeWidth:
            return visual[i].has(CompactVisualSlot.bitStrokeWidth) ? visual[i].strokeWidth : nil
        case .translationX:
            return transform[i].has(CompactTransformSlot.bitTranslationX) ? transform[i].translationX : nil
        case .translationY:
            return transform[i].has(CompactTransformSlot.bitTranslationY) ? transform[i].translationY : nil
        case .rotation:
            return transform[i].has(CompactTransformSlot.bitRotation) ? transform[i].rotation : nil
        case .rotationX:
            return transform[i].has(CompactTransformSlot.bitRotationX) ? transform[i].rotationX : nil
        case .rotationY:
            return transform[i].has(CompactTransformSlot.bitRotationY) ? transform[i].rotationY : nil
        case .scale:
            return transform[i].has(CompactTransformSlot.bitScale) ? transform[i].scale : nil
        case .scaleX:
            return transform[i].has(CompactTransformSlot.bitScaleX) ? transform[i].scaleX : nil
        case .scaleY:
            return transform[i].has(CompactTransformSlot.bitScaleY) ? transform[i].scaleY : nil
        case .pivotX:
            return transform[i].has(CompactTransformSlot.bitPivotX) ? transform[i].pivotX : nil
        case .pivotY:
            return transform[i].has(CompactTransformSlot.bitPivotY) ? transform[i].pivotY : nil
        case .fontSize:
            return text[i].has(CompactTextSlot.bitFontSize) ? text[i].fontSize : nil
        case .lineSpacing:
            return text[i].has(CompactTextSlot.bitLineSpacing) ? text[i].lineSpacing : nil
        case .lineHeight:
            return text[i].has(CompactTextSlot.bitLineHeight) ? text[i].lineHeight : nil
        case .characterSpacing:
            return text[i].has(CompactTextSlot.bitCharSpacing) ? text[i].characterSpacing : nil
        case .minimumScaleFactor:
            return text[i].has(CompactTextSlot.bitMinScaleFactor) ? text[i].minimumScaleFactor : nil
        default:
            return props[i][property]?.number
        }
    }

    /// O(1) direct SoA Bool lookup by embedded `CompactPropTag` (zero `InlinePropMap` scan for hot keys).
    @inline(__always)
    public func boolValue(at i: Int, property: Prop) -> Bool? {
        switch property.compactTag {
        case .isFrameContent:
            return layout[i].has(CompactLayoutSlot.bitFrameContent) ? layout[i].isFrameContent : nil
        case .isLayoutDecoration:
            return layout[i].has(CompactLayoutSlot.bitLayoutDecoration) ? layout[i].isLayoutDecoration : nil
        case .aspectFit:
            return layout[i].has(CompactLayoutSlot.bitAspectFit) ? layout[i].aspectFit : nil
        case .isResizable:
            return layout[i].has(CompactLayoutSlot.bitImageResizable) ? layout[i].imageResizable : nil
        case .isGeometryReader:
            return layout[i].has(CompactLayoutSlot.bitGeometryReader) ? layout[i].isGeometryReader : nil
        case .isVisible:
            return visual[i].has(CompactVisualSlot.bitIsVisible) ? visual[i].isVisible : nil
        case .isEnabled:
            return visual[i].has(CompactVisualSlot.bitIsEnabled) ? visual[i].isEnabled : nil
        case .ignoresInput:
            return visual[i].has(CompactVisualSlot.bitIgnoresInput) ? visual[i].ignoresInput : nil
        case .clipsContent:
            return visual[i].has(CompactVisualSlot.bitClipsContent) ? visual[i].clipsContent : nil
        case .allowDrop:
            return visual[i].has(CompactVisualSlot.bitAllowDrop) ? visual[i].allowDrop : nil
        case .selectable:
            return text[i].has(CompactTextSlot.bitSelectable) ? text[i].selectable : nil
        case .reportsLayout:
            return text[i].has(CompactTextSlot.bitReportsLayout) ? text[i].reportsLayout : nil
        default:
            return props[i][property]?.bool
        }
    }

    /// Updates a single property directly on a live slot (e.g., canvas drawable or shape path during revisit).
    public func updateSingleProp(slot: SlotId, key: Prop, value: HostValue) {
        let i = Int(slot)
        slotRevision[i] &+= 1
        props[i][key] = value
        let mask = applyCompactProp(index: i, key: key, value: value)
        let alreadyTouched = headers[i].dirtyEpoch == currentDirtyEpoch
        touchSlot(slot, mask: mask)
        if !alreadyTouched {
            deltaChangedProps[i] = [key]
        } else {
            if let idx = deltaClearedProps[i].firstIndex(of: key) {
                deltaClearedProps[i].remove(at: idx)
            }
            if !deltaChangedProps[i].contains(key) {
                deltaChangedProps[i].append(key)
            }
        }
    }

    /// Returns `true` if `slot` is a pure visual leaf that can be measured and emitted into an
    /// enclosing GPU DisplayList directly from `SlotArena` without allocating `MountedElement`,
    /// `WinUIElement`, or `WinUIView` objects.
    @inline(__always)
    public func isFlatLeaf(_ slot: SlotId) -> Bool {
        guard slot != .none else { return false }
        let i = Int(slot)
        guard i < headers.count else { return false }
        let hdr = headers[i]
        guard hdr.alive else { return false }
        guard case .auto = hdr.id else { return false }
        switch hdr.type {
        case .text, .rectangle, .ellipse, .divider:
            break
        default:
            return false
        }
        guard children[i].isEmpty,
              events[i].isEmpty,
              animation[i] == nil,
              layoutTransition[i] == nil,
              deltaTransitions[i].isEmpty else {
            return false
        }
        let vs = visual[i]
        guard !vs.has(CompactVisualSlot.bitAllowDrop),
              !vs.has(CompactVisualSlot.bitPointerStyle),
              !vs.has(CompactVisualSlot.bitBlur),
              !vs.has(CompactVisualSlot.bitBlendMode),
              !vs.has(CompactVisualSlot.bitIsVisible) || vs.isVisible else {
            return false
        }
        guard transform[i].presenceMask == 0 else { return false }
        let ts = text[i]
        guard !ts.selectable, !ts.reportsLayout else { return false }
        if hdr.type == .text, !ts.has(CompactTextSlot.bitText) { return false }
        let ls = layout[i]
        guard !ls.has(CompactLayoutSlot.bitGeometryReader),
              !ls.has(CompactLayoutSlot.bitArea) else {
            return false
        }
        // Reject any extra/rare property (localization keys, accessibility, transitions,
        // matchedGeometry, safe-area modifiers, custom renderers, transforms, etc.).
        if !props[i].isEmpty {
            for key in props[i].keys {
                if key.compactTag == .extra { return false }
            }
        }
        return true
    }

    // MARK: - On-Demand Test / Inspection Projection

    /// Projects a legacy `HostPatch` tree on demand for Core/Host unit tests and inspection helpers.
    /// Never called by the live host runtime pipeline (`Pump`, `MountedTree`, `WinUI`, `GTK`, `Android`, `Web`).
    public func projectPatch(slot: SlotId, complete: Bool) -> HostPatch {
        let i = Int(slot)
        let header = headers[i]
        let touched = header.dirtyEpoch == currentDirtyEpoch
        var patch = HostPatch(id: header.id, type: header.type)
        patch.isForEachIdentity = header.isForEachIdentity

        let emitFull = complete || (touched && header.fresh)
        if touched {
            patch.replace = header.replaced
            patch.fresh = header.fresh
            patch.lazyContentChanged = header.lazyContentChanged
            patch.customLayoutChanged = header.customLayoutChanged
        }

        if emitFull {
            patch.properties = props[i].asDictionary()
            if !events[i].isEmpty || (touched && deltaEventsUpdated[i]) {
                patch.events = .replace(events[i])
            }
            if let anim = animation[i] { patch.animation = anim }
            if touched && deltaLayoutTransitionUpdated[i] { patch.layoutTransition = layoutTransition[i] }
            if let rows = lazyRows[i] { patch.lazyRows = rows }
            if let ident = lazyIdentity[i] { patch.lazyIdentity = ident }
            if let gen = lazyRequestGeneration[i] { patch.lazyRequestGeneration = gen }
            let childSlots = children[i]
            if !childSlots.isEmpty || (touched && deltaChildrenArranged[i]) {
                patch.children = .arranged(childSlots.map { projectPatch(slot: $0, complete: true) })
            }
            return patch
        }

        if touched {
            if !deltaChangedProps[i].isEmpty {
                var diff: [Prop: HostValue] = Dictionary(minimumCapacity: deltaChangedProps[i].count)
                let all = props[i]
                for k in deltaChangedProps[i] {
                    if let v = all[k] { diff[k] = v }
                }
                patch.properties = diff
            }
            patch.clearedProperties = deltaClearedProps[i]
            patch.transitions = deltaTransitions[i]
            if deltaEventsUpdated[i] { patch.events = .replace(events[i]) }
            if deltaAnimationUpdated[i] { patch.animation = animation[i] }
            if deltaLayoutTransitionUpdated[i] { patch.layoutTransition = layoutTransition[i] }
            if deltaLazyRowsUpdated[i] { patch.lazyRows = lazyRows[i] }
            if deltaLazyIdentityUpdated[i] { patch.lazyIdentity = lazyIdentity[i] }
            if deltaLazyRequestGenUpdated[i] { patch.lazyRequestGeneration = lazyRequestGeneration[i] }
        }

        let childSlots = children[i]
        if touched && deltaChildrenArranged[i] {
            patch.children = .arranged(childSlots.map { projectPatch(slot: $0, complete: false) })
        } else if !childSlots.isEmpty {
            var changedChildren: [HostPatch] = []
            for childSlot in childSlots {
                if subtreeHasDirtySlot(childSlot) {
                    let cp = projectPatch(slot: childSlot, complete: false)
                    if !cp.isEmpty { changedChildren.append(cp) }
                }
            }
            if !changedChildren.isEmpty {
                patch.children = .changed(changedChildren)
            }
        }
        return patch
    }

    private func subtreeHasDirtySlot(_ slot: SlotId) -> Bool {
        let i = Int(slot)
        if headers[i].dirtyEpoch == currentDirtyEpoch && !headers[i].dirtyMask.isEmpty {
            return true
        }
        for child in children[i] {
            if subtreeHasDirtySlot(child) { return true }
        }
        return false
    }
}
