// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import CSwiftOmniUIWinUI
import XCTest

@MainActor private final class DenseLazyBuilds {
    var rows: [Int: Int] = [:]
    var total: Int { rows.values.reduce(0, +) }
}

struct DenseFileRow: View {
    let index: Int
    let names: Binding<Bool>

    var body: some View {
        HStack(alignment: .top, spacing: 3) {
            Spacer().frame(width: Double(index % 5) * 5)
            Image(systemName: index.isMultiple(of: 7) ? "\u{E70D}" : "\u{E76C}")
                .frame(width: 8, height: 12)
            Image(systemName: index.isMultiple(of: 7) ? "\u{E8B7}" : "\u{E8A5}")
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 0) {
                Text(index.isMultiple(of: 11) || names.wrappedValue && index.isMultiple(of: 3)
                     ? "Source_\(index)_a_very_long_file_name_中文文件_automatically_wraps_across_lines.swift"
                     : "File_\(index).swift")
                    .font(.system(size: 9))
                if index.isMultiple(of: 17) {
                    HStack(spacing: 2) {
                        Image(systemName: "\u{E823}").frame(width: 8, height: 9)
                        Text("modified · \(index) bytes").font(.system(size: 7))
                    }
                }
            }
            Spacer()
            Image(systemName: "\u{EA3A}").frame(width: 5, height: 8)
        }
    }
}

private struct DenseFilePage: View {
    let grid: Bool
    let builds: DenseLazyBuilds
    @Binding var rows: [Int]
    @Binding var longNames: Bool

    private func row(_ index: Int) -> some View {
        builds.rows[index, default: 0] += 1
        return DenseFileRow(index: index, names: $longNames).id("dense-\(index)")
    }

    var body: some View {
        ScrollView {
            if grid {
                LazyVGrid(columns: [GridItem(.fixed(280)), GridItem(.fixed(280))], spacing: 0) {
                    ForEach(rows) { row($0) }
                }
            } else {
                LazyVStack(spacing: 0) { ForEach(rows) { row($0) } }
            }
        }
        .frame(width: grid ? 570 : 280, height: 1_200)
    }
}

