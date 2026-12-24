//
//  WinUITravellingLayout.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A layout whose children travel to their places by the host layer's rule (`TravellingPlaces`).
/// Design: docs/design/host/animation.md#layout-animation
@MainActor
class WinUITravellingLayout: WinUILayoutView {
    override var canHostFlattenedChildren: Bool { true }

    /// Where the children travel to their places.
    let places = TravellingPlaces()

    /// The motion the last patch that named one brought, kept until an arrangement spends it.
    ///
    /// A run that holds its children by a window realizes the rows of a data change in a later
    /// patch, and that patch tells the element nothing of the timing the change arrived under.
    /// The arrangement that can place those rows is the one that must spend it, so it stands
    /// here in between.
    private(set) var arrivalMotion: HostLayoutMotion?
    var onConsumeTransition: (() -> Void)?
    private var pendingPresentationFrame = false
    private var pendingPresentedLanes: AnimationLanes = []
    private var pendingPresentedItems: [UInt64: AnimationLanes] = [:]
    private var animatingStackEdit = false
    private var arrangingLanes: AnimationLanes = []
    private var arrangingItems: [UInt64: AnimationLanes] = [:]
    private var placingPresentedChild: (view: WinUIView, lanes: AnimationLanes)?

    /// Only the current native call presenting this exact child may confer
    /// viewport extent ownership. Other branches and later passes do not inherit it.
    private var presentedByOwner: AnimationLanes {
        guard let owner = placingLayout as? WinUITravellingLayout,
              let presented = owner.placingPresentedChild, presented.view === self else { return [] }
        return presented.lanes
    }

    func followsPresentationFrame(lanes: AnimationLanes = [], sample: Bool = true, item: UInt64? = nil) {
        pendingPresentationFrame = pendingPresentationFrame || sample
        if let item { pendingPresentedItems[item, default: []].formUnion(lanes) }
        else { pendingPresentedLanes.formUnion(lanes) }
    }

    func takePresentedItems() -> [UInt64: AnimationLanes] {
        defer { pendingPresentedItems.removeAll(keepingCapacity: true) }
        return pendingPresentedItems
    }

    func takePresentedLanes() -> AnimationLanes {
        defer { pendingPresentedLanes = [] }
        return pendingPresentedLanes
    }

    func takePresentationFrame() -> Bool {
        defer { pendingPresentationFrame = false }
        isArrangingPresentation = WinUIView.allocatingNativeRoom == 0
            && (pendingPresentationFrame || isSamplingAllocatedRoom || receivesPresentedRoom
                || placingLayout?.isArrangingPresentation == true)
        return isArrangingPresentation
    }

    /// Keeps the motion a patch named. A patch that names none leaves the last one standing:
    /// the arrangement that will place the change is the one that spends it.
    func keepArrivalMotion(_ motion: HostLayoutMotion?) {
        guard let motion else { return }
        if let existing = arrivalMotion, !existing.lanes.isEmpty, existing.animation != .none,
           motion.animation == .inherited, motion.lanes.isEmpty {
            return
        }
        arrivalMotion = motion
    }

    /// Takes the kept motion, whether or not the caller takes it up: the arrangement now under
    /// way is the last chance to spend it.
    func takeArrivalMotion() -> HostLayoutMotion? {
        defer { arrivalMotion = nil }
        return arrivalMotion
    }

    override var shouldArrangeInDestinationRoom: Bool {
        places.willAnimate(arrivalMotion: arrivalMotion)
            || items.contains { !$0.departing && $0.mount != 0 && (places.layoutMotion?.isTravelling(mount: $0.mount) ?? false) }
    }

