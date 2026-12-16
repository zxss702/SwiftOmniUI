//
//  AndroidMotionTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
@testable import SwiftOmniUIAndroid
import SwiftOmniUIConformance
import XCTest

final class AndroidMotionTests: XCTestCase {
    static var allTests: [(String, (AndroidMotionTests) -> () throws -> Void)] {
        [
            ("testAPropertyTransitionBeginsWhereItStandsAndLandsExactly", testAPropertyTransitionBeginsWhereItStandsAndLandsExactly),
            ("testTheViewIsMovedTurnedAndScaledWhereItsLayoutPutIt", testTheViewIsMovedTurnedAndScaledWhereItsLayoutPutIt),
            ("testPositiveTurnsSendTheTopAndTheRightEdgeAway", testPositiveTurnsSendTheTopAndTheRightEdgeAway),
        ]
    }

    func testAPropertyTransitionBeginsWhereItStandsAndLandsExactly() throws {
        try onMainActor {
            let clock = TestClock()
            let host = AndroidRenderer.bare(clock: clock)
            var initial = HostPatch(id: .manual("label"), type: .text)
            initial.properties[.opacity] = .number(0.25)
            host.apply(initial)

            var changed = HostPatch(id: .manual("label"), type: .text)
            changed.properties[.opacity] = .number(0.75)
            changed.transitions[.opacity] = HostTransition(animation: .eased(200, .linear))
            host.apply(changed)

            let label = try XCTUnwrap(host.view(id: .manual("label")))
            XCTAssertEqual(label.opacity, 0.25, accuracy: 1e-6)

            clock.now = 100
            host.frame()
            XCTAssertEqual(label.opacity, 0.5, accuracy: 1e-6)

            clock.now = 200
            host.frame()
            XCTAssertEqual(label.opacity, 0.75, accuracy: 1e-6)
            XCTAssertFalse(host.runtime.describedMotion.isActive)
        }
    }

    func testTheViewIsMovedTurnedAndScaledWhereItsLayoutPutIt() throws {
        try onMainActor {
            let host = AndroidRenderer.running {
                VStack {
                    Text("turned")
                        .offset(x: 10)
                        .rotationEffect(30)
                        .scaleEffect(2)
                        .scaleEffect(x: 1.5)
                        .pivotX(0)
                }
            }
            host.layOut()
            let label = try XCTUnwrap(host.views(AndroidLabelView.self).first)

            XCTAssertEqual(Java.callFloat(label.reference, TestJava.getTranslationX), 20, "ten points at two pixels a point")
            XCTAssertEqual(Java.callFloat(label.reference, TestJava.getRotation), 30)
            XCTAssertEqual(Java.callFloat(label.reference, TestJava.getScaleX), 3)
            XCTAssertEqual(Java.callFloat(label.reference, TestJava.getScaleY), 2)
            XCTAssertEqual(Java.callFloat(label.reference, TestJava.getPivotX), 0)
            XCTAssertEqual(label.frame.x, 0, "the layout's place stays where the layout put it")
        }
    }

    /// SwiftOmniUI's turns: a positive `rotationX` sends the top away, a positive `rotationY` the right edge.
    func testPositiveTurnsSendTheTopAndTheRightEdgeAway() {
        onMainActor {
            let host = AndroidRenderer.running {
                VStack {
                    Text("tipped").frame(width: 100).frame(height: 100).rotation3DEffect(x: 30)
                    Text("turned").frame(width: 100).frame(height: 100).rotation3DEffect(y: 30)
                }
            }
            host.layOut()
            let labels = host.views(AndroidLabelView.self)

            // A far edge is drawn shorter: its corners come in towards the middle.
            let tipped = labels[0].drawn([(0, 0), (0, 200)])
            XCTAssertGreaterThan(tipped[0].0, tipped[1].0, "the top edge is the shorter one")
            let turned = labels[1].drawn([(0, 0), (200, 0)])
            XCTAssertGreaterThan(turned[1].1, turned[0].1, "the right edge is the shorter one")
        }
    }
}
