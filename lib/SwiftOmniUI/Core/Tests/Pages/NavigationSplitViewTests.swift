//
//  NavigationSplitViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/7.
//

// The flyout, as Swift describes it.
//
// A NavigationSplitView puts two pages in the patch - the pane and the page under it,
// each wearing the identity of its half - and whether the pane is showing as
// one property. Coming back there is one report, and it says what is true now.

import XCTest
@_spi(Host) @testable import SwiftOmniUICore

/// The pane. A page like any other, which is the whole point - and it carries
/// a title, written as it comes into the tree, so the pane arrives with one.
private struct MenuPage: View {
    @Environment private var page: PageSession
    @Binding var section: String
    @Binding var menu: Bool

    var body: some View {
        VStack {
            Button("Today").onClicked {
                section = "today"
                menu = false
            }
            Button("Archive").onClicked {
                section = "archive"
                menu = false
            }
        }
        .onAppear { page.title = "Sections" }
    }
}

/// The page under the pane, named for the section it shows - as it comes into
/// the tree, and again whenever it is handed another.
private struct DetailPage: View {
    @Environment private var page: PageSession
    let section: String

    var body: some View {
        ModifiedContent(node: label(section))
            .onAppear { page.title = section }
            .onChange(of: section) { page.title = section }
    }
}

/// The flyout under test, over whatever state is lent to it.
private func flyout(
    _ menu: Binding<Bool>,
    _ section: Binding<String>
) -> NavigationSplitView {
    NavigationSplitView(menu) {
        MenuPage(section: section, menu: menu)
    } detail: {
        DetailPage(section: section.wrappedValue)
    }
}

@MainActor final class NavigationSplitViewTests: XCTestCase {
    // MARK: - What goes out

    /// Two children, each wearing the identity of its half - so a patch about
    /// one of them can never be taken for the other.
    func testTheTwoHalvesAreTheChildren() {
        let menu = State<Bool>(false)
        let section = State<String>("today")

        let patch = Renders().settled(flyout(menu.projectedValue, section.projectedValue).node)

        XCTAssertEqual(patch.type, "NavigationSplitView")
        XCTAssertEqual(patch.children.map { $0.id }, [.manual("sidebar"), .manual("detail")])
        XCTAssertEqual(patch.children.map { $0.props["title"] },
                       [.string("Sections"), .string("today")])
    }

    /// Whether the pane is showing is a property, and it is the binding's
    /// value - nothing else says it, so there is nothing to disagree.
    func testWhetherItIsPresentedIsTheBindingsValue() {
        let menu = State<Bool>(true)
        let section = State<String>("today")

        let node = flyout(menu.projectedValue, section.projectedValue).node.built

        XCTAssertEqual(node.props["isSidebarVisible"], .bool(true))
    }

    /// Opening it from code is assigning the binding, and what goes out is one
    /// property - the pages themselves did not change.
    func testOpeningItIsAssigningTheBinding() {
        let menu = State<Bool>(false)
        let section = State<String>("today")
        let renders = Renders()

        renders.settled(flyout(menu.projectedValue, section.projectedValue).node)

        menu.wrappedValue = true
        let patch = renders.settled(flyout(menu.projectedValue, section.projectedValue).node)

        XCTAssertEqual(patch.props["isSidebarVisible"], .bool(true))
        XCTAssertTrue(patch.children.isEmpty)
    }

    /// A row in the pane is a Button whose handler writes state - here two
    /// writes, "show this section" and "close the menu", which is why the
    /// library ships no flyout item type at all.
    func testARowIsAButtonThatWritesState() {
        let menu = State<Bool>(true)
        let section = State<String>("today")
        let renders = Renders()

        let patch = renders.settled(flyout(menu.projectedValue, section.projectedValue).node)

        let archive = patch.child("sidebar")?.children.first?.children.last
        XCTAssertTrue(renders.fire(archive?.events?["clicked"] ?? -1))

        XCTAssertEqual(section.wrappedValue, "archive")
        XCTAssertFalse(menu.wrappedValue, "and the pane closed itself on the way")

        // Which the next render says in one message: the detail page changed
        // and the pane is no longer showing.
        let next = renders.settled(flyout(menu.projectedValue, section.projectedValue).node)

        XCTAssertEqual(next.props["isSidebarVisible"], .bool(false))
        XCTAssertEqual(next.child("detail")?.props["title"], .string("archive"))
    }

    // MARK: - The contract a host reads