final class WinUIDenseLazyTests: XCTestCase {
    func testDirectSpacerFrameMatchesTheGeneralFrameInAStack() throws {
        try onUIThread {
            // Generic dispatch deliberately retains the ordinary View.frame
            // wrapper, providing an independent layout reference.
            @MainActor func generalFrame<V: View>(_ view: V, width: Double?, height: Double?) -> some View {
                view.frame(width: width, height: height)
            }
            for (width, height) in [(100.0 as Double?, 20.0 as Double?), (100, nil), (nil, 20)] {
                let host = WinUIRenderer.running(reducesMotion: true) {
                    VStack {
                        HStack(spacing: 3) {
                            Text("Before")
                            Spacer(minLength: 12).frame(width: width, height: height).id("fast-space")
                            Text("After").id("fast-after")
                        }.frame(width: 320, height: 40)
                        HStack(spacing: 3) {
                            Text("Before")
                            generalFrame(Spacer(minLength: 12), width: width, height: height).id("reference-space")
                            Text("After").id("reference-after")
                        }.frame(width: 320, height: 40)
                    }
                }
                for _ in 0..<16 { host.step() }
                let fast = try XCTUnwrap(host.view(id: .manual("fast-space")))
                let reference = try XCTUnwrap(host.view(id: .manual("reference-space")))
                XCTAssertTrue(fast.isLayoutOnly)
                XCTAssertFalse(fast.isAttached, "a plain spacer must not join the native render tree")
                XCTAssertEqual(fast.laidOutFrame.width, reference.laidOutFrame.width, accuracy: 0.01)
                XCTAssertEqual(fast.laidOutFrame.height, reference.laidOutFrame.height, accuracy: 0.01)
                let after = try XCTUnwrap(host.view(id: .manual("fast-after")))
                let referenceAfter = try XCTUnwrap(host.view(id: .manual("reference-after")))
                XCTAssertEqual(after.origin.x, referenceAfter.origin.x, accuracy: 0.01)
            }

            let visible = State(wrappedValue: false)
            let interactive = State(wrappedValue: false)
            @MainActor func emptySeat() -> ModifiedContent {
                var seat = Rectangle().fill(visible.wrappedValue ? Color("#FF0000") : .clear).setValue(ViewContract.flex, 0).node
                seat.write(VisualElementContract.width, 80)
                seat.write(VisualElementContract.height, 20)
                let view = ModifiedContent(node: seat).id("retained-space")
                return interactive.wrappedValue ? view.onTapGesture {} : view
            }
            let host = WinUIRenderer.running(reducesMotion: true) {
                HStack {
                    emptySeat()
                    Text("After").id("after-retained-space")
                }.frame(width: 320, height: 40)
            }
            for _ in 0..<16 { host.step() }
            let seat = try XCTUnwrap(host.view(id: .manual("retained-space")))
            let after = try XCTUnwrap(host.view(id: .manual("after-retained-space")))
            let followingOrigin = after.origin
            XCTAssertTrue(seat.isLayoutOnly)
            XCTAssertFalse(seat.isAttached)
            for state in [1, 0, 2, 0] {
                visible.wrappedValue = state == 1
                interactive.wrappedValue = state == 2
                for _ in 0..<16 { host.step() }
                XCTAssertTrue(host.view(id: .manual("retained-space")) === seat,
                              "drawing/input promotion retains the mounted native handle")
                XCTAssertEqual(seat.isLayoutOnly, state == 0)
                XCTAssertEqual(seat.isAttached, state != 0)
                XCTAssertEqual(after.origin, followingOrigin, "native promotion does not move the arithmetic seat")
                if state == 1 { XCTAssertEqual(seat.pixels(at: [(40, 10)]), [0xFFFF_0000]) }
                if state == 2 { XCTAssertFalse(seat.hearing.isEmpty) }
            }
        }
    }

    func testDenseSidebarFillsAndScrollsWithManySimultaneousRows() throws {
        try testDirectSpacerFrameMatchesTheGeneralFrameInAStack()
        try exercise(grid: false)
    }
    func testDenseFileGridFillsAndScrollsWithManySimultaneousRows() throws { try exercise(grid: true) }
    func testDenseFileGridFillsDuringContinuousFastScroll() throws { try exercise(grid: true, continuous: true) }

    func testDenseFileGridHandlesNativeControllerJumps() throws { try exercise(grid: true, controller: true) }

