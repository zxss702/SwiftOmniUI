//
//  WinUILazyTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/6.
//

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest
import Foundation
import SwiftOmniUIConformance
import CSwiftOmniUIWinUI
import WinSDK

@MainActor private final class MarkdownLazyReports {
    var lines = 0
    var rows: Set<Int> = []
}

/// Markdown's spaced, styled, selectable paragraphs exercise native line
/// measurement and geometry publication together, without depending on LUI.
private struct MarkdownLazyParagraph: View {
    let number: Int
    let reports: MarkdownLazyReports

    var body: some View {
        let _ = reports.rows.insert(number)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "\u{E8A5}").frame(width: 16, height: 16)
                Text("Section \(number)").font(.system(size: 15, weight: .bold))
            }
            (Text("A styled paragraph. ").bold()
                + Text(String(repeating: "自动换行文字 mixed with English, different lengths and punctuation. ",
                              count: 1 + number % 5)))
            HStack(alignment: .top, spacing: 6) {
                Text("•")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nested list item with wrapped content \(number)")
                    Text("`code` and a second line").font(.system(size: 11))
                }
            }
        }
        .font(.system(size: 12))
        .lineSpacing(8)
        .backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
            let _ = reports.lines += layouts.reduce(0) { $0 + $1.count }
            Color.clear
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .background(Color("#D03020"))
    }
}

/// The modified source mirrors a file tree beside an ordinary settings card.
@MainActor private final class ModifiedLazyBuilds {
    var calls = 0
    var numbers: Set<Int> = []
    var rows: [Int: ModifiedLazyInputRow] = [:]
}

private struct ModifiedLazyInputRow: View {
    let number: Int
    @State var words: String
    @FocusState var focused: Bool

    init(number: Int) {
        self.number = number
        _words = State(wrappedValue: "Row \(number)")
    }

    var body: some View {
        TextField("", text: $words)
            .focused($focused)
            .frame(height: 40)
            .id("row-\(number)")
    }
}

private struct ModifiedLazyPage: View {
    let items: [Int]
    let builds: ModifiedLazyBuilds

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                Text("Settings")
                VStack(spacing: 4) {
                    ForEach(0..<2) { group in
                        Picker("Model \(group)", selection: Binding(get: { 0 }, set: { _ in })) {
                            ForEach(0..<12) { option in Text("Option \(option)").tag(option) }
                                .transition(.opacity)
                        }
                    }
                }
                .frame(height: 64)
                ForEach(items) { number in
                    builds.numbers.insert(number)
                    let row = ModifiedLazyInputRow(number: number)
                    builds.rows[number] = row
                    return row
                }
                .transition(.blur.combined(with: .offset(y: -48)))
            }
            .padding(8)
        }
        .frame(width: 320, height: 320)
    }
}

/// Exact-offset fixtures know their dimensions independently of realization.
/// Seed geometry only; their offscreen view closures and controls stay lazy.
@MainActor private func giveExactGeometry(_ lazy: WinUILazyView, extent: Double, perRun: Int) {
    if perRun == 1 {
        for identity in lazy.cells.identities { lazy.cells.extents.measure(identity, extent: extent) }
    } else {
        let count = (lazy.cells.identities.count + perRun - 1) / perRun
        for run in 0..<count { lazy.cells.runs.measure(run, extent: extent) }
    }
    lazy.invalidateMeasurements()
}

