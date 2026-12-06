// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
import XCTest

/// An element's transition: arriving at a phase's standing and riding back, and
/// leaving kept mounted while its removal plays, reversed where a patch
/// describes it again.
@MainActor
final class DepartureTests: XCTestCase {
    /// A child a patch drops and that was described with a transition keeps its
    /// seat, its components riding to the removal phase; as the last lands it
    /// leaves and the parent drops it.
    func testADropRidesItsRemovalTransitionThenLeaves() throws {
        let (runtime, clock) = Self.stack(transition: .opacity)
        let parent = runtime.tree.root!
        let child = parent.children[0]

        Self.apply(children: [], to: parent.id, in: runtime)
        XCTAssertEqual(parent.children.map(\.id), [.manual("a")], "kept while it goes")
        XCTAssertTrue(child.isDeparting)

        clock.time = 100
        runtime.displayCycle.frame(now: 100)
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity), .number(0.5))

        clock.time = 200
        runtime.displayCycle.frame(now: 200)
        XCTAssertFalse(child.isDeparting)
        XCTAssertEqual(parent.children.map(\.id), [], "gone once it lands")
    }

    func testAnotherWindowArrangementDoesNotDiscardADepartingChild() {
        let (runtime, clock) = Self.stack(transition: .opacity)
        let parent = runtime.tree.root!
        let child = parent.children[0]
        Self.apply(children: [], to: parent.id, in: runtime)
        clock.time = 50
        runtime.displayCycle.frame(now: 50)
        Self.apply(children: [], to: parent.id, in: runtime)
        XCTAssertTrue(parent.children.first === child)
        clock.time = 100
        runtime.displayCycle.frame(now: 100)
        XCTAssertEqual(runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity), .number(0.5))
        clock.time = 200
        runtime.displayCycle.frame(now: 200)
        XCTAssertTrue(parent.children.isEmpty)
    }

    func testDuplicateChildKeysRequestResyncBeforeReusingANativeViewTwice() {
        let (runtime, _) = Self.stack(transition: .opacity, room: 120)
        let parent = runtime.tree.root!
        let child = parent.children[0]
        var patch = HostPatch(id: parent.id, type: parent.type)
        let row = HostPatch(id: child.id, type: child.type)
        patch.children = .arranged([row, row])

        let intake = runtime.tree.intake
        XCTAssertFalse(intake.take(patch, generation: 1) {
            runtime.tree.apply($0, complete: false)
        })
        XCTAssertNotNil(intake.lastDrift)
        XCTAssertEqual(parent.children.map(\.mount), [child.mount])

        patch.children = .arranged([row, HostPatch(id: .manual("b"), type: .text)])
        XCTAssertTrue(intake.take(patch, generation: 2) {
            runtime.tree.apply($0, complete: true)
        })
        XCTAssertEqual(parent.children.map(\.id), [.manual("a"), .manual("b")])
        XCTAssertTrue(parent.children.first === child)
    }

    /// A child without a transition still leaves at once.
    func testADropWithoutATransitionLeavesAtOnce() {
        let (runtime, _) = Self.stack(transition: nil)
        let parent = runtime.tree.root!

        Self.apply(children: [], to: parent.id, in: runtime)
        XCTAssertEqual(parent.children.map(\.id), [])
    }

    /// A patch describing a departing child again reverses its removal: the
    /// running components ride back to where they stand.
    func testADescribedAgainDepartureRidesBack() throws {
        let (runtime, clock) = Self.stack(transition: .opacity)
        let parent = runtime.tree.root!
        let child = parent.children[0]

        Self.apply(children: [], to: parent.id, in: runtime)
        clock.time = 100
        runtime.displayCycle.frame(now: 100)
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity), .number(0.5))

        Self.apply(children: [.manual("a")], to: parent.id, in: runtime)
        XCTAssertFalse(child.isDeparting)
        XCTAssertTrue(parent.children[0] === child, "the same child comes back")

        clock.time = 200
        runtime.displayCycle.frame(now: 200)
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity), .number(0.625),
            "half its ride back, the removal's speed carried")
        XCTAssertEqual(parent.children.map(\.id), [.manual("a")])

        clock.time = 400
        runtime.displayCycle.frame(now: 400)
        XCTAssertNil(runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity))
    }

    /// The transition's own `.animation(_:)` names the law its removal rides.
    func testATransitionsOwnAnimationNamesTheLaw() throws {
        let (runtime, clock) = Self.stack(transition: .opacity.animation(.eased(400, .linear)))
        let child = runtime.tree.root!.children[0]

        Self.apply(children: [], to: runtime.tree.root!.id, in: runtime)
        clock.time = 100
        runtime.displayCycle.frame(now: 100)
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity), .number(0.75),
            "a quarter through its own 400 ms")
    }

    /// A `move` slides by the room the departing view stood in.
    func testAMoveSlidesByTheDepartingRoom() throws {
        let (runtime, clock) = Self.stack(transition: .move(edge: .trailing), room: 120)
        let child = runtime.tree.root!.children[0]

        Self.apply(children: [], to: runtime.tree.root!.id, in: runtime)
        clock.time = 100
        runtime.displayCycle.frame(now: 100)
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .translationX),
            .number(60), "half its 200 ms slide by its room across")
    }

    /// The removal phase measures the room before a surviving sibling's patch
    /// can trigger a new native arrangement.
    func testAMoveUsesTheRoomBeforeTheSiblingPatchArranges() {
        let clock = WoundClock()
        let natives = Natives()
        let runtime = HostRuntime(
            clock: clock, reducesMotion: { false }, makeNative: { _ in natives.make() }, log: { _ in })
        runtime.layoutMotion.applicationMotion = .eased(200, .linear)

        var departing = HostPatch(id: .manual("a"), type: .text)
        departing.properties[.transition] = AnyTransition.move(edge: .trailing).propValue
        var staying = HostPatch(id: .manual("b"), type: .text)
        staying.properties[.text] = .string("before")
        var initial = HostPatch(id: .manual("stack"), type: .vStack)
        initial.children = .arranged([departing, staying])
        runtime.tree.apply(initial, complete: true)

        let child = runtime.tree.root!.children[0]
        natives.views[1].room = Rect(x: 0, y: 0, width: 120, height: 20)
        natives.onApplied = { changed in
            if changed.contains(.text) { natives.views[1].room = Rect(x: 0, y: 0, width: 30, height: 20) }
        }
        var update = HostPatch(id: .manual("stack"), type: .vStack)
        var updatedStaying = HostPatch(id: .manual("b"), type: .text)
        updatedStaying.properties[.text] = .string("after")
        update.children = .arranged([updatedStaying])
        runtime.tree.apply(update, complete: false)

        clock.time = 100
        runtime.displayCycle.frame(now: 100)
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(
                mount: child.mount, property: .translationX),
            .number(60))
    }

    /// An element described with a transition fades in by its insertion phase,
    /// not by the plain opacity crossing.
    func testAnInsertionRidesItsPhaseValuesIn() throws {
        let (runtime, clock) = Self.stack(transition: .blur.combined(with: .scale(scale: 0.8)))
        let child = runtime.tree.root!.children[0]
        let view = FadingViewSpy()

        child.fadeIn(view, room: Rect(x: 0, y: 0, width: 50, height: 30), under: .eased(200, .linear))
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity), .number(0))
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .scaleX), .number(0.8))
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .blur), .number(8))

        clock.time = 100
        runtime.displayCycle.frame(now: 100)
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity), .number(0.5))
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .scaleX), .number(0.9))
        XCTAssertEqual(
            runtime.tree.presentedPropertyValue(mount: child.mount, property: .blur), .number(4))

        clock.time = 200
        runtime.displayCycle.frame(now: 200)
        XCTAssertNil(runtime.tree.presentedPropertyValue(mount: child.mount, property: .opacity))
    }

    /// A described transition is reason enough to fade in.
    func testATransitionedElementFadesIn() {
        let (runtime, _) = Self.stack(transition: .blur)
        let child = runtime.tree.root!.children[0]

        XCTAssertTrue(child.fadesIn(presentsOpacity: false), "the transition carries it")
    }

    /// A stack of one child described with `transition`, on a wound clock whose
    /// animation runs a linear 200 ms; `room` is the room its view stood in.
    private static func stack(
        transition: AnyTransition?, room: Double? = nil
    ) -> (HostRuntime, WoundClock) {
        let clock = WoundClock()
        let natives = Natives()
        let runtime = HostRuntime(
            clock: clock, reducesMotion: { false }, makeNative: { _ in natives.make() }, log: { _ in })
        runtime.layoutMotion.applicationMotion = .eased(200, .linear)

        var child = HostPatch(id: .manual("a"), type: .text)
        if let transition { child.properties[.transition] = transition.propValue }
        var stack = HostPatch(id: .manual("stack"), type: .vStack)
        stack.children = .arranged([child])
        runtime.tree.apply(stack, complete: true)

        if let room { natives.last?.room = Rect(x: 0, y: 0, width: room, height: 20) }
        return (runtime, clock)
    }

    /// A removal the platform plays itself - a native navigation slide - holds the element mounted
    /// without a transition of its own, and only leaves when the platform says its slide landed.
    func testAPlatformOwnedDepartureHoldsUntilThePlatformLandsIt() throws {
        let (runtime, slide) = Self.held()
        let parent = runtime.tree.root!
        let page = parent.children[0]

        Self.apply(children: [], to: parent.id, in: runtime)
        XCTAssertTrue(page.isDeparting, "the platform took the removal")
        XCTAssertEqual(parent.children.map(\.id), [.manual("a")], "kept while the slide runs")
        XCTAssertTrue(slide.registered, "the platform registered its landing")
        XCTAssertFalse(slide.landed, "registering must not run the animation nor call finished on the spot")
    }

    /// The platform's slide landing closes the parent's seat and leaves the element.
    func testAPlatformLandingClosesAndLeaves() throws {
        let (runtime, slide) = Self.held()
        let parent = runtime.tree.root!
        let page = parent.children[0]
        Self.apply(children: [], to: parent.id, in: runtime)

        slide.finish()
        XCTAssertFalse(page.isDeparting)
        XCTAssertTrue(parent.children.isEmpty, "gone once the platform lands it")
    }

    /// A patch describing the element again rides the platform's departure back: it drops the registration,
    /// and a late landing of the old one touches nothing.
    func testAPlatformOwnedDepartureRidesBack() throws {
        let (runtime, slide) = Self.held()
        let parent = runtime.tree.root!
        let page = parent.children[0]
        Self.apply(children: [], to: parent.id, in: runtime)
        XCTAssertTrue(page.isDeparting)

        Self.apply(children: [.manual("a")], to: parent.id, in: runtime)
        XCTAssertFalse(page.isDeparting)
        XCTAssertTrue(slide.canceled, "the platform was told to drop its departure")
        XCTAssertTrue(parent.children.contains { $0.id == .manual("a") }, "the page comes back")

        slide.finish()
        XCTAssertFalse(page.isDeparting, "a late landing of the rode-back slide does nothing")
        XCTAssertTrue(parent.children.contains { $0.id == .manual("a") })
    }

    /// A stack of one child on a runtime whose page native owns departures natively; the child's native is the
    /// last made, returned alongside it.
    private static func held() -> (HostRuntime, NativeSlide) {
        let clock = WoundClock()
        let holder = SlideHolder()
        let runtime = HostRuntime(
            clock: clock, reducesMotion: { false }, makeNative: { _ in holder.make() }, log: { _ in })
        let child = HostPatch(id: .manual("a"), type: .text)
        var stack = HostPatch(id: .manual("stack"), type: .vStack)
        stack.children = .arranged([child])
        runtime.tree.apply(stack, complete: true)
        return (runtime, holder.last!)  // the page (child) native, made after the stack's own
    }

    /// The children `stack` next says it has, by id alone.
    private static func apply(children: [ElementId], to stack: ElementId, in runtime: HostRuntime) {
        var patch = HostPatch(id: stack, type: .vStack)
        patch.children = .arranged(children.map { HostPatch(id: $0, type: .text) })
        runtime.tree.apply(patch, complete: false)
    }
}

