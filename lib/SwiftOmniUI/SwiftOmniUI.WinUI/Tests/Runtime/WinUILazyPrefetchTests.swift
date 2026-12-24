//
//  WinUILazyPrefetchTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/22.
//

@testable import SwiftOmniUIWinUI
import XCTest

final class WinUILazyPrefetchTests: XCTestCase {
    func testTravelUsesWholeFramesAndBoundsLateSamples() {
        func predict(_ speed: Double, _ sample: Double, _ cost: Double) -> Double {
            WinUILazyPrefetch.projectedTravel(velocity: speed, acceleration: 0, refresh: 8,
                                              sample: sample, preparation: cost, extent: 600)
        }
        XCTAssertEqual(predict(4, 8, 0), 64)
        XCTAssertEqual(predict(4, 8, 17), 160)
        XCTAssertEqual(predict(-4, 24, 17), -224)
        XCTAssertEqual(predict(4, 500, 17), 224)
        XCTAssertEqual(predict(100, 500, 500), 1800)
        XCTAssertEqual(predict(0, 500, 500), 0)
    }

    func testIncreasingSpeedPredictsTravelFromTheCurrentFrameInBothDirections() {
        for direction in [-1.0, 1.0] {
            var samples = WinUILazyPrefetch.MotionSamples()
            // x(t) = 0.125 * t squared. At t=32 velocity is 8 DIP/ms;
            // the next 16ms travel 160 DIP, not the preceding interval's 96.
            _ = samples.observe(offset: 0, time: 0, refreshInterval: 0)
            _ = samples.observe(offset: direction * 32, time: 16, refreshInterval: 0)
            let motion = samples.observe(offset: direction * 128, time: 32, refreshInterval: 0)!
            XCTAssertEqual(motion.velocity, direction * 8, accuracy: 0.001)
            XCTAssertEqual(motion.acceleration, direction * 0.25, accuracy: 0.001)
            XCTAssertEqual(WinUILazyPrefetch.distance(velocity: motion.velocity, interval: 16,
                readiness: 0, neighbour: 0, acceleration: motion.acceleration), direction * 160, accuracy: 0.001)
            let reversed = samples.observe(offset: 0, time: 48, refreshInterval: 0)!
            XCTAssertEqual(reversed.velocity, -direction * 8, accuracy: 0.001)
            XCTAssertEqual(reversed.acceleration, 0)
        }
    }

    func testBrakingDoesNotPredictAReversalOrRetainAcceleration() {
        var samples = WinUILazyPrefetch.MotionSamples()
        _ = samples.observe(offset: 0, time: 0, refreshInterval: 0)
        _ = samples.observe(offset: 160, time: 16, refreshInterval: 0)
        let motion = samples.observe(offset: 176, time: 32, refreshInterval: 0)!
        XCTAssertEqual(motion.velocity, 1)
        XCTAssertEqual(motion.acceleration, 0)
        XCTAssertEqual(WinUILazyPrefetch.distance(velocity: 8, interval: 16,
            readiness: 160, neighbour: 0, acceleration: 0.25), 1_440,
            "a short acceleration must not grow quadratically with a slow row's preparation time")
    }

    func testSeveralNoticesWithinARefreshKeepTheirWholeMovementForTheNextSample() {
        for direction in [-1.0, 1.0] {
            var firstFrame = WinUILazyPrefetch.MotionSamples()
            _ = firstFrame.observe(offset: 0, time: 0, refreshInterval: 8.333)
            let early = firstFrame.observe(offset: 20 * direction, time: 8.1, refreshInterval: 8.333)
            XCTAssertEqual(early?.velocity ?? 0, 20 * direction / 8.333, accuracy: 0.001)
            XCTAssertEqual(early?.acceleration, 0)
            let merged = firstFrame.observe(offset: 40 * direction, time: 16.2, refreshInterval: 8.333)
            XCTAssertEqual(merged?.velocity ?? 0, 40 * direction / 16.2, accuracy: 0.001)

            var starting = WinUILazyPrefetch.MotionSamples()
            XCTAssertNil(starting.observe(offset: 0, time: 0, refreshInterval: 16))
            XCTAssertNil(starting.observe(offset: 0, time: 160, refreshInterval: 16))
            let first = starting.observe(offset: 16 * direction, time: 176, refreshInterval: 16)
            XCTAssertEqual(first?.velocity, direction)
            XCTAssertEqual(first?.interval, 16)
            XCTAssertNil(starting.observe(offset: 16 * direction, time: 192, refreshInterval: 16))
            XCTAssertEqual(starting.observe(offset: 32 * direction, time: 208, refreshInterval: 16)?.velocity, 0.5 * direction)
        }

        var samples = WinUILazyPrefetch.MotionSamples()
        XCTAssertNil(samples.observe(offset: 0, time: 0, refreshInterval: 16))
        XCTAssertEqual(samples.observe(offset: 8, time: 4, refreshInterval: 16)?.velocity, 0.5)
        XCTAssertNil(samples.observe(offset: 16, time: 8, refreshInterval: 16))
        XCTAssertNil(samples.observe(offset: 24, time: 12, refreshInterval: 16))
        let next = samples.observe(offset: 32, time: 16, refreshInterval: 16)
        XCTAssertEqual(next?.velocity, 2)
        XCTAssertEqual(next?.interval, 16)
        XCTAssertNil(samples.observe(offset: 48, time: 24, refreshInterval: 16))
        XCTAssertEqual(samples.observe(offset: 64, time: 32, refreshInterval: 16)?.velocity, 2)
        // A reversal uses the new direction immediately at the next sample,
        // rather than averaging forward motion into the backward lead.
        XCTAssertEqual(samples.observe(offset: 32, time: 48, refreshInterval: 16)?.velocity, -2)

        // Reverse inside a refresh, without even crossing the last merged
        // offset. The new edge needs content on this observation, not later.
        for direction in [-1.0, 1.0] {
            var reversing = WinUILazyPrefetch.MotionSamples()
            _ = reversing.observe(offset: 0, time: 0, refreshInterval: 16)
            _ = reversing.observe(offset: direction * 32, time: 16, refreshInterval: 16)
            XCTAssertNil(reversing.observe(offset: direction * 48, time: 24, refreshInterval: 16))
            let reverse = reversing.observe(offset: direction * 40, time: 25, refreshInterval: 16)
            XCTAssertEqual(reverse?.velocity, -direction * 0.5)
            XCTAssertEqual(reverse?.interval, 16)
            XCTAssertEqual(reverse?.acceleration, 0)
            XCTAssertNil(reversing.observe(offset: direction * 32, time: 32, refreshInterval: 16))
            let continued = reversing.observe(offset: direction * 8, time: 41, refreshInterval: 16)
            XCTAssertEqual(continued?.velocity, -direction * 2)
            XCTAssertEqual(continued?.acceleration, 0)
        }
    }