/// A `LazyVStack` on WinUI answers the same window questions as everywhere:
/// the rows the scroller's reach holds are mounted, and no more.
final class WinUILazyTests: XCTestCase {
    func testNativeControllerPreparesDestinationBeforeOffsetChanges() throws {
        try onUIThread {
            for kind in 0..<4 {
                let horizontal = kind % 2 == 1
                let host = WinUIRenderer.running(reducesMotion: true) { ExactLazyPage(kind: kind) }
                for _ in 0..<24 { host.step() }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let extent = horizontal ? 80.0 : 40.0, perRun = kind < 2 ? 1 : 4
                giveExactGeometry(lazy, extent: extent, perRun: perRun)
                for _ in 0..<12 { host.step() }
                let old = scroll.scroller.standing.offset
                let initialCount = lazy.mounted.count
                XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                    scroll.scroller.handle, horizontal, 2_000, false, false))
                XCTAssertEqual(scroll.scroller.standing.offset, old,
                               "the controller request is still queued in native ScrollPresenter")
                XCTAssertTrue(swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle))
                WinUIDoorbell.commitPending()
                XCTAssertEqual(scroll.scroller.standing.offset, old)
                let targetIndex = Int(2_000 / extent) * perRun
                XCTAssertNotNil(lazy.mounted[lazy.cells.orderedIdentities[targetIndex]],
                                "realize the destination before native composition moves")
                XCTAssertLessThanOrEqual(lazy.cells.built.count, initialCount + perRun * 2,
                                         "a jump must not construct intermediate rows")
                XCTAssertLessThanOrEqual(lazy.mounted.count, initialCount * 2 + perRun * 2,
                                         "only the old viewport and the destination may be held")
                let requests = lazy.cells.requests
                let prepared = lazy.mounted.mapValues(\.view)
                for _ in 0..<3 {
                    lazy.viewportReported(Rect(0, 0, 480, 240))
                    WinUIDoorbell.commitPending()
                }
                XCTAssertEqual(lazy.cells.requests, requests)
                for (id, view) in prepared { XCTAssertTrue(lazy.mounted[id]?.view === view) }
                // A burst replaces queued targets without building each one.
                for target in [4_000.0, 6_000, 8_000] {
                    XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                        scroll.scroller.handle, horizontal, target, false, false))
                }
                XCTAssertEqual(lazy.cells.requests, requests)
                // A later controller request replaces the pending destination.
                XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                    scroll.scroller.handle, horizontal, 400, false, false))
                host.settle {
                    !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
                        && lazy.span.map { lazy.hasMountedWindow(in: $0) } == true
                        && abs((horizontal ? scroll.scroller.standing.offset.x : scroll.scroller.standing.offset.y) - 400) < 1
                }
                XCTAssertFalse(swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle))
                XCTAssertEqual(horizontal ? scroll.scroller.standing.offset.x : scroll.scroller.standing.offset.y,
                               400, accuracy: 1)
                XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
                // ScrollBy shares the same pre-announcement, relative to the native offset.
                XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                    scroll.scroller.handle, horizontal, 800, true, false))
                WinUIDoorbell.commitPending()
                let nextIndex = Int(1_200 / extent) * perRun
                XCTAssertNotNil(lazy.mounted[lazy.cells.orderedIdentities[nextIndex]])
                host.settle { !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
                XCTAssertEqual(horizontal ? scroll.scroller.standing.offset.x : scroll.scroller.standing.offset.y,
                               1_200, accuracy: 1)
                // A program move cancels an uncommitted controller announcement.
                let beforeReplacement = lazy.cells.requests
                XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                    scroll.scroller.handle, horizontal, 6_000, false, false))
                swiftomniui_winui_scroller_move(scroll.scroller.handle,
                                              horizontal ? 400 : 0, horizontal ? 0 : 400, false)
                WinUIDoorbell.commitPending()
                XCTAssertEqual(lazy.cells.requests, beforeReplacement)
                host.settle {
                    !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
                        && lazy.span.map { lazy.hasMountedWindow(in: $0) } == true
                }
                XCTAssertEqual(horizontal ? scroll.scroller.standing.offset.x : scroll.scroller.standing.offset.y,
                               400, accuracy: 1)
                // Animated endpoints are metadata; they must not evict current rows.
                let built = lazy.cells.built
                XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                    scroll.scroller.handle, horizontal, 8_000, false, true))
                XCTAssertEqual(lazy.cells.built, built)
                XCTAssertFalse(swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle))
            }
        }
    }

    func testQueuedProgramJumpKeepsPreparedRowsUntilCompletionAndAcceptsReplacement() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { ExactLazyPage(kind: 0) }
            for _ in 0..<20 { host.step() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 1)
            for _ in 0..<8 { host.step() }
            scroll.scroller.move(to: Point(0, 2_000))
            let prepared = lazy.mounted.mapValues(\.view)
            let requests = lazy.cells.requests
            // ScrollTo is queued: the layout callback still names the old
            // viewport before the native presenter executes that request.
            for _ in 0..<3 {
                lazy.viewportReported(Rect(0, 0, 480, 240))
                WinUIDoorbell.commitPending()
            }
            XCTAssertEqual(lazy.cells.requests, requests)
            for (identity, view) in prepared { XCTAssertTrue(lazy.mounted[identity]?.view === view) }
            // A newer native operation supersedes the prepared destination.
            // Completing the earlier correlation must not restore its target.
            swiftomniui_winui_scroller_move(scroll.scroller.handle, 0, 400, false)
            host.settle {
                !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
                    && abs(scroll.scroller.standing.offset.y - 400) < 1
                    && lazy.span.map { lazy.hasMountedWindow(in: $0) } == true
            }
            for _ in 0..<8 { host.step() }
            XCTAssertFalse(swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle))
            XCTAssertEqual(scroll.scroller.standing.offset.y, 400, accuracy: 1)
            XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
            XCTAssertLessThan(lazy.mounted.count, 20)
        }
    }

    func testReplacingQueuedJumpKeepsThePreviousLandingViews() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { ExactLazyPage(kind: 0) }
            for _ in 0..<20 { host.step() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 1)
            for _ in 0..<8 { host.step() }
            scroll.scroller.move(to: Point(0, 2_000))
            XCTAssertTrue(swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle))
            let previous = try (50..<56).map { index in
                let identity = lazy.cells.orderedIdentities[index]
                return (identity, try XCTUnwrap(lazy.mounted[identity]?.view))
            }
            scroll.scroller.move(to: Point(0, 4_000))
            for (identity, view) in previous {
                XCTAssertTrue(lazy.mounted[identity]?.view === view,
                              "the previous native landing may be the next frame to display")
            }
            host.settle {
                !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
                    && abs(scroll.scroller.standing.offset.y - 4_000) < 1
                    && lazy.span.map { lazy.hasMountedWindow(in: $0) } == true
            }
            for _ in 0..<8 { host.step() }
            XCTAssertEqual(scroll.scroller.standing.offset.y, 4_000, accuracy: 1)
            XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
            for (identity, _) in previous { XCTAssertNil(lazy.mounted[identity]) }
        }
    }

    func testUnmeasuredPrefetchDoesNotMakeTheVisibleWindowUnready() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { SolidLazyPage(kind: 2) }
            for _ in 0..<24 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 4)
            for _ in 0..<16 { host.step() }
            let span = try XCTUnwrap(lazy.span)
            let initial = lazy.cells.built
            lazy.cells.prefetchStepDistance = 120
            lazy.cells.show(span, perRun: 4, grid: true,
                            realize: span.lowerBound..<(span.upperBound + 120),
                            prefetch: true, demand: span)
            host.runtime.lazyPrefetch.drain { host.renderIfNeeded() }
            let prefetched = lazy.cells.built
            XCTAssertGreaterThan(prefetched.upperBound, initial.upperBound)
            XCTAssertTrue(lazy.needsRowMeasurements, "the incoming native rows have not had a layout pass")
            XCTAssertTrue(lazy.hasMountedWindow(in: span),
                          "offscreen measurement cannot invalidate prepared visible rows")
            lazy.tellWindow(span, realize: span.lowerBound..<(span.upperBound + 120), demand: span)
            XCTAssertEqual(lazy.cells.built, prefetched,
                           "a viewport recheck must retain the batch until native measurement")
            let moved = (span.lowerBound + 80)..<(span.upperBound + 80)
            XCTAssertFalse(lazy.hasMountedWindow(in: moved))
            lazy.prepareLayoutContent(in: lazy.laidOutFrame, measuringNative: false)
            XCTAssertTrue(lazy.hasMountedWindow(in: span))
            XCTAssertFalse(lazy.hasMountedWindow(in: moved),
                           "querying geometry cannot make incoming rows natively arranged")
            lazy.tellWindow(moved, realize: moved.lowerBound..<(moved.upperBound + 120), demand: moved)
            XCTAssertGreaterThanOrEqual(lazy.cells.built.upperBound, prefetched.upperBound,
                                        "visible fill cannot evict the remaining incoming batch")
        }
    }

    func testOffscreenGridNeighbourHasNativePixelsBeforeScrolling() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { SolidLazyPage(kind: 2) }
            for _ in 0..<24 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 4)
            for _ in 0..<16 { host.step() }
            let neighbour = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[24]])
            XCTAssertEqual(neighbour.view.pixels(at: [(40, 20)]), [0xFFD0_3020])
        }
    }

    func testIncomingPrefetchAndOldEdgeRetirementShareOneNativeWindowPatch() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { SolidLazyPage(kind: 0) }
            for _ in 0..<24 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 1)
            for _ in 0..<12 { host.step() }
            lazy.cells.show(0..<240, realize: 0..<480, prefetch: true)
            host.renderIfNeeded()
            host.layOut()
            XCTAssertEqual(lazy.cells.built, 0..<13)
            let requests = lazy.cells.requests
            lazy.cells.prefetchStepDistance = 120
            lazy.cells.show(120..<360, realize: 120..<600, prefetch: true, demand: 120..<360)
            XCTAssertEqual(lazy.cells.requests, requests,
                           "retiring the old edge cannot force a separate render before the incoming batch")
            host.runtime.lazyPrefetch.drain { host.renderIfNeeded() }
            XCTAssertEqual(lazy.cells.requests, requests + 1)
            XCTAssertEqual(lazy.cells.built, 2..<16)
        }
    }

    func testNativeAnimatedVStackPaintsSolidRowsAtBothViewportEdges() throws { try checkPaintedScroll(kind: 0) }
    func testNativeAnimatedHStackPaintsSolidRowsAtBothViewportEdges() throws { try checkPaintedScroll(kind: 1) }
    func testNativeAnimatedVGridPaintsSolidRowsAtBothViewportEdges() throws { try checkPaintedScroll(kind: 2) }
    func testNativeAnimatedHGridPaintsSolidRowsAtBothViewportEdges() throws { try checkPaintedScroll(kind: 3) }
    func testNativeAnimatedDenseFileGridPaintsBothViewportEdges() throws { try checkPaintedScroll(kind: 2, files: true) }
    func testNativeAnimatedStaticContentPaintsBothViewportEdges() throws { try checkPaintedScroll(kind: 2, staticContent: true) }
    func testNativeAnimatedMarkdownParagraphsPaintBothViewportEdges() throws {
        try checkPaintedScroll(kind: 0, markdown: true)
    }
    func testNativeAnimatedNestedMarkdownPaintsBothViewportEdges() throws {
        try checkPaintedScroll(kind: 0, markdown: true, nested: true)
    }

    func testNativeControllerVStackPaintsBothViewportEdges() throws {
        try checkPaintedScroll(kind: 0, controller: true)
    }
    func testNativeControllerHStackPaintsBothViewportEdges() throws {
        try checkPaintedScroll(kind: 1, controller: true)
    }
    func testNativeControllerHGridPaintsBothViewportEdges() throws {
        try checkPaintedScroll(kind: 3, controller: true)
    }

    func testNativeControllerVGridPaintsBothViewportEdges() throws {
        try checkPaintedScroll(kind: 2, controller: true)
    }

    private func checkPaintedScroll(kind: Int, staticContent: Bool = false, controller: Bool = false,
                                   markdown: Bool = false, nested: Bool = false, files: Bool = false) throws {
        try onUIThread {
            let reports = MarkdownLazyReports()
            let opened = WinUIFrameClock.monotonic()
            let fileHeight = min(1_000, Double(GetSystemMetrics(SM_CYSCREEN)) * 96 / Double(GetDpiForSystem()) - 140)
            let host = WinUIRenderer.running(reducesMotion: true,
                room: files ? LayoutSize(width: 620, height: fileHeight + 80) : WinUITestHost.room) {
                if files {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.fixed(180)), GridItem(.fixed(180))], spacing: 0) {
                            ForEach(0..<3_000) { number in
                                DenseFileRow(index: number, names: Binding(get: { false }, set: { _ in }))
                                    .padding(.horizontal, 8)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color("#D03020"))
                            }
                        }.frame(width: 360)
                    }.frame(width: 480, height: fileHeight)
                } else if markdown {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<1_000) { number in
                                if nested {
                                    LazyVStack(spacing: 0) {
                                        ForEach(0..<12) { block in
                                            MarkdownLazyParagraph(number: number * 12 + block, reports: reports)
                                        }
                                    }.frame(width: 320)
                                } else {
                                    MarkdownLazyParagraph(number: number, reports: reports)
                                }
                            }
                        }
                    }.frame(width: 480, height: 240)
                } else if staticContent {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(0..<250) { _ in
                                Rectangle().fill(Color("#D03020")).frame(width: 320, height: 40)
                            }
                        }.frame(width: 320).id("solid-static")
                    }.frame(width: 480, height: 240)
                } else { SolidLazyPage(kind: kind) }
            }
            let openingTime = WinUIFrameClock.monotonic() - opened
            for _ in 0..<24 { host.step() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = host.views(WinUILazyView.self).first
            let horizontal = kind % 2 == 1
            if let lazy, !markdown, !files { giveExactGeometry(lazy, extent: horizontal ? 80 : 40, perRun: kind < 2 ? 1 : 4) }
            for _ in 0..<16 { host.step() }
            let window = try XCTUnwrap(host.window)
            let title = "SOUISolidScroll-\(GetCurrentProcessId())-\(window.number)-\(kind)"
            window.setTitle(title)
            let name = Array(title.utf16) + [0]
            let hwnd = try XCTUnwrap(WinUILazyScreenProbe.testWindow(named: name))
            _ = SetForegroundWindow(hwnd)
            XCTAssertTrue(SetWindowPos(hwnd, HWND(bitPattern: -1), files ? 40 : 0, files ? 40 : 0,
                                      0, 0, UINT(SWP_NOSIZE | (files ? 0 : SWP_NOMOVE))))
            defer { _ = SetWindowPos(hwnd, HWND(bitPattern: -2), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE)) }
            for _ in 0..<8 { host.step() }
            let row = try XCTUnwrap(lazy.flatMap { $0.mounted[$0.cells.orderedIdentities[0]]?.view }
                                    ?? host.view(id: .manual("solid-static")))
            let frame = scroll.scroller.laidOutFrame, origin = scroll.scroller.origin
            let across = horizontal ? row.origin.y + 20 : row.origin.x + (markdown || files ? 4 : 40)
            let scale = Double(GetDpiForWindow(hwnd)) / 96
            let points = [8.0, (horizontal ? frame.width : frame.height) - 8].map { along in
                var point = POINT(x: LONG((horizontal ? origin.x + along : across) * scale),
                                  y: LONG((horizontal ? across : origin.y + along) * scale))
                XCTAssertTrue(ClientToScreen(hwnd, &point))
                return point
            }
            let dc = try XCTUnwrap(GetDC(nil))
            var initial = [DWORD?](repeating: nil, count: points.count)
            var owned = Set<Int>()
            host.settle {
                for (index, point) in points.enumerated() {
                    guard WinUILazyScreenProbe.owns(hwnd, point: point) else { continue }
                    owned.insert(index)
                    if let pixel = WinUILazyScreenProbe.ownedPixel(dc, window: hwnd, point: point) {
                        initial[index] = pixel
                    }
                }
                return initial.allSatisfy { $0.map { $0 & 255 > 160 && ($0 >> 8) & 255 < 100 } == true }
            }
            _ = ReleaseDC(nil, dc)
            if initial.compactMap({ $0 }).contains(where: { $0 & 255 <= 160 || ($0 >> 8) & 255 >= 100 }) {
                XCTFail("kind \(kind): owned desktop pixels did not show the expected settled row color: \(initial)")
                return
            }
            guard owned.count == points.count else {
                throw XCTSkip("The test-owned HWND never covered both desktop probe points (\(owned.count)/\(points.count))")
            }
            let colored = initial.allSatisfy { $0.map { $0 & 255 > 160 && ($0 >> 8) & 255 < 100 } == true }
            XCTAssertTrue(colored, "kind \(kind): initial solid rows must be visible; pixels=\(initial), origin=\(origin), frame=\(frame), row=\(row.origin), points=\(points)")
            guard colored else { return }
            if files {
                XCTAssertGreaterThanOrEqual(lazy?.mounted.count ?? 0, 80,
                                           "the pixel test must display a dense page of real file rows")
                XCTAssertGreaterThan(host.views(WinUIImageView.self).count, 200)
                let labels = host.views(WinUILabelView.self)
                let wrapped = try XCTUnwrap(labels.first { $0.text.hasPrefix("Source_") })
                let single = try XCTUnwrap(labels.first { $0.text.hasPrefix("File_") })
                XCTAssertGreaterThan(wrapped.desiredSize.height, single.desiredSize.height)
            }
            WinUIScrollWork.install()
            defer { WinUIScrollWork.finish() }
            let inspecting = ProcessInfo.processInfo.environment["SOUI_SCROLL_INSPECT"] == "1"
            if inspecting { Inspection.start() }
            defer {
                if inspecting {
                    Inspection.stop()
                    for pass in Inspection.passes.sorted(by: {
                        $0.describe + ($0.host?.apply ?? 0) > $1.describe + ($1.host?.apply ?? 0)
                    }).prefix(4) {
                        print("SCROLL inspect describe=\(pass.describe / 1_000) apply=\((pass.host?.apply ?? 0) / 1_000) made=\(pass.host?.made ?? 0)")
                        for entry in pass.entries.sorted(by: { $0.own > $1.own }).prefix(6) {
                            print("SCROLL ownms=\(entry.own / 1_000) type=\(entry.view) outcome=\(entry.outcome)")
                        }
                    }
                }
            }
            let probe = WinUILazyScreenProbe(window: hwnd, points: points)
            let raw = Unmanaged.passRetained(probe).toOpaque()
            let created = CreateThread(nil, 0, WinUILazyScreenProbe.entry, raw, 0, nil)
            if created == nil { Unmanaged<WinUILazyScreenProbe>.fromOpaque(raw).release() }
            let thread = try XCTUnwrap(created)
            defer {
                probe.lock.lock(); probe.stopped = true; probe.lock.unlock()
                _ = WaitForSingleObject(thread, 2_000)
                _ = CloseHandle(thread)
            }
            var slowestStep = 0.0
            var preparedNestedEdge = false
            let tracing = ProcessInfo.processInfo.environment["SOUI_NESTED_TRACE"] == "1"
            var trace: [String] = []
            let oldFrame = host.frameClock.onFrame
            if tracing {
                host.frameClock.onFrame = { now in
                    oldFrame?(now)
                    guard let lazy else { return }
                    trace.append("\(WinUIFrameClock.monotonic()) frame offset=\(scroll.scroller.standing.offset) span=\(String(describing: lazy.span)) built=\(lazy.cells.built) realize=\(String(describing: lazy.cells.window?.realize)) v=\(lazy.scrollVelocity) interval=\(lazy.scrollInterval) prep=\(lazy.preparationDuration) lead=\(lazy.scrollObservationLead) measure=\(lazy.needsRowMeasurements) refresh=\(host.frameClock.refreshInterval) rendering=\(String(describing: host.frameClock.renderingTime))")
                }
            }
            defer { host.frameClock.onFrame = oldFrame }
            for target in [1_000.0, 4_000.0, 0] {
                if controller {
                    XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                        scroll.scroller.handle, horizontal, target, false, false))
                } else {
                    swiftomniui_winui_scroller_move(scroll.scroller.handle, horizontal ? target : 0,
                                                  horizontal ? 0 : target, true)
                }
                for _ in 0..<48 {
                    let start = WinUIFrameClock.monotonic()
                    host.step()
                    slowestStep = max(slowestStep, WinUIFrameClock.monotonic() - start)
                    if nested {
                        let panels = host.views(WinUILazyView.self)
                        preparedNestedEdge = preparedNestedEdge || panels.contains {
                            guard $0 !== lazy, $0.span == nil, !$0.cells.built.isEmpty else { return false }
                            let at = $0.origin.y
                            return $0.scrollVelocity > 0 ? at >= origin.y + frame.height
                                : $0.scrollVelocity < 0 && at + $0.laidOutFrame.height <= origin.y
                        }
                        if tracing {
                            trace.append("\(WinUIFrameClock.monotonic()) target=\(target) offset=\(scroll.scroller.standing.offset.y) " + panels.map {
                                "[\($0.number) span=\(String(describing: $0.span)) built=\($0.cells.built) total=\($0.cells.total) v=\($0.scrollVelocity) prep=\($0.preparationDuration)]"
                            }.joined(separator: " "))
                        }
                    }
                }
                if markdown {
                    host.settle { !scroll.held && !host.runtime.lazyPrefetch.isPending }
                    XCTAssertFalse(scroll.held, "the native animation must finish")
                    XCTAssertEqual(scroll.scroller.standing.offset.y, target, accuracy: 1,
                                   "the sampled scroll must actually reach its requested destination")
                }
            }
            probe.lock.lock(); probe.stopped = true; probe.lock.unlock()
            XCTAssertEqual(WaitForSingleObject(thread, 2_000), 0)
            probe.lock.lock(); let samples = probe.samples; probe.lock.unlock()
            guard !samples.isEmpty else {
                throw XCTSkip("Another foreground window obscured all scroll samples")
            }
            // Fractional row boundaries can blend red with the backdrop.
            // Count exposed background, rather than a subpixel red seam.
            let gaps = samples.filter { $0.pixel & 255 <= 160 || ($0.pixel >> 8) & 255 >= 220 }
            if tracing {
                for sample in gaps { print("NESTED gap \(sample)") }
                for sample in samples { print("NESTED pixel \(sample)") }
                for entry in trace { print("NESTED \(entry)") }
            }
            if markdown {
                if nested {
                    XCTAssertTrue(preparedNestedEdge,
                                  "nested lazy paragraphs must prepare the predicted incoming edge before it is visible")
                }
                XCTAssertGreaterThan(reports.lines, 0, "selection must consume actual native text geometry")
                XCTAssertLessThan(reports.rows.count, 100, "opening/scrolling must not build the entire document")
                XCTAssertLessThan(slowestStep, 1_000, "a UI turn must not block for seconds")
                print("Markdown lazy (nested=\(nested)): opening=\(openingTime)ms, slowest step=\(slowestStep)ms, rows=\(reports.rows.count), unpainted=\(gaps.count)/\(samples.count)")
            }
            XCTAssertTrue(gaps.isEmpty, "kind \(kind): \(gaps.count)/\(samples.count) unpainted edge samples; first=\(String(describing: gaps.first))")
        }
    }

    func testNativeAnimationNoticeWarmsOnlyTheNearbyWindowBeforeTheFirstMove() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { SolidLazyPage(kind: 0) }
            for _ in 0..<24 { host.step() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 1)
            for _ in 0..<12 { host.step() }
            let resting = try XCTUnwrap(lazy.span)
            let before = lazy.cells.built
            // Match the animation-start notice: WinUI has announced direction,
            // but the presenter still shows the same view and velocity is zero.
            scroll.scroller.onHeld?(true)
            scroll.scroller.finalOffset = Point(0, 4_000)
            for ear in scroll.scroller.ears { ear.moved() }
            defer {
                scroll.scroller.finalOffset = nil
                scroll.scroller.onHeld?(false)
            }
            host.settle { lazy.cells.built.upperBound > before.upperBound }
            XCTAssertEqual(lazy.scrollVelocity, 0)
            XCTAssertEqual(lazy.span, resting, "an endpoint is not the actual viewport")
            XCTAssertGreaterThan(lazy.cells.built.upperBound, before.upperBound)
            let limit = Int(((resting.upperBound + 120) / 40).rounded(.up)) + 1
            XCTAssertLessThanOrEqual(lazy.cells.built.upperBound, limit,
                                     "warmup remains inside the half-viewport buffer and its neighbour")
            XCTAssertEqual(scroll.scroller.standing.offset.y, 0, accuracy: 1)
        }
    }

    func testMovingLazyWindowsPrefetchHalfAViewportOnBothEdgesAndReleaseIdleExtras() throws {
        try onUIThread {
            for kind in 0..<4 {
                let host = WinUIRenderer.running(reducesMotion: true) { ExactLazyPage(kind: kind) }
                for _ in 0..<16 { host.step() }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let horizontal = kind % 2 == 1, perRun = kind < 2 ? 1 : 4
                let extent = horizontal ? 80.0 : 40.0
                giveExactGeometry(lazy, extent: extent, perRun: perRun)
                for _ in 0..<16 { host.step() }
                let renderedBeforeScroll = swiftomniui_winui_last_rendered_time()
                swiftomniui_winui_scroller_move(scroll.scroller.handle, horizontal ? 1_000 : 0,
                                              horizontal ? 0 : 1_000, true)
                var observedMotion = false
                for _ in 0..<60 {
                    host.step()
                    guard scroll.held, lazy.scrollVelocity > 0 else { continue }
                    observedMotion = true
                    func rect(_ origin: Double, _ length: Double) -> Rect {
                        horizontal ? Rect(origin, 0, length, 240) : Rect(0, origin, 480, length)
                    }
                    let end = horizontal ? lazy.laidOutFrame.width : lazy.laidOutFrame.height
                    let mid240 = try XCTUnwrap(lazy.realizationSpan(in: rect(600, 240)))
                    XCTAssertEqual(mid240.lowerBound, 480)
                    XCTAssertGreaterThanOrEqual(mid240.upperBound, 960)
                    XCTAssertLessThanOrEqual(mid240.upperBound, 600 + 240 + 240 * 3)
                    let mid320 = try XCTUnwrap(lazy.realizationSpan(in: rect(600, 320)))
                    XCTAssertEqual(mid320.lowerBound, 440)
                    XCTAssertGreaterThanOrEqual(mid320.upperBound, 1_080)
                    XCTAssertLessThanOrEqual(mid320.upperBound, 600 + 320 + 320 * 3)
                    let head = try XCTUnwrap(lazy.realizationSpan(in: rect(0, 240)))
                    XCTAssertEqual(head.lowerBound, 0)
                    XCTAssertGreaterThanOrEqual(head.upperBound, 360)
                    XCTAssertLessThanOrEqual(head.upperBound, 240 + 240 * 3)
                    XCTAssertEqual(lazy.realizationSpan(in: rect(end - 240, 240)), (end - 360)..<end)
                    let offscreen = try XCTUnwrap(lazy.realizationSpan(in: rect(-300, 240)))
                    XCTAssertEqual(offscreen.lowerBound, 0)
                    XCTAssertGreaterThanOrEqual(offscreen.upperBound, 60,
                                                "expand before intersecting with an offscreen lazy container")
                    break
                }
                XCTAssertTrue(observedMotion, "kind \(kind): an animated move must exercise prefetch")
                XCTAssertGreaterThan(swiftomniui_winui_last_rendered_time(), renderedBeforeScroll,
                                     "preparation latency must observe actual native frame completion")
                host.settle { !scroll.held && !host.runtime.lazyPrefetch.isPending }
                for _ in 0..<8 { host.step() }
                let span = try XCTUnwrap(lazy.span)
                let neighbours = kind < 2 ? 0 : 1
                let first = max(0, Int((span.lowerBound / extent).rounded(.down)) - neighbours) * perRun
                let last = min(1_000, (Int((span.upperBound / extent).rounded(.up)) + neighbours) * perRun)
                XCTAssertEqual(lazy.cells.built, first..<last, "kind \(kind): idle retains its resting window")
                for item in lazy.mounted.values {
                    XCTAssertEqual(item.view.laidOutFrame.width, 80, accuracy: 1)
                    XCTAssertEqual(item.view.laidOutFrame.height, 40, accuracy: 1)
                }
                let work = [lazy.cells.requests, lazy.cells.measurements]
                for _ in 0..<8 { host.step() }
                XCTAssertEqual([lazy.cells.requests, lazy.cells.measurements], work, "stationary kind \(kind)")
            }
        }
    }

    func testPhysicalPrefetchFinishesTheOtherEdgeAfterThePreferredEdge() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { ExactLazyPage(kind: 0) }
            for _ in 0..<24 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 1)
            for _ in 0..<16 { host.step() }
            let span = 400.0..<640.0, target = 280.0..<760.0
            lazy.cells.prefetchReady = { true }
            lazy.cells.prefetchStepDistance = 160
            for direction: FloatingPointSign in [.plus, .minus] {
                lazy.cells.show(span)
                host.renderIfNeeded()
                XCTAssertEqual(lazy.cells.built, 9..<17)
                lazy.cells.physicalPrefetchDirection = direction
                lazy.cells.show(span, realize: target, prefetch: true, demand: span)
                host.runtime.lazyPrefetch.drain { host.renderIfNeeded() }
                XCTAssertEqual(lazy.cells.built, direction == .plus ? 9..<20 : 6..<17)
                host.runtime.lazyPrefetch.drain { host.renderIfNeeded() }
                XCTAssertEqual(lazy.cells.built, 6..<20)
                lazy.cells.physicalPrefetchDirection = nil
            }
        }
    }

    func testNavigationInSidebarBuildsOnlyTheMeasuredLazyWindow() throws {
        try onUIThread {
            let path = State(wrappedValue: [Int]()), builds = ModifiedLazyBuilds()
            let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                NavigationSplitView(Binding(get: { true }, set: { _ in })) { Text("Sidebar") } detail: {
                    NavigationStack(path.projectedValue) { Text("Home") } destination: { _ in
                        ScrollView { LazyVStack(spacing: 0) {
                            ForEach(0..<100) { number in
                                builds.numbers.insert(number)
                                return Text("Card \(number)").frame(height: 360)
                            }
                        } }.frame(width: 320, height: 240)
                    }
                }
            }
            path.wrappedValue = [1]
            for _ in 0..<12 { host.step() }
            XCTAssertEqual(builds.numbers, [0])
        }
    }
    func testViewportBeforeAttachmentRemainsPendingWithoutInventingGeometry() throws {
        try onUIThread {
            let host = WinUIRenderer.bare(reducesMotion: true)
            var lazyPatch = HostPatch(id: .manual("lazy"), type: .lazyVStack)
            lazyPatch.properties = [.items: .strings((0..<100).map(String.init))]
            lazyPatch.children = .arranged((0..<8).map { number in
                var row = HostPatch(id: .manual(String(number)), type: .text)
                row.properties = [.text: .string("File \(number)"), .height: .number(28)]
                return row
            })
            var patch = HostPatch(id: .manual("scroll"), type: .scrollView)
            patch.children = .arranged([lazyPatch])
            host.runtime.tree.apply(patch, complete: true)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            var viewport = [Double](repeating: 123, count: 6)
            XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &viewport),
                           SwiftOmniUIViewportNotReady)
            XCTAssertEqual(viewport, [Double](repeating: 123, count: 6),
                           "pending native geometry must not be replaced by zeroes or a previous frame")
            lazy.viewportReported(Rect(0, 0, 0, 0))
            XCTAssertTrue(lazy.isWaitingForViewport)

            WinUITestHost.window.show(scroll)
            WinUITestHost.pump(0.02)
            host.layOut()
            WinUIDoorbell.commitPending()
            host.layOut()
            WinUIDoorbell.commitPending()
            XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &viewport),
                           SwiftOmniUIViewportReady)
            XCTAssertGreaterThan(viewport[2], 0)
            XCTAssertGreaterThan(viewport[3], 0)
            XCTAssertFalse(lazy.isWaitingForViewport)
            XCTAssertFalse(lazy.cells.built.isEmpty, "native attachment must resume the request without scrolling")
        }
    }

    func testLazyOwnFrameStillInvalidatesItsParentWithoutAChangeToRowExtent() throws {
        try onUIThread {
            let height = State(wrappedValue: 120.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<4) { number in Text("Row \(number)").frame(height: 28) }
                    }
                    .frame(height: height.wrappedValue)
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<16 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let document = try XCTUnwrap(
                lazy.placingLayout.flatMap {
                    sequence(first: $0, next: { $0.placingLayout })
                        .compactMap { $0 as? WinUIScrollDocument }.first
                }
            )
            let extent = lazy.cells.total
            let revision = document.measurementRevision

            height.wrappedValue = 180
            host.runtime.pump.turn()
            XCTAssertGreaterThan(document.measurementRevision, revision,
                                 "the Lazy boundary must not hide its own frame changes")
            XCTAssertEqual(lazy.cells.total, extent)
            XCTAssertTrue(host.views(WinUILazyStackView.self).first === lazy)
        }
    }

    func testFixedWidthRowTextChangesStopAtLazyUntilTheExtentActuallyChanges() throws {
        try onUIThread {
            let words = State(wrappedValue: "short")
            let height = State(wrappedValue: 28.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<8) { number in
                            Text(number == 0 ? words.wrappedValue : "File \(number)")
                                .frame(height: number == 0 ? height.wrappedValue : 28)
                                .id("row-\(number)")
                        }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<16 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let document = try XCTUnwrap(lazy.placingLayout as? WinUIScrollDocument)
            let row = try XCTUnwrap(host.view(id: .manual("row-0")))
            let label = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "short" })
            let nativeRow = row.layoutHandle
            let nativeLabel = label.handle
            let originalHeight = row.laidOutFrame.height
            XCTAssertEqual(originalHeight, 28, accuracy: 0.01)
            let extent = lazy.cells.total
            let revision = document.measurementRevision

            words.wrappedValue = "A different and substantially wider file name"
            host.runtime.pump.turn()
            XCTAssertEqual(document.measurementRevision, revision,
                           "a row's state patch cannot eagerly invalidate the scroll document")
            lazy.prepareMeasure(width: 320, height: lazy.laidOutFrame.height)
            WinUIDoorbell.commitPending()
            XCTAssertEqual(lazy.cells.total, extent)
            XCTAssertEqual(document.measurementRevision, revision,
                           "a fixed-width stack's visible widest row does not change its returned size")
            XCTAssertTrue(host.view(id: .manual("row-0")) === row)
            XCTAssertEqual(row.layoutHandle, nativeRow)
            XCTAssertEqual(label.handle, nativeLabel)
            XCTAssertTrue(host.views(WinUILabelView.self).contains { $0 === label })
            XCTAssertTrue(label.placingLayout === row)
            XCTAssertEqual(label.text, words.wrappedValue)
            XCTAssertEqual(row.laidOutFrame.height, originalHeight)

            height.wrappedValue = 76
            host.runtime.pump.turn()
            lazy.prepareMeasure(width: 320, height: lazy.laidOutFrame.height)
            WinUIDoorbell.commitPending()
            XCTAssertEqual(lazy.cells.total, extent + 48, accuracy: 0.01)
            XCTAssertGreaterThan(document.measurementRevision, revision,
                                 "a real extent change must still update the scroll document")
        }
    }

    func testBlurTransitionAllocatesPresentationOnlyForAnimatedLazyInsertions() throws {
        try onUIThread {
            let rows = State(wrappedValue: Array(0..<5))
            let host = WinUIRenderer.running {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { number in
                            Text("File \(number)").frame(height: 28)
                        }
                        .transition(.blur.combined(with: .offset(y: -48)))
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<8 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            XCTAssertFalse(lazy.mounted.isEmpty)
            for item in lazy.mounted.values {
                XCTAssertEqual(item.view.presentationHandle, item.view.handle,
                               "initial rows do not need a native blur presenter")
                XCTAssertTrue(item.view.isLayoutOnly,
                              "idle lazy rows with a blur transition must stay flattened")
            }
            withAnimation(.eased(200, .linear)) { rows.wrappedValue.insert(99, at: 1) }
            for _ in 0..<8 { host.step() }
            let inserted = try XCTUnwrap(lazy.cells.element?.lazyRows?.inserted.first)
            let view = try XCTUnwrap(lazy.mounted[inserted]?.view)
            XCTAssertNotEqual(view.presentationHandle, view.handle,
                              "an inserted row still receives its blur transition")
        }
    }

    func testFolderChangesShareSourcesAndKeepNativeWorkBoundedAsTheTreeGrows() throws {
        try onUIThread {
            for count in [10_000, 100_000] {
                let rows = State(wrappedValue: Array(0..<count))
                let builds = ModifiedLazyBuilds()
                let host = WinUIRenderer.running(reducesMotion: true) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows.wrappedValue) { number in
                                builds.numbers.insert(number)
                                return Text("File \(number)").frame(height: 28)
                            }
                            .transition(.opacity)
                        }
                    }
                    .frame(width: 320, height: 240)
                }
                for _ in 0..<12 { host.step(); host.frame() }
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                let source = try XCTUnwrap(lazy.cells.element?.lazyRows)
                let identity = source.identities[3]
                let retained = try XCTUnwrap(lazy.mounted[identity]?.view)
                XCTAssertLessThan(builds.numbers.count, 80)
                withAnimation(.eased(200, .linear)) {
                    rows.wrappedValue.insert(contentsOf: count..<(count + 100), at: 5)
                }
                for _ in 0..<12 { host.step(); host.frame() }
                let expanded = try XCTUnwrap(lazy.cells.element?.lazyRows)
                XCTAssertEqual(expanded.predecessor, ObjectIdentifier(source))
                XCTAssertEqual(expanded.inserted.count, 100)
                XCTAssertNil(lazy.cells.element?.value(.items))
                XCTAssertTrue(lazy.mounted[identity]?.view === retained)
                XCTAssertLessThan(lazy.mounted.count, 80)
                XCTAssertLessThan(builds.numbers.count, 120, "offscreen inserted views must stay unbuilt")

                // A distant jump followed by a reversal must not let an old
                // optional request restore the previous window or retain its seats.
                scroll.scroller.move(to: Point(0, 4_000))
                for _ in 0..<12 { host.step(); host.frame() }
                scroll.scroller.move(to: Point(0, 800))
                for _ in 0..<12 { host.step(); host.frame() }
                let span = try XCTUnwrap(lazy.span)
                let visible = lazy.cells.places(in: span, overscan: 0)
                XCTAssertFalse(visible.isEmpty)
                for place in visible {
                    let item = try XCTUnwrap(lazy.mounted[lazy.cells.identities[place]])
                    XCTAssertGreaterThan(item.view.frame.height, 0)
                    XCTAssertGreaterThan(item.view.frame.width, 0)
                }
                XCTAssertNil(lazy.mounted[identity])
                XCTAssertLessThan(lazy.mounted.count, 80)
            }
        }
    }

    func testFirstWindowIsSeededWithoutAnEffectiveViewportNotification() throws {
        try onUIThread {
            let host = WinUIRenderer.bare(reducesMotion: true)
            var lazyPatch = HostPatch(id: .manual("lazy"), type: .lazyVStack)
            lazyPatch.properties = [.items: .strings((0..<10_000).map(String.init)), .spacing: .number(0)]
            lazyPatch.children = .arranged((0..<8).map { number in
                var row = HostPatch(id: .manual(String(number)), type: .text)
                row.properties = [.text: .string("File \(number)"), .height: .number(28)]
                return row
            })
            var scrollPatch = HostPatch(id: .manual("scroll"), type: .scrollView)
            scrollPatch.children = .arranged([lazyPatch])
            host.runtime.tree.apply(scrollPatch, complete: true)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            swiftomniui_winui_panel_watch_viewport(lazy.handle, false)
            lazy.viewportReported(Rect(0, 0, 0, 0))
            lazy.viewportChanged(Rect(0, 0, 0, 0))
            let root = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            WinUITestHost.window.show(root)
            WinUITestHost.pump(0.02)
            for _ in 0..<12 { host.layOut(); WinUIDoorbell.commitPending() }
            XCTAssertTrue(lazy.isAttached)
            let window = try XCTUnwrap(lazy.cells.window)
            XCTAssertGreaterThan(window.span.upperBound, window.span.lowerBound)
            XCTAssertFalse(lazy.cells.built.isEmpty, "attachment must request the first window without waiting for a scroll")
            XCTAssertLessThan(lazy.cells.built.count, 80)
        }
    }

    func testAListsMountedRequestRemainsReadyWhileAnotherViewNeedsRendering() throws {
        try onUIThread {
            let unrelated = State(wrappedValue: 0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack {
                    Text("Other \(unrelated.wrappedValue)")
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<10_000) { Text("File \($0)").frame(height: 28) }
                        }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            XCTAssertTrue(lazy.cells.requestedItemsAreCurrent)
            unrelated.wrappedValue += 1
            XCTAssertTrue(host.runtime.core.needsRender)
            XCTAssertTrue(lazy.cells.requestedItemsAreCurrent,
                          "another view's pending render must not stall this lazy window")
        }
    }

    func testOneViewportNoticeDoesNotSynchronouslyRefineEveryUnknownRow() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<10_000) { number in
                            Text("File \(number)").frame(height: number.isMultiple(of: 3) ? 96 : 28)
                        }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let before = lazy.cells.requests
            let target = Rect(0, 4_000, 320, 240)
            lazy.viewportChanged(target, effective: false, target: target)
            XCTAssertLessThanOrEqual(lazy.cells.requests - before, 1,
                                     "extent refinement continues in later layout turns")
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertLessThan(lazy.mounted.count, 80)
        }
    }

    func testDeferredRapidViewportChangesKeepOnlyTheLatestRequestedWindow() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<10_000) { Text("File \($0)").frame(height: 28) }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let requests = lazy.cells.requests
            do {
                let previous = WinUIView.arranging
                WinUIView.arranging += 1
                defer { WinUIView.arranging = previous }
                for offset in stride(from: 1_000.0, through: 8_000.0, by: 100) {
                    let rect = Rect(0, offset, 320, 240)
                    lazy.viewportChanged(rect, effective: false, target: rect)
                }
                XCTAssertEqual(lazy.cells.requests, requests, "native layout must not be reentered to realize intermediate windows")
            }
            WinUIDoorbell.commitPending()
            XCTAssertGreaterThan(lazy.cells.built.lowerBound, 100, "the deferred request must not revert to the old first window")
            XCTAssertLessThan(lazy.cells.requests - requests, 6, "coalesce the notices, allowing bounded measurement refinement")
            XCTAssertLessThan(lazy.mounted.count, 80)
        }
    }

    func testWithAnimationMovesLazyInsertionsAndDoesNotAnimateLaterScrolling() throws {
        try onUIThread {
            let rows = State(wrappedValue: Array(0..<1_000))
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { number in
                            Text("File \(number)")
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                        }
                        .transition(.opacity)
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            host.runtime.layoutMotion.applicationMotion = .none
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let identity = lazy.cells.identities[4]
            let retained = try XCTUnwrap(lazy.mounted[identity]?.view)
            let before = retained.placedFrame.y
            withAnimation(.eased(200, .linear)) { rows.wrappedValue.insert(-1, at: 0) }
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertTrue(lazy.mounted[identity]?.view === retained)
            clock.now = 100
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(retained.placedFrame.y, before + 14, accuracy: 1)
            clock.now = 200
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(retained.placedFrame.y, before + 28, accuracy: 1)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            scroll.scroller.move(to: Point(0, 4_000))
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertFalse(host.runtime.animator.isMoving, "scroll recycling must not inherit a data insertion transaction")
            XCTAssertLessThan(lazy.mounted.count, 80)
            for item in lazy.mounted.values { XCTAssertEqual(item.view.drawnOpacity, 1, accuracy: 0.01) }
        }
    }

    func testGraphRowsReleaseOffscreenViewsAndNeverBuildClosedDetails() throws {
        try onUIThread {
            let builds = ModifiedLazyBuilds()
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<10_000) { number in
                            HStack(spacing: 0) {
                                Canvas { context, size in
                                    context.fill(Path(Rect(0, 0, size.width, size.height)), with: .color(Color("#FF0000")))
                                    var path = Path()
                                    path.move(to: Point(16, 0))
                                    path.addCurve(to: Point(48, size.height),
                                                  control1: Point(16, 16), control2: Point(48, 16))
                                    context.stroke(path, with: .color(.white), lineWidth: 2)
                                }
                                .frame(width: 100, height: 32)
                                Text("Commit \(number)")
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .popover(isPresented: Binding(get: { false }, set: { _ in })) {
                                builds.calls += 1
                                return Text("Hidden detail")
                                    .onAppear { builds.numbers.insert(number) }
                            }
                        }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let baseline = WinUIView.liveCount
            weak var departed: WinUIView? = lazy.mounted.values.first?.view
            XCTAssertNotNil(departed)
            for offset in stride(from: 4_000.0, through: 24_000.0, by: 4_000) {
                scroll.scroller.move(to: Point(0, offset))
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertNil(departed, "offscreen native rows must be released rather than retained by scroll history")
                XCTAssertLessThan(lazy.mounted.count, 80)
                XCTAssertLessThan(WinUIView.liveCount, baseline + 300, "the live tree stays bounded by the viewport")
                XCTAssertEqual(builds.calls, 0, "closed details must not build during initialization or recycling")
                XCTAssertTrue(builds.numbers.isEmpty, "closed details must not start their onAppear work")
                XCTAssertEqual(host.views(WinUICanvasView.self).count, lazy.mounted.count)
                let canvas = try XCTUnwrap(host.views(WinUICanvasView.self).first)
                let pixels = canvas.pixels(at: [(8, 16)])
                XCTAssertEqual(pixels, [0xFFFF0000], "newly realized graph rows have painted their native surface")
            }
        }
    }

    func testFolderAnimationFramesReuseRowsAndMeasurements() throws {
        try onUIThread {
            let original = Array(0..<1_000)
            let rows = State(wrappedValue: original)
            let builds = ModifiedLazyBuilds()
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { number in
                            builds.calls += 1
                            builds.numbers.insert(number)
                            return Button {} label: {
                                HStack {
                                    Image(systemName: "folder")
                                    Text("File \(number)")
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                            .frame(height: 28)
                        }
                        .transition(.opacity.combined(with: .offset(y: -48)))
                    }
                    .animation(.eased(200, .linear))
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            clock.now += 200
            for _ in 0..<12 { host.step(); host.frame() }
            let identity = lazy.cells.identities[6]
            let retained = try XCTUnwrap(lazy.mounted[identity]?.view)
            let initialY = retained.placedFrame.y
            for expanded in [true, false] {
                let began = clock.now
                let before = retained.placedFrame.y
                rows.wrappedValue = expanded
                    ? Array(0..<3) + [1_000, 1_001] + Array(3..<1_000) : original
                for _ in 0..<12 { host.step(); host.frame() }
                let measurements = lazy.cells.measurements
                let descriptions = builds.calls
                let target = initialY + (expanded ? 56 : 0)
                for tick in stride(from: 20.0, through: 180.0, by: 20) {
                    clock.now = began + tick
                    host.frame()
                    host.step()
                    XCTAssertTrue(lazy.mounted[identity]?.view === retained)
                    XCTAssertEqual(retained.placedFrame.y, before + (target - before) * tick / 200, accuracy: 1)
                    XCTAssertEqual(lazy.cells.measurements, measurements, "moving rows reuse their measured sizes")
                    XCTAssertEqual(builds.calls, descriptions, "animation ticks must not describe the row source")
                }
                clock.now = began + 200
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertEqual(retained.placedFrame.y, target, accuracy: 1)
                XCTAssertLessThan(builds.numbers.count, 80, "only the viewport and its overscan are built")
            }
        }
    }

    func testCollapseBlurTransitionKeepsDepartingPresenterArrangedAndMovesSuffixRows() throws {
        try checkCollapseBlurSuffixDisplacement(premeasure: false)
    }

    func testCollapseBlurTransitionStartsUnrealizedSuffixAtItsPreviouslyMeasuredOffset() throws {
        try checkCollapseBlurSuffixDisplacement(premeasure: true)
    }

    private func checkCollapseBlurSuffixDisplacement(premeasure: Bool) throws {
        try onUIThread {
            let expanded = Array(0..<2) + Array(1_000..<1_025) + Array(2..<60)
            let collapsed = Array(0..<60)
            let rows = State(wrappedValue: expanded)
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { number in
                            Text("File \(number)")
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                        }
                        .transition(.blur.combined(with: .offset(y: -48)))
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let departingIdentity = lazy.cells.orderedIdentities[2]
            let suffixIdentity = lazy.cells.orderedIdentities[30]
            if premeasure {
                let scroller = try XCTUnwrap(host.views(WinUIScrollView.self).first).scroller
                for y in stride(from: 180.0, through: 1260.0, by: 180.0) {
                    scroller.move(to: Point(0, y))
                    for _ in 0..<12 { host.step(); host.frame() }
                }
                scroller.move(to: Point(0, 0))
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertEqual(scroller.standing.offset.y, 0, accuracy: 1)
            }
            XCTAssertNil(lazy.mounted[suffixIdentity], "suffix row 5 must start unmounted outside the expanded window")
            // A row with no old native presenter starts from the old document's
            // layout estimate. An authored frame on an unbuilt row cannot have
            // contributed its real height. Visiting the old rows first changes
            // that origin, even though the suffix presenter is recycled again.
            let predecessors = lazy.cells.orderedIdentities.prefix(30)
            let measuredCount = predecessors.filter { lazy.cells.extents.hasMeasurement(for: $0) }.count
            if premeasure {
                XCTAssertEqual(measuredCount, 30)
            } else {
                XCTAssertGreaterThan(measuredCount, 0)
                XCTAssertLessThan(measuredCount, 30)
            }
            let oldY = Double(measuredCount * 28 + (30 - measuredCount) * 44)
            XCTAssertEqual(lazy.cells.offset(of: 30), oldY, accuracy: 0.001)
            let finalY = 140.0
            let departingItem = try XCTUnwrap(lazy.mounted[departingIdentity])
            XCTAssertEqual(departingItem.view.presentationHandle, departingItem.view.handle)

            let began = clock.now
            withAnimation(.eased(200, .linear)) { rows.wrappedValue = collapsed }
            for _ in 0..<12 { host.step(); host.frame() }

            XCTAssertTrue(lazy.mounted[departingIdentity]?.departing == true)
            XCTAssertNotEqual(departingItem.view.presentationHandle, departingItem.view.handle,
                              "collapsing a settled row with .blur prepares its BlurPresenter")
            let suffixView = try XCTUnwrap(lazy.mounted[suffixIdentity]?.view)

            XCTAssertEqual(suffixView.placedFrame.y, oldY, accuracy: 1)
            for elapsed in [50.0, 100.0, 150.0] {
                clock.now = began + elapsed
                for _ in 0..<4 { host.frame(); host.step() }
                XCTAssertTrue(lazy.mounted[suffixIdentity]?.view === suffixView)
                XCTAssertEqual(suffixView.placedFrame.y, oldY + (finalY - oldY) * elapsed / 200,
                               accuracy: 2, "the same native row travels from its old lazy-document origin")
                if elapsed == 100 {
                    XCTAssertEqual(departingItem.view.drawnOpacity, 0.5, accuracy: 0.05)
                    XCTAssertGreaterThan(departingItem.view.laidOutFrame.width, 0)
                    XCTAssertEqual(departingItem.view.laidOutFrame.height, 28, accuracy: 1)
                }
            }

            clock.now = began + 200
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertTrue(lazy.mounted[suffixIdentity]?.view === suffixView)
            XCTAssertEqual(suffixView.placedFrame.y, finalY, accuracy: 1)
        }
    }

    func testAnEmptyFirstRowDoesNotBlockTheMeasuredWindow() throws {
        try onUIThread {
            let builds = ModifiedLazyBuilds()
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<100) { number in
                            builds.numbers.insert(number)
                            return Group {
                                if number == 0 { EmptyView() }
                                else { Text("Card \(number)").frame(height: 360) }
                            }
                        }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            XCTAssertEqual(builds.numbers, Set(0..<2))
            XCTAssertEqual(lazy.mounted.count, 1)
            XCTAssertEqual(lazy.cells.extents.extent(of: lazy.cells.identities[0]), 0)
            XCTAssertFalse(lazy.cells.needsMeasurement)
            XCTAssertTrue(host.views(WinUITextView.self).contains { $0.text == "Card 1" })
        }
    }

    func testTallGroupedPagesDoNotBuildTheirEstimatedScreenfulBeforeMeasuring() throws {
        try onUIThread {
            let showing = State(wrappedValue: true)
            let builds = ModifiedLazyBuilds()
            let host = WinUIRenderer.running(reducesMotion: true) {
                if showing.wrappedValue {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<100) { number in
                                builds.numbers.insert(number)
                                return VStack(spacing: 0) {
                                    ForEach(0..<9) { group in
                                        HStack {
                                            Text("Group \(number)-\(group)").font(.headline)
                                            Picker("", selection: Binding(get: { 0 }, set: { _ in })) {
                                                Text("First").tag(0)
                                                Text("Second").tag(1)
                                            }
                                        }
                                        .frame(height: 40)
                                    }
                                }
                                .frame(height: 360)
                            }
                            .transition(.opacity)
                        }
                    }
                    .frame(width: 320, height: 240)
                } else {
                    Text("Other page")
                }
            }
            for visit in 0..<3 {
                if visit > 0 {
                    showing.wrappedValue = false
                    for _ in 0..<8 { host.step() }
                    builds.numbers.removeAll()
                    showing.wrappedValue = true
                }
                for _ in 0..<12 { host.step() }
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                XCTAssertEqual(builds.numbers, [0], "only the visible card is built")
                XCTAssertEqual(lazy.mounted.count, 1)
                XCTAssertEqual(host.views(WinUIPickerView.self).count, 9)
                XCTAssertFalse(lazy.cells.needsMeasurement)
                let first = try XCTUnwrap(lazy.cells.orderedIdentities.first)
                XCTAssertEqual(lazy.cells.extents.extent(of: first), 360, accuracy: 1,
                               "the realized card must replace its own provisional extent")
                XCTAssertGreaterThan(lazy.cells.total, 360,
                                     "the document still accounts for unseen cards without realizing them")
            }
        }
    }

    func testFolderExpansionMeasuresOnlyNewRowsAndRetainsSurvivingMeasurements() throws {
        try onUIThread {
            let original = Array(0..<1_000)
            let rows = State(wrappedValue: original)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { number in
                            HStack {
                                Text("File \(number)")
                                Text("Kind").font(.caption)
                            }
                            .frame(height: 40)
                        }
                        .transition(.opacity)
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            for list in [Array(0..<3) + [1_000, 1_001] + Array(3..<1_000), original] {
                let before = lazy.cells.measurements
                let held = lazy.mounted.mapValues(\.view)
                rows.wrappedValue = list
                for _ in 0..<12 { host.step() }
                let incoming = lazy.mounted.filter { held[$0.key] !== $0.value.view }
                XCTAssertEqual(lazy.cells.measurements - before, incoming.count,
                               "a new lazy content closure must not discard unchanged rows' native sizes")
                for (identity, view) in held where lazy.mounted[identity] != nil {
                    XCTAssertTrue(lazy.mounted[identity]?.view === view)
                }
            }
        }
    }

    func testModifiedSourcesStayWindowedAcrossRepeatedPageSwitches() throws {
        try onUIThread {
            let showing = State(wrappedValue: true)
            let builds = ModifiedLazyBuilds()
            let host = WinUIRenderer.running(reducesMotion: true) {
                if showing.wrappedValue {
                    ModifiedLazyPage(items: Array(0..<10_000), builds: builds)
                } else {
                    Text("Other page")
                }
            }
            for _ in 0..<8 { host.step() }
            for visit in 0..<3 {
                if visit > 0 {
                    showing.wrappedValue = false
                    for _ in 0..<8 { host.step() }
                    XCTAssertTrue(host.views(WinUITextFieldView.self).isEmpty)
                    builds.numbers.removeAll()
                    showing.wrappedValue = true
                    for _ in 0..<8 { host.step() }
                }
                XCTAssertFalse(builds.numbers.isEmpty)
                XCTAssertLessThan(builds.numbers.count, 80, "each visit builds a viewport, not ten thousand rows")
                XCTAssertEqual(host.views(WinUIPickerView.self).count, 2, "ordinary grouped controls still expand")
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                XCTAssertEqual(lazy.cells.identities.count, 10_002)
                XCTAssertLessThan(lazy.mounted.count, 80)
                let work = [lazy.cells.requests, lazy.cells.measurements]
                for _ in 0..<4 { host.step() }
                XCTAssertEqual([lazy.cells.requests, lazy.cells.measurements], work, "idle layout reuses the window")
            }
        }
    }

    func testModifiedSourceUpdatesKeepNativeInputStateAndFocus() throws {
        try onUIThread {
            let original = Array(0..<10_000)
            let items = State(wrappedValue: original)
            let builds = ModifiedLazyBuilds()
            let host = WinUIRenderer.running(reducesMotion: true) {
                ModifiedLazyPage(items: items.wrappedValue, builds: builds)
            }
            for _ in 0..<8 { host.step() }
            let field = try XCTUnwrap(host.views(WinUITextFieldView.self).first { $0.text == "Row 1" })
            XCTAssertTrue(swiftomniui_winui_focus(field.handle, true))
            host.settle { builds.rows[1]?.focused == true }
            field.type("Edited")
            for _ in 0..<8 { host.step() }
            XCTAssertEqual(builds.rows[1]?.words, "Edited")

            for changed in [[0, 1, 10_000, 10_001] + Array(2..<10_000), original, [0, 2, 1] + Array(3..<10_000)] {
                builds.numbers.removeAll()
                items.wrappedValue = changed
                for _ in 0..<8 { host.step() }
                XCTAssertLessThan(builds.numbers.count, 80, "updates do not build the offscreen source")
                XCTAssertTrue(host.views(WinUITextFieldView.self).contains { $0 === field })
                XCTAssertEqual(field.text, "Edited")
                XCTAssertEqual(builds.rows[1]?.words, "Edited")
                XCTAssertEqual(builds.rows[1]?.focused, true)
                XCTAssertTrue(swiftomniui_winui_focused(field.handle))
            }
        }
    }

    func testChangingTheHeightOfAMountedRowKeepsTheLastNativeViewAtTheBottom() throws {
        try onUIThread {
            let height = State(wrappedValue: 40.0)
            let count = State(wrappedValue: 30)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<count.wrappedValue) { number in
                            Text("Row \(number)").frame(width: 80, height: number == 28 ? height.wrappedValue : 40)
                        }
                    }
                }.frame(width: 240, height: 240)
            }
            for _ in 0..<16 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 1)
            for _ in 0..<12 { host.step() }
            let target = scroll.scroller.standing.reach.y
            XCTAssertGreaterThan(target, 240)
            scroll.scroller.move(to: Point(0, target))
            host.settle {
                abs(scroll.scroller.standing.offset.y - target) < 1
                    && !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
            }
            for _ in 0..<8 { host.step(); host.frame() }
            let anchorID = lazy.cells.orderedIdentities[29]
            let loadingID = lazy.cells.orderedIdentities[28]
            let anchor = try XCTUnwrap(lazy.mounted[anchorID]?.view)
            let loading = try XCTUnwrap(lazy.mounted[loadingID]?.view)
            @MainActor func nativeViewport() throws -> Rect {
                if case .ready(let rect) = scroll.scroller.viewport(of: lazy), rect.height > 0 { return rect }
                return try XCTUnwrap(nil as Rect?, "need a stable native viewport")
            }
            let before = try nativeViewport()
            let oldEnd = anchor.laidOutFrame.y + anchor.laidOutFrame.height
            let oldRelative = oldEnd - (before.y + before.height)
            @MainActor func isNominated(_ view: WinUIView) -> Bool {
                let handle: SwiftOmniUIObjectRef
                if view.isLayoutOnly {
                    guard let identity = lazy.cells.orderedIdentities.first(where: { lazy.mounted[$0]?.view === view }),
                          lazy.debugAnchorState.hasPrefix("anchor=\(identity) standIn=\(identity) registered=true "),
                          let standIn = lazy.heldViews().last else { return false }
                    handle = standIn.presentationHandle
                } else {
                    handle = view.presentationHandle
                }
                var value = [CChar](repeating: 0, count: 2)
                XCTAssertEqual(swiftomniui_winui_read(handle, "scrollAnchorCandidate", &value, 2), 1)
                return value[0] == 49
            }
            XCTAssertTrue(anchor.isAttached && loading.isAttached)
            XCTAssertTrue(isNominated(anchor))
            XCTAssertEqual(oldRelative, 0, accuracy: 1, "anchor is the actual bottom row")
            XCTAssertGreaterThan(loading.laidOutFrame.y, before.y, "the row that changes is already visible")
            XCTAssertEqual(loading.laidOutFrame.height, 40, accuracy: 1)
            let oldTotal = lazy.cells.total
            for value in [72.0, 40.0] {
                withAnimation(nil) { height.wrappedValue = value }
                var missed = 0
                for _ in 0..<16 {
                    host.step(); host.frame()
                    if !isNominated(anchor) { missed += 1 }
                }
                XCTAssertEqual(missed, 0, "the same last native view stays nominated through each layout")
                let expectedChange = value - 40
                let viewport = try nativeViewport()
                let bounds = anchor.laidOutFrame
                XCTAssertTrue(lazy.mounted[anchorID]?.view === anchor && anchor.isAttached)
                XCTAssertTrue(lazy.mounted[loadingID]?.view === loading && loading.isAttached)
                XCTAssertEqual(loading.laidOutFrame.height, value, accuracy: 1,
                               "new height must actually reach the same mounted native view")
                XCTAssertEqual(lazy.cells.total, oldTotal + expectedChange, accuracy: 1)
                XCTAssertEqual(bounds.y + bounds.height, oldEnd + expectedChange, accuracy: 1)
                XCTAssertEqual(bounds.y + bounds.height - (viewport.y + viewport.height), oldRelative,
                               accuracy: 1, "retain the last native view's screen position when a mounted row resizes")
            }
            let away = scroll.scroller.standing.reach.y - 24
            scroll.scroller.move(to: Point(0, away))
            host.settle { abs(scroll.scroller.standing.offset.y - away) < 1
                && !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
            host.frame()
            host.step() // Flush the stand-in registration queued after Arrange.
            let near = try nativeViewport()
            XCTAssertEqual(scroll.scroller.standing.offset.y, away, accuracy: 1)
            XCTAssertLessThan(anchor.laidOutFrame.y, near.y + near.height, "the old tail still overlaps the viewport")
            XCTAssertFalse(isNominated(anchor), "real motion away from the end must release the tail")
            let first = try XCTUnwrap(lazy.cells.orderedIdentities.lazy.compactMap { lazy.mounted[$0]?.view }.first { row in
                let frame = row.laidOutFrame
                return row.isAttached && frame.height > 0 && frame.y < near.y + near.height && frame.y + frame.height > near.y
            })
            XCTAssertTrue(isNominated(first), lazy.debugAnchorState)

            count.wrappedValue = 31
            host.settle { lazy.cells.orderedIdentities.count == 31 && scroll.scroller.standing.reach.y >= target + 40 }
            let end = scroll.scroller.standing.reach.y
            scroll.scroller.move(to: Point(0, end))
            host.settle { abs(scroll.scroller.standing.offset.y - end) < 1
                && !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
            host.frame()
            host.step()
            let newTail = try XCTUnwrap(lazy.cells.orderedIdentities.last.flatMap { lazy.mounted[$0]?.view })
            XCTAssertEqual(scroll.scroller.standing.offset.y, scroll.scroller.standing.reach.y, accuracy: 1)
            XCTAssertFalse(newTail === anchor)
            XCTAssertTrue(isNominated(newTail), "an appended native view is now the real tail: \(lazy.debugAnchorState)")
            XCTAssertFalse(isNominated(anchor))
        }
    }

    func testBottomScrollPositionKeepsTheLastVisibleRowDuringFirstUpwardFill() throws {
        try onUIThread {
            let position = State(wrappedValue: ScrollPosition(edge: .bottom))
            let tallerRow = State<Int?>(wrappedValue: nil)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<120) { number in
                            Text("Message \(number)").frame(width: 160,
                                height: number == 110 ? 88 : number == tallerRow.wrappedValue ? 64 : 40)
                        }
                    }
                }
                .scrollPosition(position.projectedValue)
                .frame(width: 240, height: 240)
            }
            for _ in 0..<20 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let identities = lazy.cells.orderedIdentities
            let scroller = scroll.scroller
            @MainActor func viewport() throws -> Rect {
                if case .ready(let rect) = scroller.viewport(of: lazy), rect.height > 0 { return rect }
                return try XCTUnwrap(nil as Rect?, "need a native viewport")
            }

            let end = scroller.standing.reach.y
            XCTAssertGreaterThan(end, 400)
            XCTAssertEqual(scroller.standing.offset.y, end, accuracy: 1)
            XCTAssertFalse(lazy.cells.extents.hasMeasurement(for: identities[110]), "the older message must still be estimated")
            let oldViewport = try viewport()
            let distance = 192.0
            let visibleTop = oldViewport.y - distance
            let index = try XCTUnwrap(identities.indices.reversed().first { index in
                guard let row = lazy.mounted[identities[index]]?.view, row.isAttached else { return false }
                let frame = row.laidOutFrame
                return frame.height > 0 && frame.y < visibleTop + oldViewport.height && frame.y + frame.height > visibleTop
            })
            XCTAssertLessThan(index, identities.count - 1, "the anchor must be visible after the input, not the document tail")
            let anchor = try XCTUnwrap(lazy.mounted[identities[index]]?.view)
            let oldEnd = anchor.laidOutFrame.y + anchor.laidOutFrame.height
            let screenEnd = oldEnd - visibleTop

            scroller.held(true)
            swiftomniui_winui_scroller_move(scroller.handle, 0, end - distance, false)
            let moved = try viewport()
            let movedEnd = anchor.laidOutFrame.y + anchor.laidOutFrame.height
            XCTAssertEqual(movedEnd - moved.y, screenEnd, accuracy: 1,
                           "first input: row \(index) end \(oldEnd) → \(movedEnd); viewport expected \(visibleTop), actual \(moved.y); \(lazy.debugAnchorState)")
            host.runtime.displayCycle.frame(now: host.frameClock.now())
            XCTAssertTrue(lazy.cells.extents.hasMeasurement(for: identities[110]))
            XCTAssertEqual(lazy.cells.extents.extent(of: identities[110]), 88, accuracy: 1)
            var coldEnds: [Double] = []
            for _ in 0..<8 {
                let rect = try viewport()
                coldEnds.append(anchor.laidOutFrame.y + anchor.laidOutFrame.height - rect.y)
                host.step(); host.frame()
            }
            XCTAssertTrue(coldEnds.allSatisfy { abs($0 - screenEnd) <= 1 },
                          "first-time measurement moved the last visible message: \(screenEnd) → \(coldEnds)")
            XCTAssertTrue(lazy.mounted[identities[index]]?.view === anchor && anchor.isAttached)
            XCTAssertGreaterThan(scroller.standing.reach.y - scroller.standing.offset.y, 100,
                                 "preserving the last visible message must not snap to the document tail")

            let warm = try viewport()
            let bottom = try XCTUnwrap(identities.indices.reversed().first { index in
                guard let row = lazy.mounted[identities[index]]?.view, row.isAttached else { return false }
                let frame = row.laidOutFrame
                return frame.height > 0 && frame.y < warm.y + warm.height && frame.y + frame.height > warm.y
            })
            let bottomRow = try XCTUnwrap(lazy.mounted[identities[bottom]]?.view)
            XCTAssertTrue(lazy.debugAnchorState.hasPrefix("anchor=\(identities[bottom]) "), lazy.debugAnchorState)
            let warmEnd = bottomRow.laidOutFrame.y + bottomRow.laidOutFrame.height - warm.y
            let warmOffset = scroller.standing.offset.y
            for delta in [-8.0, 0.0] {
                swiftomniui_winui_scroller_move(scroller.handle, 0, warmOffset + delta, false)
                host.runtime.displayCycle.frame(now: host.frameClock.now())
                let rect = try viewport()
                XCTAssertEqual(bottomRow.laidOutFrame.y + bottomRow.laidOutFrame.height - rect.y, warmEnd - delta, accuracy: 1,
                               "scrolling within the already measured window must reflect only the new input")
            }
            scroller.held(false)
            let rect = try viewport()
            let above = try XCTUnwrap((0..<bottom).reversed().first { index in
                guard let row = lazy.mounted[identities[index]]?.view, row.isAttached else { return false }
                return index != 110 && row.laidOutFrame.y >= rect.y && row.laidOutFrame.y < rect.y + rect.height
            })
            let aboveView = try XCTUnwrap(lazy.mounted[identities[above]]?.view)
            XCTAssertEqual(aboveView.laidOutFrame.height, 40, accuracy: 1)
            tallerRow.wrappedValue = above
            var resizedEnds: [Double] = []
            for _ in 0..<8 {
                host.step(); host.frame()
                let rect = try viewport()
                resizedEnds.append(bottomRow.laidOutFrame.y + bottomRow.laidOutFrame.height - rect.y)
            }
            XCTAssertEqual(aboveView.laidOutFrame.height, 64, accuracy: 1)
            XCTAssertTrue(resizedEnds.allSatisfy { abs($0 - warmEnd) <= 1 },
                          "growing a visible message above the anchor moved it: \(warmEnd) → \(resizedEnds)")
        }
    }

    func testInsertedTallerRunKeepsFirstNativeViewAndThenAcceptsSmallScroll() throws {
        try onUIThread {
            let rows = State(wrappedValue: Array(0..<80))
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { number in
                            Text("Row \(number)").frame(width: 80, height: number == 1000 ? 72 : 40)
                        }
                    }
                }.frame(width: 240, height: 240)
            }
            for _ in 0..<16 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            giveExactGeometry(lazy, extent: 40, perRun: 1)
            for _ in 0..<12 { host.step() }
            scroll.scroller.move(to: Point(0, 327))
            host.settle {
                abs(scroll.scroller.standing.offset.y - 327) < 1
                    && !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
            }
            for _ in 0..<8 { host.step(); host.frame() }
            @MainActor func viewport() throws -> Rect {
                if case .ready(let rect) = scroll.scroller.viewport(of: lazy), rect.height > 0 { return rect }
                return try XCTUnwrap(nil as Rect?, "need an actual presented native viewport")
            }
            let before = try viewport()
            let first = try XCTUnwrap(lazy.cells.orderedIdentities.indices.first { index in
                guard let item = lazy.mounted[lazy.cells.orderedIdentities[index]], item.isShown,
                      !item.departing else { return false }
                let frame = item.view.laidOutFrame
                return item.view.isAttached && frame.height > 0
                    && frame.y < before.y + before.height && frame.y + frame.height > before.y
            })
            XCTAssertEqual(first, 8, "establish the real partially visible first row")
            let identity = lazy.cells.orderedIdentities[first]
            let view = try XCTUnwrap(lazy.mounted[identity]?.view)
            let relative = view.laidOutFrame.y - before.y
            XCTAssertEqual(relative, -7, accuracy: 1)
            let oldFrame = view.laidOutFrame
            let oldTotal = lazy.cells.total
            withAnimation(nil) { rows.wrappedValue.insert(1000, at: first) }
            for _ in 0..<16 { host.step(); host.frame() }
            XCTAssertGreaterThan(lazy.cells.total, oldTotal, "insertion must actually expand layout")
            XCTAssertTrue(lazy.mounted[identity]?.view === view && view.isAttached)
            XCTAssertGreaterThan(view.laidOutFrame.y, oldFrame.y, "the row moved in its document")
            let after = try viewport()
            XCTAssertEqual(view.laidOutFrame.y - after.y, relative, accuracy: 1,
                           "its realized View, not the old numeric index, anchors the viewport")
            let target = scroll.scroller.standing.offset.y + 24
            scroll.scroller.move(to: Point(0, target))
            host.settle {
                abs(scroll.scroller.standing.offset.y - target) < 1
                    && !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
            }
            for _ in 0..<8 { host.step(); host.frame() }
            XCTAssertTrue(lazy.mounted[identity]?.view === view && view.isAttached)
            XCTAssertEqual(scroll.scroller.standing.offset.y, target, accuracy: 1)
            let final = try viewport()
            XCTAssertEqual(view.laidOutFrame.y - final.y, relative - 24, accuracy: 1,
                           "a subsequent scroll must not be undone by the prior geometry change")
        }
    }

    func testChangedGeometryCannotRewriteLaterScrollInput() throws {
        try onUIThread {
            for kind in 0..<4 {
                let horizontal = kind % 2 == 1
                let perRun = kind < 2 ? 1 : 4
                let rows = State(wrappedValue: Array(0..<1_000))
                let height = State(wrappedValue: 40.0)
                let host = WinUIRenderer.running {
                    let content = ForEach(rows.wrappedValue) { number in
                        Text("Row \(number)").frame(width: horizontal ? height.wrappedValue : 80,
                                                  height: horizontal ? 40 : height.wrappedValue)
                    }
                    return ScrollView(horizontal ? .horizontal : .vertical) {
                        Group {
                            if kind == 0 { LazyVStack(spacing: 0) { content } }
                            else if kind == 1 { LazyHStack(spacing: 0) { content } }
                            else if kind == 2 {
                                LazyVGrid(columns: Array(repeating: GridItem(.fixed(80)), count: 4), spacing: 0) { content }
                            } else {
                                LazyHGrid(rows: Array(repeating: GridItem(.fixed(40)), count: 4), spacing: 0) { content }
                            }
                        }
                    }.frame(width: 480, height: 240).animation(nil)
                }
                for _ in 0..<12 { host.step() }
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                scroll.scroller.move(to: Point(horizontal ? 800 : 0, horizontal ? 0 : 800))
                for _ in 0..<8 { host.step() }
                for phase in 0..<6 {
                    let span = try XCTUnwrap(lazy.span)
                    let first = kind < 2 ? lazy.cells.places(in: span, overscan: 0).lowerBound
                        : lazy.cells.runs.places(in: span, overscan: 0, count: rows.wrappedValue.count / perRun).lowerBound * perRun
                    let identity = lazy.cells.identities[first]
                    let row = try XCTUnwrap(lazy.mounted[identity]?.view)
                    let original = horizontal ? row.origin.x : row.origin.y
                    withAnimation(nil) {
                        if phase < 2 { rows.wrappedValue.removeFirst(perRun) }
                        else if phase < 4 { height.wrappedValue += 8 }
                        else { height.wrappedValue -= 8 }
                    }
                    host.runtime.pump.turn()
                    host.layOut()
                    let offset = scroll.scroller.nextOffset ?? scroll.scroller.standing.offset
                    let along = (horizontal ? offset.x : offset.y) + (phase.isMultiple(of: 2) ? 24 : -24)
                    let target = Point(horizontal ? along : 0, horizontal ? 0 : along)
                    scroll.scroller.move(to: target)
                    for _ in 0..<12 { host.step() }
                    let standing = scroll.scroller.standing.offset
                    XCTAssertEqual(horizontal ? row.origin.x : row.origin.y,
                                   original - (phase.isMultiple(of: 2) ? 24 : -24), accuracy: 1,
                                   "kind \(kind), phase \(phase): geometry must preserve the visible anchor and new input")
                    var displayed = [Double](repeating: 0, count: 6)
                    XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &displayed),
                                   SwiftOmniUIViewportReady)
                    XCTAssertEqual(-displayed[horizontal ? 4 : 5], horizontal ? standing.x : standing.y, accuracy: 1)
                    XCTAssertFalse(lazy.mounted.isEmpty)
                }
            }
        }
    }

    func testContinuousScrollWorkIsBoundedByIncomingRows() throws {
        try onUIThread {
            for count in [1_000, 10_000] {
                for kind in 0..<4 {
                    let host = WinUIRenderer.running { ExactLazyPage(kind: kind, count: count, complex: true) }
                    for _ in 0..<12 { host.step() }
                    let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                    let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                    let horizontal = kind % 2 == 1
                    let extent = horizontal ? 80.0 : 40.0
                    let perRun = kind < 2 ? 1 : 4
                    giveExactGeometry(lazy, extent: extent, perRun: perRun)
                    for _ in 0..<8 { host.step() }
                    let start = extent * 20 + 5
                    scroll.scroller.move(to: Point(horizontal ? start : 0, horizontal ? 0 : start))
                    for _ in 0..<8 { host.step() }
                    @MainActor func checkVisibleRows(at offset: Double) throws {
                        var viewport = [Double](repeating: 0, count: 6)
                        XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &viewport),
                                       SwiftOmniUIViewportReady)
                        let origin = viewport[horizontal ? 0 : 1]
                        let room = viewport[horizontal ? 2 : 3]
                        XCTAssertEqual(origin, offset, accuracy: 1)
                        XCTAssertEqual(room, horizontal ? 480 : 240, accuracy: 0.001)
                        let first = Int((offset / extent).rounded(.down))
                        let end = Int(((offset + room) / extent).rounded(.up))
                        for index in (first * perRun)..<(end * perRun) {
                            let identity = lazy.cells.orderedIdentities[index]
                            let row = try XCTUnwrap(lazy.mounted[identity]?.view)
                            XCTAssertTrue(row.isAttached)
                            XCTAssertTrue(host.view(id: .manual("tile-\(index)")) === row)
                            let native = row.laidOutFrame
                            XCTAssertEqual(horizontal ? native.x : native.y,
                                           Double(index / perRun) * extent, accuracy: 0.001)
                            XCTAssertEqual(native.width, 80, accuracy: 0.001)
                            XCTAssertEqual(native.height, 40, accuracy: 0.001)
                        }
                    }
                    try checkVisibleRows(at: start)
                    let built = lazy.cells.built
                    let retained = lazy.mounted.mapValues(\.view)
                    let measured = lazy.cells.measurements
                    let requests = lazy.cells.requests
                    for step in 1...16 {
                        let offset = start + Double(step)
                        scroll.scroller.move(to: Point(horizontal ? offset : 0, horizontal ? 0 : offset))
                        host.step()
                        host.layOut()
                        XCTAssertEqual(lazy.cells.built, built)
                    }
                    XCTAssertEqual(lazy.cells.measurements, measured, "unchanged window: count \(count), kind \(kind)")
                    XCTAssertEqual(lazy.cells.requests, requests)
                    for (identity, view) in retained { XCTAssertTrue(lazy.mounted[identity]?.view === view) }
                    var displayed = [Double](repeating: 0, count: 6)
                    // A program's move lands a few compositor ticks after it is asked (`ScrollTo`'s queue).
                    host.settle {
                        XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &displayed),
                                       SwiftOmniUIViewportReady)
                        return abs(-displayed[horizontal ? 4 : 5] - (start + 16)) < 1
                    }
                    XCTAssertEqual(-displayed[horizontal ? 4 : 5], start + 16, accuracy: 1)
                    try checkVisibleRows(at: start + 16)
                    XCTAssertEqual(lazy.cells.built, built)
                    let document = try XCTUnwrap(lazy.placingLayout as? WinUIScrollDocument)
                    let documentMeasure = document.measurementRevision
                    var entered = 0
                    // The wider grid buffer may already contain the next run. Check every
                    // crossing until a new run actually enters the built window.
                    for run in 21...23 {
                        let beforeBoundary = lazy.cells.measurements
                        let previous = lazy.cells.built
                        let next = extent * Double(run) + 5
                        scroll.scroller.move(to: Point(horizontal ? next : 0, horizontal ? 0 : next))
                        host.settle {
                            let offset = scroll.scroller.standing.offset
                            return !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
                                && abs((horizontal ? offset.x : offset.y) - next) < 1
                                && lazy.span.map { lazy.hasMountedWindow(in: $0) } == true
                        }
                        XCTAssertFalse(swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle))
                        // Completion queues the actual viewport reconciliation.
                        WinUIDoorbell.commitPending()
                        try checkVisibleRows(at: next)
                        let incoming = lazy.cells.built.filter { !previous.contains($0) }
                        let newRows = lazy.mounted.keys.filter { retained[$0] == nil }
                        XCTAssertEqual(Set(newRows), Set(incoming.map { lazy.cells.orderedIdentities[$0] }))
                        XCTAssertEqual(lazy.cells.measurements - beforeBoundary, incoming.count,
                                       "measure each incoming row once per proposal: count \(count), kind \(kind)")
                        if !incoming.isEmpty {
                            entered = incoming.count
                            break
                        }
                    }
                    XCTAssertEqual(entered, perRun, "crossing the built window adds exactly one run")
                    XCTAssertEqual(document.measurementRevision, documentMeasure,
                                   "recycling measured rows must not remeasure the entire scroll document")
                    // Optional lookahead follows the required boundary work on a later frame.
                    let beforeLookahead = lazy.cells.built
                    let lookaheadMeasurements = lazy.cells.measurements
                    host.step()
                    host.settle { !host.runtime.lazyPrefetch.isPending && !WinUIDoorbell.hasPendingWork }
                    let lookaheadRows = lazy.cells.built.filter { !beforeLookahead.contains($0) }
                    XCTAssertEqual(lazy.cells.measurements - lookaheadMeasurements, lookaheadRows.count,
                                   "optional lookahead also measures only newly built rows")
                    XCTAssertEqual(document.measurementRevision, documentMeasure)
                    let idle = [lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements]
                    for _ in 0..<20 { host.step() }
                    XCTAssertEqual([lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements], idle)
                }
            }
        }
    }

    func testPaintingMountedRowsKeepsTheLazyDocumentMeasurement() throws {
        try onUIThread {
            let highlighted = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(0..<10_000) { number in
                            Text("File \(number)")
                                .foregroundStyle(highlighted.wrappedValue
                                    ? Color("#FF0000") : Color("#0000FF"))
                                .frame(height: 28)
                        }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let document = try XCTUnwrap(lazy.placingLayout as? WinUIScrollDocument)
            let held = lazy.mounted.mapValues(\.view)
            let measurements = lazy.cells.measurements
            let searches = lazy.cells.searches
            let documentRevision = document.measurementRevision
            highlighted.wrappedValue = true
            for _ in 0..<8 { host.step(); host.frame() }
            XCTAssertEqual(lazy.cells.measurements, measurements,
                           "paint-only updates must reuse measured row extents")
            XCTAssertEqual(lazy.cells.searches, searches,
                           "paint-only updates must not search the row source again")
            XCTAssertEqual(document.measurementRevision, documentRevision,
                           "paint-only updates must not invalidate the scroll document")
            for (identity, view) in held { XCTAssertTrue(lazy.mounted[identity]?.view === view) }
            XCTAssertEqual(lazy.cells.extents.spacing, 8)
        }
    }

    func testScrollMetadataDoesNotReplaceTheNativeViewport() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<10_000) { number in
                            Text("Commit \(number)").frame(height: 32)
                        }
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let firstWindow = lazy.cells.built
            let firstView = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[firstWindow.lowerBound]]?.view)
            let requested = lazy.cells.requests
            let standing = scroll.scroller.standing.offset
            scroll.scroller.nextOffset = Point(0, standing.y + 4_000)
            for ear in scroll.scroller.ears { ear.moved() }
            XCTAssertEqual(lazy.cells.built, firstWindow,
                           "scroll metadata cannot replace the current native viewport")
            XCTAssertEqual(lazy.cells.requests, requested,
                           "native callbacks coalesce realization after the callback")
            XCTAssertLessThan(lazy.cells.built.count, 20,
                              "a distant fling requests the announced viewport before optional look-ahead")
            scroll.scroller.nextOffset = nil
            scroll.scroller.move(to: Point(0, standing.y + 4_000))
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertFalse(lazy.mounted.isEmpty)
            XCTAssertFalse(lazy.mounted.values.contains { $0.view === firstView },
                           "rows outside the moving window leave the native tree")
        }
    }

    func testEdgeScrollKeepsTheOverlappingNativeInputAndItsFocus() throws {
        try onUIThread {
            let builds = ModifiedLazyBuilds()
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<100) { number in
                            let row = ModifiedLazyInputRow(number: number)
                            builds.rows[number] = row
                            return row
                        }
                    }
                }.frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let field = try XCTUnwrap(host.views(WinUITextFieldView.self).first { $0.text == "Row 5" })
            XCTAssertTrue(swiftomniui_winui_focus(field.handle, true))
            host.settle { builds.rows[5]?.focused == true }
            let previous = lazy.cells.built

            scroll.scroller.move(to: Point(0, 80))
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertNotEqual(lazy.cells.built, previous)
            XCTAssertTrue(host.views(WinUITextFieldView.self).contains { $0 === field })
            XCTAssertEqual(builds.rows[5]?.focused, true)
            XCTAssertTrue(swiftomniui_winui_focused(field.handle),
                          "an edge update must keep the overlapping XAML control attached")
        }
    }

    func testIntrinsicProposalsKeepEveryLazyContainersCommittedGeometry() throws {
        try onUIThread {
            for kind in 0..<4 {
                let horizontal = kind % 2 == 1
                let rows = State(wrappedValue: Array(0..<100))
                let host = WinUIRenderer.running(room: LayoutSize(width: 480, height: 240)) {
                    let content = ForEach(rows.wrappedValue) { number in
                        Text("Row \(number): " + String(repeating: "words that wrap ", count: 12))
                            .frame(width: horizontal ? 80 : nil, height: horizontal ? 40 : nil)
                            .frame(maxWidth: horizontal ? nil : .infinity)
                    }
                    return ScrollView(horizontal ? .horizontal : .vertical) {
                        Group {
                            if kind == 0 { LazyVStack(spacing: 0) { content } }
                            else if kind == 1 { LazyHStack(spacing: 0) { content } }
                            else if kind == 2 {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 0)], spacing: 0) { content }
                            } else {
                                LazyHGrid(rows: [GridItem(.fixed(40)), GridItem(.fixed(40))], spacing: 0) { content }
                            }
                        }
                    }
                    .frame(width: 480, height: 240)
                    .animation(nil)
                }
                for _ in 0..<8 { host.step() }
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                let window = try XCTUnwrap(lazy.cells.window)
                XCTAssertEqual(window.perRun, kind == 2 ? 4 : (kind == 3 ? 2 : 1))
                XCTAssertGreaterThan(lazy.mounted.count, window.perRun)
                let canonical = lazy.laidOutFrame.width
                _ = lazy.naturalSize(width: canonical)
                let runCount = (lazy.cells.identities.count + window.perRun - 1) / window.perRun
                let total = kind < 2 ? lazy.cells.total : lazy.cells.runs.total(count: runCount)
                let revisions = [lazy.cells.extents.revision, lazy.cells.runs.revision]
                let built = lazy.cells.built
                let retained = lazy.mounted.mapValues(\.view)
                let placed = retained.mapValues(\.placedFrame)
                let native = retained.mapValues(\.laidOutFrame)
                let origins = retained.mapValues(\.origin)
                let viewport = scroll.scroller.laidOutFrame
                let standing = scroll.scroller.standing
                XCTAssertGreaterThan(horizontal ? standing.reach.x : standing.reach.y, 0)
                for phase in 0..<2 {
                    if phase == 0 {
                        let revision = lazy.measurementRevision
                        for proposal: Double? in [nil, 0, 72, canonical, nil, 72, canonical] {
                            _ = lazy.naturalSize(width: proposal)
                        }
                        WinUIDoorbell.turn()
                        XCTAssertEqual(lazy.measurementRevision, revision,
                                       "intrinsic queries must not invalidate committed geometry")
                    } else {
                        host.layOut()
                        for _ in 0..<8 { host.step() }
                    }
                    XCTAssertEqual([lazy.cells.extents.revision, lazy.cells.runs.revision], revisions)
                    XCTAssertEqual(kind < 2 ? lazy.cells.total : lazy.cells.runs.total(count: runCount), total)
                    XCTAssertEqual(lazy.cells.built, built)
                    XCTAssertEqual(lazy.cells.window?.span, window.span)
                    XCTAssertEqual(lazy.cells.window?.revision, window.revision)
                    XCTAssertEqual(lazy.cells.window?.perRun, window.perRun)
                    XCTAssertEqual(scroll.scroller.laidOutFrame, viewport)
                    XCTAssertEqual(scroll.scroller.standing.reach, standing.reach)
                    XCTAssertEqual(scroll.scroller.standing.offset, standing.offset)
                    XCTAssertEqual(Set(lazy.mounted.keys), Set(retained.keys))
                    for (identity, view) in retained {
                        XCTAssertTrue(lazy.mounted[identity]?.view === view)
                        XCTAssertEqual(view.placedFrame, placed[identity])
                        XCTAssertEqual(view.laidOutFrame, native[identity])
                        XCTAssertEqual(view.origin, origins[identity])
                        XCTAssertGreaterThan(view.laidOutFrame.width, 0)
                        XCTAssertGreaterThan(view.laidOutFrame.height, 0)
                    }
                }
            }
        }
    }

    func testAddingToAnEmptyLazyStackRunsTheInsertionTransition() throws {
        try onUIThread {
            let clock = TestClock()
            let rows = State(wrappedValue: [Int]())
            let host = WinUIRenderer.running(clock: clock) {
                LazyVStack(spacing: 0) {
                    ForEach(rows.wrappedValue) { number in
                        Text("Row \(number)").frame(height: 40)
                    }
                }
                .animation(.eased(200, .linear))
                .frame(width: 240, height: 240)
            }

            for _ in 0..<8 {
                host.step()
                host.frame()
            }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            for number in 0..<2 {
                rows.wrappedValue = [number]
                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
                let row = try XCTUnwrap(lazy.mounted.values.first?.view)
                XCTAssertEqual(row.drawnOpacity, 0, accuracy: 0.01)
                clock.now += 100
                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
                XCTAssertEqual(row.drawnOpacity, 0.5, accuracy: 0.01)
                clock.now += 100
                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
                XCTAssertEqual(row.drawnOpacity, 1, accuracy: 0.01)
                rows.wrappedValue = []
                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
            }

        }
    }

    func testDeletingBeforeTheViewportKeepsThePresentedAnchor() throws {
        try onUIThread {
            for kind in 0..<4 {
                let horizontal = kind % 2 == 1
                let perRun = kind < 2 ? 1 : 2
                let clock = TestClock()
                let rows = State(wrappedValue: Array(0..<100))
                let host = WinUIRenderer.running(clock: clock) {
                    let content = ForEach(rows.wrappedValue) { number in
                        Text("Row \(number)").frame(width: 40, height: 40)
                    }
                    return ScrollView(horizontal ? .horizontal : .vertical) {
                        Group {
                            if kind == 0 { LazyVStack(spacing: 0) { content } }
                            else if kind == 1 { LazyHStack(spacing: 0) { content } }
                            else if kind == 2 {
                                LazyVGrid(columns: [GridItem(.fixed(40)), GridItem(.fixed(40))], spacing: 0) { content }
                            } else {
                                LazyHGrid(rows: [GridItem(.fixed(40)), GridItem(.fixed(40))], spacing: 0) { content }
                            }
                        }
                        .animation(.eased(200, .linear))
                    }
                    .frame(width: 240, height: 240)
                }

                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                scroll.scroller.move(to: Point(horizontal ? 400 : 0, horizontal ? 0 : 400))
                host.settle { !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
                @MainActor func presentedWindow() throws -> Range<Double> {
                    if case .ready(let rect) = scroll.scroller.viewport(of: lazy) {
                        let origin = horizontal ? rect.x : rect.y
                        let extent = horizontal ? rect.width : rect.height
                        XCTAssertGreaterThan(extent, 0)
                        return origin..<(origin + max(0, extent))
                    }
                    return try XCTUnwrap(nil as Range<Double>?, "the native viewport must be available")
                }
                // RecycledLazyVStack selects a presented row to anchor; a
                // requested offset need not start at its nominal source index
                // while preceding rows still have provisional extents.
                let viewport = try presentedWindow()
                let first = try XCTUnwrap(lazy.cells.orderedIdentities.indices.first { index in
                    guard let item = lazy.mounted[lazy.cells.orderedIdentities[index]],
                          item.isShown, !item.departing else { return false }
                    let frame = item.view.laidOutFrame
                    let origin = horizontal ? frame.x : frame.y
                    let extent = horizontal ? frame.width : frame.height
                    return extent > 0 && origin < viewport.upperBound && origin + extent > viewport.lowerBound
                })
                let identity = lazy.cells.orderedIdentities[first]
                let retained = try XCTUnwrap(lazy.mounted[identity]?.view)
                let anchorRun = first / perRun
                XCTAssertGreaterThan(anchorRun, 1)
                @MainActor func relativePosition() throws -> Double {
                    let frame = retained.laidOutFrame
                    return (horizontal ? frame.x : frame.y) - (try presentedWindow().lowerBound)
                }
                for removed in [anchorRun + 1, anchorRun - 1, 0] {
                    let relative = try relativePosition()
                    let began = clock.now
                    rows.wrappedValue.removeAll { (removed * perRun..<((removed + 1) * perRun)).contains($0) }
                    for tick in stride(from: 0.0, through: 240.0, by: 40) {
                        clock.now = began + tick
                        for _ in 0..<8 {
                            host.step()
                            host.frame()
                        }
                        XCTAssertTrue(lazy.mounted[identity]?.view === retained)
                        XCTAssertEqual(try relativePosition(), relative, accuracy: 1,
                                       "removing \(removed), at \(tick) ms must keep the visible anchor in place")
                    }
                }
            }
        }
    }

    func testDataChangesAnimateInEveryLazyDirection() throws {
        try onUIThread {
            for kind in 0..<4 {
                let clock = TestClock()
                let rows = State(wrappedValue: Array(0..<40))
                let extent = State(wrappedValue: 40.0)
                let horizontal = kind % 2 == 1
                let perRun = kind < 2 ? 1 : 2
                let host = WinUIRenderer.running(clock: clock) {
                    let content = ForEach(rows.wrappedValue) { number in
                        ResizingLazyRow(number: number, varies: number < perRun,
                                        horizontal: horizontal, extent: extent.projectedValue)
                    }
                    return ScrollView(horizontal ? .horizontal : .vertical) {
                        Group {
                            if kind == 0 { LazyVStack(spacing: 0) { content } }
                            else if kind == 1 { LazyHStack(spacing: 0) { content } }
                            else if kind == 2 {
                                LazyVGrid(columns: [GridItem(.fixed(40)), GridItem(.fixed(40))], spacing: 0) { content }
                            } else {
                                LazyHGrid(rows: [GridItem(.fixed(40)), GridItem(.fixed(40))], spacing: 0) { content }
                            }
                        }
                        .animation(.eased(200, .linear))
                    }
                    .frame(width: 240, height: 240)
                }
                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let identity = lazy.cells.identities[perRun * 2]
                let retained = try XCTUnwrap(lazy.mounted[identity]?.view)
                for operation in 0..<5 {
                    let before = horizontal ? retained.placedFrame.x : retained.placedFrame.y
                    let began = clock.now
                    let leaving = lazy.mounted[lazy.cells.identities[perRun]]?.view
                    if operation == 0 { rows.wrappedValue.removeSubrange(perRun..<perRun * 2) }
                    else if operation == 1 { rows.wrappedValue.insert(contentsOf: 100..<100 + perRun, at: perRun) }
                    else if operation == 2 { rows.wrappedValue.swapAt(perRun * 2, perRun * 3) }
                    else if operation == 3 { extent.wrappedValue = 80 }
                    else { extent.wrappedValue = 40 }
                    for _ in 0..<8 {
                        host.step()
                        host.frame()
                    }
                    let joining = operation == 1 ? lazy.mounted[lazy.cells.identities[perRun]]?.view : nil
                    if operation == 0 { XCTAssertEqual(try XCTUnwrap(leaving).drawnOpacity, 1, accuracy: 0.01) }
                    if let joining { XCTAssertEqual(joining.drawnOpacity, 0, accuracy: 0.01) }
                    let target = before + (operation == 0 || operation == 4 ? -40 : 40)
                    XCTAssertEqual(horizontal ? retained.placedFrame.x : retained.placedFrame.y, before, accuracy: 1,
                                   "kind \(kind), operation \(operation) must start at the old position")
                    clock.now = began + 100
                    for _ in 0..<8 {
                        host.step()
                        host.frame()
                    }
                    XCTAssertEqual(horizontal ? retained.placedFrame.x : retained.placedFrame.y, (before + target) / 2, accuracy: 1,
                                   "kind \(kind), operation \(operation) must pass through the midpoint")
                    if operation == 0 { XCTAssertEqual(try XCTUnwrap(leaving).drawnOpacity, 0.5, accuracy: 0.01) }
                    if let joining { XCTAssertEqual(joining.drawnOpacity, 0.5, accuracy: 0.01) }
                    clock.now = began + 200
                    for _ in 0..<8 {
                        host.step()
                        host.frame()
                    }
                    XCTAssertEqual(horizontal ? retained.placedFrame.x : retained.placedFrame.y, target, accuracy: 1)
                    XCTAssertTrue(lazy.mounted[identity]?.view === retained)
                    if let joining { XCTAssertEqual(joining.drawnOpacity, 1, accuracy: 0.01) }
                }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                scroll.scroller.move(to: Point(horizontal ? 480 : 0, horizontal ? 0 : 480))
                for _ in 0..<8 {
                    host.step()
                    host.frame()
                }
                XCTAssertFalse(host.runtime.animator.isMoving, "scrolling must not start data transitions")
                for item in lazy.mounted.values { XCTAssertEqual(item.view.drawnOpacity, 1, accuracy: 0.01) }

            }
        }
    }


    func testDeletingDataAnimatesRetainedRowsAfterTheMeasureWindowChanges() throws {
        try onUIThread {
            let clock = TestClock()
            let rows = State(wrappedValue: Array(0..<1_000))
            let standing = State(wrappedValue: 0)
            let host = WinUIRenderer.running(clock: clock) {
                VStack {
                    Text("\(standing.wrappedValue) standing")
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(rows.wrappedValue) { row in
                                HStack {
                                    Text("Row \(row)")
                                    Button("Delete \(row)") { rows.wrappedValue.removeAll { $0 == row } }
                                }
                                .frame(height: 48)
                                .animation(.inherited)
                                .onAppear { standing.wrappedValue += 1 }
                                .onDisappear { standing.wrappedValue -= 1 }
                            }
                        }
                        .animation(.eased(200, .linear))
                    }
                    .frame(width: 480, height: 300)
                }
            }
            for _ in 0..<20 { host.step() }
            let label = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "Row 2" })
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let row = try XCTUnwrap(lazy.mounted.values.first { item in
                var ancestor = label.placingLayout
                while let layout = ancestor {
                    if layout === item.view { return true }
                    ancestor = layout.placingLayout
                }
                return false
            }?.view)
            let before = row.laidOutFrame.y
            try XCTUnwrap(host.views(WinUIButtonView.self).first { $0.text == "Delete 1" }).invoke()
            for _ in 0..<8 { host.step() }
            XCTAssertTrue(host.views(WinUILabelView.self).first { $0.text == "Row 2" } === label)
            XCTAssertEqual(row.laidOutFrame.y, before, accuracy: 1,
                           "Measure may realize the changed window but must not discard the data animation")
            clock.now = 100
            host.frame()
            XCTAssertEqual(row.laidOutFrame.y, before - 28, accuracy: 1,
                           "the surviving row moves halfway through its 56-point gap")
            XCTAssertEqual(row.drawnOpacity, 1)
            XCTAssertEqual(label.drawnOpacity, 1)
            clock.now = 200
            host.frame()
            XCTAssertEqual(row.laidOutFrame.y, before - 56, accuracy: 1)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            for offset in [560.0, 1_120, 280] {
                scroll.scroller.move(to: Point(0, offset))
                for _ in 0..<8 { host.step() }
                XCTAssertFalse(host.runtime.animator.isMoving, "scroll realization never starts an animation")
                for label in host.views(WinUILabelView.self) { XCTAssertEqual(label.drawnOpacity, 1) }
            }
        }
    }

    func testGalleryTilesReachTheLastItemWithoutReopeningThePage() throws {
        try onUIThread {
            let standing = State(wrappedValue: 0)
            let host = WinUIRenderer.running {
                VStack {
                    Text("\(standing.wrappedValue) standing of 200")
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 12) {
                            ForEach(1...200) { tile in
                                Text("Tile \(tile)")
                                    .font(.system(size: 14))
                                    .frame(width: 140, height: 160)
                                    .onAppear { standing.wrappedValue += 1 }
                                    .onDisappear { standing.wrappedValue -= 1 }
                            }
                        }
                    }
                    .frame(height: 200)
                }
                .setValue(StackBaseContract.spacing, 10)
                .frame(width: 480)
            }
            for _ in 0..<20 { host.step() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let measured = lazy.cells.identities.filter { lazy.cells.extents.hasMeasurement(for: $0) }.count
            XCTAssertLessThan(measured, 200)
            let total = Double(200 * 140 + 199 * 12)
            XCTAssertEqual(lazy.cells.total, total, accuracy: 1)
            XCTAssertEqual(scroll.scroller.standing.reach.x + scroll.scroller.laidOutFrame.width,
                           total, accuracy: 1, "the native document must replace each measured tile's estimate")
            scroll.scroller.move(to: scroll.scroller.standing.reach)
            for _ in 0..<20 { host.step() }
            let identity = try XCTUnwrap(lazy.cells.identities.last)
            let last = try XCTUnwrap(lazy.mounted[identity]?.view)
            XCTAssertEqual(last.laidOutFrame.width, 140, accuracy: 1)
            XCTAssertEqual(last.origin.x + last.laidOutFrame.width,
                           scroll.scroller.origin.x + scroll.scroller.laidOutFrame.width, accuracy: 1)
        }
    }

    func testGalleryAdaptiveGridAndShelvesGetTheirViewportWidthOnFirstPresentation() throws {
        try checkGalleryViewportWidth(shelvesModes: [false, true])
    }

    func testGalleryAdaptiveGridAllocatesEveryVisibleNativeCellOnFirstPresentation() throws {
        try checkGalleryViewportWidth(shelvesModes: [false])
    }

    private func checkGalleryViewportWidth(shelvesModes: [Bool]) throws {
        try onUIThread {
            for shelves in shelvesModes {
                let standing = State(wrappedValue: 0)
                let host = WinUIRenderer.running(room: LayoutSize(width: 1_000, height: 800)) {
                    GeometryReader { proxy in
                        Grid {
                            Text("Lazy stacks and grids")
                            ZStack {
                                Grid {
                                    VStack {
                                        Text("\(standing.wrappedValue) standing")
                                        ScrollView {
                                            if shelves {
                                                LazyVStack(spacing: 18) {
                                                    ForEach(0..<24) { shelf in
                                                        VStack {
                                                            Text("Shelf \(shelf)").horizontalAlignment(.start)
                                                            ScrollView(.horizontal) {
                                                                LazyHStack(spacing: 8) {
                                                                    ForEach(0..<40) { tile in
                                                                        Text("\(shelf).\(tile)")
                                                                            .frame(width: 96, height: 72)
                                                                            .onAppear { standing.wrappedValue += 1 }
                                                                            .onDisappear { standing.wrappedValue -= 1 }
                                                                    }
                                                                }
                                                            }
                                                            .frame(height: 88)
                                                        }
                                                    }
                                                }
                                            } else {
                                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                                                    ForEach(0..<500) { cell in
                                                        Text("Cell \(cell)")
                                                            .frame(height: 64)
                                                            .frame(maxWidth: .infinity)
                                                            .onAppear { standing.wrappedValue += 1 }
                                                            .onDisappear { standing.wrappedValue -= 1 }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    .setValue(StackBaseContract.spacing, 10)
                                }
                                .contentPadding(16)
                            }
                            .gridRow(1)
                        }
                        .rows(.auto, .fill)
                        .rowSpacing(16)
                        .contentPadding(24)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
                for turn in 0..<20 {
                    let scrolls = host.views(WinUIScrollView.self)
                    let outer = try XCTUnwrap(scrolls.first)
                    let width = outer.scroller.laidOutFrame.width
                    XCTAssertGreaterThan(width, 800)
                    if shelves {
                        for scroll in scrolls.dropFirst() {
                            XCTAssertEqual(scroll.scroller.laidOutFrame.width, width, accuracy: 1,
                                           "turn \(turn): a shelf inherits the vertical viewport's width")
                            if scroll.scroller.origin.y < outer.scroller.origin.y + outer.scroller.laidOutFrame.height,
                               scroll.scroller.origin.y + scroll.scroller.laidOutFrame.height > outer.scroller.origin.y {
                                let row = try XCTUnwrap(host.views(WinUILazyStackView.self).first {
                                    ($0.placingLayout as? WinUIScrollDocument)?.scrollView === scroll
                                })
                                XCTAssertLessThan(row.mounted.count, 40)
                                XCTAssertEqual(scroll.scroller.standing.reach.x + scroll.scroller.laidOutFrame.width,
                                               Double(40 * 96 + 39 * 8), accuracy: 1)
                            }
                        }
                        XCTAssertGreaterThan(scrolls.count, 2)
                    } else {
                        let grid = try XCTUnwrap(host.views(WinUILazyGridView.self).first)
                        let tracks = try XCTUnwrap(width.isFinite && width > 800 ? Int((width + 10) / 106) : nil)
                        XCTAssertEqual(grid.cells.window?.perRun, tracks, "turn \(turn)")
                        XCTAssertGreaterThan(grid.mounted.count, tracks)
                        var viewport = [0.0, 0.0, 0.0, 0.0]
                        XCTAssertTrue(swiftomniui_winui_scroller_anchor_viewport(
                            outer.scroller.handle, grid.layoutHandle, &viewport))
                        XCTAssertGreaterThan(viewport[3], 0, "turn \(turn): native viewport must be presented")
                        XCTAssertEqual(viewport[2], width, accuracy: 1)
                        // These rows have authored heights of 64 with gaps of 10.
                        // Use the native clipping room, not the realized window or
                        // current cell sizes, to decide which cells must be present.
                        let visible = (0..<500).filter { index in
                            let top = Double(index / tracks) * 74
                            return top < viewport[1] + viewport[3] && top + 64 > viewport[1]
                        }
                        XCTAssertGreaterThan(visible.count, tracks, "turn \(turn): more than one row is visible")
                        let labels = host.views(WinUILabelView.self)
                        let identities = grid.cells.orderedIdentities
                        for index in visible {
                            let id = try XCTUnwrap(identities.indices.contains(index) ? identities[index] : nil,
                                                  "turn \(turn): missing data identity for cell \(index)")
                            let item = try XCTUnwrap(grid.mounted[id], "turn \(turn): missing visible cell \(index)")
                            XCTAssertFalse(item.departing)
                            var frame = [0.0, 0.0, 0.0, 0.0]
                            swiftomniui_winui_frame(item.view.presentationHandle, &frame)
                            var origin = [0.0, 0.0]
                            XCTAssertTrue(swiftomniui_winui_layout_offset(
                                item.view.presentationHandle, grid.layoutHandle, &origin))
                            XCTAssertEqual(origin[1], Double(index / tracks) * 74, accuracy: 1)
                            XCTAssertGreaterThanOrEqual(frame[2], 96, "turn \(turn): native cell \(index) width")
                            XCTAssertEqual(frame[3], 64, accuracy: 1)
                            let label = try XCTUnwrap(labels.first { $0.text == "Cell \(index)" })
                            XCTAssertTrue(swiftomniui_winui_layout_offset(
                                label.handle, item.view.presentationHandle, &origin))
                            swiftomniui_winui_frame(label.handle, &frame)
                            XCTAssertGreaterThan(frame[2], 0, "visible cell has actual native text")
                            XCTAssertGreaterThan(frame[3], 0, "visible cell has actual native text")
                        }
                    }
                    host.step()
                }
            }
        }
    }

    func testNewCompositeRowsAreMeasuredBeforeTheyAreArranged() throws {
        try onUIThread {
            let host = WinUIRenderer.running { LazyRowsPage() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let identity = try XCTUnwrap(lazy.cells.identities.first)
            let label = WinUILabelView()
            label.setText("Row 0")
            label.setTextFont(size: 14, attributes: nil, family: nil)
            let button = WinUIButtonView()
            button.setText("Delete")
            button.setFont(size: 12, attributes: nil, family: nil)
            button.setPadding(EdgeInsets(10, 4))
            let row = WinUIGridView()
            row.columns = [.fill, .auto]
            row.padding = EdgeInsets(14, 4)
            var words = WinUILayoutItem(view: label)
            words.values.vertical = 1
            var action = WinUILayoutItem(view: button)
            action.values.column = 1
            row.setItems([words, action])
            lazy.setItems([(identity, WinUILayoutItem(view: row))])

            XCTAssertEqual(label.desiredSize, .zero)
            _ = lazy.measure(width: 480.0, height: 240.0)
            XCTAssertGreaterThan(label.desiredSize.width, 20, "Measure must reach the row's Text before Arrange")
            XCTAssertGreaterThan(label.desiredSize.height, 10)
            XCTAssertGreaterThan(button.desiredSize.width, 20)
            lazy.arrange(width: 480, height: 240)
            XCTAssertGreaterThan(lazy.measured[identity]?.size.height ?? 0, 20)
        }
    }

    func testExactWindowsReachIdentityAndIdleInEveryDirection() throws {
        try onUIThread {
            for kind in 0..<4 {
                let host = WinUIRenderer.running { ExactLazyPage(kind: kind) }
                for _ in 0..<30 { host.step() }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let horizontal = kind % 2 == 1
                let perRun = kind < 2 ? 1 : 4
                let extent = horizontal ? 80.0 : 40.0
                let viewport = horizontal ? scroll.frame.width : scroll.frame.height
                // This test isolates exact-window identity and idle reuse from
                // provisional geometry. Supply the fixture's known dimensions
                // without constructing its offscreen native rows.
                giveExactGeometry(lazy, extent: extent, perRun: perRun)
                for _ in 0..<8 { host.step() }
                let reach = scroll.scroller.standing.reach
                XCTAssertEqual(viewport, horizontal ? 480 : 240, accuracy: 1)
                XCTAssertEqual(horizontal ? reach.x : reach.y,
                               1_000 / Double(perRun) * extent - viewport, accuracy: 1)
                var previous: [String: WinUIView] = [:]
                for offset in [0.0, extent * 20, extent * 21, extent * 21 + 1,
                               extent * 20, extent * 150, extent * 5, 0] {
                    scroll.scroller.move(to: Point(horizontal ? offset : 0, horizontal ? 0 : offset))
                    for _ in 0..<6 { host.step() }
                    let span = try XCTUnwrap(lazy.span)
                    let first = Int((span.lowerBound / extent).rounded(.down))
                    let last = Int((span.upperBound / extent).rounded(.up))
                    let margin = Int(viewport / extent)
                    let expected = max(0, first - 1 - margin) * perRun..<min(1_000, (last + 1 + margin) * perRun)
                    let visible = max(0, first - 1) * perRun..<min(1_000, (last + 1) * perRun)
                    XCTAssertLessThanOrEqual(lazy.cells.built.lowerBound, visible.lowerBound)
                    XCTAssertGreaterThanOrEqual(lazy.cells.built.upperBound, visible.upperBound)
                    XCTAssertGreaterThanOrEqual(lazy.cells.built.lowerBound, expected.lowerBound)
                    XCTAssertLessThanOrEqual(lazy.cells.built.upperBound, expected.upperBound)
                    XCTAssertEqual(lazy.mounted.count, lazy.cells.built.count)
                    for (identity, item) in lazy.mounted {
                        if let kept = previous[identity] { XCTAssertTrue(kept === item.view) }
                        XCTAssertGreaterThan(item.view.frame.width, 0)
                        XCTAssertGreaterThan(item.view.frame.height, 0)
                    }
                    previous = lazy.mounted.mapValues(\.view)
                }
                for _ in 0..<48 where host.runtime.lazyPrefetch.isPending {
                    host.runtime.lazyPrefetch.drain()
                    host.step()
                }
                let work = [lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements]
                for _ in 0..<200 { host.step() }
                XCTAssertEqual([lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements], work,
                               "stationary kind \(kind) must not recalculate")
            }
        }
    }

    func testComposedViewportsKeepExactWindowsAndPaintIncomingCells() throws {
        try onUIThread {
            for (count, complex) in [(1_000, false), (10_000, false), (1_000, true)] {
                for kind in 0..<4 {
                    let host = WinUIRenderer.running { ExactLazyPage(kind: kind, count: count, complex: complex) }
                    for _ in 0..<12 { host.step() }
                    let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                    let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                    let horizontal = kind % 2 == 1
                    let perRun = kind < 2 ? 1 : 4
                    let extent = horizontal ? 80.0 : 40.0
                    giveExactGeometry(lazy, extent: extent, perRun: perRun)
                    for _ in 0..<8 { host.step() }
                    var previous: [String: WinUIView] = [:]
                    var animatedPhases: Set<Int> = []
                    var phaseStarts: [Double] = []
                    var animatedMove: (phase: Int, from: Double, to: Double)?
                    let animationEar = WinUIScrollEar(owner: host) { [weak scroller = scroll.scroller, weak lazy] in
                        guard let scroller, let lazy, let move = animatedMove else { return }
                        var displayed = [Double](repeating: 0, count: 6)
                        XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroller.handle, lazy.handle, &displayed),
                                       SwiftOmniUIViewportReady)
                        let along = -displayed[horizontal ? 4 : 5]
                        if abs(along - move.from) > 1, abs(along - move.to) > 1 {
                            animatedPhases.insert(move.phase)
                        }
                    }
                    scroll.scroller.ears.append(animationEar)
                    defer { animationEar.owner = nil }
                    let window = try XCTUnwrap(host.window)
                    let title = "SOUILazyPixels-\(GetCurrentProcessId())-\(window.number)-\(count)-\(complex)-\(kind)"
                    window.setTitle(title)
                    let name = Array(title.utf16) + [0]
                    let hwnd = try XCTUnwrap(WinUILazyScreenProbe.testWindow(named: name))
                    _ = SetForegroundWindow(hwnd)
                    XCTAssertTrue(SetWindowPos(hwnd, HWND(bitPattern: -1), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE)))
                    defer { _ = SetWindowPos(hwnd, HWND(bitPattern: -2), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE)) }
                    let initial = try XCTUnwrap(lazy.mounted[lazy.cells.identities[0]])
                    let frame = scroll.scroller.laidOutFrame
                    let cross = horizontal
                        ? initial.view.origin.y - scroll.scroller.origin.y + 1
                        : initial.view.origin.x - scroll.scroller.origin.x + initial.view.laidOutFrame.width - 3
                    let origin = scroll.scroller.origin
                    var corner = POINT()
                    XCTAssertTrue(ClientToScreen(hwnd, &corner))
                    let scale = Double(GetDpiForWindow(hwnd)) / 96
                    let points = [3.0, (horizontal ? frame.width : frame.height) - 3].map { along in
                        let sample = horizontal ? (along, cross) : (cross, along)
                        return POINT(x: corner.x + LONG((origin.x + sample.0) * scale),
                                     y: corner.y + LONG((origin.y + sample.1) * scale))
                    }
                    let probe = WinUILazyScreenProbe(window: hwnd, points: points)
                    let rawProbe = Unmanaged.passRetained(probe).toOpaque()
                    let created = CreateThread(nil, 0, WinUILazyScreenProbe.entry, rawProbe, 0, nil)
                    if created == nil { Unmanaged<WinUILazyScreenProbe>.fromOpaque(rawProbe).release() }
                    let thread = try XCTUnwrap(created)
                    defer {
                        probe.lock.lock()
                        probe.stopped = true
                        probe.lock.unlock()
                        _ = WaitForSingleObject(thread, 2_000)
                        _ = CloseHandle(thread)
                    }
                    for step in 0..<192 {
                        if step < 36 {
                            let run = step < 12 ? step * 3 : step < 24 ? (36 - step) * 3 : (step - 24) * 11
                            let offset = Double(run) * extent + (step.isMultiple(of: 2) ? 1 : 0)
                            scroll.scroller.move(to: Point(horizontal ? offset : 0, horizontal ? 0 : offset))
                        } else if step < 180, (step - 36).isMultiple(of: 48) {
                            let phase = (step - 36) / 48
                            let offset = [800.0, 4_000.0, 0][phase]
                            var displayed = [Double](repeating: 0, count: 6)
                            XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &displayed),
                                           SwiftOmniUIViewportReady)
                            animatedMove = (phase, -displayed[horizontal ? 4 : 5], offset)
                            phaseStarts.append(WinUIFrameClock.monotonic())
                            swiftomniui_winui_scroller_move(scroll.scroller.handle,
                                                       horizontal ? offset : 0, horizontal ? 0 : offset, true)
                        }
                        if step == 180 { phaseStarts.append(WinUIFrameClock.monotonic()) }
                        host.step()
                        if step < 36 {
                            // Complete direct jumps; native animations below keep their normal layout schedule.
                            host.layOut()
                            let span = try XCTUnwrap(lazy.span)
                            let first = Int((span.lowerBound / extent).rounded(.down))
                            let last = Int((span.upperBound / extent).rounded(.up))
                            let margin = Int((horizontal ? frame.width : frame.height) / extent)
                            let expected = max(0, first - 1 - margin) * perRun..<min(count, (last + 1 + margin) * perRun)
                            let visible = max(0, first - 1) * perRun..<min(count, (last + 1) * perRun)
                            XCTAssertLessThanOrEqual(lazy.cells.built.lowerBound, visible.lowerBound)
                            XCTAssertGreaterThanOrEqual(lazy.cells.built.upperBound, visible.upperBound)
                            XCTAssertGreaterThanOrEqual(lazy.cells.built.lowerBound, expected.lowerBound)
                            XCTAssertLessThanOrEqual(lazy.cells.built.upperBound, expected.upperBound)
                            XCTAssertEqual(lazy.mounted.count, lazy.cells.built.count)
                        }
                        for (identity, item) in lazy.mounted {
                            XCTAssertGreaterThan(item.view.laidOutFrame.width, 0)
                            XCTAssertGreaterThan(item.view.laidOutFrame.height, 0)
                            XCTAssertEqual(item.view.drawnOpacity, 1)
                            if let kept = previous[identity] { XCTAssertTrue(kept === item.view) }
                        }
                        previous = lazy.mounted.mapValues(\.view)
                    }
                    probe.lock.lock()
                    probe.stopped = true
                    probe.lock.unlock()
                    XCTAssertEqual(WaitForSingleObject(thread, 2_000), 0, "the pixel sampler must finish")
                    probe.lock.lock()
                    let samples = probe.samples
                    probe.lock.unlock()
                    XCTAssertGreaterThan(samples.count, 0, "the displayed test window must be sampled")
                    for edge in 0..<2 {
                        XCTAssertGreaterThan(samples.filter { $0.edge == edge }.count, 0,
                                             "both displayed viewport edges must be sampled")
                    }
                    XCTAssertEqual(phaseStarts.count, 4)
                    for (phase, interval) in zip(phaseStarts, phaseStarts.dropFirst()).enumerated() {
                        for edge in 0..<2 {
                            let captured = samples.filter {
                                $0.edge == edge && $0.time >= interval.0 && $0.time < interval.1
                            }
                            XCTAssertGreaterThan(captured.count, 1, "phase \(phase), edge \(edge) must be sampled")
                        }
                    }
                    for sample in samples {
                        let diagnostic = "screen=\(String(sample.pixel, radix: 16)) time=\(sample.time) count=\(count) kind=\(kind) complex=\(complex) leading=\(sample.edge == 0)"
                        XCTAssertGreaterThan(sample.pixel & 255, 160, "incoming cell was not painted: \(diagnostic)")
                        XCTAssertLessThan((sample.pixel >> 8) & 255, 100, "scrolling exposed a white gap: \(diagnostic)")
                    }
                    XCTAssertEqual(animatedPhases, [0, 1, 2],
                                   "each native animation must display a position between its start and destination")
                    for _ in 0..<12 { host.step() }
                    let work = [lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements]
                    for _ in 0..<200 { host.step() }
                    XCTAssertEqual([lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements], work)
                }
            }
        }
    }

    func testAnimatedNativeOffsetsKeepCorrectRowsReachable() throws {
        try onUIThread {
            for kind in 0..<4 {
                let horizontal = kind % 2 == 1
                let perRun = kind < 2 ? 1 : 4
                let extent = horizontal ? 80.0 : 40.0
                let host = WinUIRenderer.running {
                    let buttons = ForEach(0..<1_000) { row in
                        Grid {
                            Text("").frame(width: 16, height: 40)
                                .background(Color(red: 40 + row % 16 * 12,
                                                  green: 40 + row / 16 % 16 * 12,
                                                  blue: 40 + row / 256 % 16 * 12))
                            Button("Row \(row)", action: {}).frame(width: 64, height: 40).gridColumn(1)
                        }
                        .columns(.fixed(16), .fixed(64))
                        .columnSpacing(0)
                        .frame(width: 80, height: 40)
                        .background(Color(red: 40 + row % 16 * 12,
                                          green: 40 + row / 16 % 16 * 12,
                                          blue: 40 + row / 256 % 16 * 12))
                    }
                    return ScrollView(horizontal ? .horizontal : .vertical) {
                        if kind == 0 {
                            LazyVStack(spacing: 0) { buttons }
                        } else if kind == 1 {
                            LazyHStack(spacing: 0) { buttons }
                        } else if kind == 2 {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(80)), count: 4), spacing: 0) {
                                buttons
                            }
                        } else {
                            LazyHGrid(rows: Array(repeating: GridItem(.fixed(40)), count: 4), spacing: 0) {
                                buttons
                            }
                        }
                    }
                    .frame(width: 480, height: 240)
                }
                for _ in 0..<12 { host.step() }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let window = try XCTUnwrap(host.window)
                let title = "SOUILazyNativeOffsets-\(GetCurrentProcessId())-\(window.number)-\(kind)"
                giveExactGeometry(lazy, extent: extent, perRun: perRun)
                for _ in 0..<8 { host.step() }
                window.setTitle(title)
                let name = Array(title.utf16) + [0]
                let hwnd = try XCTUnwrap(WinUILazyScreenProbe.testWindow(named: name))
                _ = SetForegroundWindow(hwnd)
                XCTAssertTrue(SetWindowPos(hwnd, HWND(bitPattern: -1), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE)))
                defer { _ = SetWindowPos(hwnd, HWND(bitPattern: -2), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE)) }
                var previousOffset = horizontal ? scroll.scroller.standing.offset.x : scroll.scroller.standing.offset.y
                let first = try XCTUnwrap(lazy.mounted[lazy.cells.identities[0]]?.view)
                let sampleX = horizontal ? scroll.scroller.origin.x + 240 : first.origin.x + 8
                let sampleY = horizontal ? first.origin.y + 1 : scroll.scroller.origin.y + 120
                let sampleScale = Double(GetDpiForWindow(hwnd)) / 96
                var screenPoint = POINT(x: LONG(sampleX * sampleScale), y: LONG(sampleY * sampleScale))
                XCTAssertTrue(ClientToScreen(hwnd, &screenPoint))
                for target in [801.0, 4_001.0, 241.0, 0.0] {
                    let forward = target > previousOffset
                    let probe = WinUILazyScreenProbe(window: hwnd, points: [screenPoint])
                    let raw = Unmanaged.passRetained(probe).toOpaque()
                    let created = CreateThread(nil, 0, WinUILazyScreenProbe.entry, raw, 0, nil)
                    if created == nil { Unmanaged<WinUILazyScreenProbe>.fromOpaque(raw).release() }
                    let thread = try XCTUnwrap(created)
                    defer {
                        probe.lock.lock()
                        probe.stopped = true
                        probe.lock.unlock()
                        _ = WaitForSingleObject(thread, 2_000)
                        _ = CloseHandle(thread)
                    }
                    swiftomniui_winui_scroller_move(scroll.scroller.handle,
                                                   horizontal ? target : 0, horizontal ? 0 : target, true)
                    // The animation runs on the compositor's clock, not the test's steps: follow it until it lands.
                    for _ in 0..<400 {
                        host.step()
                        let offset = horizontal ? scroll.scroller.standing.offset.x : scroll.scroller.standing.offset.y
                        XCTAssertGreaterThanOrEqual((offset - previousOffset) * (forward ? 1 : -1), -1,
                                                    "native scrolling must not jump backwards, kind \(kind)")
                        previousOffset = offset
                        if abs(offset - target) < 0.5, !scroll.held { break }
                    }
                    probe.lock.lock()
                    let pixels = probe.samples.map(\.pixel)
                    probe.lock.unlock()
                    XCTAssertGreaterThan(Set(pixels).count, 3,
                                         "native scrolling must paint intermediate rows: kind \(kind), target \(target), samples \(pixels.count)")
                    XCTAssertFalse(pixels.contains(0x00FFFFFF),
                                   "native animation exposed an unpainted row: kind \(kind), target \(target)")
                    var native = [0.0, 0.0, 0.0, 0.0]
                    swiftomniui_winui_scroller_offset(scroll.scroller.handle, &native)
                    let offset = native[horizontal ? 0 : 1]
                    XCTAssertEqual(offset, target, accuracy: 1, "kind \(kind)")
                    var viewport = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
                    XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &viewport),
                                   SwiftOmniUIViewportReady)
                    let room = viewport[horizontal ? 2 : 3]
                    let run = Int(((offset + room / 2) / extent).rounded(.down))
                    let row = run * perRun
                    let identity = lazy.cells.identities[row]
                    let item = try XCTUnwrap(lazy.mounted[identity]?.view)
                    let button = try XCTUnwrap(host.views(WinUIButtonView.self).first { $0.text == "Row \(row)" })
                    let crossRoom = viewport[horizontal ? 3 : 2]
                    let crossExtent = horizontal ? 40.0 : 80.0
                    let cross = (crossRoom - Double(perRun) * crossExtent) / 2 + crossExtent / 2
                    let along = (Double(run) + 0.5) * extent - offset
                    let corner = scroll.scroller.origin
                    // The expected point uses only the native viewport, item geometry and scroller origin.
                    let expected = Point(x: corner.x + (horizontal ? along : cross),
                                         y: corner.y + (horizontal ? cross : along))
                    XCTAssertEqual(item.laidOutFrame.width, 80, accuracy: 1)
                    XCTAssertEqual(item.laidOutFrame.height, 40, accuracy: 1)
                    XCTAssertEqual(item.origin.x + 40, expected.x, accuracy: 1, "kind \(kind), offset \(offset)")
                    XCTAssertEqual(item.origin.y + 20, expected.y, accuracy: 1, "kind \(kind), offset \(offset)")
                    let actual = button.origin
                    XCTAssertGreaterThan(button.laidOutFrame.width, 0)
                    XCTAssertLessThanOrEqual(button.laidOutFrame.width, 64)
                    XCTAssertGreaterThan(button.laidOutFrame.height, 0)
                    XCTAssertLessThanOrEqual(button.laidOutFrame.height, 40)
                    XCTAssertEqual(actual.x + button.laidOutFrame.width / 2, expected.x + 8, accuracy: 1,
                                   "kind \(kind), offset \(offset)")
                    XCTAssertEqual(actual.y + button.laidOutFrame.height / 2, expected.y, accuracy: 1,
                                   "kind \(kind), offset \(offset)")
                    XCTAssertTrue(swiftomniui_winui_reaches(button.handle,
                                                         expected.x + 8 - actual.x, expected.y - actual.y),
                                  "the correct row must be reachable at its independent viewport point")
                    let dc = try XCTUnwrap(GetDC(nil))
                    defer { _ = ReleaseDC(nil, dc) }
                    let scale = Double(GetDpiForWindow(hwnd)) / 96
                    var point = POINT(x: LONG((expected.x - 32) * scale), y: LONG(expected.y * scale))
                    XCTAssertTrue(ClientToScreen(hwnd, &point))
                    guard WinUILazyScreenProbe.owns(hwnd, point: point) else {
                        throw XCTSkip("The test-owned HWND did not cover the displayed row probe point")
                    }
                    let pixel = try XCTUnwrap(WinUILazyScreenProbe.ownedPixel(dc, window: hwnd, point: point))
                    let channels = [40 + row % 16 * 12, 40 + row / 16 % 16 * 12, 40 + row / 256 % 16 * 12]
                    for channel in 0..<3 {
                        XCTAssertEqual(Double((pixel >> (channel * 8)) & 255), Double(channels[channel]), accuracy: 2,
                                       "the displayed strip must identify row \(row), kind \(kind), offset \(offset)")
                    }
                    let outsideIndex = offset > 0 ? lazy.cells.built.lowerBound : lazy.cells.built.upperBound - perRun
                    let outside = try XCTUnwrap(lazy.mounted[lazy.cells.identities[outsideIndex]])
                    XCTAssertFalse(swiftomniui_winui_reaches(outside.view.handle, 40, 20),
                                   "preloaded rows outside the native viewport must stay clipped")
                }
            }
        }
    }

    /// A live animated offset must expose the same window the compositor is
    /// showing. Realization that still follows a lagged UI-thread copy leaves
    /// the incoming edge empty until the next notice catches up.
    func testLiveAnimatedScrollKeepsLazyViewportAlignedWithDisplayedOffset() throws {
        try onUIThread {
            let host = WinUIRenderer.running(room: LayoutSize(width: 320, height: 480)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<400) { index in
                            Text("Row \(index)")
                                .frame(height: 28)
                                .background(Color(red: 40, green: 80, blue: 160))
                        }
                    }
                }
                .frame(width: 320, height: 480)
            }
            for _ in 0..<12 { host.step() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            guard case .ready(let initialViewport) = scroll.scroller.viewport(of: lazy) else {
                return XCTFail("the lazy stack must report its initial viewport")
            }
            let origin = scroll.scroller.standing.offset.y - initialViewport.y
            swiftomniui_winui_scroller_move(scroll.scroller.handle, 0, 2_400, true)
            var sawMotion = false
            for _ in 0..<48 {
                host.step()
                let standing = scroll.scroller.standing.offset.y
                guard case .ready(let viewport) = scroll.scroller.viewport(of: lazy),
                      viewport.height > 0 else { continue }
                XCTAssertEqual(viewport.y + origin, standing, accuracy: 2,
                               "lazy viewport \(viewport.y) must follow displayed offset \(standing)")
                if standing > 8, standing < 2_390 {
                    sawMotion = true
                    let visible = viewport.y..<(viewport.y + viewport.height)
                    let wanted = lazy.cells.places(in: visible, overscan: 0)
                    XCTAssertFalse(wanted.isEmpty, "offset \(standing) must name visible rows")
                    XCTAssertLessThanOrEqual(lazy.cells.built.lowerBound, wanted.lowerBound,
                                             "incoming rows must already be built at offset \(standing)")
                    XCTAssertGreaterThanOrEqual(lazy.cells.built.upperBound, wanted.upperBound,
                                                "incoming rows must already be built at offset \(standing)")
                }
                if standing >= 2_399, !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) {
                    break
                }
            }
            XCTAssertTrue(sawMotion, "the animated move must display intermediate offsets")
            host.settle { abs(scroll.scroller.standing.offset.y - 2_400) < 1 }
            XCTAssertEqual(scroll.scroller.standing.offset.y, 2_400, accuracy: 1)
        }
    }

    func testNaturalCompositeRowsScrollDeleteAndChangeHeightWithoutBlankChildren() throws {
        try onUIThread {
            let rows = State(wrappedValue: Array(0..<1_000))
            let tall = State(wrappedValue: false)
            let standing = State(wrappedValue: 0)
            let host = WinUIRenderer.running(room: WinUITestHost.room) {
                GeometryReader { proxy in
                    Grid {
                        Text("LazyVStack, LazyHStack, LazyVGrid - children built where the window reaches, and let go where it leaves.")
                            .font(.system(size: 15))
                        ZStack {
                            Grid {
                                VStack {
                                    Text("\(standing.wrappedValue) standing")
                                    ScrollView {
                                        LazyVStack(spacing: 8) {
                                            Text("- the top -")
                                            ForEach(rows.wrappedValue) { row in
                                                Grid {
                                                    Text("Row \(row)" + (tall.wrappedValue && row.isMultiple(of: 3) ? "\nsecond line\nthird line" : ""))
                                                        .font(.system(size: 14))
                                                        .verticalAlignment(.center)
                                                    Button("Delete", action: { rows.wrappedValue.removeAll { $0 == row } })
                                                        .font(.system(size: 12))
                                                        .contentPadding(EdgeInsets(10, 4))
                                                        .bold()
                                                        .background(Color("#CF380D"))
                                                        .foregroundStyle(.white)
                                                        .frame(minWidth: 44, minHeight: 44)
                                                        .gridColumn(1)
                                                }
                                                .columns(.fill, .auto)
                                                .contentPadding(EdgeInsets(14, 4))
                                                .animation(.inherited)
                                                .onAppear { standing.wrappedValue += 1 }
                                                .onDisappear { standing.wrappedValue -= 1 }
                                            }
                                            Text("- the end -")
                                        }
                                    }
                                }
                                .setValue(StackBaseContract.spacing, 10)
                            }
                            .contentPadding(16)
                        }
                        .clipped()
                        .gridRow(1)
                    }
                    .rows(.auto, .fill)
                    .rowSpacing(16)
                    .contentPadding(24)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            for _ in 0..<12 { host.step() }
            let probe = WinUILabelView()
            probe.setTextFont(size: 14, attributes: nil, family: nil)
            for phase in 0..<3 {
                if phase == 1 {
                    withAnimation(nil) {
                        rows.wrappedValue.removeFirst(40)
                        tall.wrappedValue = true
                    }
                } else if phase == 2 {
                    withAnimation(nil) { tall.wrappedValue = false }
                }
                for _ in 0..<12 { host.step() }
                for step in 0..<30 {
                    let offset = step < 24 ? Double(step < 12 ? step * 120 : (24 - step) * 120)
                        : scroll.scroller.standing.reach.y
                    scroll.scroller.move(to: Point(0, offset))
                    host.step()
                    host.layOut()
                    let words = host.views(WinUILabelView.self).filter { $0.text.hasPrefix("Row ") }
                    let buttons = host.views(WinUIButtonView.self)
                    XCTAssertFalse(words.isEmpty, "phase \(phase), step \(step): nonempty data cannot render white")
                    XCTAssertEqual(words.count, buttons.count)
                    for word in words {
                        XCTAssertGreaterThan(word.laidOutFrame.width, 20)
                        XCTAssertGreaterThan(word.laidOutFrame.height, 10)
                        XCTAssertEqual(word.drawnOpacity, 1)
                        if let row = word.placingLayout as? WinUIGridView,
                           let button = row.items.first(where: { $0.view is WinUIButtonView })?.view {
                            let textFrame = word.laidOutFrame, buttonFrame = button.laidOutFrame
                            XCTAssertEqual(textFrame.y + textFrame.height / 2,
                                           buttonFrame.y + buttonFrame.height / 2, accuracy: 1,
                                           "\(word.text): Text and Delete must have the same vertical centre; placed=\(String(describing: word.placed)), native=\(textFrame), desired=\(word.desiredSize), button=\(buttonFrame)")
                            probe.setText(word.text)
                            let natural = probe.measure(width: nil, height: nil)
                            XCTAssertEqual(textFrame.height, natural.height, accuracy: 1,
                                           "\(word.text): a row must not retain wrapped height from another proposal; placed=\(String(describing: word.placed)), native=\(textFrame), desired=\(word.desiredSize), natural=\(natural), grid=\(row.laidOutFrame), button=\(buttonFrame)")
                        }
                    }
                    for button in buttons {
                        XCTAssertGreaterThan(button.laidOutFrame.width, 20)
                        XCTAssertGreaterThan(button.laidOutFrame.height, 10)
                        XCTAssertEqual(button.drawnOpacity, 1)
                    }
                }
                for _ in 0..<30 { host.step() }
                if phase == 0 {
                    // Sweep most rows to constrain provisional sizes. A later
                    // deletion can still expose a row skipped by stride jumps.
                    for offset in stride(from: 0.0, through: scroll.scroller.standing.reach.y, by: 200) {
                        scroll.scroller.move(to: Point(0, offset))
                        host.step()
                    }
                    scroll.scroller.move(to: scroll.scroller.standing.reach)
                    for _ in 0..<30 { host.step() }
                    // Deleting the last visible rows must shrink an already scrolled document too.
                    for _ in 0..<3 {
                        let previousTotal = lazy.cells.total
                        let button = try XCTUnwrap(host.views(WinUIButtonView.self).last)
                        var ancestor: WinUIView? = button
                        var outgoingID: String?
                        var outgoingView: WinUIView?
                        while let candidate = ancestor, candidate !== lazy {
                            if let hit = lazy.mounted.first(where: { $0.value.view === candidate }) {
                                outgoingID = hit.key
                                outgoingView = candidate
                                break
                            }
                            ancestor = candidate.placingLayout
                        }
                        let identity = try XCTUnwrap(outgoingID, "resolve the exact native row that owns Delete")
                        let view = try XCTUnwrap(outgoingView)
                        let height = view.laidOutFrame.height
                        XCTAssertTrue(view.isAttached)
                        XCTAssertGreaterThan(height, 0)
                        XCTAssertTrue(lazy.cells.extents.hasMeasurement(for: identity))
                        let previousMeasurements = Dictionary(uniqueKeysWithValues: lazy.cells.orderedIdentities
                            .filter { $0 != identity && lazy.cells.extents.hasMeasurement(for: $0) }
                            .map { ($0, lazy.cells.extents.extent(of: $0)) })
                        XCTAssertGreaterThan(previousMeasurements.count, rows.wrappedValue.count / 2,
                                             "the previous sweep must measure the document rather than compare guesses")
                        let previousEstimate = lazy.cells.extents.estimate
                        let unseen = lazy.cells.orderedIdentities.filter { $0 != identity && previousMeasurements[$0] == nil }
                        button.invoke()
                        for _ in 0..<35 { host.step() }
                        XCTAssertFalse(lazy.cells.orderedIdentities.contains(identity))
                        let changed = previousMeasurements.filter {
                            !lazy.cells.extents.hasMeasurement(for: $0.key)
                                || abs(lazy.cells.extents.extent(of: $0.key) - $0.value) > 1
                        }
                        XCTAssertTrue(changed.isEmpty, "deletion changed surviving measured row extents: \(changed.count)")
                        // Native control intrinsic heights can differ. The stack
                        // must lose the actual row and exactly one authored gap.
                        // Bringing an unmeasured survivor into view can also
                        // replace its old estimate while retaining all known rows.
                        let corrections = unseen.reduce(0.0) {
                            $0 + lazy.cells.extents.extent(of: $1) - previousEstimate
                        }
                        XCTAssertEqual(previousTotal - lazy.cells.total + corrections, height + 8, accuracy: 1)
                    }
                }
                let end = scroll.scroller.standing
                XCTAssertEqual(end.offset.y, end.reach.y, accuracy: 1, "deletion must not leave a stale end anchor")
                XCTAssertEqual(end.reach.y + scroll.scroller.laidOutFrame.height, lazy.cells.total, accuracy: 1,
                               "deletion and shrinking must resize the native document, not just the lazy children")
                let footer = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "- the end -" })
                XCTAssertEqual(footer.laidOutFrame.y + footer.laidOutFrame.height,
                               lazy.cells.total, accuracy: 1, "the actual last child must end at the document bottom")
                XCTAssertEqual(footer.origin.y + footer.laidOutFrame.height,
                               scroll.scroller.origin.y + scroll.scroller.laidOutFrame.height, accuracy: 1,
                               "the visible footer must meet the viewport bottom at the scroll limit")
                for _ in 0..<48 where host.runtime.lazyPrefetch.isPending {
                    host.runtime.lazyPrefetch.drain()
                    host.step()
                }
                let work = [lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements]
                for _ in 0..<200 { host.step() }
                XCTAssertEqual([lazy.cells.searches, lazy.cells.requests, lazy.cells.measurements], work)
            }
        }
    }

    /// Of a thousand rows a window's worth are built, and no more.
    func testOnlyTheWindowedRowsAreBuilt() throws {
        try onUIThread {
            let host = WinUIRenderer.running { LazyRowsPage() }
            host.settle { host.views(WinUILabelView.self).count > 4 }

            XCTAssertLessThan(host.views(WinUILabelView.self).count, 60, "a window's reach of a thousand rows")
        }
    }

    /// Scrolling asks the rows the window moved to be built, and lets the
    /// ones it left go.
    func testScrollingBuildsAheadAndLetsGoBehind() throws {
        try onUIThread {
            let host = WinUIRenderer.running { LazyRowsPage() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            host.settle {
                scroll.scroller.standing.reach.y >= lazy.cells.offset(of: 500)
                    && (lazy.span.map { lazy.hasMountedWindow(in: $0) } ?? false)
                    && host.views(WinUILabelView.self).contains { $0.text == "Row 0" }
            }
            let targetY = lazy.cells.offset(of: 500)
            scroll.scroller.move(to: Point(0, targetY))
            host.settle {
                !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
                    && host.views(WinUILabelView.self).contains { $0.text == "Row 500" }
            }
            for _ in 0..<4 { host.step(); host.frame() }

            let standing = host.views(WinUILabelView.self).map(\.text)
            XCTAssertFalse(standing.contains("Row 0"), "the first row was let go")
            XCTAssertLessThan(standing.count, 150, "still a window's reach")
        }
    }

    /// The room is the run's whole length before most of its rows exist.
    func testTheScrollRoomIsTheWholeRunAtOnce() throws {
        try onUIThread {
            let host = WinUIRenderer.running { LazyRowsPage() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            host.settle {
                lazy.cells.built.count > 4 && !lazy.cells.needsMeasurement
                    && abs(lazy.laidOutFrame.height - lazy.cells.total) < 1
            }

            // The native scroller owns the whole estimated document even
            // though only this window has real heights. Lazy stacks need not
            // infer every unseen row's exact height from the first viewport.
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let measured = lazy.cells.identities.filter { lazy.cells.extents.hasMeasurement(for: $0) }
            XCTAssertGreaterThan(measured.count, 4)
            XCTAssertLessThan(measured.count, lazy.cells.identities.count)
            for identity in measured { XCTAssertEqual(lazy.cells.extents.extent(of: identity), 40, accuracy: 1) }
            XCTAssertEqual(lazy.laidOutFrame.height, lazy.cells.total, accuracy: 1)
            XCTAssertGreaterThan(scroll.scroller.standing.reach.y, lazy.cells.offset(of: 900))
            @MainActor func shows(_ index: Int) -> Bool {
                let identity = lazy.cells.orderedIdentities[index]
                guard let item = lazy.mounted[identity], item.isShown, !item.departing,
                      case .ready(let viewport) = scroll.scroller.viewport(of: lazy) else { return false }
                let frame = item.view.laidOutFrame
                return frame.height > 0 && frame.y < viewport.y + viewport.height && frame.y + frame.height > viewport.y
            }
            XCTAssertTrue(shows(0))
            for index in [500, 999] {
                let target = index == 999 ? scroll.scroller.standing.reach.y : lazy.cells.offset(of: index)
                scroll.scroller.move(to: Point(0, target))
                host.settle { shows(index) && !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
                XCTAssertTrue(shows(index), "the native viewport can reach row \(index) without prebuilding its prefix")
                XCTAssertLessThan(lazy.mounted.count, 80)
            }
        }
    }

    /// Outside a scroller there is no window to narrow by: every child is
    /// built, as a plain stack's would be.
    func testALazyStackWithNoScrollerBuildsAll() throws {
        try onUIThread {
            let host = WinUIRenderer.running { LazyRowsPage(count: 30, scrolls: false) }
            host.settle { host.views(WinUILabelView.self).count == 30 }

            XCTAssertEqual(host.views(WinUILabelView.self).count, 30)
        }
    }

    /// Cold-opening a lazy sidebar whose initial row build exceeds the 8ms frame
    /// slice must still complete the visible viewport in one fill instead of
    /// painting one folder over a blank white pane.
    func testFirstFileBatchFillsViewportBeforeDocumentRearranges() throws {
        try onUIThread {
            let rows = State(wrappedValue: [0])
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 280, height: 600)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { index in
                            Text("File \(index)").frame(height: 28)
                        }
                    }
                    .padding(8)
                }
                .frame(width: 280, height: 600)
            }
            for _ in 0..<12 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            guard case .ready(let viewport) = scroll.scroller.viewport(of: lazy) else {
                return XCTFail("need the native first viewport before growing the list")
            }
            let oldHeight = lazy.laidOutFrame.height
            XCTAssertGreaterThan(oldHeight, 0)
            XCTAssertLessThan(oldHeight, 84)

            // One directory enumeration publishes the whole batch, without
            // waiting for another native Measure or Arrange to request its rows.
            rows.wrappedValue = Array(0..<400)
            host.runtime.pump.turn()
            XCTAssertEqual(lazy.cells.orderedIdentities.count, 400)
            XCTAssertEqual(lazy.laidOutFrame.height, oldHeight, accuracy: 1)
            WinUIDoorbell.commitPending()

            let span = max(0, viewport.y)..<viewport.y + viewport.height
            XCTAssertTrue(lazy.hasBuiltVisibleWindow(in: span), "the old one-row allocation must not truncate demand")
            XCTAssertGreaterThanOrEqual(lazy.cells.built.count, 20)
            XCTAssertLessThan(lazy.cells.built.count, 40, "unrelated rows must still be lazy")
        }
    }

    func testColdOpenWithSlowInitialRowFillsEntireVisibleViewportWithoutWhiteGap() throws {
        try onUIThread {
            let slept = State(wrappedValue: false)
            let host = WinUIRenderer.running(room: LayoutSize(width: 280, height: 600)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<80) { index in
                            HStack(spacing: 6) {
                                Text("Item \(index)")
                                    .frame(height: 28)
                            }
                            .onAppear {
                                if index == 0, !slept.wrappedValue {
                                    slept.wrappedValue = true
                                    WinSDK.Sleep(12)
                                }
                            }
                        }
                    }
                }
                .frame(width: 280, height: 600)
            }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            // Pump until the first visible fill has realized any rows; it must
            // complete the entire visible viewport in one pass rather than 1 row + white.
            for _ in 0..<16 where lazy.cells.built.isEmpty {
                host.runtime.pump.turn()
                WinUIDoorbell.commitPending()
                host.layOut()
            }
            let span = try XCTUnwrap(lazy.span)
            XCTAssertTrue(lazy.hasBuiltVisibleWindow(in: span),
                          "cold open exited mid-visible-viewport: built=\(lazy.cells.built), span=\(span)")
            XCTAssertGreaterThanOrEqual(lazy.cells.built.count, 18,
                                        "28pt rows in 600pt viewport should all fill together")
        }
    }

    func testCollapsingFolderInLazyStackAnimatesDepartingBlurAndAllSurvivingSiblings() throws {
        try onUIThread {
            let clock = TestClock()
            let rows = State(wrappedValue: Array(0..<80))
            let host = WinUIRenderer.running(clock: clock, room: LayoutSize(width: 280, height: 600)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(rows.wrappedValue, id: \.self) { row in
                            HStack(spacing: 4) {
                                Text("Row \(row)")
                            }
                            .frame(height: 28)
                            .id("file-\(row)")
                            .transition(.blur.combined(with: .offset(y: -48)))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: 280, height: 600)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let departingRow = try XCTUnwrap(host.view(id: .manual("file-1")))
            XCTAssertFalse(lazy.cells.built.contains(44), "later surviving rows must start unbuilt")

            withAnimation(.snappy.speed(2)) {
                rows.wrappedValue.removeSubrange(1..<26)
            }
            host.runtime.pump.turn()
            clock.now += 40
            for _ in 0..<8 { host.step(); host.frame() }

            XCTAssertTrue(departingRow.isShown, "departing folder child must animate out")
            XCTAssertGreaterThan(departingRow.blur, 0, "departing blur presenter must activate on frame 0")
            XCTAssertLessThan(departingRow.drawing.translationY, -1, "departing row must translate with offset transition")

            for surviving in [26, 30, 35, 40, 44] {
                let rowView = try XCTUnwrap(host.view(id: .manual("file-\(surviving)")),
                                            "surviving Row \(surviving) must be mounted")
                let destinationY = Double(surviving - 25) * 30
                XCTAssertGreaterThan(rowView.frame.y, destinationY + 10,
                                     "surviving Row \(surviving) must animate displacement instead of popping to \(destinationY)")
            }

            clock.now += 1500
            for _ in 0..<8 { host.step(); host.frame() }
            XCTAssertNil(host.view(id: .manual("file-1")), "departing row must unmount after transition finishes")
            let settled40 = try XCTUnwrap(host.view(id: .manual("file-40")))
            XCTAssertEqual(settled40.frame.y, 15.0 * 30.0, accuracy: 1.5)
        }
    }

    func testCollapsingFolderAboveBottomBarKeepsDepartingRowInPlace() throws {
        try onUIThread {
            let clock = TestClock()
            let rows = State(wrappedValue: Array(0..<80))
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue, id: \.self) { row in
                            Text("Row \(row)").frame(height: 28).id("file-\(row)")
                                .transition(.blur.combined(with: .offset(y: -48)))
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { Text("History").frame(height: 112) }
                .frame(width: 280, height: 340)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            // Establish a stable old range through ordinary native scrolls.
            // A jump from the cold estimate can land at the end, even when
            // requested 80 points before the provisional reach.
            for y in stride(from: 180.0, through: 3_600.0, by: 180.0) {
                scroll.scroller.move(to: Point(0, y))
                host.settle { !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
                for _ in 0..<12 { host.step(); host.frame() }
                if lazy.cells.orderedIdentities.allSatisfy({ lazy.cells.extents.hasMeasurement(for: $0) }) {
                    break
                }
            }
            XCTAssertTrue(lazy.cells.orderedIdentities.allSatisfy { lazy.cells.extents.hasMeasurement(for: $0) })
            XCTAssertEqual(lazy.measuredExtent, 80 * 28, accuracy: 0.001)
            let beforeReach = scroll.scroller.standing.reach.y
            scroll.scroller.move(to: Point(0, beforeReach - 80))
            host.settle { !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertEqual(scroll.scroller.standing.reach.y, beforeReach, accuracy: 0.001)
            XCTAssertEqual(scroll.scroller.standing.offset.y, beforeReach - 80, accuracy: 0.001)
            XCTAssertEqual(scroll.document.layoutPadding.bottom, 112)
            XCTAssertEqual(scroll.scroller.laidOutFrame.height, 340)

            let outgoing = try XCTUnwrap(host.view(id: .manual("file-74")))
            @MainActor func nativeY(_ handle: SwiftOmniUIObjectRef) -> Double {
                var bounds = [0.0, 0.0, 0.0, 0.0]
                XCTAssertTrue(swiftomniui_winui_scroller_anchor_viewport(scroll.scroller.handle, handle, &bounds))
                return -bounds[1]
            }
            let offset = scroll.scroller.standing.offset.y
            let localY = outgoing.placedFrame.y - offset
            XCTAssertGreaterThanOrEqual(localY, 0)
            XCTAssertLessThanOrEqual(localY + outgoing.laidOutFrame.height, 340 - 112)
            withAnimation(.eased(200, .linear)) { rows.wrappedValue.removeSubrange(74..<76) }
            for _ in 0..<12 { host.step(); host.frame() }
            let after = scroll.scroller.standing
            XCTAssertEqual(after.reach.y, beforeReach - 56, accuracy: 1)
            XCTAssertEqual(after.reach.y - after.offset.y, 24, accuracy: 1)
            XCTAssertEqual(after.offset.y, offset, accuracy: 1, "the viewport still fits above the bottom bar")
            XCTAssertTrue(lazy.mounted.values.contains { $0.view === outgoing && $0.departing })
            XCTAssertNotEqual(outgoing.presentationHandle, outgoing.handle)
            XCTAssertEqual(nativeY(outgoing.presentationHandle), localY, accuracy: 2,
                           "seeing the last row must not pin the animation to the scroll end")
            clock.now += 75
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(nativeY(outgoing.presentationHandle), localY - 18, accuracy: 2)
            XCTAssertLessThan(outgoing.drawing.translationY, -1)
            clock.now += 125
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertFalse(outgoing.isAttached)
        }
    }

    func testCollapsingFolderAtScrollEndKeepsDepartingRowInPlace() throws {
        try checkDepartureAtScrollEnd()
    }

    func testCollapsingFolderAtScrollEndDoesNotPinDepartureAgainstLaterScrollOrRetargetIt() throws {
        try checkDepartureAtScrollEnd(moving: true)
    }

    private func checkDepartureAtScrollEnd(moving: Bool = false) throws {
        try onUIThread {
            let clock = TestClock()
            let rows = State(wrappedValue: Array(0..<80))
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue, id: \.self) { row in
                            Text("Row \(row)").frame(height: 28).id("file-\(row)")
                                .transition(.blur.combined(with: .offset(y: -48)))
                        }
                    }
                }.frame(width: 280, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            if moving {
                // Separate ordinary input from cold estimate refinement,
                // which the non-moving test exercises without premeasurement.
                for y in stride(from: 180.0, through: 3_600.0, by: 180.0) {
                    scroll.scroller.move(to: Point(0, y))
                    host.settle { !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
                    for _ in 0..<12 { host.step(); host.frame() }
                    if lazy.cells.orderedIdentities.allSatisfy({ lazy.cells.extents.hasMeasurement(for: $0) }) { break }
                }
                XCTAssertTrue(lazy.cells.orderedIdentities.allSatisfy { lazy.cells.extents.hasMeasurement(for: $0) })
                XCTAssertEqual(lazy.measuredExtent, 80 * 28)
            }
            scroll.scroller.move(to: Point(0, scroll.scroller.standing.reach.y))
            host.settle { !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
            for _ in 0..<12 { host.step(); host.frame() }
            let outgoing = try XCTUnwrap(host.view(id: .manual("file-76")))
            let tail = try XCTUnwrap(host.view(id: .manual("file-79")))
            let tailIdentity = try XCTUnwrap(lazy.cells.orderedIdentities.last)
            XCTAssertTrue(lazy.mounted[tailIdentity]?.view === tail)
            @MainActor func pose(_ view: WinUIView) -> Double {
                if view.isLayoutOnly, !view.hasNativeHandle {
                    return view.placedFrame.y - scroll.scroller.standing.offset.y + view.drawing.translationY
                }
                var viewport = [0.0, 0.0, 0.0, 0.0]
                XCTAssertTrue(swiftomniui_winui_scroller_anchor_viewport(
                    scroll.scroller.handle, view.presentationHandle, &viewport))
                return -viewport[1]
            }
            let before = scroll.scroller.standing
            XCTAssertEqual(before.offset.y, before.reach.y, accuracy: 0.001)
            let beforePose = pose(outgoing)
            let oldGap = beforePose - pose(tail)
            let offset = scroll.scroller.standing.offset.y
            let localY = outgoing.placedFrame.y - offset

            withAnimation(.eased(200, .linear)) { rows.wrappedValue.removeSubrange(73..<77) }
            for _ in 0..<12 { host.step(); host.frame() }
            let after = scroll.scroller.standing.offset.y
            XCTAssertLessThan(after, offset)
            XCTAssertEqual(outgoing.placedFrame.y - after, localY, accuracy: 2,
                           "the disappearing row should start where it was drawn before the scroll range shrank")
            XCTAssertTrue(host.view(id: .manual("file-79")) === tail)
            XCTAssertNotEqual(outgoing.presentationHandle, outgoing.handle)
            XCTAssertEqual(pose(outgoing), beforePose, accuracy: 2)
            XCTAssertEqual(pose(outgoing) - pose(tail), oldGap, accuracy: 1)
            clock.now += 75
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertLessThan(outgoing.drawing.translationY, -1)
            XCTAssertEqual(pose(outgoing), beforePose - 18, accuracy: 2)
            if moving {
                let beforeMove = scroll.scroller.standing.offset.y
                let beforeMovePose = pose(outgoing)
                let nativePresenter = outgoing.presentationHandle
                scroll.scroller.move(to: Point(0, beforeMove - 24))
                host.settle { !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle) }
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertEqual(scroll.scroller.standing.offset.y, beforeMove - 24, accuracy: 1)
                XCTAssertEqual(pose(outgoing) - beforeMovePose, 24, accuracy: 2)
                XCTAssertEqual(pose(outgoing) - pose(tail), oldGap - 18, accuracy: 2)
                XCTAssertEqual(outgoing.presentationHandle, nativePresenter)
                XCTAssertTrue(host.view(id: .manual("file-79")) === tail)

                let seat = try XCTUnwrap(outgoing.departureSeat)
                XCTAssertTrue(seat.anchor === tail)
                let lastLocal = outgoing.laidOutFrame.y
                rows.wrappedValue.removeLast()
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertFalse(lazy.cells.orderedIdentities.contains(tailIdentity))
                XCTAssertTrue(outgoing.departureSeat === seat)
                XCTAssertNil(seat.anchor)
                XCTAssertTrue(outgoing.isAttached)
                XCTAssertEqual(outgoing.presentationHandle, nativePresenter)
                XCTAssertEqual(outgoing.laidOutFrame.y, lastLocal, accuracy: 1,
                               "losing the original tail must not jump to a replacement row")
            }
            clock.now += 125
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertFalse(outgoing.isAttached)
        }
    }

    /// File-tree rows already flatten inside a lazy stack. First-time incoming
    /// rows must keep that path, including hover and a context menu.
    func testFirstScrollIncomingFileRowsStayFlattened() throws {
        try onUIThread {
            let host = WinUIRenderer.running(room: LayoutSize(width: 280, height: 600)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<200, id: \.self) { index in
                            Button {} label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "\u{E8A5}").frame(width: 16, height: 16)
                                    Text("File_\(index).swift").lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 28)
                                .onHover { _ in }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open") {}
                            }
                        }
                    }
                }
                .frame(width: 280, height: 600)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let initial = Set(lazy.mounted.keys)
            scroll.scroller.move(to: Point(0, 1_400))
            host.settle {
                abs(scroll.scroller.standing.offset.y - 1_400) < 1
                    && lazy.span.map { lazy.hasMountedWindow(in: $0) } == true
            }
            let incoming = lazy.mounted.filter { !initial.contains($0.key) }
            XCTAssertFalse(incoming.isEmpty, "the scrolled window must mount first-time rows")
            var native: [String] = []
            @MainActor func walk(_ view: WinUIView) {
                if !view.isLayoutOnly || view.hasNativeHandle {
                    native.append("\(type(of: view)) layoutOnly=\(view.isLayoutOnly) native=\(view.hasNativeHandle)")
                }
                if let layout = view as? WinUILayoutView {
                    for item in layout.items { walk(item.view) }
                }
            }
            for item in incoming.values { walk(item.view) }
            XCTAssertTrue(native.isEmpty, "first-time file rows must stay flattened:\n" + native.joined(separator: "\n"))
        }
    }

    /// A compositor move can expose first-time rows that the fill has measured
    /// but not yet arranged. Those rows must be arranged and painted in the
    /// same display-cycle turn, without waiting for a later XAML layout pass.
    func testFirstScrollIncomingRowsArrangeInTheSameDisplayCycle() throws {
        try onUIThread {
            let host = WinUIRenderer.running(room: LayoutSize(width: 320, height: 480)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<400) { index in
                            Text("Row \(index)")
                                .frame(height: 28)
                                .background(Color(red: 40, green: 80, blue: 160))
                        }
                    }
                }
                .frame(width: 320, height: 480)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
            scroll.scroller.move(to: Point(0, 960))
            host.runtime.displayCycle.frame(now: host.frameClock.now())
            let visible = try XCTUnwrap(lazy.span)
            XCTAssertTrue(lazy.hasBuiltVisibleWindow(in: visible),
                          "the display cycle must fill first-time visible rows")
            XCTAssertTrue(lazy.hasMountedWindow(in: visible),
                          "first-time visible rows must be arranged in the same display cycle")
            for identity in lazy.cells.orderedIdentities[lazy.cells.places(in: visible, overscan: 0)] {
                let row = try XCTUnwrap(lazy.mounted[identity])
                XCTAssertGreaterThan(row.view.laidOutFrame.height, 0)
            }
        }
    }

    /// A fling exposes first-time conversation-like rows. Each display frame
    /// must fill and arrange the visible window before that frame composes.
    func testFlingKeepsConversationRowsMountedOnEachDisplayFrame() throws {
        try onUIThread {
            let host = WinUIRenderer.running(room: LayoutSize(width: 320, height: 640)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<400, id: \.self) { index in
                            Button {} label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Record \(index)").lineLimit(1)
                                        Text("/C:/Users/zxs20/Logorythia").font(.footnote).lineLimit(1)
                                    }
                                    Spacer()
                                    Text("12:0\(index % 10)")
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 38)
                                .background(Color(red: 40, green: 80, blue: 160))
                                .onHover { _ in }
                            }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Open") {} }
                            .transition(.blur.combined(with: .offset(y: -48)))
                        }
                    }
                }
                .frame(width: 320, height: 640)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
            let settled = try XCTUnwrap(lazy.span)
            let settledSample = lazy.pixels(at: [(24, settled.lowerBound + 24),
                                                 (24, settled.lowerBound + 320),
                                                 (24, settled.lowerBound + 600)])
            XCTAssertTrue(settledSample.contains { $0 >> 24 != 0 },
                          "settled conversation rows must paint, got \(settledSample)")
            for step in 1...8 {
                let offset = Double(step) * 480
                swiftomniui_winui_scroller_move(scroll.scroller.handle, 0, offset, false)
                host.runtime.displayCycle.frame(now: host.frameClock.now())
                let visible = try XCTUnwrap(lazy.span)
                XCTAssertTrue(lazy.hasBuiltVisibleWindow(in: visible),
                              "fling frame \(step) must build the visible conversation rows")
                XCTAssertTrue(lazy.hasMountedWindow(in: visible),
                              "fling frame \(step) must arrange the visible conversation rows")
                for identity in lazy.cells.orderedIdentities[lazy.cells.places(in: visible, overscan: 0)] {
                    let row = try XCTUnwrap(lazy.mounted[identity])
                    XCTAssertTrue(row.view.isLayoutOnly,
                                  "fling frame \(step) must keep conversation rows flattened")
                }
                let top = visible.lowerBound
                let sample = lazy.pixels(at: [(24, top + 24), (24, top + 320), (24, top + 600)])
                XCTAssertTrue(sample.allSatisfy { $0 >> 24 != 0 },
                              "fling frame \(step) must paint visible conversation rows, got \(sample) settled \(settledSample)")
            }
            // The compositor can keep moving while the UI thread misses frames.
            // The catch-up frame must paint the landing window, not one row.
            for offset in stride(from: 4_320.0, through: 8_000.0, by: 480) {
                swiftomniui_winui_scroller_move(scroll.scroller.handle, 0, offset, false)
            }
            host.runtime.displayCycle.frame(now: host.frameClock.now())
            let jumped = try XCTUnwrap(lazy.span)
            let wanted = lazy.cells.places(in: jumped, overscan: 0)
            XCTAssertGreaterThan(wanted.count, 8, "the jumped viewport must name a full conversation window")
            XCTAssertTrue(lazy.hasBuiltVisibleWindow(in: jumped),
                          "one catch-up frame must build every visible row, built \(lazy.cells.built) wanted \(wanted)")
            XCTAssertTrue(lazy.hasMountedWindow(in: jumped),
                          "one catch-up frame must arrange every visible row")
            for identity in lazy.cells.orderedIdentities[wanted] {
                let row = try XCTUnwrap(lazy.mounted[identity])
                XCTAssertTrue(row.view.isLayoutOnly,
                              "the catch-up window must keep conversation rows flattened")
            }
            let jumpTop = jumped.lowerBound
            let jumpSample = lazy.pixels(at: [(24, jumpTop + 24), (24, jumpTop + 320), (24, jumpTop + 600)])
            XCTAssertTrue(jumpSample.allSatisfy { $0 >> 24 != 0 },
                          "one catch-up frame must paint the landed conversation window, got \(jumpSample)")
        }
    }

    /// A compositor or thumb move can land before the next display-frame fill.
    /// The already painted conversation window must stay on screen until that fill.
    func testScrollMoveKeepsPaintedConversationRowsBeforeCatchUpFrame() throws {
        try onUIThread {
            let host = WinUIRenderer.running(room: LayoutSize(width: 320, height: 640)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<400, id: \.self) { index in
                            Button {} label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Record \(index)").lineLimit(1)
                                        Text("/C:/Users/zxs20/Logorythia").font(.footnote).lineLimit(1)
                                    }
                                    Spacer()
                                    Text("12:0\(index % 10)")
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 38)
                                .background(Color(red: 40, green: 80, blue: 160))
                                .onHover { _ in }
                            }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Open") {} }
                            .transition(.blur.combined(with: .offset(y: -48)))
                        }
                    }
                }
                .frame(width: 320, height: 640)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            for _ in 0..<8 { host.step(); host.frame() }
            let settled = try XCTUnwrap(lazy.span)
            @MainActor func sample(_ span: Range<Double>) -> [UInt32] {
                lazy.pixels(at: [(24, span.lowerBound + 24),
                                 (24, span.lowerBound + min(320, max(24, (span.upperBound - span.lowerBound) * 0.5))),
                                 (24, max(span.lowerBound + 24, span.upperBound - 24))])
            }
            let settledSample = sample(settled)
            XCTAssertTrue(settledSample.contains { $0 >> 24 != 0 },
                          "settled conversation rows must paint, got \(settledSample)")

            // Thumb-like steps report on the scroll callback. Until the catch-up
            // frame, the compositor still translates the previous paint.
            scroll.scroller.held(true)
            for step in 1...6 {
                let offset = Double(step) * 90
                swiftomniui_winui_scroller_move(scroll.scroller.handle, 0, offset, false)
                let top = scroll.scroller.standing.offset.y
                let height = max(scroll.laidOutFrame.height, 640)
                let span = top..<(top + height)
                let moved = lazy.pixels(at: [
                    (24, span.lowerBound + 24),
                    (24, span.lowerBound + min(320, max(24, (span.upperBound - span.lowerBound) * 0.5))),
                    (24, max(span.lowerBound + 24, span.upperBound - 24)),
                ])
                XCTAssertTrue(moved.contains { $0 >> 24 != 0 },
                              "thumb step \(step) must keep painted rows before the catch-up frame, got \(moved)")
            }
            scroll.scroller.held(false)

            host.runtime.displayCycle.frame(now: host.frameClock.now())
            let caught = try XCTUnwrap(lazy.span)
            XCTAssertTrue(lazy.hasMountedWindow(in: caught),
                          "the catch-up frame must arrange the visible conversation rows")
            let caughtSample = lazy.pixels(at: [
                (24, caught.lowerBound + 24),
                (24, caught.lowerBound + min(320, max(24, (caught.upperBound - caught.lowerBound) * 0.5))),
                (24, max(caught.lowerBound + 24, caught.upperBound - 24)),
            ])
            XCTAssertTrue(caughtSample.allSatisfy { $0 >> 24 != 0 },
                          "the catch-up frame must paint the visible conversation rows, got \(caughtSample)")

            XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                scroll.scroller.handle, false, 2_400, false, false))
            host.runtime.displayCycle.frame(now: host.frameClock.now())
            let landed = try XCTUnwrap(lazy.span)
            XCTAssertTrue(lazy.hasBuiltVisibleWindow(in: landed),
                          "a controller jump must build the landing conversation window")
            let landedSample = lazy.pixels(at: [
                (24, landed.lowerBound + 24),
                (24, landed.lowerBound + min(320, max(24, (landed.upperBound - landed.lowerBound) * 0.5))),
                (24, max(landed.lowerBound + 24, landed.upperBound - 24)),
            ])
            XCTAssertTrue(landedSample.allSatisfy { $0 >> 24 != 0 },
                          "a controller jump must paint the landing conversation window, got \(landedSample)")
        }
    }

    /// Inserting or removing a flattened conversation row must move the
    /// surviving rows and paint them at those new places, without overlap.
    func testLazyInsertAndRemoveKeepRowPlacesAndPaintInSync() throws {
        try onUIThread {
            let rows = State(wrappedValue: Array(0..<12))
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, room: LayoutSize(width: 320, height: 240)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue, id: \.self) { index in
                            Text("Record \(index)")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 38)
                                .background(Color(red: 20 + index * 15, green: 40, blue: 180 - index * 10))
                        }
                        .transition(.blur.combined(with: .offset(y: -48)))
                    }
                }
                .frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            @MainActor func mountedPlaces() -> [(id: String, y: Double, height: Double)] {
                lazy.mounted.compactMap { identity, item in
                    guard !item.departing, let place = item.view.placed else { return nil }
                    return (identity, place.y, place.height)
                }.sorted { $0.y < $1.y }
            }
            @MainActor func assertNoOverlap(_ label: String) {
                let places = mountedPlaces()
                for index in 1..<places.count {
                    XCTAssertGreaterThanOrEqual(
                        places[index].y, places[index - 1].y + places[index - 1].height - 0.5,
                        "\(label): \(places[index - 1].id) overlaps \(places[index].id) at \(places)")
                }
            }
            assertNoOverlap("settled")
            let firstIdentity = lazy.cells.orderedIdentities[0]
            let firstBefore = try XCTUnwrap(lazy.mounted[firstIdentity]?.view)

            _ = withAnimation(.eased(200, .linear)) { rows.wrappedValue.insert(-1, at: 0) }
            for _ in 0..<12 { host.step(); host.frame() }
            clock.now = 100
            for _ in 0..<4 { host.frame(); host.step() }
            let insertedIdentity = try XCTUnwrap(lazy.cells.element?.lazyRows?.inserted.first)
            let inserted = try XCTUnwrap(lazy.mounted[insertedIdentity]?.view)
            let moving = try XCTUnwrap(lazy.mounted[firstIdentity]?.view)
            XCTAssertTrue(moving === firstBefore)
            let insertTrace = "inserted layoutOnly=\(inserted.isLayoutOnly) ty=\(inserted.drawing.translationY) y=\(inserted.placed?.y ?? -1) moving y=\(moving.placed?.y ?? -1) ty=\(moving.drawing.translationY)"
            XCTAssertEqual(moving.placedFrame.y, 19, accuracy: 2, insertTrace)
            let movingPaint = lazy.pixels(at: [(24, moving.placedFrame.y + 19)])
            XCTAssertTrue(movingPaint.contains { $0 >> 24 != 0 },
                          "surviving row must paint at its travelling place, \(insertTrace) sample \(movingPaint)")
            clock.now = 200
            for _ in 0..<12 { host.step(); host.frame() }
            assertNoOverlap("insert settled")
            let afterInsert = mountedPlaces()
            XCTAssertEqual(afterInsert.first?.y ?? -1, 0, accuracy: 1)
            for place in afterInsert where place.y + 19 < 240 {
                let sample = lazy.pixels(at: [(24, place.y + 19)])
                XCTAssertTrue(sample.contains { $0 >> 24 != 0 },
                              "insert settled row \(place.id) must paint at y=\(place.y), got \(sample)")
            }

            _ = withAnimation(.eased(200, .linear)) { rows.wrappedValue.removeFirst() }
            for _ in 0..<12 { host.step(); host.frame() }
            clock.now = 300
            for _ in 0..<4 { host.frame(); host.step() }
            let remaining = try XCTUnwrap(lazy.mounted[firstIdentity]?.view)
            let removeTrace = "remaining y=\(remaining.placed?.y ?? -1) ty=\(remaining.drawing.translationY) layoutOnly=\(remaining.isLayoutOnly)"
            let remainingPaint = lazy.pixels(at: [(24, remaining.placedFrame.y + 19)])
            XCTAssertTrue(remainingPaint.contains { $0 >> 24 != 0 },
                          "remaining row must paint at its travelling place, \(removeTrace) sample \(remainingPaint)")
            clock.now = 400
            for _ in 0..<12 { host.step(); host.frame() }
            assertNoOverlap("remove settled")
            let afterRemove = mountedPlaces()
            XCTAssertEqual(afterRemove.first?.y ?? -1, 0, accuracy: 1)
            for place in afterRemove where place.y + 19 < 240 {
                let sample = lazy.pixels(at: [(24, place.y + 19)])
                XCTAssertTrue(sample.contains { $0 >> 24 != 0 },
                              "remove settled row \(place.id) must paint at y=\(place.y), got \(sample)")
            }
        }
    }
}