    /// The whole thing: a pane with two rows, a detail page that is a whole
    /// navigation stack, and the pane showing.
    func testAPaneAndAStackArriveAsTheSplitsTwoPages() throws {
        let menu = State<Bool>(true)
        let section = State<String>("today")
        let path = State<[Int]>([1])

        let tree = NavigationSplitView(menu.projectedValue) {
            MenuPage(section: section.projectedValue, menu: menu.projectedValue)
        } detail: {
            NavigationStack(path.projectedValue) {
                DetailPage(section: "today")
            } destination: { depth in
                DetailPage(section: "level \(depth)")
            }
            .title("Diary")
            .setValue(BarElementContract.barBackgroundColor, Color("#512BD4"))
        }
        .node

        // As the message that brings the pages carries them - with the title
        // each wrote into its session on the way in.
        let split = Renders().settled(tree)

        XCTAssertEqual(split.props, ["isSidebarVisible": .bool(true)])
        XCTAssertEqual(split.eventNames, ["isSidebarVisibleChanged"])
        XCTAssertEqual(split.arrangement, [.manual("sidebar"), .manual("detail")])

        let pane = try XCTUnwrap(split.child("sidebar"))
        XCTAssertEqual(pane.props["title"], .string("Sections"))
        XCTAssertEqual(pane.subtree.filter { $0.type == .button }.map { $0.props["text"] },
                       [.string("Today"), .string("Archive")])

        let detail = try XCTUnwrap(split.child("detail"))
        XCTAssertEqual(detail.type, .navigationStack)
        XCTAssertEqual(detail.props["title"], .string("Diary"))
        XCTAssertEqual(detail.arrangement, [.manual("root"), .manual("0/1")])
        XCTAssertEqual(detail.children.map { $0.props["title"] }, [.string("today"), .string("level 1")])
    }

    // MARK: - What comes back

    /// The one report: what is true now. A swipe, a tap outside the pane, the
    /// platform's own button - all of them arrive here.
    func testASwipeWritesTheBinding() {
        let menu = State<Bool>(false)
        let section = State<String>("today")
        let renders = Renders()

        let patch = renders.settled(flyout(menu.projectedValue, section.projectedValue).node)

        XCTAssertTrue(renders.fire(patch.events?["isSidebarVisibleChanged"] ?? -1, with: [.bool(true)]))
        XCTAssertTrue(menu.wrappedValue)
    }

    /// And a report saying what the binding already holds writes nothing -
    /// the rule that keeps a flyout the AUTHOR opened to one render.
    func testAReportOfWhatIsAlreadyTrueWritesNothing() {
        let menu = State<Bool>(true)
        let section = State<String>("today")
        let renders = Renders()

        let patch = renders.settled(flyout(menu.projectedValue, section.projectedValue).node)

        XCTAssertTrue(renders.fire(patch.events?["isSidebarVisibleChanged"] ?? -1, with: [.bool(true)]))

        XCTAssertTrue(menu.wrappedValue)
        XCTAssertTrue(renders.settled(flyout(menu.projectedValue, section.projectedValue).node).isEmpty,
                      "nothing to say after it")
    }

    /// A payload of the wrong shape leaves the binding alone.
    func testAValueOfTheWrongKindLeavesTheBindingAlone() {
        let menu = State<Bool>(false)
        let section = State<String>("today")
        let renders = Renders()

        let patch = renders.settled(flyout(menu.projectedValue, section.projectedValue).node)

        XCTAssertTrue(renders.fire(patch.events?["isSidebarVisibleChanged"] ?? -1,
                                   with: [.string("true")]))
        XCTAssertFalse(menu.wrappedValue)
    }

    // MARK: - Three columns

    /// Three pages, each wearing the identity of its column - the sidebar,
    /// the content, the detail - so a patch about one names it.
    func testTheThreeColumnsAreTheChildren() {
        let visibility = State<NavigationSplitViewVisibility>(.all)

        let patch = Renders().settled(columns(visibility).node)

        XCTAssertEqual(patch.children.map { $0.id },
                       [.manual("sidebar"), .manual("content"), .manual("detail")])
        XCTAssertEqual(patch.props["columnVisibility"], .enumeration(3))
    }

    /// Which columns show is the binding's value - writing it is the one way
    /// the program moves them.
    func testWhichColumnsShowIsTheBindingsValue() {
        let visibility = State<NavigationSplitViewVisibility>(.detailOnly)
        let renders = Renders()

        renders.settled(columns(visibility).node)

        visibility.wrappedValue = .all
        let patch = renders.settled(columns(visibility).node)

        XCTAssertEqual(patch.props["columnVisibility"], .enumeration(3))
    }

    /// The platform's own ways of collapsing a column write what they
    /// settled on back into the binding - the same report
    /// `isSidebarVisibleChanged` makes, said wider.
    func testACollapseWritesTheVisibility() {
        let visibility = State<NavigationSplitViewVisibility>(.all)
        let renders = Renders()

        let patch = renders.settled(columns(visibility).node)

        XCTAssertTrue(renders.fire(patch.events?["columnVisibilityChanged"] ?? -1,
                                   with: [.enumeration(2)]))
        XCTAssertEqual(visibility.wrappedValue, .doubleColumn)
    }

    /// A three-column split with no binding opens showing everything - the
    /// same answer `.automatic` gives on a platform with room.
    func testAnUnboundSplitShowsEveryColumn() {
        let patch = Renders().settled(
            NavigationSplitView {
                DetailPage(section: "sidebar")
            } content: {
                DetailPage(section: "content")
            } detail: {
                DetailPage(section: "detail")
            }
            .node)

        XCTAssertEqual(patch.children.count, 3)
        XCTAssertEqual(patch.props["columnVisibility"], .enumeration(0))
    }

    /// The split under test, over whatever visibility is lent to it.
    private func columns(
        _ visibility: State<NavigationSplitViewVisibility>
    ) -> NavigationSplitView {
        NavigationSplitView(columnVisibility: visibility.projectedValue) {
            DetailPage(section: "sidebar")
        } content: {
            DetailPage(section: "content")
        } detail: {
            DetailPage(section: "detail")
        }
    }
}