    private func exercise(grid: Bool, continuous: Bool = false, controller: Bool = false) throws {
        try onUIThread {
            let rows = State(wrappedValue: Array(0..<3_000))
            let longNames = State(wrappedValue: false)
            let builds = DenseLazyBuilds()
            let opened = WinUIFrameClock.monotonic()
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 620, height: 1_300)) {
                DenseFilePage(grid: grid, builds: builds, rows: rows.projectedValue, longNames: longNames.projectedValue)
            }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            @MainActor func ready() -> Bool {
                guard let span = lazy.span, lazy.hasMountedWindow(in: span) else { return false }
                return lazy.cells.requestedItemsAreCurrent && !lazy.needsRowMeasurements
                    && !lazy.cells.needsWindowUpdate && !scroll.held && !host.runtime.lazyPrefetch.isPending
            }
            @MainActor func assertPaintedLeaves() throws {
                var viewport = [0.0, 0.0, 0.0, 0.0]
                XCTAssertTrue(swiftomniui_winui_scroller_anchor_viewport(scroll.scroller.handle, lazy.handle, &viewport))
                XCTAssertGreaterThan(viewport[2], 0)
                XCTAssertGreaterThan(viewport[3], 0)
                let center = viewport[1] + viewport[3] / 2
                let sample = center..<(center + 1)
                let count = rows.wrappedValue.count
                let expected: Range<Int>
                if grid {
                    let runs = lazy.cells.runs.places(in: sample, overscan: 0, count: (count + 1) / 2)
                    expected = lazy.cells.runs.items(in: runs, count: count)
                } else {
                    expected = lazy.cells.places(in: sample, overscan: 0)
                }
                // The actual presenter selects the row. Never choose a view
                // because it already has nonzero geometry or pixels.
                let index = try XCTUnwrap(expected.first, "a real row must occupy the center of the native viewport")
                let identities = lazy.cells.orderedIdentities
                let id = try XCTUnwrap(identities.indices.contains(index) ? identities[index] : nil)
                let row = try XCTUnwrap(lazy.mounted[id], "the expected visible native row must be mounted")
                XCTAssertFalse(row.departing)

                @MainActor func belongsToRow(_ view: WinUIView) -> Bool {
                    var cursor = view.sourceElement
                    while let current = cursor {
                        if current.winUI.view === row.view { return true }
                        cursor = current.parent
                    }
                    return false
                }
                let image = try XCTUnwrap(host.views(WinUIImageView.self).first(where: belongsToRow))
                let labels = host.views(WinUILabelView.self)
                let text = try XCTUnwrap(labels.first {
                    belongsToRow($0) && ($0.text.hasPrefix("File_") || $0.text.hasPrefix("Source_"))
                })
                let wrapped = try XCTUnwrap(labels.first { $0.text.hasPrefix("Source_") })
                let single = try XCTUnwrap(labels.first { $0.text.hasPrefix("File_") })
                XCTAssertGreaterThan(wrapped.desiredSize.height, single.desiredSize.height,
                                     "long file names must actually wrap in XAML, not just contain long strings")
                for leaf in [image as WinUIView, text as WinUIView] {
                    let frame = leaf.laidOutFrame
                    let offset = try XCTUnwrap(leaf.layoutOffset(relativeTo: lazy))
                    XCTAssertGreaterThanOrEqual(offset.x, viewport[0] - 1)
                    XCTAssertGreaterThanOrEqual(offset.y, viewport[1] - 1)
                    XCTAssertLessThanOrEqual(offset.x + frame.width, viewport[0] + viewport[2] + 1)
                    XCTAssertLessThanOrEqual(offset.y + frame.height, viewport[1] + viewport[3] + 1)
                    let points = stride(from: 0.5, to: min(frame.height, 30), by: 1).flatMap { y in
                        stride(from: 0.5, to: min(frame.width, 60), by: 1).map { x in (x, y) }
                    }
                    XCTAssertFalse(points.isEmpty, "the expected visible native leaf must have a sampling room")
                    guard !points.isEmpty else { return }
                    XCTAssertTrue(leaf.pixels(at: points).contains { $0 >> 24 != 0 },
                                  "a measured file row must contain actual native text/glyph ink")
                }
            }
            host.settle(until: ready)
            XCTAssertTrue(ready())
            let initial = WinUIFrameClock.monotonic() - opened
            XCTAssertEqual(lazy.preparationDuration, 0,
                           "cold first-screen construction is not one incoming scroll batch")
            let mounted = lazy.mounted.count
            XCTAssertGreaterThanOrEqual(mounted, 75, "this fixture must actually show a dense window")
            XCTAssertLessThan(mounted, 220)
            XCTAssertLessThan(builds.rows.count, 250, "first paint cannot construct the data source")
            XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
            XCTAssertGreaterThan(host.views(WinUIImageView.self).count, 200)
            try assertPaintedLeaves()

