//
//  GTKMotionTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
@testable import SwiftOmniUIGTK
import SwiftOmniUIConformance
import XCTest

final class GTKMotionTests: XCTestCase {
    func testTheTransitionSurfaceIsClosedAroundWhatTheHostPresents() {
        onUIThread {
            XCTAssertTrue(GTKTransitionSurface.presents(.opacity, on: .text))
            XCTAssertTrue(GTKTransitionSurface.presents(.translationX, on: .button))
            XCTAssertTrue(GTKTransitionSurface.presents(.value, on: .slider))
            XCTAssertTrue(GTKTransitionSurface.presents(.spacing, on: .vStack))
            XCTAssertFalse(GTKTransitionSurface.presents(.value, on: .text))
            XCTAssertTrue(GTKTransitionSurface.presents(.opacity, on: .switch), "every registered view")
            XCTAssertFalse(GTKTransitionSurface.presents(.opacity, on: .menu))
            XCTAssertFalse(GTKTransitionSurface.presents(Prop("custom"), on: .text))
        }
    }

    func testAPropertyTransitionBeginsWhereItStandsAndLandsExactly() throws {
        try onUIThread {
            let clock = TestClock()
            let host = GTKRenderer.bare(clock: clock)
            var initial = HostPatch(id: .manual("label"), type: .text)
            initial.properties[.opacity] = .number(0.25)
            host.apply(initial)

            var changed = HostPatch(id: .manual("label"), type: .text)
            changed.properties[.opacity] = .number(0.75)
            changed.transitions[.opacity] = HostTransition(animation: .eased(200, .linear))
            host.apply(changed)

            let label = try XCTUnwrap(host.view(id: .manual("label")))
            XCTAssertEqual(label.drawnOpacity, 0.25, accuracy: GTKView.opacityStep)

            clock.now = 100
            host.frame()
            XCTAssertEqual(label.drawnOpacity, 0.5, accuracy: GTKView.opacityStep)

            clock.now = 200
            host.frame()
            XCTAssertEqual(label.drawnOpacity, 0.75, accuracy: GTKView.opacityStep)
            XCTAssertFalse(host.runtime.describedMotion.isActive)
        }
    }

    func testLessMotionPutsThePropertyAtItsValueAtOnce() throws {
        try onUIThread {
            let host = GTKRenderer.bare(clock: TestClock(), reducesMotion: true)
            var initial = HostPatch(id: .manual("label"), type: .text)
            initial.properties[.opacity] = .number(0.25)
            host.apply(initial)

            var changed = HostPatch(id: .manual("label"), type: .text)
            changed.properties[.opacity] = .number(0.75)
            changed.transitions[.opacity] = HostTransition(animation: .eased(200, .linear))
            host.apply(changed)

            XCTAssertEqual(try XCTUnwrap(host.view(id: .manual("label"))).drawnOpacity, 0.75, accuracy: GTKView.opacityStep)
            XCTAssertFalse(host.runtime.animator.isMoving)
        }
    }

    /// The transform stands on the element where its layout put it, turning and scaling about its pivot: GTK draws
    /// the pivot moved by the translation alone, a step along the width three times longer and turned 30 degrees,
    /// and a step down the height twice as long.
    func testTheViewIsMovedTurnedAndScaledWhereItsLayoutPutIt() throws {
        try onUIThread {
            let host = GTKRenderer.running {
                VStack {
                    Text("turned")
                        .frame(width: 100)
                        .frame(height: 40)
                        .offset(x: 10)
                        .rotationEffect(30)
                        .scaleEffect(2)
                        .scaleEffect(x: 1.5)
                        .pivotX(0)
                        .id("transformed-frame")
                }
            }
            let label = try XCTUnwrap(host.view(id: .manual("transformed-frame")))
            let place = try XCTUnwrap(label.placed)
            let pivot = label.drawn((0, 20))
            let along = label.drawn((1, 20))
            let down = label.drawn((0, 21))

            XCTAssertEqual(place.height, 40, "the allocated height is independent of its rendered transform")
            XCTAssertEqual(pivot.x, place.x + 10, accuracy: 0.01, "the pivot's left edge, moved by the translation")
            XCTAssertEqual(pivot.y, place.y + 20, accuracy: 0.01, "halfway down the 40 it was placed at")
            XCTAssertEqual(along.x - pivot.x, 3 * 0.866_025, accuracy: 0.01)
            XCTAssertEqual(along.y - pivot.y, 3 * 0.5, accuracy: 0.01)
            XCTAssertEqual(down.x - pivot.x, -2 * 0.5, accuracy: 0.01)
            XCTAssertEqual(down.y - pivot.y, 2 * 0.866_025, accuracy: 0.01)
        }
    }
}