/// Reads displayed pixels off the UI thread during scrolling and layout; polling does not cover every frame.
private final class WinUILazyScreenProbe: @unchecked Sendable {
    private let dpiContext = GetThreadDpiAwarenessContext()
    let lock = NSLock()
    let window: HWND
    let points: [POINT]
    var stopped = false
    var samples: [(time: Double, edge: Int, pixel: DWORD)] = []
    var requiresForeground = false

    init(window: HWND, points: [POINT]) {
        self.window = window
        self.points = points
    }

    /// A desktop sample is evidence only if its topmost root is the test's
    /// own window. Do not sample an unrelated window at the same coordinates.
    static func owns(_ window: HWND, point: POINT) -> Bool {
        guard let hit = WindowFromPoint(point), GetAncestor(hit, UINT(GA_ROOT)) == window else { return false }
        return isTestProcess(window)
    }

    static func testWindow(named name: [UInt16]) -> HWND? {
        guard let window = name.withUnsafeBufferPointer({ FindWindowW(nil, $0.baseAddress) }),
              isTestProcess(window) else { return nil }
        return window
    }

    private static func isTestProcess(_ window: HWND) -> Bool {
        var process: DWORD = 0
        return GetWindowThreadProcessId(window, &process) != 0 && process == GetCurrentProcessId()
    }

