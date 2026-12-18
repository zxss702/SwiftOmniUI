//
//  WinUILayoutItem.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/22.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// One child as its WinUI layout places it: its view, and what the layout reads of it.
@MainActor
struct WinUILayoutItem: LayoutChild {
    /// The child's view (`WinUIFlatSlotSentinel.shared` when `flatSlot != .none`).
    let view: WinUIView

    /// Direct `SlotArena` handle for zero-object flat visual leaves (`.none` for mounted views).
    var flatSlot: SlotId = .none
    weak var flatArena: SlotArena?
    var flatRevision: UInt32 = 0

    @inline(__always)
    var isFlatSlot: Bool { flatSlot != .none && flatArena != nil }

    init(
        view: WinUIView,
        values: LayoutValues = LayoutValues(),
        isShown: Bool = true
    ) {
        self.view = view
        self.values = values
        self.isShown = isShown
    }

    init(flatSlot: SlotId, arena: SlotArena, parentType: NodeType) {
        let i = Int(flatSlot)
        let vs = arena.visual[i]
        self.view = WinUIFlatSlotSentinel.shared
        self.flatSlot = flatSlot
        self.flatArena = arena
        self.flatRevision = arena.slotRevision[i]
        self.values = SlotDirectRenderer.layoutValues(for: flatSlot, in: arena, parentType: parentType)
        self.isShown = !vs.has(CompactVisualSlot.bitIsVisible) || vs.isVisible
    }

    func emitFlatSlot(at place: Rect, hostOffset: Point, into list: inout DisplayList) {
        guard isShown, let arena = flatArena, flatSlot != .none else { return }
        SlotDirectRenderer.emit(
            slot: flatSlot,
            in: arena,
            origin: Point(x: hostOffset.x + place.x, y: hostOffset.y + place.y),
            size: LayoutSize(width: place.width, height: place.height),
            into: &list)
    }

    /// What the layout reads of the child.
    var values = LayoutValues()
    weak var element: MountedElement?

    /// Whether the child is shown; a hidden child takes no room.
    var isShown = true

    /// The mounted element the view presents, whose place its layout animates; 0 for none.
    var mount: UInt64 = 0

    /// The element id a child's `.layoutValue` tags ride under; nil for a view no element presents.
    var codeId: ElementId?

    /// Shared `.matchedGeometryEffect` identifier (`ns<serial>:<id>`), if any.
    var matchedGeometry: String?

    /// Fades the view in as it joins a standing layout; nil for a view that simply appears.
    var fadeIn: ((Animation, Rect) -> Void)?

    /// Whether the view animates out where it stood: kept in the subviews, taking no room.
    var departing = false

    var preferredMinimumHeight: Double {
        (view as? WinUILabelView)?.minimumLineHeight ?? 0
    }

    /// The view's size for the width offered it, margin taken out (`LayoutValues.offer`, `sized`).
    func size(offered width: Double?) -> LayoutSize {
        size(offered: ProposedViewSize(width: width))
    }

    func size(offered proposal: ProposedViewSize) -> LayoutSize {
        // Native preparation still runs at the allocation the parent selects.
        if WinUILayoutView.queryingSize > 0, let size = values.sizeWithoutMeasuring(offered: proposal) { return size }
        let offer = values.offer(proposal.width)
        let height: Double?
        if let stated = values.height {
            height = values.boundedHeight(stated, available: values.isFrameContent ? nil : proposal.height)
        } else if let ph = proposal.height {
            height = values.maximumHeight.map { min(ph, $0) } ?? ph
        } else {
            height = values.maximumHeight
        }
        let offered = ProposedViewSize(width: offer, height: height)
        var measured: LayoutSize
        if isFlatSlot, let arena = flatArena {
            measured = SlotDirectRenderer.measure(slot: flatSlot, in: arena, proposal: offered)
        } else if let layout = view as? WinUILayoutView {
            measured = height == nil ? layout.naturalSize(width: offer) : layout.naturalSize(proposal: offered)
            // Pure flattened subtrees have zero native XAML UIElements to prepare;
            // arrangeFlattened prepares their exact allocation plan directly.
            if WinUILayoutView.queryingSize == 0, (!layout.isLayoutOnly || layout.hasNativeChildInSubtree) {
                let expands = values.flex != nil || values.expandingAxes == .horizontal || values.expandingAxes == .both
                let allocated = Extent.of(option: expands ? 3 : values.horizontal, stated: values.width,
                                          natural: measured.width, available: proposal.width ?? measured.width,
                                          minimum: values.minimumWidth, maximum: values.maximumWidth,
                                          allowsOverflow: values.isFrameContent)
                layout.prepareMeasure(width: allocated, height: height)
                measured = height == nil ? layout.naturalSize(width: offer) : layout.naturalSize(proposal: offered)
            }
        } else {
            measured = view.measure(width: offer, height: height)
        }
        var sized = values.sized(measured, offered: proposal.width)
        if let height = values.acceptedHeight(proposal.height) { sized.height = height }
        return sized
    }

    func firstBaseline(in size: LayoutSize) -> Double? {
        if isFlatSlot, let arena = flatArena {
            return SlotDirectRenderer.firstBaseline(slot: flatSlot, in: arena, in: size)
        }
        return view.firstTextBaseline(in: size)
    }

    /// Whether a parent would place this item as it places `other`.
    func arranges(like other: WinUILayoutItem) -> Bool {
        if isFlatSlot || other.isFlatSlot {
            return flatSlot == other.flatSlot && flatRevision == other.flatRevision
                && values == other.values && isShown == other.isShown && departing == other.departing
        }
        return view === other.view && values == other.values && isShown == other.isShown && departing == other.departing
    }
}