    func testRepeatedAndBackwardsTimestampsCannotReplaceTheLastMovementSample() {
        var samples = WinUILazyPrefetch.MotionSamples()
        XCTAssertNil(samples.observe(offset: 0, time: 0, refreshInterval: 0))
        XCTAssertNil(samples.observe(offset: 20, time: 0, refreshInterval: 0))
        XCTAssertNil(samples.observe(offset: 30, time: -1, refreshInterval: 0))
        XCTAssertEqual(samples.observe(offset: 40, time: 32, refreshInterval: 0)?.velocity, 1.25)
        XCTAssertEqual(samples.observe(offset: 0, time: 64, refreshInterval: 0)?.velocity, -1.25)
    }

    func testExistingNeighbourCoversIdleAndSlowMotion() {
        for velocity in [0.0, 0.5, -0.5] {
            XCTAssertEqual(WinUILazyPrefetch.distance(velocity: velocity, interval: 16, readiness: 20,
                                                    neighbour: 40), 0)
        }
    }

    func testDistanceUsesMeasuredSpeedAndReadinessInTheMovingDirection() {
        var prepared = WinUILazyPrefetch.PreparedRows()
        XCTAssertNil(prepared.arranged(started: 100, rendered: 96, identities: ["table"]))
        XCTAssertNil(prepared.arranged(started: 105, rendered: 96, identities: ["cell"]))
        XCTAssertNil(prepared.completed(at: 96), "an unchanged Rendered time confirms no new pixels")
        let first = prepared.arranged(started: 119, rendered: 112, identities: ["next"])
        XCTAssertEqual(first?.duration, 12,
                       "new arrangement must consume the preceding completed batch before replacing it")
        XCTAssertEqual(first?.identities, ["table", "cell"])
        let second = prepared.completed(at: 128)
        XCTAssertEqual(second?.duration, 9, "preparation time belongs to one batch, not the entire gesture")
        XCTAssertEqual(second?.identities, ["next"])
        XCTAssertNil(prepared.completed(at: 144))
        XCTAssertNil(prepared.arranged(started: 145, rendered: 144, identities: ["discarded"]))
        prepared.reset()
        XCTAssertNil(prepared.completed(at: 160), "idle/detach cannot charge the next gesture for discarded work")
        for direction in [-1.0, 1.0] {
            XCTAssertEqual(WinUILazyPrefetch.distance(velocity: direction * 4, interval: 16, readiness: 20,
                                                    neighbour: 40), direction * 104)
            XCTAssertEqual(WinUILazyPrefetch.distance(velocity: direction * 4, interval: 16, readiness: 4,
                                                    neighbour: 40), direction * 40)
        }
    }

    func testFastMotionUsesItsCalculatedDistanceWithoutAFixedScreenCap() {
        XCTAssertEqual(WinUILazyPrefetch.distance(velocity: 40, interval: 16, readiness: 20,
                                                neighbour: 40), 1_400)
    }

    func testMeasuredViewportLagIsCoveredOnlyInTheMovingDirection() {
        XCTAssertEqual(WinUILazyPrefetch.distance(velocity: 0, interval: 16, readiness: 20,
                                                neighbour: 40, observationLead: 50), 0)
        XCTAssertEqual(WinUILazyPrefetch.distance(velocity: 4, interval: 16, readiness: 20,
                                                neighbour: 40, observationLead: 50), 154)
        XCTAssertEqual(WinUILazyPrefetch.distance(velocity: -4, interval: 16, readiness: 20,
                                                neighbour: 40, observationLead: -50), -154)
        XCTAssertEqual(WinUILazyPrefetch.distance(velocity: 4, interval: 16, readiness: 20,
                                                neighbour: 40, observationLead: -50), 104)
    }

    func testRepeatedNotificationsForOneRenderingTimeRunOnlyOneFrame() throws {
        try onUIThread {
            let clock = WinUIFrameClock(now: { 0 }, ticksWithWinUI: true)
            var calls = 0
            clock.onFrame = { _ in calls += 1 }
            clock.held = true
            defer { clock.held = false }
            clock.frame(renderingTime: 10)
            clock.frame(renderingTime: 10)
            clock.held = false
            clock.held = true
            clock.frame(renderingTime: 10)
            clock.frame(renderingTime: 20)
            XCTAssertEqual(calls, 2)
        }
    }
}
