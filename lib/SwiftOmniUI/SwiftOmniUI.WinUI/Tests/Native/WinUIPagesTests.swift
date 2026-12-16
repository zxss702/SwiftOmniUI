//
//  WinUIPagesTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

final class WinUIPagesTests: XCTestCase {
    private struct HandoffPage: View {
        let events: Received<String>
        @Environment private var page: PageSession

        var body: some View {
            let (page, events) = (self.page, self.events)
            Text("Successor").onChange(of: page.phase) { events.values.append(String(describing: page.phase)) }
        }
    }

    func testRetainedPredecessorPhaseCannotMountTheSuccessorPage() throws {
        try onUIThread {
            let predecessor = WinUIRenderer.running(reducesMotion: true) { Text("Predecessor") }
            let oldWindow = try XCTUnwrap(predecessor.windows.first?.element)
            let baseline = predecessor.runtime.intake.baseline
            XCTAssertGreaterThan(baseline, 0)
            // Queue a toolkit transition on the owned predecessor immediately before replacing it.
            predecessor.runtime.windowStateChanged(oldWindow, minimized: true, activated: false)

            let events = Received<String>()
            let path = State(wrappedValue: [Int]())
            let successor = WinUIRenderer.running(reducesMotion: true) {
                NavigationStack(path.projectedValue) { HandoffPage(events: events) }
                    destination: { _ in Text("Pushed") }
            }
            successor.settle { events.values.count >= 2 }
            XCTAssertEqual(events.values, ["appearing", "navigatedTo"])
            XCTAssertEqual(predecessor.runtime.intake.baseline, baseline, "the retained old pump did not consume a successor patch")
            XCTAssertFalse(predecessor.runtime.tree.root === successor.runtime.tree.root)
        }
    }

    func testToolbarSpacerMovesToNativePrimaryRoomAndLeavesItsNeighbors() throws {
        try onUIThread {
            let placement = State(wrappedValue: ToolbarItemPlacement.overflow)
            let show = State(wrappedValue: true)
            let host = WinUIRenderer.running(reducesMotion: true) {
                Text("Toolbar contents").toolbar {
                    ToolbarItem(placement: .navigation) { Button("Leading") {} }
                    ToolbarItem(placement: .primaryAction) { Button("Before") {} }
                    if show.wrappedValue { ToolbarSpacer(.fixed, placement: placement.wrappedValue) }
                    ToolbarItem(placement: .primaryAction) { Button("After") {} }
                    ToolbarItem(placement: .overflow) { Button("Overflow") {} }
                }
            }
            let window = try XCTUnwrap(host.window)
            let content = try XCTUnwrap(window.content)
            let siblings = host.views(WinUIButtonView.self)
            XCTAssertEqual(siblings.count, 4)
            let handles = siblings.map(\.handle)
            @MainActor func nativeSurface() -> String {
                WinUIStrings.read {
                    swiftomniui_winui_read(window.titleBar.handle, "toolbarSpacerSurface", $0, $1)
                }
            }
            @MainActor func assertSurface(_ expected: String) {
                host.settle { nativeSurface() == expected }
                XCTAssertEqual(nativeSurface(), expected)
                let live = host.views(WinUIButtonView.self)
                XCTAssertTrue(siblings.allSatisfy { old in live.contains { $0 === old } })
                XCTAssertEqual(siblings.map(\.handle), handles)
            }
            assertSurface("overflow")
            placement.wrappedValue = .primaryAction
            assertSurface("primary")
            window.request(WindowFrame(width: 800))
            host.settle { abs(content.laidOutFrame.width - 800) < 1 }
            XCTAssertEqual(content.laidOutFrame.width, 800, accuracy: 1)
            assertSurface("primary")
            show.wrappedValue = false
            assertSurface("none")
        }
    }

