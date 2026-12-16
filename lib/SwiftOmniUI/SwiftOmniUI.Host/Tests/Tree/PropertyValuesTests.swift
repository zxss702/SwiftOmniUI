//
//  PropertyValuesTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
import XCTest

/// The value a mounted element's property presents: a bound state's lanes as the value the property carries, and
/// where an animation of the property starts.
@MainActor
final class PropertyValuesTests: XCTestCase {
    /// A property the toolkit animates, given a value for the first time, starts from its resting value: no
    /// margin, no turn, a scale of one, a corner radius of the target's shape.
    func testAPropertyFirstAnimatedStartsAtItsNeutralValue() throws {
        let runtime = HostRuntime(
            clock: StillClock(), reducesMotion: { false }, makeNative: { _ in AnimatingView() }, log: { _ in })
        runtime.tree.apply(HostPatch(id: .manual("box"), type: .colorPicker), complete: true)
        let targets: [Prop: HostValue] = [
            .padding: .numbers([8, 8, 8, 8]), .rotation: .number(90), .scale: .number(3),
            .cornerRadius: .numbers([4, 4, 4, 4]),
        ]
        var moved = HostPatch(id: .manual("box"), type: .colorPicker)
        moved.properties = targets
        moved.transitions = targets.mapValues { _ in HostTransition(animation: .eased(200, .linear)) }

        runtime.tree.apply(moved, complete: false)

        let box = try XCTUnwrap(runtime.tree.root)
        XCTAssertEqual(box.value(.padding), .numbers([0, 0, 0, 0]))
        XCTAssertEqual(box.value(.rotation), .number(0))
        XCTAssertEqual(box.value(.scale), .number(1))
        XCTAssertEqual(box.value(.cornerRadius), .numbers([0, 0, 0, 0]))

        runtime.describedMotion.follow(runtime.animator.advance(to: 100))
        XCTAssertEqual(box.value(.padding), .numbers([4, 4, 4, 4]), "and moves from there")
        XCTAssertEqual(box.value(.scale), .number(2))
    }
}

/// A native half that animates every property and reads none off a control.
@MainActor
private final class AnimatingView: NativeElement {
    let presentsView = true
    func standingValue(_ property: Prop) -> HostValue? { nil }
    func animates(_ property: Prop) -> Bool { true }
    func applied(changed: Set<Prop>, wasDescribed: Bool) {}
    func presentFrame(_ changed: Set<Prop>) {}
    func arrangeChildren() {}
    func leave() {}
}