    func beginArrangement(in bounds: Rect, dependentHeightOf item: WinUILayoutItem? = nil) {
        onConsumeTransition?()
        if let motion = takeArrivalMotion() { places.animation = motion }
        let followsViewport = receivesPresentedRoom
        // Native layout may refine a patch more than once. Only the patch starts
        // a new motion; another arrangement preserves the motion already running.
        let followsPresentation = takePresentationFrame()
        arrangingLanes = takePresentedLanes()
        arrangingItems = takePresentedItems()
        if let item, followsPresentation, presentedByOwner.contains(.height) {
            arrangingItems[item.mount, default: []].insert(.height)
        }
        places.begin(width: bounds.width, animating: !followsViewport, refining: true, height: bounds.height,
                     followingPresentation: followsPresentation, presentedLanes: arrangingLanes,
                     presentedItems: arrangingItems, inheritedStart: inheritedArrangementStart)
        // An inserted sibling changes layout. Streaming more text into the
        // same row still needs its timestamp to follow the new height immediately.
        animatingStackEdit = places.arrangementStartedAt != nil && self is WinUIStackView
            && items.contains { item in
                !item.isFlatSlot && (item.departing || (item.element?.transition != nil
                    && places.layoutMotion?.hasSeat(for: item.mount) == false))
            }
    }

    var inheritedArrangementStart: Double? {
        guard let parent = placingLayout as? WinUITravellingLayout,
              parent.isNativeArranging || parent.placingPresentedChild?.view === self else { return nil }
        return parent.places.arrangementStartedAt ?? parent.inheritedArrangementStart
    }

    /// Stands `item` at `place`, or on its way there.
    func place(_ item: WinUILayoutItem, at place: Rect, arrivedFrom: Rect? = nil, immediateLanes: AnimationLanes = []) {
        var resolvedOrigin = arrivedFrom
        if resolvedOrigin == nil, let key = item.matchedGeometry,
           let layoutMotion = places.layoutMotion, !layoutMotion.hasSeat(for: item.mount),
           let source = layoutMotion.matchedGeometrySource(for: key) {
            let sourceFrame = source.frame
            let containerOrigin = self.origin
            resolvedOrigin = Rect(
                x: sourceFrame.x - containerOrigin.x,
                y: sourceFrame.y - containerOrigin.y,
                width: sourceFrame.width,
                height: sourceFrame.height)
            WinUIDoorbell.afterPass { [weak layoutMotion] in
                layoutMotion?.clearMatchedGeometrySource(for: key, serial: source.serial)
            }
        }
        var immediate = immediateLanes
        if let mask = (item.view as? WinUIMaskedView) ?? (self as? WinUIMaskedView)
            ?? (placingLayout as? WinUIMaskedView) {
            immediate.formUnion(mask.movingContentLanes)
        }
        // A short row can expose another batch after the first window was placed.
        // Align each estimate correction immediately, without moving the rows twice.
        if let lazy = item.view as? WinUILazyView,
           !lazy.placedFirstWindow || lazy.correctingEstimatedExtent {
            lazy.correctingEstimatedExtent = false
            immediate.formUnion(lazy.axis == .vertical ? [.y, .height] : [.x, .width])
        }
        if item.element?.wrapsTransitioningGeometryReader == true {
            let current = item.view.placedFrame
            if place.width > current.width + 0.5 { immediate.insert(.width) }
            if place.height > current.height + 0.5 { immediate.insert(.height) }
        }
        let previous = placingPresentedChild
        placingPresentedChild = (item.view, arrangingLanes.union(arrangingItems[item.mount] ?? []))
        defer { placingPresentedChild = previous }
        // Destination-sized children stay stacked while this layout's presented
        // frame is still growing. Interpolating only the older siblings would
        // slide a timestamp through newly inserted paragraphs.
        if !animatingStackEdit, let stack = self as? WinUIStackView, stack.axis == .vertical,
           allocatedBounds.width > 0, allocatedBounds.height > 0,
           (arrangementRoom?.height ?? 0) > allocatedBounds.height + 0.5
            || (placingLayout is WinUILazyView && place.y > item.view.placedFrame.y + 0.5) {
            immediate.formUnion([.y, .height])
        }
        if resolvedOrigin == nil, item.fadeIn != nil, item.element?.transition != nil,
           places.layoutMotion?.hasSeat(for: item.mount) == false {
            item.view.arrivingAtDestination = true
        }
        places.place(item.view, mount: item.mount, at: place, values: item.values,
                     fadeIn: item.fadeIn, arrivedFrom: resolvedOrigin, immediateLanes: immediate,
                     childFramesRead: item.element?.framesRead)
    }
}