    static func ownedPixel(_ dc: HDC, window: HWND, point: POINT) -> DWORD? {
        guard owns(window, point: point) else { return nil }
        let pixel = GetPixel(dc, point.x, point.y)
        guard pixel != 0xFFFFFFFF, owns(window, point: point) else { return nil }
        return pixel
    }

    nonisolated static let entry: @convention(c) (UnsafeMutableRawPointer?) -> DWORD = { raw in
        guard let raw else { return 1 }
        let probe = Unmanaged<WinUILazyScreenProbe>.fromOpaque(raw).takeRetainedValue()
        let previousDPI = SetThreadDpiAwarenessContext(probe.dpiContext)
        defer { _ = SetThreadDpiAwarenessContext(previousDPI) }
        guard let dc = GetDC(nil) else { return 1 }
        defer { _ = ReleaseDC(nil, dc) }
        while true {
            probe.lock.lock()
            let stopped = probe.stopped
            probe.lock.unlock()
            if stopped { return 0 }
            if probe.requiresForeground, GetForegroundWindow() != probe.window {
                Sleep(8)
                continue
            }
            for (edge, point) in probe.points.enumerated() {
                if let pixel = ownedPixel(dc, window: probe.window, point: point) {
                    let time = WinUIFrameClock.monotonic()
                    probe.lock.lock()
                    probe.samples.append((time, edge, pixel))
                    probe.lock.unlock()
                }
            }
            Sleep(8)
        }
    }
}

