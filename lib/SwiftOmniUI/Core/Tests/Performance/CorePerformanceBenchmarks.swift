// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import Observation
import XCTest
@_spi(Host) @testable import SwiftOmniUICore

@Observable
private final class BenchSession: @unchecked Sendable {
    var activeID: Int = 0
    var unrelatedCounter: Int = 0
    var streamingText: String = "Initial response: "
}

private struct BenchMessageRow: View {
    let id: Int
    let title: String
    let bodyText: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13, weight: .bold))
                Spacer()
                Text("#\(id)").font(.system(size: 11))
            }
            Text(bodyText)
            if expanded {
                Text("Expanded details for \(id)")
            }
        }
        .padding(8)
    }
}

private struct BenchStreamingLastRow: View {
    @Environment(BenchSession.self) var session

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Assistant").font(.system(size: 13, weight: .bold))
            Text(session.streamingText)
        }
        .padding(8)
    }
}

private struct BenchEquatableWeek: View, Equatable {
    let weekIndex: Int
    let version: Int
    let labels: [String]

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.weekIndex == rhs.weekIndex && lhs.version == rhs.version
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { day in
                VStack(spacing: 2) {
                    Text(labels[day]).font(.system(size: 11, weight: .semibold))
                    Text("W\(weekIndex)D\(day)").font(.system(size: 10))
                }
                .padding(4)
            }
        }
    }
}

private struct BenchObservedLeaf: View {
    let index: Int
    @Environment(BenchSession.self) var session

    var body: some View {
        let isActive = session.activeID == index
        HStack(spacing: 4) {
            Text("Item \(index)")
            if isActive {
                Text("ACTIVE")
            }
        }
    }
}

private struct BenchParentRebuildHost: View {
    @State var tick: Int = 0
    let count: Int
    let onTickRef: (State<Int>) -> Void

    var body: some View {
        let _ = onTickRef(_tick)
        VStack(spacing: 2) {
            Text("Tick \(tick)")
            ForEach(0..<count, id: \.self) { i in
                BenchMessageRow(id: i, title: "Row \(i)", bodyText: "Static content for row \(i)")
            }
        }
    }
}

@MainActor final class CorePerformanceBenchmarks: XCTestCase {
    private static func measureMs(_ label: String, _ work: () -> Void) -> Double {
        let clock = ContinuousClock()
        let elapsed = clock.measure(work)
        let ms = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1e15
        let rounded = (ms * 100.0).rounded() / 100.0
        print("[BENCH][Core] \(label): \(rounded) ms")
        return ms
    }

    func testInitialMountLargeTree() {
        let renders = Renders()
        let ms = Self.measureMs("InitialMount(500 composed rows)") {
            _ = renders.render(
                VStack(spacing: 4) {
                    ForEach(0..<500, id: \.self) { i in
                        BenchMessageRow(id: i, title: "Message \(i)", bodyText: "Body text for message \(i)")
                    }
                }.node
            )
        }
        XCTAssertGreaterThan(ms, 0)
    }

    func testStreamingTokenUpdateRevisit() {
        let renders = Renders()
        let session = BenchSession()
        let root = VStack(spacing: 4) {
            ForEach(0..<200, id: \.self) { i in
                BenchMessageRow(id: i, title: "Message \(i)", bodyText: "Earlier turn \(i)")
            }
            BenchStreamingLastRow()
        }.environment(session)

        _ = renders.render(root.node)
        let ms = Self.measureMs("StreamingTokenRevisit(60 ticks / 200 rows)") {
            for step in 0..<60 {
                Renderer.shared.clearInvalidation()
                session.streamingText += "token\(step) "
                let changed = Renderer.shared.pendingChanges
                _ = renders.revisit(changed: changed)
            }
        }
        XCTAssertGreaterThan(ms, 0)
    }

    func testParentRebuildWithUnchangedChildrenCarry() {
        let renders = Renders()
        var tickState: State<Int>?
        let root = BenchParentRebuildHost(count: 200) { tickState = $0 }
        _ = renders.render(root.node)
        guard let tickState else {
            XCTFail("tickState not captured")
            return
        }
        let ms = Self.measureMs("ParentRebuildCarry(50 ticks / 200 rows)") {
            for step in 1...50 {
                Renderer.shared.clearInvalidation()
                tickState.wrappedValue = step
                let changed = Renderer.shared.pendingChanges
                _ = renders.revisit(changed: changed)
            }
        }
        XCTAssertGreaterThan(ms, 0)
    }

    func testEquatableCalendarWeeksCarry() {
        let renders = Renders()
        let labels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let versionState = State(0)
        let root = VStack(spacing: 4) {
            ForEach(0..<6, id: \.self) { week in
                BenchEquatableWeek(
                    weekIndex: week,
                    version: week == 5 ? versionState.get() : 0,
                    labels: labels
                )
            }
        }
        _ = renders.render(root.node)
        let ms = Self.measureMs("EquatableCalendarWeeks(100 ticks / 6x7)") {
            for step in 1...100 {
                Renderer.shared.clearInvalidation()
                versionState.wrappedValue = step
                let changed = Renderer.shared.pendingChanges
                _ = renders.revisit(changed: changed)
            }
        }
        XCTAssertGreaterThan(ms, 0)
    }

    func testBroadObservableEnvironmentFanOut() {
        let renders = Renders()
        let session = BenchSession()
        let root = VStack(spacing: 2) {
            ForEach(0..<200, id: \.self) { i in
                BenchObservedLeaf(index: i)
            }
        }.environment(session)

        _ = renders.render(root.node)
        let ms = Self.measureMs("ObservableFanOut(30 activeID flips / 200)") {
            for step in 1...30 {
                Renderer.shared.clearInvalidation()
                session.activeID = step % 200
                let changed = Renderer.shared.pendingChanges
                _ = renders.revisit(changed: changed)
            }
        }
        XCTAssertGreaterThan(ms, 0)
    }
}
