//
//  WinUILeaveTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUIConformance
import XCTest

/// A page whose note a click takes away.
struct NotePage: View {
    @State private var shown = true

    var body: some View {
        VStack {
            if shown {
                Text("note")
            }
            Button("Hide")
                .onClicked { shown = false }
        }
    }
}

final class WinUILeaveTests: XCTestCase {
    /// An element that leaves the tree lets go of its WinUI element: Swift holds one view fewer.
    func testAViewIsLetGoOfWhenItsElementLeaves() throws {
        try onUIThread {
            let host = WinUIRenderer.running { NotePage() }
            let before = WinUIView.liveCount
            XCTAssertEqual(host.views(WinUILabelView.self).map(\.text), ["note"])

            try XCTUnwrap(host.views(WinUIButtonView.self).first).invoke()
            // A view's deinit is MainActor's, and runs in the turn after the one it left in.
            _ = host.runtime.core.runJobs()

            XCTAssertEqual(host.views(WinUILabelView.self).count, 0)
            XCTAssertEqual(WinUIView.liveCount, before - 1, "the label's view outlived its element")
        }
    }

    /// Every element shown and taken away twice leaves the host holding as many views as the first time.
    func testEveryElementsViewIsLetGoOfEachTimeItLeaves() throws {
        try onUIThread {
            XCTAssertEqual(try Leaving.outlived(on: WinUIDriver()), [])
        }
    }

    /// A scroller that leaves lets go of its document and everything in it: Swift holds as many views as before the
    /// scroller came.
    func testAScrollerThatLeavesLetsGoOfItsDocument() throws {
        try onUIThread {
            let shown = State(wrappedValue: false)
            let host = WinUIRenderer.running {
                VStack {
                    if shown.wrappedValue {
                        ScrollView { VStack { Text("one"); Text("two") } }
                    }
                    Button("Toggle").onClicked { shown.wrappedValue.toggle() }
                }
            }
            let toggle = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            let before = WinUIView.liveCount

            toggle.invoke()
            host.settle(until: { !host.views(WinUIScrollView.self).isEmpty })
            XCTAssertGreaterThan(WinUIView.liveCount, before)
            toggle.invoke()
            host.settle(until: { host.views(WinUIScrollView.self).isEmpty })
            _ = host.runtime.core.runJobs()

            XCTAssertEqual(WinUIView.liveCount, before, "the scroller's document outlived it")
        }
    }

    /// A list that leaves lets go of every cell WinUI asked it for and every item they held: Swift holds as many views
    /// as before the list came.
    func testAListThatLeavesLetsGoOfItsCells() throws {
        try onUIThread {
            let shown = State(wrappedValue: false)
            let host = WinUIRenderer.running {
                VStack {
                    if shown.wrappedValue {
                        List(0..<1_000) { Text("Item \($0)") }.frame(height: 300)
                    }
                    Button("Toggle").onClicked { shown.wrappedValue.toggle() }
                }
            }
            let toggle = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            let before = WinUIView.liveCount

            toggle.invoke()
            host.settle(until: { host.views(WinUILabelView.self).count > 5 })
            XCTAssertGreaterThan(host.views(WinUILabelView.self).count, 5, "the list shows its first items")
            toggle.invoke()
            host.settle(until: { host.views(WinUIItemsView.self).isEmpty })
            _ = host.runtime.core.runJobs()

            XCTAssertEqual(WinUIView.liveCount, before, "the list's cells outlived it")
        }
    }

    /// A window the tree drops lets go of its chrome - its title bar, its menu bar, its row of tabs - and its page.
    func testAWindowTheTreeDropsLetsGoOfItsChrome() throws {
        try onUIThread {
            let host = WinUIRenderer.running(application: { LeavingToolApplication() })
            let buttons = host.views(WinUIButtonView.self)
            let (open, close) = try (XCTUnwrap(buttons.first { $0.text == "Open" }), XCTUnwrap(buttons.first { $0.text == "Close" }))
            let before = WinUIView.liveCount

            open.invoke()
            host.settle(until: { host.windows.count == 2 })
            XCTAssertGreaterThan(WinUIView.liveCount, before)
            close.invoke()
            host.settle(until: { host.windows.count == 1 })
            for _ in 0..<5 { host.step() }
            _ = host.runtime.core.runJobs()

            XCTAssertEqual(WinUIView.liveCount, before, "the window's chrome outlived it")
        }
    }
}

/// An application whose main window opens a tool window of its scene and closes it again.
private struct LeavingToolApplication: App {
    var body: some Scene { LeavingToolScene() }
}

private struct LeavingToolScene: Scene {
    var windows: Windows {
        Windows({ WindowGroup(WindowType("leave.tool")) { LeavingToolWindow() } }, main: { LeavingMainWindow() })
    }
}

private struct LeavingMainWindow: WindowScene {
    var page: any Page { LeavingOpeningPage() }
}

private struct LeavingOpeningPage: View {
    @Environment private var scene: SceneSession

    var body: some View {
        let scene = self.scene
        return VStack {
            Button("Open").onClicked { try await scene.openWindow(WindowType("leave.tool")) }
            Button("Close").onClicked { try await scene.closeWindow(WindowType("leave.tool")) }
        }
    }
}

private struct LeavingToolWindow: WindowScene {
    var page: any Page { Text("A tool") }
}