            var longest = 0.0, longestFrame = 0.0, maxGap = 0.0
            var slowestFrameDetail = ""
            var workTotals: [String: (count: Int, total: Double, max: Double)] = [:]
            if ProcessInfo.processInfo.environment["SOUI_MOUNT_TRACE"] == "1" {
                WinUIElement.workObserver = { phase, type, ms in
                    let key = "\(phase)-\(type.name)"
                    var entry = workTotals[key] ?? (0, 0, 0)
                    entry.count += 1
                    entry.total += ms
                    entry.max = max(entry.max, ms)
                    workTotals[key] = entry
                }
            }
            defer { WinUIElement.workObserver = nil }
            var requestTrace: [String] = []
            let requestHook = lazy.cells.onRowsRequested
            lazy.cells.onRowsRequested = { [weak lazy] in
                requestHook?()
                guard let lazy else { return }
                requestTrace.append("\(lazy.cells.built)/\(lazy.expansionRuns)")
            }
            let frameWork = host.frameClock.onFrame
            host.frameClock.onFrame = { now in
                let start = WinUIFrameClock.monotonic()
                let before = lazy.cells.built
                let requests = lazy.cells.requests
                let traceStart = requestTrace.count
                let velocity = lazy.scrollVelocity
                let readiness = lazy.preparationDuration
                frameWork?(now)
                let elapsed = WinUIFrameClock.monotonic() - start
                if elapsed > longestFrame {
                    longestFrame = elapsed
                    slowestFrameDetail = "built \(before)->\(lazy.cells.built), requests \(requests)->\(lazy.cells.requests), velocity \(velocity)->\(lazy.scrollVelocity), readiness \(readiness)->\(lazy.preparationDuration), trace=\(requestTrace[traceStart...])"
                }
            }
            defer { host.frameClock.onFrame = frameWork }
            var peak = mounted
            let targets = continuous ? stride(from: 100.0, through: 1_200.0, by: 100.0).map { $0 }
                : [600.0, 1_800, 3_200, 1_200, 0]
            for target in targets {
                let requestsBeforeJump = lazy.cells.requests
                if controller {
                    XCTAssertTrue(swiftomniui_winui_scroller_request_from_controller(
                        scroll.scroller.handle, false, target, false, false))
                } else {
                    swiftomniui_winui_scroller_move(scroll.scroller.handle, 0, target, true)
                }
                for _ in 0..<(continuous ? 2 : 24) {
                    let start = WinUIFrameClock.monotonic()
                    host.step()
                    longest = max(longest, WinUIFrameClock.monotonic() - start)
                    peak = max(peak, lazy.mounted.count)
                    if let span = lazy.span, !lazy.cells.built.isEmpty {
                        let last = grid ? (lazy.cells.built.upperBound - 1) / 2 : lazy.cells.built.upperBound - 1
                        let end = grid ? lazy.cells.runs.offset(of: last, count: (rows.wrappedValue.count + 1) / 2)
                            + lazy.cells.runs.extent(of: last)
                            : lazy.cells.offset(of: last) + lazy.cells.extents.extent(of: lazy.cells.orderedIdentities[last])
                        if controller {
                            // A queued jump temporarily retains the previously
                            // displayed viewport outside cells.built. Verify the
                            // union of actual row allocations, including holes.
                            let intervals = lazy.mounted.values.compactMap { item -> Range<Double>? in
                                guard let frame = item.view.placed, frame.height > 0 else { return nil }
                                return frame.y..<(frame.y + frame.height)
                            }.sorted { $0.lowerBound < $1.lowerBound }
                            var covered = span.lowerBound
                            for interval in intervals where interval.upperBound > covered {
                                if interval.lowerBound > covered + 1 { break }
                                covered = max(covered, interval.upperBound)
                            }
                            maxGap = max(maxGap, span.upperBound - covered)
                        } else {
                            maxGap = max(maxGap, span.upperBound - end)
                        }
                    }
                }
                if controller {
                    XCTAssertLessThan(lazy.cells.requests - requestsBeforeJump, 32,
                                      "dense destination fill must batch from measured row density, not render once per row")
                }
            }
            let finalTarget = try XCTUnwrap(targets.last)
            // RenderTargetBitmap pumps native work. Wait for the last command's
            // actual native landing before capturing the tail, not just an
            // idle realization window at one intermediate animation offset.
            host.settle { ready() && abs(scroll.scroller.standing.offset.y - finalTarget) < 1 }
            XCTAssertTrue(ready())
            XCTAssertEqual(scroll.scroller.standing.offset.y, finalTarget, accuracy: 1)
            XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
            try assertPaintedLeaves()
            // step() pumps a queue containing multiple callbacks and frames;
            // its total duration is not the duration of one application frame.
            XCTAssertLessThan(longestFrame, 1_000, "a single display callback cannot burst-build for seconds")
            XCTAssertLessThanOrEqual(maxGap, 1, "coalesced demand must fill the viewport without a row-per-frame trail")
            XCTAssertLessThan(peak, 400, "a dense window cannot turn into the whole file tree")

