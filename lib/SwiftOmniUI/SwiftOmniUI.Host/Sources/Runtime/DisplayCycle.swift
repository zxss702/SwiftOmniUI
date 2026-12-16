//
//  DisplayCycle.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

/// What a frame presents through: the toolkit's mounted tree and the windows around it.
@_spi(Host) @MainActor public protocol FramePresenter: AnyObject {
    /// Whether a scroller still moves or owes a report, and so wants frames.
    var wantsFrames: Bool { get }

    /// Commits what the user did on the scrollers since the last frame, as one batch.
    func commitUserReports(now: Double)

    /// Presents one frame's moved properties in one walk.
    func present(properties: [UInt64: Set<Prop>])

    /// Renders when the core has changed since the last render.
    func renderIfNeeded()
}

/// One frame of the display's clock, in the order every runtime keeps.
/// Design: docs/design/host/runtime.md#one-frame
@_spi(Host) @MainActor public final class DisplayCycle {
    /// What the frame presents through.
    public weak var presenter: (any FramePresenter)?
    public var lazyPrefetch: LazyPrefetchQueue?

    private let clock: any FrameClock
    private let animator: Animator
    private let describedMotion: DescribedMotion
    private let layoutMotion: LayoutMotion
    private let reducesMotion: () -> Bool

    /// Display timestamps and intervening turns share one nondecreasing time.
    private var time = -Double.infinity
    var layingOut = false

    /// The frame's batch: moved properties per mounted element.
    private var properties: [UInt64: Set<Prop>] = [:]

    /// A cycle over the runtime's elements, on `clock`.
    public init(
        clock: any FrameClock,
        animator: Animator,
        describedMotion: DescribedMotion,
        layoutMotion: LayoutMotion,
        reducesMotion: @escaping () -> Bool
    ) {
        self.clock = clock
        self.animator = animator
        self.describedMotion = describedMotion
        self.layoutMotion = layoutMotion
        self.reducesMotion = reducesMotion
    }

    /// One frame: the user's reports, the animations, one walk, a render, the hold.
    public func frame(now: Double) {
        if !layingOut || time == -.infinity { time = max(time, now) }
        let now = time
        animator.anchorPending(to: now)
        presenter?.commitUserReports(now: now)
        advanceAnimations(now: now, reducesMotion: reducesMotion())
        presenter?.renderIfNeeded()
        lazyPrefetch?.drain {
            self.presenter?.renderIfNeeded()
        }
        hold()
    }

    /// Advances every animation to `now` and presents what moved.
    public func advanceAnimations(now: Double, reducesMotion: Bool) {
        if !layingOut || time == -.infinity { time = max(time, now) }
        let now = time
        follow(animator.advance(to: now, reducesMotion: reducesMotion))
        present()
        hold()
    }

    /// Holds the frame clock while an animation, a scroller or lazy prefetch still wants frames.
    public func hold() {
        clock.held = animator.isMoving
            || presenter?.wantsFrames == true
            || lazyPrefetch?.isPending == true
    }

    private func follow(_ steps: [AnimationStep]) {
        describedMotion.follow(steps, deferringLandings: true)
        layoutMotion.follow(steps)

        for output in describedMotion.takeOutputs() {
            properties[output.key.mount, default: []].insert(output.key.property)
        }
    }

    /// Presents the batch in one walk, then finishes any deferred removal landings.
    private func present() {
        if !properties.isEmpty {
            presenter?.present(properties: properties)
        }

        properties.removeAll(keepingCapacity: true)

        let landings = describedMotion.takeLandings()
        if !landings.isEmpty {
            ProgramWrite.perform {
                for landing in landings { landing() }
            }
            // A removal can consume its own final property outputs. Its
            // parent's changed child list and native bars still need the
            // same frame's structural presentation, even with no values left.
            presenter?.present(properties: [:])
        }
    }
}