    func testSidebarTogglesKeepLazyStackAndGridVisibleWithoutScrolling() throws {
        try onUIThread {
            for grid in [false, true] {
                let open = State(wrappedValue: true)
                let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                    NavigationSplitView(open.projectedValue) {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(0..<60) { Text("Sidebar \($0)").frame(height: 28) }
                            }.id("sidebar-rows")
                        }
                    } detail: {
                        ScrollView {
                            if grid {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 0) {
                                    ForEach(0..<120) { Text("Detail \($0)").frame(height: 36) }
                                }.id("detail-rows")
                            } else {
                                LazyVStack(spacing: 0) {
                                    ForEach(0..<120) { Text("Detail \($0)").frame(height: 36) }
                                }.id("detail-rows")
                            }
                        }
                    }
                }
                let sidebar = try XCTUnwrap(host.views(WinUILazyView.self).first {
                    $0.sourceElement?.id == .manual("sidebar-rows")
                })
                let detail = try XCTUnwrap(host.views(WinUILazyView.self).first {
                    $0.sourceElement?.id == .manual("detail-rows")
                })
                for shown in [false, true, false, true] {
                    open.wrappedValue = shown
                    host.runtime.pump.turn()
                    // Drain native layout and its realization handoff; no user
                    // input or scroll event is supplied to repair the window.
                    host.layOut()
                    WinUIDoorbell.commitPending()
                    host.layOut()
                    WinUIDoorbell.commitPending()
                    host.layOut()
                    XCTAssertTrue(host.views(WinUILazyView.self).contains { $0 === sidebar })
                    XCTAssertTrue(host.views(WinUILazyView.self).contains { $0 === detail })
                    for lazy in shown ? [sidebar, detail] : [detail] {
                        XCTAssertFalse(lazy.isWaitingForViewport)
                        XCTAssertFalse(lazy.mounted.isEmpty)
                        XCTAssertNotNil(lazy.span)
                        for (identity, item) in lazy.mounted where !item.departing {
                            XCTAssertNotNil(lazy.measured[identity])
                            XCTAssertEqual(lazy.measuredRevisions[identity], item.view.measurementRevision)
                            XCTAssertGreaterThan(item.view.laidOutFrame.width, 0)
                            XCTAssertGreaterThan(item.view.laidOutFrame.height, 0)
                        }
                    }
                }
            }
        }
    }

    /// Hiding the toolbar removes its native row, while the complete client area keeps the window's own colour.
    func testHiddenWindowToolbarUsesTheFullClientAreaAndRestoresDynamically() throws {
        try onUIThread {
            let visible = State(wrappedValue: false)
            // Use authored sRGB colors; semantic .red and .blue are adaptive
            // tokens and cannot supply packed ARGB until the host resolves them.
            let background = State(wrappedValue: Color("#FF0000"))
            let host = WinUIRenderer.running(reducesMotion: true) {
                HStack(spacing: 0) {
                    Text("Recent").frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider().frame(maxHeight: .infinity)
                    Text("Welcome").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: 480, height: 320)
                .windowBackground(background.wrappedValue)
                .toolbarVisibility(visible.wrappedValue ? .visible : .hidden, for: .windowToolbar)
            }
            let window = try XCTUnwrap(host.window)
            let content = try XCTUnwrap(window.content)
            var color: UInt32 = 0
            XCTAssertTrue(swiftomniui_winui_window_background(window.handle, &color))
            XCTAssertEqual(color, 0xFFFF0000)
            XCTAssertFalse(window.titleBarStands)
            XCTAssertEqual(window.chromeHeight, 0)
            XCTAssertEqual(content.origin.y, 0, accuracy: 1, "no invisible caption row above the content")
            XCTAssertEqual(content.frame.height, window.contentSize.height, accuracy: 1)

            visible.wrappedValue = true
            background.wrappedValue = Color("#0000FF")
            host.runtime.pump.turn()
            host.layOut()
            XCTAssertTrue(window.titleBarStands)
            XCTAssertGreaterThan(window.chromeHeight, 0)
            XCTAssertEqual(content.origin.y, window.chromeHeight, accuracy: 1)
            XCTAssertTrue(swiftomniui_winui_window_background(window.handle, &color))
            XCTAssertEqual(color, 0xFF0000FF)

            visible.wrappedValue = false
            host.runtime.pump.turn()
            host.layOut()
            XCTAssertEqual(content.origin.y, 0, accuracy: 1)
            XCTAssertTrue(window.content === content, "changing chrome keeps the content identity")
            window.setBackground(nil)
            XCTAssertFalse(swiftomniui_winui_window_background(window.handle, &color), "no authored root brush")
        }
    }

    /// The detail and a row that requests the available width use the room beside the sidebar.
    /// An ordinary HStack containing only intrinsic content still hugs that content.
    func testADetailBesideTheSidebarTakesTheRoomBesideIt() throws {
        try onUIThread {
            let open = State(wrappedValue: true)
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                NavigationSplitView(open.projectedValue) {
                    TitledPage(title: "Menu")
                } detail: {
                    ScrollView {
                        VStack {
                            HStack { Text("row") }.id("intrinsic-row")
                            HStack { Text("row").frame(maxWidth: .infinity) }.id("full-row")
                        }
                    }
                }
            }
            let window = try XCTUnwrap(host.window)
            let split = try XCTUnwrap(host.views(WinUISplitView.self).first)
            let scroller = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let intrinsic = try XCTUnwrap(host.views(WinUIStackView.self).first {
                $0.sourceElement?.id == .manual("intrinsic-row")
            })
            let row = try XCTUnwrap(host.views(WinUIStackView.self).first {
                $0.sourceElement?.id == .manual("full-row")
            })
            let nativeDetail = scroller.layoutHandle
            let nativeRow = row.layoutHandle
            window.titleBar.chose(-2)
            host.runtime.pump.turn()
            window.titleBar.chose(-2)
            host.runtime.pump.turn()
            host.layOut()

            XCTAssertTrue(open.wrappedValue)
            XCTAssertTrue(host.views(WinUIScrollView.self).contains { $0 === scroller })
            XCTAssertTrue(host.views(WinUIStackView.self).contains { $0 === row })
            XCTAssertEqual(scroller.layoutHandle, nativeDetail)
            XCTAssertEqual(row.layoutHandle, nativeRow)
            var detailOrigin = [0.0, 0.0]
            XCTAssertTrue(swiftomniui_winui_layout_offset(nativeDetail, split.layoutHandle, &detailOrigin))
            XCTAssertGreaterThan(detailOrigin[0], 0, "the sidebar occupies room beside the detail")
            @MainActor func actualWidth(_ view: WinUIView) -> Double {
                var native = [Double](repeating: 0, count: 4)
                swiftomniui_winui_frame(view.layoutHandle, &native)
                return native[2]
            }
            let detailWidth = actualWidth(scroller)
            XCTAssertGreaterThan(detailWidth, 0)
            XCTAssertEqual(detailOrigin[0] + detailWidth, actualWidth(split), accuracy: 1)
            XCTAssertEqual(actualWidth(row), detailWidth, accuracy: 1)
            XCTAssertGreaterThan(actualWidth(intrinsic), 0)
            XCTAssertLessThan(actualWidth(intrinsic), detailWidth)
        }
    }

    /// The sidebar's page stands in the pane's height from the first start: a footer under a scroller of many rows
    /// stands inside the window. WinUI lays the pane's content out once in a row sized to what it holds, before the
    /// relay gives that row the pane's height; a SwiftOmniUI layout inside kept the places of that first layout, and the
    /// footer stood below the window until the pane was closed and opened again.
    func testTheSidebarsFooterStandsInTheWindowFromTheFirstStart() throws {
        try onUIThread {
            let open = State(wrappedValue: true)
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                NavigationSplitView(open.projectedValue) {
                    Grid {
                        ScrollView {
                            VStack { ForEach(0..<60, id: \.self) { Text("row \($0)") } }
                        }
                        Text("footer").gridRow(1)
                    }
                    .rows(.fill, .auto)
                } detail: {
                    Text("detail")
                }
            }
            for _ in 0..<20 { host.step() }
            host.layOut()

            let split = try XCTUnwrap(host.views(WinUISplitView.self).first)
            let footer = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "footer" })
            XCTAssertGreaterThan(footer.frame.height, 0)
            XCTAssertLessThanOrEqual(
                footer.origin.y + footer.frame.height, split.origin.y + split.frame.height + 1,
                "the footer stands below the window")
        }
    }

    /// A row of tabs marks the tab the view shows as the tabs change, and what the program changes is no choice of the
    /// user's.
    func testTheRowMarksTheTabShownAsTheTabsChange() throws {
        try onUIThread {
            let tabs = State(wrappedValue: [0, 1, 2])
            let tab = State(wrappedValue: 2)
            let host = WinUIRenderer.running {
                TabView(tabs.wrappedValue) { number in Text("Tab \(number)") }.selection(tab.projectedValue)
            }
            let tabbed = try XCTUnwrap(host.views(WinUITabbedView.self).first)
            let row: WinUIView = tabbed.tabsShownByWindow ? try XCTUnwrap(host.window).tabRow : tabbed.row
            XCTAssertEqual(Self.selected(row), 2)

            tabs.wrappedValue = [0, 1]
            host.runtime.pump.turn()
            let now = try XCTUnwrap(host.views(WinUITabbedView.self).first)
            XCTAssertEqual(now.titles.count, 2)
            XCTAssertEqual(Self.selected(row), now.shownIndex, "the row marks the tab shown")
            XCTAssertEqual(tab.wrappedValue, 2, "and no choice of the user's heard")
        }
    }

    /// Tabs pushed onto a stack are its last place and name the window by their own title, in the chrome and in the
    /// window's own name - never by what they show: their pages name their tabs alone.
    func testTabsOnAStackNameTheWindowByTheirOwnTitle() throws {
        try onUIThread {
            let path = State(wrappedValue: [Int]())
            let host = WinUIRenderer.running {
                NavigationStack(path.projectedValue) {
                    TitledPage(title: "Items and Cards")
                } destination: { _ in
                    TabView([1, 2]) { number in TitledPage(title: "Example \(number)") }.title("List")
                }
            }
            let window = try XCTUnwrap(host.window)
            host.settle { Self.words(window.titleBar, "title") == "Items and Cards" }

            path.wrappedValue = [1]
            host.settle { host.views(WinUITabbedView.self).first?.titles == ["Example 1", "Example 2"] }
            XCTAssertEqual(host.views(WinUITabbedView.self).first?.titles, ["Example 1", "Example 2"], "pushed")
            XCTAssertEqual(Self.words(window.titleBar, "title"), "List", "the chrome's title")
            var bytes = [CChar](repeating: 0, count: 64)
            let length = swiftomniui_winui_window_system_title(window.handle, &bytes, Int32(bytes.count))
            XCTAssertEqual(
                String(decoding: bytes.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self),
                "List", "the window's own name")
        }
    }

    /// What the relay reads of `view` as `what`.
    @MainActor
    private static func words(_ view: WinUIView, _ what: String) -> String {
        var bytes = [CChar](repeating: 0, count: 128)
        let length = swiftomniui_winui_read(view.handle, what, &bytes, Int32(bytes.count))
        return String(decoding: bytes.prefix(Int(max(length, 0))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The place of the tab a row marks; -1 for none.
    @MainActor
    private static func selected(_ row: WinUIView) -> Int {
        var bytes = [CChar](repeating: 0, count: 16)
        let length = swiftomniui_winui_read(row.handle, "selected", &bytes, Int32(bytes.count))
        let words = String(decoding: bytes.prefix(Int(max(length, 0))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return Double(words).map { Int($0) } ?? -1
    }

    /// Words on a bar the tree paints stand light on a dark bar and dark on a light one, where the tree writes no
    /// colour for them (`BandWords`) - the title, the way back and the actions alike.
    func testWordsOnAPaintedBarFollowHowDarkItIs() throws {
        try onUIThread {
            let dark = State(wrappedValue: true)
            let (navy, yellow) = (Color("#000080"), Color("#FFE600"))
            let host = WinUIRenderer.running {
                NavigationStack(State(wrappedValue: [Int]()).projectedValue) {
                    Text("Root")
                } destination: { _ in Text("Pushed") }
                    .setValue(BarElementContract.barBackgroundColor, dark.wrappedValue ? navy : yellow)
            }
            let bar = try XCTUnwrap(host.window).titleBar
            XCTAssertEqual(swiftomniui_winui_title_bar_words(bar.handle), 1, "light on navy")

            dark.wrappedValue = false
            host.settle { swiftomniui_winui_title_bar_words(bar.handle) == 2 }
            XCTAssertEqual(swiftomniui_winui_title_bar_words(bar.handle), 2, "dark on yellow, once the colour travelled")
        }
    }

    /// The chrome keeps the window's own buttons their room once, at the scale the window stands at: WinUI's title
    /// bar keeps it in pixels as though they were DIPs, which at 200% stands its actions a caption's width short of
    /// the bar's end.
    func testTheChromeKeepsTheCaptionButtonsTheirRoomOnce() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                NavigationStack(State(wrappedValue: [Int]()).projectedValue) {
                    TitledPage(title: "Home", actions: [ToolbarItem("Inspector")])
                } destination: { _ in Text("Pushed") }
            }
            let bar = try XCTUnwrap(host.window).titleBar
            var (kept, room) = (-1.0, 0.0)
            host.settle {
                swiftomniui_winui_title_bar_caption_room(bar.handle, &kept, &room)
                return kept >= 0 && room > 0
            }
            XCTAssertGreaterThan(room, 0, "the window has its own buttons")
            XCTAssertEqual(kept, room, accuracy: 0.5, "the room kept is theirs")
        }
    }

    /// A sidebar taller than the window scrolls: its scroller stands in the room the pane has, shorter than what it
    /// holds.
    func testASidebarTallerThanTheWindowScrolls() throws {
        try onUIThread {
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                NavigationSplitView(State(wrappedValue: true).projectedValue) {
                    ScrollView {
                        VStack { ForEach(Array(0..<100), id: \.self) { number in Text("Row \(number)") } }
                    }
                } detail: {
                    Text("Detail")
                }
            }
            host.layOut()
            let scroller = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let rows = try XCTUnwrap(host.views(WinUIStackView.self).first)
            host.settle { scroller.frame.height > 0 && scroller.frame.height < rows.frame.height }

            XCTAssertGreaterThan(scroller.frame.height, 0)
            XCTAssertLessThan(scroller.frame.height, rows.frame.height, "the rows run past the scroller: it scrolls")
        }
    }

    /// A tabbed view in a split view's detail stands its tabs across the detail, beside the sidebar.
    func testATabbedDetailStandsItsTabsAcrossTheDetail() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                NavigationSplitView(State(wrappedValue: true).projectedValue) {
                    TitledPage(title: "Menu")
                } detail: {
                    TabView([0, 1]) { number in TitledPage(title: "Tab \(number)") }
                }
            }
            let window = try XCTUnwrap(host.window)
            let split = try XCTUnwrap(host.views(WinUISplitView.self).first)
            XCTAssertFalse(window.tabsStandInWindow)
            XCTAssertTrue(split.detailRow === window.tabRow)
        }
    }
}

/// A page with a title, maybe a log of its phases, the actions it puts on the window's chrome, and whether it hides
/// its navigation bar.
private struct TitledPage: View {
    let title: String
    var log: Received<String>? = nil
    var actions: [ToolbarItem] = []
    var hidesBar = false

    @Environment private var page: PageSession

    var body: some View {
        let log = self.log
        let title = self.title
        let page = self.page

        return Text(title)
            .onAppear {
                page.title = title
                page.toolbarItems = actions
                if hidesBar { page.hasNavigationBar = false }
            }
            .onChange(of: page.phase) { log?.values.append("\(title) \(page.phase)") }
    }
}
