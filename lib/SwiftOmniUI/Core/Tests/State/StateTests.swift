//
//  StateTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

// State owns, Binding borrows.

import Foundation
import XCTest
@_spi(Host) @testable import SwiftOmniUICore

private struct Owner {
    @State var counter = 0
    @State var name = ""

    func borrower() -> Borrower { Borrower(counter: $counter, name: $name) }
}

/// A plain value with more than one field in it, to lend one field of.
private struct Profile {
    var name = "unnamed"
    var age = 30
}

private struct Settings {
    @State var profile = Profile()

    /// What `TextField($profile.name)` would be given.
    var name: Binding<String> { $profile.name }
}

private struct Borrower {
    @Binding var counter: Int
    @Binding var name: String

    /// Not mutating, because a view cannot be: the box is what changes.
    func bump() {
        counter += 1
        name = "typed"
    }
}

/// A view that OWNS its state - rebuilt on every render, like any view, which
/// is exactly what the differ has to see through.
private struct Counter: View {
    @State var count = 0

    var body: some View {
        Button("Count: \(count)").onClicked { count += 1 }
    }
}

/// A different kind of view at the same place, which must NOT inherit
/// Counter's state.
private struct Timer: View {
    @State var count = 100

    var body: some View {
        Button("Tick: \(count)").onClicked { count += 1 }
    }
}

/// A view that stores an unbuilt element IN FRONT OF its own state - the shape
/// a lazy list's layout has, and the one a pairing that went by position got
/// wrong the moment the slot filled.
///
/// The element is stored BARE, without a modifier: a modifier wraps it in a
/// `Node`, which the state walk stops at, and a slot holding a node has no
/// state to shift.
private struct Shelf: View {
    /// What sits above the count, when anything does.
    let extra: Element?

    @State var count = 0

    var body: some View {
        VStack {
            if let extra {
                extra
            }

            Button("Shelf: \(count)").onClicked { count += 1 }
        }
    }
}

/// A page whose state is read BESIDE its content - the title and the view on
/// the navigation bar hang off the page, not under it - written into the
/// page's session as it comes into the tree: the title again whenever the
/// query moves, and the view on the bar holding the query's own binding.
private struct QueryPage: View {
    @Environment private var page: PageSession
    @State var query = ""

    var body: some View {
        Text(query)
            .onAppear {
                page.title = "Results: \(query)"
                page.titleView = SearchField($query).placeholder("Type here")
            }
            .onChange(of: query) { page.title = "Results: \(query)" }
    }
}

/// A page whose title is written from what it was given - as it comes into the
/// tree, and again when that moves - and written nil once it has held a value:
/// the shape EVERY optional property of a page and a window has,
/// `title.map { … }`, and the one whose clearing must not take the state under
/// it down.
private struct TitledPage: View {
    @Environment private var page: PageSession
    let titled: Bool

    var body: some View {
        Counter()
            .onAppear { page.title = titled ? "Named" : nil }
            .onChange(of: titled) { page.title = titled ? "Named" : nil }
    }
}

/// How many times a closure was built - a class, so a closure the view keeps
/// can count into it.
private final class Builds {
    var count = 0
}

/// A view whose content is one read the test chooses.
private struct Shown: View {
    let read: () -> Void

    init(_ read: @escaping () -> Void) {
        self.read = read
    }

    var body: some View {
        read()
        return Text("shown")
    }
}

@MainActor final class StateTests: XCTestCase {
    /// Touches the shared renderer, whose init installs the UI thread's
    /// executor before any task of this suite can be made - see UIThread.swift.
    override func setUp() {
        super.setUp()
        Renderer.shared.clearInvalidation()
    }

    func testAdoptingABoxSharesItsStorageBothWays() {
        let old = State(1)
        let fresh = State(0)

        fresh.adopt(from: old)

        old.wrappedValue = 5
        XCTAssertEqual(fresh.get(), 5, "a write through last render's box reaches this render")

        fresh.wrappedValue = 7
        XCTAssertEqual(old.get(), 7, "and a handler holding the old box reads the new value")
    }

    func testABindingCanBeBuiltFromAGetterAndASetter() {
        var held = "start"

        let binding = Binding(get: { held }, set: { held = $0 })

        XCTAssertEqual(binding.wrappedValue, "start")

        binding.wrappedValue = "typed"

        XCTAssertEqual(held, "typed", """
            The escape hatch: a binding to something this library does not own. \
            Whether the write asks for a render is then the setter's business - \
            this one owns nothing, so nothing was asked for.
            """)
    }