/// A thousand forty-point rows in a scroller - or thirty, where it does not
/// scroll.
private struct LazyRowsPage: View {
    var count = 1_000
    var scrolls = true

    var body: some View {
        if scrolls {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(0..<count) { row in
                        Text("Row \(row)").frame(height: 40)
                    }
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(0..<count) { row in
                    Text("Row \(row)").frame(height: 40)
                }
            }
        }
    }
}

private struct SolidLazyPage: View {
    let kind: Int

    var body: some View {
        ScrollView(kind % 2 == 1 ? .horizontal : .vertical) {
            let traced = ProcessInfo.processInfo.environment["SOUI_NESTED_TRACE"] == "1"
            let rows = ForEach(0..<1_000) { number in
                Rectangle().fill(traced ? Color(red: 208, green: 48 + number / 256, blue: number % 256)
                                 : Color("#D03020")).frame(width: 80, height: 40)
            }
            if kind == 0 { LazyVStack(spacing: 0) { rows } }
            else if kind == 1 { LazyHStack(spacing: 0) { rows } }
            else if kind == 2 {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(80)), count: 4), spacing: 0) { rows }
            } else {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(40)), count: 4), spacing: 0) { rows }
            }
        }.frame(width: 480, height: 240)
    }
}

private struct ExactLazyPage: View {
    let kind: Int
    var count = 1_000
    var complex = false