            let report = "Dense file \(grid ? "grid" : "sidebar"): initial=\(initial)ms, mounted=\(mounted), peak=\(peak), slowest frame callback=\(longestFrame)ms [\(slowestFrameDetail)], longest message pump=\(longest)ms, largest uncovered geometry=\(maxGap)dip"
            print(report)
            if !workTotals.isEmpty {
                for (key, stat) in workTotals.sorted(by: { $0.value.total > $1.value.total }).prefix(25) {
                    print("  TRACE \(key): count=\(stat.count) total=\((stat.total * 100).rounded() / 100)ms max=\((stat.max * 100).rounded() / 100)ms")
                }
            }
            if continuous || controller { return }

            let existing = lazy.mounted.mapValues(\.view)
            let measurements = lazy.cells.measurements
            rows.wrappedValue.append(contentsOf: 3_000..<3_100)
            for _ in 0..<10 { host.step() }
            XCTAssertEqual(lazy.cells.measurements, measurements)
            for (identity, view) in existing { XCTAssertTrue(lazy.mounted[identity]?.view === view) }
            longNames.wrappedValue = true
            for _ in 0..<12 { host.step() }
            XCTAssertTrue(ready())
            XCTAssertTrue(lazy.hasMountedWindow(in: try XCTUnwrap(lazy.span)))
            rows.wrappedValue.removeFirst(23)
            for _ in 0..<12 { host.step() }
            XCTAssertTrue(ready())
            XCTAssertFalse(lazy.mounted.isEmpty)
            let idle = [lazy.cells.requests, lazy.cells.measurements, builds.total]
            for _ in 0..<8 { host.step() }
            XCTAssertEqual([lazy.cells.requests, lazy.cells.measurements, builds.total], idle)
        }
    }

    /// Replacing a leaf in-place recycles it into the LIFO pool and immediately
    /// dequeues the same native handle back into the same parent panel. The
    /// parent must still re-attach it to XAML instead of short-circuiting on
    /// unchanged `attachedChildren` identity.
    func testRecycledLabelReenteringSamePanelStaysAttachedAndVisible() throws {
        try onUIThread {
            let phase = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack(spacing: 4) {
                    if phase.wrappedValue {
                        Text("Recycled Second").id("second")
                    } else {
                        Text("Recycled First").id("first")
                    }
                }.frame(width: 240, height: 80)
            }
            host.settle { host.views(WinUILabelView.self).first?.text == "Recycled First" }
            let before = try XCTUnwrap(host.views(WinUILabelView.self).first)
            XCTAssertTrue(before.isAttached)
            phase.wrappedValue = true
            host.settle { host.views(WinUILabelView.self).first?.text == "Recycled Second" }
            let after = try XCTUnwrap(host.views(WinUILabelView.self).first)
            XCTAssertTrue(after.isAttached, "recycled label re-entering its previous parent panel must stay attached in XAML")
            XCTAssertGreaterThan(after.laidOutFrame.width, 0)
            XCTAssertGreaterThan(after.laidOutFrame.height, 0)
        }
    }
}