    func testABindingReachesOnePropertyOfAValue() {
        let owner = Settings()

        let name = owner.name

        XCTAssertEqual(name.wrappedValue, "unnamed")

        name.wrappedValue = "typed"

        XCTAssertEqual(owner.profile.name, "typed", """
            `$profile.name` reads the whole value, writes the property and puts \
            the whole back through the binding - which is what makes it work for \
            a struct as much as for a class.
            """)
        XCTAssertEqual(owner.profile.age, 30, "and leaves the rest of it alone")
    }

    func testStateOnAViewSurvivesTheRebuild() {
        let renders = Renders()

        let first = renders.render(Counter().node)
        renders.fire(first.events?["clicked"] ?? -1)

        // A fresh value, as every render makes one - same identity, same type.
        let second = renders.render(Counter().node, changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(second.props["text"], .string("Count: 1"),
                       "the rebuilt view kept the tapped count")

        renders.fire(first.events?["clicked"] ?? -1)
        let third = renders.render(Counter().node, changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(third.props["text"], .string("Count: 2"),
                       "and keeps on keeping it")
    }

    func testADifferentViewTypeAtTheSamePlaceStartsOver() {
        let renders = Renders()

        let first = renders.render(Counter().node)
        renders.fire(first.events?["clicked"] ?? -1)

        let second = renders.render(Timer().node)

        XCTAssertEqual(second.props["text"], .string("Tick: 100"),
                       "another kind of view starts with its own initial value")
    }

    func testADifferentIdentityStartsOverToo() {
        let renders = Renders()

        let first = renders.render(stack([Counter().id("a").node]))
        renders.fire(first.child("a")?.events?["clicked"] ?? -1)

        let second = renders.render(stack([Counter().id("b").node]))

        XCTAssertEqual(second.child("b")?.props["text"], .string("Count: 0"),
                       "an element the author renamed is a new element, state included")
    }

    func testAViewInsideAViewKeepsItsOwnState() {
        struct Wrapper: View {
            var body: some View {
                VStack { Counter() }
            }
        }

        let renders = Renders()

        let first = renders.render(Wrapper().node)
        renders.fire(first.children.first?.events?["clicked"] ?? -1)

        let second = renders.render(Wrapper().node, changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(second.children.first?.props["text"], .string("Count: 1"))
    }

    func testAStoredViewThatArrivesLeavesTheStateBehindItAlone() {
        let renders = Renders()

        // Nothing on the shelf yet, so its own count is the only state the
        // walk finds.
        let first = renders.render(Shelf(extra: nil).node)
        renders.fire(first.children[0].events?["clicked"] ?? -1)

        // The slot fills, and what it fills with owns state of its own - found
        // FIRST, the property being declared first. Paired by position, the
        // newcomer would take the shelf's count and the shelf would be handed
        // nothing.
        let second = renders.render(Shelf(extra: Counter()).node, changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(second.children.count, 2, "the slot's view and the shelf's own button")
        XCTAssertEqual(second.children[1].props["text"], .string("Shelf: 1"),
                       "the state declared after the slot is still the shelf's own")
    }

    func testAStoredViewThatArrivesStartsAtItsOwnInitialValue() {
        let renders = Renders()

        let first = renders.render(Shelf(extra: nil).node)
        renders.fire(first.children[0].events?["clicked"] ?? -1)

        let second = renders.render(Shelf(extra: Counter()).node, changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(second.children[0].props["text"], .string("Count: 0"),
                       "a path nobody answered last render is state that starts over")

        // And the two are two: moving the newcomer moves nothing else.
        renders.fire(second.children[0].events?["clicked"] ?? -1)

        let third = renders.render(Shelf(extra: Counter()).node, changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(third.children.count, 1,
                       "the shelf's own count did not move, so nothing is said about it")
        XCTAssertEqual(third.children[0].props["text"], .string("Count: 1"))
    }

    /// One BRANCH holding another view type each render - a type-erased
    /// factory inside a stored builder list - is another path: the branch key
    /// alone would hand Timer the count Counter left behind.
    func testABranchHoldingAnotherViewTypeStartsOver() {
        struct Holder: View {
            let parts: any View

            init(@ViewBuilder _ parts: () -> any View) {
                self.parts = parts()
            }

            var body: some View {
                VStack { parts }
            }
        }

        func make(ticking: Bool) -> Holder {
            let branch = true

            return Holder {
                if branch {
                    ticking ? Timer() as any Element : Counter()
                }
            }
        }

        let renders = Renders()

        let first = renders.render(make(ticking: false).node)
        renders.fire(first.children[0].events?["clicked"] ?? -1)

        let second = renders.render(make(ticking: true).node)

        XCTAssertEqual(second.children[0].props["text"], .string("Tick: 100"),
                       "a branch that holds another view type is another path")
    }

    /// A page whose title goes away is NOT built again: the property is named
    /// as cleared, and the counter under it keeps its count and the handler id
    /// the first render gave it.
    func testAPageThatLosesItsTitleKeepsTheStateUnderIt() {
        let renders = Renders()

        let first = renders.settled(Node.page(TitledPage(titled: true)))
        let clicked = first.children[0].events?["clicked"] ?? -1

        XCTAssertEqual(first.props["title"], .string("Named"), "the title the page wrote on its way in")

        renders.fire(clicked)

        let second = renders.settled(
            Node.page(TitledPage(titled: false)), changed: Renderer.shared.pendingChanges)

        XCTAssertFalse(second.replace, "the page is not built again")
        XCTAssertEqual(second.cleared, ["title"], "the property that went away is named instead")

        // The counter was never taken down, so the handler it registered on the
        // FIRST render is still the one it answers to, and the tap it was given
        // still stands.
        renders.fire(clicked)

        let third = renders.settled(
            Node.page(TitledPage(titled: false)), changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(third.children[0].props["text"], .string("Count: 2"))
    }

    /// What a page writes into its session comes from the same boxes its
    /// content reads, AFTER adoption: the view on its bar holds the query's
    /// own binding, and a title written as the query moves says what the
    /// user typed.
    func testStateReadBesideTheContentSeesTheSurvivingValue() throws {
        let renders = Renders()

        let first = renders.settled(Node.page(QueryPage()))
        let slot = first.children.first { $0.type == "TitleView" }
        let search = slot?.children.first
        let handler = try XCTUnwrap(search?.events?[.textChanged])

        renders.fire(handler, with: [.string("alpha")])

        // The title the page writes as the query moves, and the label, both see
        // the typed query; the search bar shows it from the state.
        let second = renders.settled(Node.page(QueryPage()), changed: Renderer.shared.pendingChanges)

        XCTAssertEqual(second.props["title"], .string("Results: alpha"))
        XCTAssertEqual(second.children.first { $0.type == "Text" }?.props["text"],
                       .string("alpha"))
    }

    func testABorrowedValueStaysItsOwnersAcrossRebuilds() {
        struct Borrowing: View {
            @Binding var counter: Int

            var body: some View {
                Button("Count: \(counter)").onClicked { counter += 1 }
            }
        }

        // The owner - what an application is.
        let counter = State(10)
        let renders = Renders()

        let first = renders.render(Borrowing(counter: counter.projectedValue).node)
        renders.fire(first.events?["clicked"] ?? -1)

        XCTAssertEqual(counter.get(), 11, "the write went to the owner, not a copy")

        let second = renders.render(
            Borrowing(counter: counter.projectedValue).node, changed: Renderer.shared.pendingChanges)
        XCTAssertEqual(second.props["text"], .string("Count: 11"))
    }

    func testAWriteThroughABindingReachesTheOwner() {
        let owner = Owner()
        owner.borrower().bump()

        XCTAssertEqual(owner.counter, 1)
        XCTAssertEqual(owner.name, "typed")
    }

    func testAClosureThatOutlivesTheViewStillWrites() {
        let owner = Owner()
        let borrower = owner.borrower()

        // What a button handler is: a closure kept until someone taps.
        let later: () -> Void = { borrower.counter += 10 }
        later()

        XCTAssertEqual(owner.counter, 10)
    }

    func testAWriteAsksForARender() {
        let state = State(0)
        let reader = reading { _ = state.get() }
        Renderer.shared.clearInvalidation()

        state.wrappedValue = 1

        XCTAssertTrue(Renderer.shared.needsRender, "a write marks the tree dirty")
        _ = reader
    }

    /// A write NOBODY reads asks for nothing: no live element read the state,
    /// so nothing on screen could change for it - and it is not even named.
    /// What it costs is the storage's lock and one look at the readers; no
    /// dirty tree, no wake, no walk. See `Renderer.stateChanged`.
    func testAWriteNobodyReadsAsksForNothing() {
        Renderer.shared.clearInvalidation()
        let state = State(0)

        state.wrappedValue = 1

        XCTAssertFalse(Renderer.shared.needsRender, "nobody reads it, so nothing could change")
        XCTAssertTrue(Renderer.shared.pendingChanges.isEmpty, "and it is not even named")
    }

    func testUpdateReadsAndWritesInOneStep() {
        let state = State(5)
        state.update { $0 * 2 }

        XCTAssertEqual(state.get(), 10)
    }
}


extension StateTests {
    /// State is written from ANY thread, whole: a hundred detached tasks each
    /// counting a hundred times through `update` land every count, because
    /// the read, the change and the write happen under one hold of the lock.
    /// The wrapper's `+= 1` is a read and then a write and could not promise
    /// this from two tasks at once - which is what `update` is for.
    func testUpdateFromManyTasksAtOnceCountsEveryOne() async {
        let counter = State(0)
        let reader = reading { _ = counter.get() }

        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 100 {
                group.addTask {
                    await Task.detached {
                        for _ in 0 ..< 100 {
                            counter.update { $0 + 1 }
                        }
                    }.value
                }
            }
        }

        XCTAssertEqual(counter.get(), 10_000)
        XCTAssertTrue(Renderer.shared.needsRender, "and every one of them asked for a render")
        _ = reader
    }

    /// Reads and writes from many threads at once are whole values, never a
    /// mix of two: a value wider than a word is written under the lock, so a
    /// reader sees one write or the other and nothing in between.
    func testAWideValueIsNeverReadTorn() async {
        let wide = State((a: 0, b: 0, c: 0, d: 0))

        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await Task.detached {
                    for n in 1 ... 2_000 { wide.wrappedValue = (n, n, n, n) }
                }.value
                return true
            }

            for _ in 0 ..< 4 {
                group.addTask {
                    await Task.detached {
                        for _ in 0 ..< 2_000 {
                            let read = wide.get()
                            if read.a != read.b || read.b != read.c || read.c != read.d {
                                return false
                            }
                        }
                        return true
                    }.value
                }
            }

            for await whole in group {
                XCTAssertTrue(whole, "a read saw two writes mixed")
            }
        }
    }

    // MARK: - Reading a value the host is moving

    /// Drains the executor - the host's job, here done by hand - until `done`
    /// answers true or `seconds` have passed. Answers whether it happened.
    ///
    /// The one test here that involves real time needs it: a reading booked
    /// for the end of a window is a sleeping Task, and nothing turns the
    /// executor in a test.
    @discardableResult
    private func drain(until done: () -> Bool, within seconds: Double = 3) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)

        while Date() < deadline {
            stateUIRunJobs()

            if done() { return true }

            Thread.sleep(forTimeInterval: 0.002)
        }

        return done()
    }

    /// A WRITE MADE ON THIS SIDE ASKS AT ONCE. An author who writes a value
    /// means it now.
    func testAWriteOnThisSideAsksAtOnce() {
        let shown = State(1.0)
        let reader = reading { _ = shown.get() }

        _ = Renderer.shared.renderHost(baseline: 0)
        XCTAssertFalse(Renderer.shared.needsRender)

        shown.wrappedValue = 0.5
        XCTAssertTrue(Renderer.shared.needsRender)
        _ = Renderer.shared.renderHost(baseline: 0)

        shown.wrappedValue = 0.25
        XCTAssertTrue(Renderer.shared.needsRender, "and the next one, at once as well")
        _ = reader
    }

    /// `@FocusState` is a `@State` the focus speaks through: the walk finds the
    /// box inside the wrapper, a write asks for a render, and `$focused` hands
    /// `.focused(_:)` the `Binding` it takes.
    func testAFocusStateReadsWritesAndLends() {
        let renders = Renders()
        let field = FocusField()

        let first = renders.render(stack([field.node], id: "root"))
        XCTAssertEqual(first.child(.auto(1))?.props["text"], .string("unfocused"))

        field.focused = true
        let patch = renders.revisit(changed: Renderer.shared.pendingChanges)
        XCTAssertEqual(patch.child(.auto(1))?.props["text"], .string("focused"),
                       "a write through the wrapper reaches the reader")
    }

    func testBindingTransactionClearsDescribedStorage() {
        let text = State("")
        let animated = text.projectedValue.transaction(Transaction(animation: .snappy))
        XCTAssertNil(animated.described, "a transaction-bearing binding must write through its closure")
        XCTAssertNotNil(text.projectedValue.described)
    }

    /// `TextField($name)` borrows focus state the way SCE's fields do.
    private struct FocusField: View {
        @FocusState var focused: Bool

        var body: some View {
            ModifiedContent(node: label(focused ? "focused" : "unfocused"))
                .focused($focused)
        }
    }
}