/// The native halves a runtime hands out, the last one findable.
@MainActor
private final class Natives {
    private(set) var last: TransitionNative?
    var views: [TransitionNative] = []
    var onApplied: ((Set<Prop>) -> Void)?
    func make() -> any NativeElement {
        let view = TransitionNative()
        view.onApplied = { [weak self] changed in self?.onApplied?(changed) }
        views.append(view)
        last = view
        return view
    }
}

/// Unlike the ordinary no-view fixture, this native half advertises the
/// transition properties whose presentation these tests actually exercise.
@MainActor
private final class TransitionNative: NativeElement {
    let presentsView = true
    var room: Rect?
    var onApplied: ((Set<Prop>) -> Void)?
    var departingRoom: Rect? { room }
    func standingValue(_ property: Prop) -> HostValue? { nil }
    func animates(_ property: Prop) -> Bool {
        property == .blur || TransitionSurface.presentsDrawing(property)
    }
    func applied(changed: Set<Prop>, wasDescribed: Bool) { onApplied?(changed) }
    func presentFrame(_ changed: Set<Prop>) {}
    func arrangeChildren() {}
    func leave() {}
}

/// The page natives a runtime hands out; the last one findable.
@MainActor
private final class SlideHolder {
    private(set) var last: NativeSlide?
    func make() -> any NativeElement {
        let slide = NativeSlide()
        last = slide
        return slide
    }
}