    var body: some View {
        let overlay = VStack {
            HStack {
                Text("Left")
                Text("Right")
            }
            HStack {
                Text("Top")
                Text("Bottom")
            }
        }
        .font(.system(size: 8))
        .frame(width: 40, height: 20)
        return ScrollView(kind % 2 == 1 ? .horizontal : .vertical) {
            if kind == 0 {
                LazyVStack(spacing: 0) {
                    ForEach(0..<count) { number in
                        if complex {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                                .overlay(overlay)
                                .frame(width: 80, height: 40)
                                .id("tile-\(number)")
                        } else {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                        }
                    }
                }
            } else if kind == 1 {
                LazyHStack(spacing: 0) {
                    ForEach(0..<count) { number in
                        if complex {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                                .overlay(overlay)
                                .frame(width: 80, height: 40)
                                .id("tile-\(number)")
                        } else {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                        }
                    }
                }
            } else if kind == 2 {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(80)), count: 4), spacing: 0) {
                    ForEach(0..<count) { number in
                        if complex {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                                .overlay(overlay)
                                .frame(width: 80, height: 40)
                                .id("tile-\(number)")
                        } else {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                        }
                    }
                }
            } else {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(40)), count: 4), spacing: 0) {
                    ForEach(0..<count) { number in
                        if complex {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                                .overlay(overlay)
                                .frame(width: 80, height: 40)
                                .id("tile-\(number)")
                        } else {
                            Text("Row \(number)").frame(width: 80, height: 40).background(Color("#D03020"))
                        }
                    }
                }
            }
        }
        .frame(width: 480, height: 240)
    }
}

/// Its own state read changes the child without rebuilding the lazy source.
private struct ResizingLazyRow: View {
    let number: Int
    let varies: Bool
    let horizontal: Bool
    @Binding var extent: Double

    var body: some View {
        Text("Row \(number)")
            .frame(width: horizontal && varies ? extent : 40,
                   height: !horizontal && varies ? extent : 40)
            .transition(.opacity)
            .animation(.eased(200, .linear))
    }
}
