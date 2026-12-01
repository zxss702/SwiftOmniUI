// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import XCTest
@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI

@Observable
private final class WinUIBenchStream: @unchecked Sendable {
    var content: String = "Streaming response start: "
    var tick: Int = 0
}

private struct WinUIBenchChatRow: View {
    let index: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Turn \(index)").font(.system(size: 14, weight: .bold))
                Spacer()
                Text("12:0\(index % 10)").font(.system(size: 11))
            }
            (Text("Bold prefix: ").bold()
                + Text("Mixed 中文 and English markdown paragraph for row \(index) with ")
                + Text("highlighted code").foregroundStyle(Color("#2563EB"))
                + Text(" and trailing text."))
            Divider()
        }
        .padding(10)
        .background(Color("#F4F4F5"))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct WinUIBenchStreamingRow: View {
    @Environment(WinUIBenchStream.self) var stream

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Assistant").font(.system(size: 14, weight: .bold))
            (Text("Output: ").bold()
                + Text(stream.content)
                + Text(" [token \(stream.tick)]").foregroundStyle(Color("#16A34A")))
        }
        .padding(10)
        .background(Color("#EEF2FF"))
    }
}

private struct WinUIBenchCalendarMonth: View {
    @Environment(WinUIBenchStream.self) var stream

    var body: some View {
        VStack(spacing: 4) {
            ForEach(0..<6, id: \.self) { week in
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { day in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(week * 7 + day + 1)").font(.system(size: 12, weight: .semibold))
                            Text(week == 0 && day == 0 ? "Tick \(stream.tick)" : "Event A")
                                .font(.system(size: 10))
                                .padding(2)
                                .background(Color("#DBEAFE"))
                        }
                        .padding(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color("#FFFFFF"))
                    }
                }
            }
        }
        .padding(8)
    }
}

final class WinUIPerformanceBenchmarks: XCTestCase {
    @MainActor
    private static func measureMs(_ label: String, _ work: () -> Void) -> Double {
        let clock = ContinuousClock()
        let elapsed = clock.measure(work)
        let ms = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1e15
        let rounded = (ms * 100.0).rounded() / 100.0
        print("[BENCH][WinUI] \(label): \(rounded) ms")
        return ms
    }

    func testInitialMountMarkdownChatFeed() {
        onUIThread {
            let ms = Self.measureMs("InitialMount(50 rich markdown rows)") {
                let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(0..<50, id: \.self) { i in
                                WinUIBenchChatRow(index: i)
                            }
                        }
                        .padding(12)
                    }
                }
                host.settle { host.views(WinUILabelView.self).count >= 150 }
            }
            XCTAssertGreaterThan(ms, 0)
        }
    }

    func testStreamingRichTextUpdates() {
        onUIThread {
            let stream = WinUIBenchStream()
            let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<20, id: \.self) { i in
                            WinUIBenchChatRow(index: i)
                        }
                        WinUIBenchStreamingRow()
                    }
                    .padding(12)
                }
                .environment(stream)
            }
            host.settle { host.views(WinUILabelView.self).count >= 60 }

            var stepTotal = 0.0
            var frameTotal = 0.0
            let clock = ContinuousClock()
            let ms = Self.measureMs("StreamingRichText(40 appends / 20 rows)") {
                for step in 1...40 {
                    stream.tick = step
                    stream.content += "word\(step) "
                    let s = clock.measure { host.runtime.pump.turn() }
                    let f = clock.measure { host.frame() }
                    stepTotal += Double(s.components.seconds) * 1000.0 + Double(s.components.attoseconds) / 1e15
                    frameTotal += Double(f.components.seconds) * 1000.0 + Double(f.components.attoseconds) / 1e15
                }
            }
            print("[BENCH][WinUI]   -> breakdown: turn=\((stepTotal * 100).rounded() / 100) ms, frame=\((frameTotal * 100).rounded() / 100) ms")
            XCTAssertGreaterThan(ms, 0)
        }
    }

    func testLazyVStackScrollThroughput() {
        onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<500, id: \.self) { i in
                            WinUIBenchChatRow(index: i)
                        }
                    }
                    .padding(12)
                }
            }
            host.settle { host.views(WinUILabelView.self).count >= 10 }
            guard let scroll = host.views(WinUIScrollView.self).first else {
                XCTFail("scroll view not found")
                return
            }
            let ms = Self.measureMs("LazyVStackScroll(20 jumps / 500 rows)") {
                for offset in stride(from: 600.0, through: 12_000.0, by: 600.0) {
                    scroll.scroller.move(to: Point(0, offset))
                    host.step()
                    host.frame()
                }
            }
            XCTAssertGreaterThan(ms, 0)
        }
    }

    func testDenseCalendarGridUpdates() {
        onUIThread {
            let stream = WinUIBenchStream()
            let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                WinUIBenchCalendarMonth().environment(stream)
            }
            host.settle { host.views(WinUILabelView.self).count >= 84 }

            let ms = Self.measureMs("CalendarMonthGrid(30 updates / 6x7 cells)") {
                for step in 1...30 {
                    stream.tick = step
                    host.runtime.pump.turn()
                    host.frame()
                }
            }
            XCTAssertGreaterThan(ms, 0)
        }
    }
}