/// A native half that owns its removal the way a platform navigation slide does: it takes the departure,
/// holds a landing to fire when its own animation is done, and forgets it where the departure rides back.
@MainActor
private final class NativeSlide: NativeElement {
    let presentsView = true
    var registered = false
    private(set) var landed = false
    private(set) var canceled = false
    private var finished: (() -> Void)?

    func beginNativeDeparture(_ finished: @escaping () -> Void) -> Bool {
        registered = true
        self.finished = finished
        return true
    }
    func cancelNativeDeparture() {
        canceled = true
        finished = nil
    }
    /// Fires the platform's slide landing, as a completion callback would once its animation is done.
    func finish() {
        let done = finished
        finished = nil
        done?()
    }

    func standingValue(_ property: Prop) -> HostValue? { nil }
    func animates(_ property: Prop) -> Bool { false }
    func applied(changed: Set<Prop>, wasDescribed: Bool) {}
    func presentFrame(_ changed: Set<Prop>) {}
    func arrangeChildren() {}
    func leave() {}
}

/// A view that only stands somewhere.
@MainActor
private final class FadingViewSpy: FadingView {
    var isShown = true
    var opacity = 1.0
    func setShown(_ shown: Bool) { isShown = shown }
    func setOpacity(_ opacity: Double) { self.opacity = opacity }
}

/// A clock whose time the test sets.
@MainActor
private final class WoundClock: FrameClock {
    var time = 0.0
    lazy var now: () -> Double = { [unowned self] in self.time }
    var held = false
    var onFrame: ((Double) -> Void)?
}
