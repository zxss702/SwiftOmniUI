//
//  AnimatorTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/3.
//

import XCTest
@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost

/// The runtime's one animator: every animation advanced together, in target order.
final class AnimatorTests: XCTestCase {
    func testASpringRefinementKeepsItsPhysicalResponseAndOriginalLongestLimit() {
        let original = RunningAnimation(from: [0], destination: [100], velocity: [0],
                                        animation: .spring(milliseconds: 800, damping: 0.05), began: 0)
        let current = original.position(at: 100)
        let refined = RunningAnimation(from: current.value, destination: [150], velocity: current.velocity,
                                       animation: original.animation, began: original.began, segmentBegan: 100)
        XCTAssertEqual(refined.position(at: 100).value[0], current.value[0], accuracy: 1e-9)
        XCTAssertEqual(refined.position(at: 100).velocity[0], current.velocity[0], accuracy: 1e-9)
        XCTAssertEqual(refined.animation.millis, 800)
        XCTAssertEqual(refined.position(at: HostMotionLaw.longest).value, [150])
        XCTAssertTrue(refined.position(at: HostMotionLaw.longest).rested)
    }

    /// One advance moves every animation, states first by number and then described
    /// properties by element and property - the order two runs of one frame
    /// both write in.
    @MainActor
    func testAnAdvanceMovesEveryAnimationInTargetOrder() {
        let animator = Animator()
        let near = DescribedKey(mount: 1, property: .opacity)
        let far = DescribedKey(mount: 2, property: .opacity)
        let animation = RunningAnimation(from: [0], destination: [1], velocity: [0], animation: .eased(200, .linear), began: 0)

        for target in [AnimationTarget.described(far), .state(5, run: 1), .state(1, run: 2), .described(near), .state(1, run: 1)] {
            animator.start(animation, for: target)
        }

        XCTAssertEqual(
            animator.advance(to: 100).map(\.target),
            [.state(1, run: 1), .state(1, run: 2), .state(5, run: 1), .described(near), .described(far)])
    }

    /// An animation runs until it arrives, and then it is gone: the animator
    /// holds nothing that no longer moves.
    @MainActor
    func testAnAnimationThatArrivesLeavesTheAnimator() {
        let animator = Animator()
        animator.start(
            RunningAnimation(from: [0], destination: [1], velocity: [0], animation: .eased(200, .linear), began: 0),
            for: .state(1, run: 1))

        let halfway = animator.advance(to: 100)
        XCTAssertEqual(halfway.first?.value.first ?? .nan, 0.5, accuracy: 1e-9)
        XCTAssertEqual(halfway.first?.rested, false)
        XCTAssertTrue(animator.isMoving)

        let landed = animator.advance(to: 200)
        XCTAssertEqual(landed.first?.value, [1])
        XCTAssertEqual(landed.first?.rested, true)
        XCTAssertFalse(animator.isMoving)
        XCTAssertTrue(animator.advance(to: 300).isEmpty)
    }

    /// When the user asks for less movement, every animation lands at once, at
    /// its destination.
    @MainActor
    func testLessMovementLandsEveryAnimationAtOnce() {
        let animator = Animator()
        animator.start(
            RunningAnimation(from: [0], destination: [1], velocity: [0], animation: .spring(milliseconds: 300), began: 0),
            for: .state(1, run: 1))
        animator.start(
            RunningAnimation(from: [5, 5], destination: [9, 1], velocity: [0, 0], animation: .eased(400), began: 0),
            for: .state(2, run: 1))

        let steps = animator.advance(to: 10, reducesMotion: true)

        XCTAssertEqual(steps.map(\.value), [[1], [9, 1]])
        XCTAssertTrue(steps.allSatisfy(\.rested))
        XCTAssertFalse(animator.isMoving)
    }

    /// On a live frame clock, a newly started animation anchors to its first
    /// display frame, and re-writing an already-running target (such as
    /// `LayoutMotion` yielding owned decoration lanes on every arrange pass)
    /// must never re-anchor it back to elapsed 0.
    @MainActor
    func testLiveFirstFrameAnchoringDoesNotResetRunningTargetWhenUpdated() {
        let animator = Animator()
        animator.anchorsNewAnimationsToFirstFrame = true
        let target = AnimationTarget.placed(42)

        animator.start(
            RunningAnimation(from: [-60, 0, 58, 32], destination: [0, 0, 58, 32],
                             velocity: [0, 0, 0, 0], animation: .eased(200, .linear), began: 100),
            for: target)

        // Cold-mount took 80ms before the first display frame at t = 180.
        animator.anchorPending(to: 180)
        let frame1 = animator.advance(to: 180)
        XCTAssertEqual(frame1.first?.value[0] ?? .nan, -60, accuracy: 1e-6)

        // Simulate LayoutMotion yielding owned width/height lanes on arrange
        // while keeping the running animation's original `began`.
        let running = animator.animation(for: target)!
        animator.start(
            RunningAnimation(from: running.from, destination: running.destination,
                             velocity: running.velocity, animation: running.animation,
                             began: running.began, segmentBegan: running.segmentBegan),
            for: target)

        // Next frame at t = 280 must advance to halfway (-30), not freeze at -60.
        animator.anchorPending(to: 280)
        let frame2 = animator.advance(to: 280)
        XCTAssertEqual(frame2.first?.value[0] ?? .nan, -30, accuracy: 1e-6)
        XCTAssertEqual(frame2.first?.rested, false)

        // Final frame at t = 380 must arrive at destination (0).
        animator.anchorPending(to: 380)
        let frame3 = animator.advance(to: 380)
        XCTAssertEqual(frame3.first?.value[0] ?? .nan, 0, accuracy: 1e-6)
        XCTAssertEqual(frame3.first?.rested, true)
    }
}
