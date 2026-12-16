//
//  TravellingPlaces.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

/// One layout's children travelling to their places, the same on every host: as an arrangement begins, it decides
/// once for every child whether the places a patch or a new width gave them animate, and each child then stands at
/// its place or on its way there.
/// Design: docs/design/host/animation.md#layout-animation
@_spi(Host) @MainActor public final class TravellingPlaces {
    /// Where the children's places animate; nil places them at once.
    public weak var layoutMotion: LayoutMotion?

    /// The layout's own animation, as its patches said it; nil while it says nothing of its own.
    public var animation: HostLayoutMotion?

    /// Whether this layout's frame, or any frame under it, is read.
    public var framesRead = false

    /// Whether a patch reached the layout since its last arrangement.
    private var patched = false
    private var departureStartedAt: Double?

    /// The width of the last arrangement; nil before the first.
    private var arrangedWidth: Double?
    private var arrangedHeight: Double?

    private var arrangement = Arrangement()
    private var unmaskedArrangement = Arrangement()
    public var arrangementStartedAt: Double? { arrangement.startedAt }
    private var presentedItems: [UInt64: AnimationLanes] = [:]
    private var commitsArrangement = true
    private var anchorOffset = Point.zero

    /// A layout not arranged yet.
    public init() {}

    /// Notes that a patch reached the layout: its next arrangement places what the patch changed.
    public func patchArrived(departureStartedAt: Double? = nil) {
        patched = true
        if let departureStartedAt { self.departureStartedAt = departureStartedAt }
    }

    /// Whether a patch has queued an animating layout transition for the next arrangement.
    public func willAnimate(arrivalMotion: HostLayoutMotion? = nil) -> Bool {
        let resolved = arrivalMotion ?? animation
        guard patched, arrangedWidth != nil, !framesRead,
              !(resolved?.lanes.isEmpty ?? false),
              layoutMotion?.law(of: resolved) != nil else { return false }
        return true
    }

    /// Starts an arrangement `width` wide, deciding once for every child how it is placed: what a patch said
    /// travels, what a new width gave arrives - as does everything while a frame under it is read.
    /// `anchorOffset` compensates a changed viewport origin without moving any layout destination.
    /// An unfinished layout places native views without consuming its patch or registering animation seats.
    public func begin(width: Double, animating: Bool = true, anchorOffset: Point = .zero, refining: Bool = false,
                      consumingPatch: Bool = true, height: Double? = nil, followingPresentation: Bool = false,
                      presentedLanes: AnimationLanes = [], presentedItems: [UInt64: AnimationLanes] = [:],
                      inheritedStart: Double? = nil) {
        let samplesGeometry = consumingPatch && patched && animation?.followsPresentation == true
        let said = consumingPatch && patched && arrangedWidth != nil && !samplesGeometry
        let startedAt = said ? departureStartedAt : nil
        commitsArrangement = consumingPatch
        let resized = (arrangedWidth.map { abs($0 - width) > 0.5 } ?? false)
            || (height.flatMap { height in arrangedHeight.map { abs($0 - height) > 0.5 } } ?? false)
        if consumingPatch {
            patched = false
            departureStartedAt = nil
            arrangedWidth = width
            arrangedHeight = height
        }
        self.anchorOffset = resized || framesRead ? .zero : anchorOffset
        self.presentedItems = presentedItems

        arrangement = layoutMotion?.arrangement(
            said: said && animating, resized: resized, animation: animation, framesRead: framesRead) ?? Arrangement()
        if arrangement.fades {
            arrangement.startedAt = startedAt ?? inheritedStart ?? layoutMotion?.arrangementTime()
        }
        // Described geometry owns only the axes that depend on it. The same
        // business patch can still animate unrelated layout lanes and fades.
        arrangement.lanes.subtract(presentedLanes)
        arrangement.presentedLanes = presentedLanes
        arrangement.refines = refining && !(said && animating) && !resized && !framesRead && presentedLanes.isEmpty
        // A passive patch can reach a layout in the same pass as its parent's
        // next animated allocation. Keep following that allocation when the
        // patch brings no motion of its own. An explicit snap still wins.
        let followsSample = !said || (!arrangement.fades && animation?.animation.isInherited != false)
        arrangement.followsPresentation = samplesGeometry || (followingPresentation && followsSample)

        if framesRead {
            var unmasked = layoutMotion?.arrangement(
                said: said && animating, resized: resized, animation: animation, framesRead: false) ?? Arrangement()
            if unmasked.fades {
                unmasked.startedAt = startedAt ?? inheritedStart ?? layoutMotion?.arrangementTime()
            }
            unmasked.lanes.subtract(presentedLanes)
            unmasked.presentedLanes = presentedLanes
            unmasked.refines = refining && !(said && animating) && !resized && presentedLanes.isEmpty
            let unmaskedFollows = !said || (!unmasked.fades && animation?.animation.isInherited != false)
            unmasked.followsPresentation = samplesGeometry || (followingPresentation && unmaskedFollows)
            unmaskedArrangement = unmasked
        } else {
            unmaskedArrangement = arrangement
        }
    }

    /// Stands `view`, the mounted element `mount`'s, at `place`, or on its way there; its `values` say which sides
    /// it sizes itself, and `fadeIn` fades it in as it joins a standing layout.
    public func place(
        _ view: any PlacedView, mount: UInt64, at place: Rect, values: LayoutValues,
        fadeIn: ((Animation, Rect) -> Void)?,
        arrivedFrom: Rect? = nil,
        immediateLanes: AnimationLanes = [],
        childFramesRead: Bool? = nil
    ) {
        guard commitsArrangement, let layoutMotion else {
            view.placedFrame = place
            return
        }

        var stated: AnimationLanes = immediateLanes
        // A filling background/overlay gets its extent from this allocation.
        // Its parent already presents that geometry; a second placement-size
        // journey leaves the decoration behind the content's current bounds.
        // Natural-size overlays still animate their layout, and position,
        // authored dimensions and drawing properties retain their own rules.
        if values.isLayoutDecoration {
            if values.horizontal == 3 || values.flex != nil
                || values.expandingAxes == .horizontal || values.expandingAxes == .both {
                stated.insert(.width)
            }
            if values.vertical == 3 || values.flex != nil
                || values.expandingAxes == .vertical || values.expandingAxes == .both {
                stated.insert(.height)
            }
        }
        var placement = (childFramesRead == false) ? unmaskedArrangement : arrangement
        let presented = presentedItems[mount] ?? []
        placement.lanes.subtract(presented)
        placement.presentedLanes.formUnion(presented)
        placement.refines = placement.refines && presented.isEmpty
        layoutMotion.place(view, mount: mount, at: place, stated: stated,
                           fadeIn: fadeIn, arrivedFrom: arrivedFrom,
                           anchorOffset: anchorOffset, in: placement)
    }
}
