// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
import Foundation
import Observation
import SwiftOmniUIConformance
import XCTest
@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI

@Observable
private final class WinUIBenchStream: @unchecked Sendable {
    var content: String = "Streaming response start: "
    var tick: Int = 0
}

@Observable
private final class WinUIBenchWidthModel: @unchecked Sendable {
    var panelWidth: Double = 220
}

@Observable
private final class WinUIBenchPositionModel: @unchecked Sendable {
    var offsetX: Double = 0
    var offsetY: Double = 0
    var expanded: Bool = false
}

@Observable
private final class WinUIBenchStyleModel: @unchecked Sendable {
    var activeIndex: Int = 0
    var highlighted: Bool = false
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

    func testWindowResizeDenseLayoutThroughput() {
        onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 1000, height: 700)) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<40, id: \.self) { i in
                            WinUIBenchChatRow(index: i)
                        }
                    }
                    .padding(12)
                }
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Text("Footer Status").font(.system(size: 12))
                        Spacer()
                        Text("Ready").font(.system(size: 12))
                    }
                    .padding(8)
                }
            }
            host.settle { host.views(WinUILabelView.self).count >= 120 }
            guard let window = host.window else {
                XCTFail("window not found")
                return
            }
            let rootPanel = host.views(WinUILayoutView.self).first
            let sizingsBefore = WinUILayoutView.sizings
            var reqMs = 0.0, stepMs = 0.0, updMs = 0.0, frmMs = 0.0
            let clock = ContinuousClock()
            func toMs(_ d: Duration) -> Double {
                Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
            }
            let ms = Self.measureMs("WindowResize(20 steps / 40 rich rows)") {
                for step in 1...20 {
                    let w = 1000.0 - Double(step) * 12.0
                    reqMs += toMs(clock.measure { window.request(WindowFrame(width: w, height: 700.0 - Double(step) * 4.0)) })
                    stepMs += toMs(clock.measure { host.step() })
                    updMs += toMs(clock.measure { if let rootPanel { swiftomniui_winui_update_layout(rootPanel.handle) } })
                    frmMs += toMs(clock.measure { host.frame() })
                }
            }
            let sizingsDelta = WinUILayoutView.sizings - sizingsBefore
            print("[BENCH][WinUI]   -> WindowResize sizings=\(sizingsDelta) (\(sizingsDelta / 20)/step) | req=\((reqMs*10).rounded()/10)ms step=\((stepMs*10).rounded()/10)ms upd=\((updMs*10).rounded()/10)ms frame=\((frmMs*10).rounded()/10)ms")
            XCTAssertGreaterThan(ms, 0)
        }
    }

    func testSplitSidebarAndBottomBarResizeThroughput() {
        onUIThread {
            let barHeight = State(wrappedValue: 220.0)
            let columns = State(wrappedValue: NavigationSplitViewVisibility.all)
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 1200, height: 750)) {
                NavigationSplitView(columnVisibility: columns.projectedValue) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(0..<30, id: \.self) { i in
                                HStack {
                                    Text("ChangedFile_\(i).swift").font(.system(size: 12))
                                    Spacer()
                                    Text("M").font(.system(size: 11))
                                }
                                .padding(4)
                            }
                        }
                        .padding(8)
                    }
                    .safeAreaInset(edge: .bottom) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(0..<25, id: \.self) { i in
                                    HStack {
                                        Text("commit \(i)").font(.system(size: 12, weight: .bold))
                                        Text("Fix layout resize performance").font(.system(size: 11))
                                    }
                                    .padding(3)
                                }
                            }
                            .padding(6)
                        }
                        .frame(height: barHeight.wrappedValue)
                    }
                } detail: {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(0..<30, id: \.self) { i in
                                WinUIBenchChatRow(index: i)
                            }
                        }
                        .padding(12)
                    }
                }
            }
            host.settle { host.views(WinUILabelView.self).count >= 120 }
            guard let split = host.views(WinUISplitView.self).first else {
                XCTFail("split not found")
                return
            }
            var resizeBuckets: [String: (count: Int, ms: Double)] = [:]
            WinUIElement.workObserver = { kind, _, duration in
                var entry = resizeBuckets[kind] ?? (0, 0)
                entry.count += 1
                entry.ms += duration
                resizeBuckets[kind] = entry
            }
            let sidebarSizingsBefore = WinUILayoutView.sizings
            let clock = ContinuousClock()
            func toMs(_ d: Duration) -> Double {
                Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
            }
            var resizeMs = 0.0, updMs = 0.0, frmMs = 0.0
            let sidebarMs = Self.measureMs("SidebarResize(20 steps / 30+25+30 rows)") {
                for step in 1...20 {
                    resizeMs += toMs(clock.measure { swiftomniui_winui_split_resize(split.sidebar.handle, step % 2 == 0 ? 8 : -4) })
                    updMs += toMs(clock.measure { swiftomniui_winui_update_layout(split.handle) })
                    frmMs += toMs(clock.measure { host.frame() })
                }
            }
            WinUIElement.workObserver = nil
            let sidebarSizings = WinUILayoutView.sizings - sidebarSizingsBefore
            print("[BENCH][WinUI]   -> SidebarResize sizings=\(sidebarSizings) (\(sidebarSizings / 20)/step) | resize=\((resizeMs*10).rounded()/10)ms upd=\((updMs*10).rounded()/10)ms frame=\((frmMs*10).rounded()/10)ms")
            for (kind, stat) in resizeBuckets.sorted(by: { $0.value.ms > $1.value.ms }).prefix(6) {
                print("[BENCH][WinUI]   -> SidebarResize work[\(kind)]: count=\(stat.count) total=\((stat.ms*100).rounded()/100)ms")
            }

            let barSizingsBefore = WinUILayoutView.sizings
            var barTurnMs = 0.0, barUpdMs = 0.0, barFrmMs = 0.0
            let barMs = Self.measureMs("BottomBarHeightResize(20 steps / 30+25+30 rows)") {
                for step in 1...20 {
                    barHeight.wrappedValue = 220.0 + Double(step) * 8.0
                    barTurnMs += toMs(clock.measure { host.runtime.pump.turn() })
                    barUpdMs += toMs(clock.measure { swiftomniui_winui_update_layout(split.handle) })
                    barFrmMs += toMs(clock.measure { host.frame() })
                }
            }
            let barSizings = WinUILayoutView.sizings - barSizingsBefore
            print("[BENCH][WinUI]   -> BottomBarHeightResize sizings=\(barSizings) (\(barSizings / 20)/step) | turn=\((barTurnMs*10).rounded()/10)ms upd=\((barUpdMs*10).rounded()/10)ms frame=\((barFrmMs*10).rounded()/10)ms")
            XCTAssertGreaterThan(sidebarMs + barMs, 0)
        }
    }

    func testDiffViewScrollThroughput() {
        onUIThread {
            struct BenchDiffAnchorKey: PreferenceKey {
                nonisolated(unsafe) static var defaultValue: [Anchor<Rect>] = []
                static func reduce(value: inout [Anchor<Rect>], nextValue: () -> [Anchor<Rect>]) {
                    value.append(contentsOf: nextValue())
                }
            }
            struct BenchDiffRow: View {
                let index: Int
                let withSelectionPreferences: Bool
                var body: some View {
                    let isAdd = index % 5 == 0
                    let isRemove = index % 7 == 0
                    HStack(spacing: 8) {
                        Group {
                            Text(isAdd ? "" : "\(index + 1)")
                                .foregroundStyle(.tertiary)
                                .frame(width: 40, alignment: .trailing)
                            Text(isRemove ? "" : "\(index + 1)")
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                        .font(.system(size: 11, weight: .light, design: .monospaced))

                        let codeContent = HStack(alignment: .top, spacing: 0) {
                            Text("        ")
                            (Text("let ").foregroundStyle(Color("#7C3AED"))
                                + Text("rowValue_\(index) ")
                                + Text("= ").foregroundStyle(Color("#0284C7"))
                                + Text("\"diff line content for benchmark row \(index)\"").foregroundStyle(Color("#16A34A")))
                        }
                        .font(.system(size: 14, weight: .regular, design: .monospaced))
                        .lineSpacing(6.5)
                        .padding(EdgeInsets(top: 3.25, leading: 8, bottom: 3.25, trailing: 0))

                        if withSelectionPreferences {
                            codeContent
                                .backgroundPreferenceValue(Text.LayoutKey.self) { _ in
                                    Color.clear.anchorPreference(key: BenchDiffAnchorKey.self, value: .bounds) { [$0] }
                                }
                        } else {
                            codeContent
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 19.5, alignment: .leading)
                    .background(isAdd ? Color("#16A34A").opacity(0.1) : (isRemove ? Color("#DC2626").opacity(0.1) : Color.clear))
                }
            }

            @MainActor func runCase(label: String, withSelectionPreferences: Bool) -> Double {
                let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 1100, height: 750)) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(0..<600, id: \.self) { i in
                                BenchDiffRow(index: i, withSelectionPreferences: withSelectionPreferences)
                            }
                        }
                        .environment(\.estimatedItemHeight, 23.0)
                        .padding(.bottom, 128)
                        .frame(maxWidth: .infinity)
                    }
                }
                host.settle { host.views(WinUILabelView.self).count >= 40 }
                guard let scroll = host.views(WinUIScrollView.self).first else {
                    XCTFail("scroll view not found")
                    return 0
                }
                var buckets: [String: (count: Int, ms: Double)] = [:]
                WinUIElement.workObserver = { kind, _, duration in
                    var entry = buckets[kind] ?? (0, 0)
                    entry.count += 1
                    entry.ms += duration
                    buckets[kind] = entry
                }
                defer { WinUIElement.workObserver = nil }

                let clock = ContinuousClock()
                var moveMs = 0.0, pumpMs = 0.0, jobsMs = 0.0, turnMs = 0.0, frameMs = 0.0
                func toMs(_ d: Duration) -> Double {
                    Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
                }
                let ms = Self.measureMs(label) {
                    for offset in stride(from: 600.0, through: 12_000.0, by: 600.0) {
                        moveMs += toMs(clock.measure { scroll.scroller.move(to: Point(0, offset)) })
                        pumpMs += toMs(clock.measure { WinUITestHost.pump(0.01) })
                        jobsMs += toMs(clock.measure { _ = host.runtime.core.runJobs() })
                        turnMs += toMs(clock.measure { host.runtime.pump.turn() })
                        frameMs += toMs(clock.measure { host.frame() })
                    }
                }
                let allViews = host.views(WinUIView.self)
                let nativeViews = allViews.filter(\.hasNativeHandle).count
                print("[BENCH][WinUI]   -> \(label): move=\((moveMs*10).rounded()/10)ms pump=\((pumpMs*10).rounded()/10)ms jobs=\((jobsMs*10).rounded()/10)ms turn=\((turnMs*10).rounded()/10)ms frame=\((frameMs*10).rounded()/10)ms | views=\(allViews.count) native=\(nativeViews)")
                for (kind, stat) in buckets.sorted(by: { $0.value.ms > $1.value.ms }).prefix(8) {
                    print("[BENCH][WinUI]   -> work[\(kind)]: count=\(stat.count) total=\((stat.ms*100).rounded()/100)ms")
                }
                return ms
            }

            let msWith = runCase(label: "DiffViewScroll[withPref](20 jumps / 600 rows)", withSelectionPreferences: true)
            let msPlain = runCase(label: "DiffViewScroll[noPref](20 jumps / 600 rows)", withSelectionPreferences: false)
            XCTAssertGreaterThan(msWith + msPlain, 0)
        }
    }

    func testColdLoadDiverseViews() {
        onUIThread {
            struct DiverseCard: View {
                let index: Int
                var body: some View {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(index % 2 == 0 ? Color("#2563EB") : Color("#16A34A"))
                                .frame(width: 10, height: 10)
                            Text("Card Title #\(index)").font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text(index % 3 == 0 ? "Active" : "Idle")
                                .font(.system(size: 11))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color("#E0E7FF"))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color("#E4E4E7"))
                                .frame(height: 6)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color("#3B82F6"))
                                .frame(width: Double(40 + (index % 10) * 18), height: 6)
                        }
                        HStack(spacing: 6) {
                            Button(action: {}) {
                                Text("Inspect").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Text("Updated \(index)m ago").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .background(Color("#FAFAFA"))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            let ms = Self.measureMs("ColdLoadDiverseViews(80 rich cards)") {
                let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 1000, height: 700)) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(0..<80, id: \.self) { i in
                                DiverseCard(index: i)
                            }
                        }
                        .padding(12)
                    }
                }
                host.settle { host.views(WinUILabelView.self).count >= 240 }
                let all = host.views(WinUIView.self)
                let native = all.filter(\.hasNativeHandle).count
                print("[BENCH][WinUI]   -> ColdLoadDiverseViews: views=\(all.count) native=\(native)")
            }
            XCTAssertGreaterThan(ms, 0)
        }
    }

    func testWidthStateAndAnimatedUpdates() {
        onUIThread {
            struct WidthPage: View {
                @Environment(WinUIBenchWidthModel.self) var model
                var body: some View {
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Inspector").font(.system(size: 14, weight: .bold))
                            ForEach(0..<15, id: \.self) { i in
                                HStack {
                                    Text("Prop \(i)").font(.system(size: 12))
                                    Spacer()
                                    Text("\(Int(model.panelWidth))px").font(.system(size: 11))
                                }
                            }
                        }
                        .padding(10)
                        .frame(width: model.panelWidth, alignment: .topLeading)
                        .background(Color("#F4F4F5"))

                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(0..<30, id: \.self) { i in
                                    WinUIBenchChatRow(index: i)
                                }
                            }
                            .padding(12)
                        }
                    }
                }
            }

            let model = WinUIBenchWidthModel()
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, reducesMotion: false, room: LayoutSize(width: 1100, height: 700)) {
                WidthPage().environment(model)
            }
            host.settle { host.views(WinUILabelView.self).count >= 100 }
            let all = host.views(WinUIView.self)
            let native = all.filter(\.hasNativeHandle).count

            let tClock = ContinuousClock()
            func toMs(_ d: Duration) -> Double {
                Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
            }

            // 1. State-driven width changes (30 steps)
            var stateTurn = 0.0, stateFrame = 0.0
            let stateSizingsBefore = WinUILayoutView.sizings
            let stateMs = Self.measureMs("WidthStateUpdates(30 steps / 15+30 rows)") {
                for step in 1...30 {
                    model.panelWidth = 220.0 + Double(step) * 6.0
                    stateTurn += toMs(tClock.measure { host.runtime.pump.turn() })
                    stateFrame += toMs(tClock.measure { host.frame() })
                }
            }
            let stateSizings = WinUILayoutView.sizings - stateSizingsBefore
            print("[BENCH][WinUI]   -> WidthState: turn=\((stateTurn*10).rounded()/10)ms frame=\((stateFrame*10).rounded()/10)ms sizings=\(stateSizings) (\(stateSizings/30)/step) | views=\(all.count) native=\(native)")

            // 2. Live animated width transition (60 frames, reducesMotion: false)
            let animSizingsBefore = WinUILayoutView.sizings
            var animTurn = 0.0, animFrame = 0.0
            let animMs = Self.measureMs("WidthAnimation(60 frames / 15+30 rows)") {
                withAnimation(.easeInOut(duration: 1.0)) {
                    model.panelWidth = 220.0
                }
                animTurn += toMs(tClock.measure { host.runtime.pump.turn() })
                for _ in 0..<60 {
                    clock.now += 16.67
                    animFrame += toMs(tClock.measure { host.frame() })
                }
            }
            let animSizings = WinUILayoutView.sizings - animSizingsBefore
            print("[BENCH][WinUI]   -> WidthAnim: turn=\((animTurn*10).rounded()/10)ms frames=\((animFrame*10).rounded()/10)ms sizings=\(animSizings) (\(animSizings/60)/frame)")
            XCTAssertGreaterThan(stateMs + animMs, 0)
        }
    }

    func testPositionStateAndAnimatedUpdates() {
        onUIThread {
            struct PositionPage: View {
                @Environment(WinUIBenchPositionModel.self) var model
                var body: some View {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Moving Badge")
                                .padding(8)
                                .background(Color("#2563EB"))
                                .foregroundStyle(Color("#FFFFFF"))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .offset(x: model.offsetX, y: model.offsetY)
                            Spacer()
                        }
                        if model.expanded {
                            Text("Inserted Banner Row")
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color("#FEF3C7"))
                        }
                        ForEach(0..<25, id: \.self) { i in
                            HStack {
                                Text("Row \(i)").font(.system(size: 13, weight: .medium))
                                Spacer()
                                Text("Detail \(i)").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            .padding(6)
                            .background(Color("#F4F4F5"))
                        }
                    }
                    .padding(12)
                }
            }

            let model = WinUIBenchPositionModel()
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, reducesMotion: false, room: LayoutSize(width: 800, height: 700)) {
                PositionPage().environment(model)
            }
            host.settle { host.views(WinUILabelView.self).count >= 50 }
            let tClock = ContinuousClock()
            func toMs(_ d: Duration) -> Double {
                Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
            }

            // 1. State-driven offset updates (30 steps)
            var offTurn = 0.0, offFrame = 0.0
            let offSizingsBefore = WinUILayoutView.sizings
            let offStateMs = Self.measureMs("PositionOffsetState(30 steps / 25 rows)") {
                for step in 1...30 {
                    model.offsetX = Double(step) * 8.0
                    model.offsetY = Double(step % 5) * 3.0
                    offTurn += toMs(tClock.measure { host.runtime.pump.turn() })
                    offFrame += toMs(tClock.measure { host.frame() })
                }
            }
            let offSizings = WinUILayoutView.sizings - offSizingsBefore
            print("[BENCH][WinUI]   -> OffsetState: turn=\((offTurn*10).rounded()/10)ms frame=\((offFrame*10).rounded()/10)ms sizings=\(offSizings)")

            // 2. Animated offset (60 frames)
            var animOffFrame = 0.0
            let animOffSizingsBefore = WinUILayoutView.sizings
            let animOffMs = Self.measureMs("PositionOffsetAnim(60 frames / 25 rows)") {
                withAnimation(.easeInOut(duration: 1.0)) {
                    model.offsetX = 0
                    model.offsetY = 0
                }
                host.runtime.pump.turn()
                for _ in 0..<60 {
                    clock.now += 16.67
                    animOffFrame += toMs(tClock.measure { host.frame() })
                }
            }
            let animOffSizings = WinUILayoutView.sizings - animOffSizingsBefore
            print("[BENCH][WinUI]   -> OffsetAnim: frames=\((animOffFrame*10).rounded()/10)ms sizings=\(animOffSizings)")

            // 3. Layout position travel via insertion (60 frames)
            var travelFrame = 0.0
            let travelSizingsBefore = WinUILayoutView.sizings
            let travelMs = Self.measureMs("PositionLayoutTravel(60 frames / 25 rows)") {
                withAnimation(.easeInOut(duration: 1.0)) {
                    model.expanded = true
                }
                host.runtime.pump.turn()
                for _ in 0..<60 {
                    clock.now += 16.67
                    travelFrame += toMs(tClock.measure { host.frame() })
                }
            }
            let travelSizings = WinUILayoutView.sizings - travelSizingsBefore
            print("[BENCH][WinUI]   -> LayoutTravel: frames=\((travelFrame*10).rounded()/10)ms sizings=\(travelSizings) (\(travelSizings/60)/frame)")
            XCTAssertGreaterThan(offStateMs + animOffMs + travelMs, 0)
        }
    }

    func testStyleStateAndAnimatedUpdates() {
        onUIThread {
            struct StyleGridPage: View {
                @Environment(WinUIBenchStyleModel.self) var model
                var body: some View {
                    VStack(spacing: 6) {
                        ForEach(0..<8, id: \.self) { row in
                            HStack(spacing: 6) {
                                ForEach(0..<4, id: \.self) { col in
                                    let idx = row * 4 + col
                                    let isSelected = idx == model.activeIndex
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Item \(idx)")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(isSelected ? Color("#FFFFFF") : Color("#18181B"))
                                        Text(model.highlighted ? "Selected" : "Normal")
                                            .font(.system(size: 10))
                                            .foregroundStyle(isSelected ? Color("#E0E7FF") : Color("#71717A"))
                                    }
                                    .padding(isSelected ? 10 : 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(isSelected ? Color("#2563EB") : Color("#F4F4F5"))
                                    .clipShape(RoundedRectangle(cornerRadius: isSelected ? 10 : 6))
                                    .opacity(model.highlighted && !isSelected ? 0.65 : 1.0)
                                    .scaleEffect(isSelected ? 1.03 : 1.0)
                                }
                            }
                        }
                    }
                    .padding(12)
                }
            }

            let model = WinUIBenchStyleModel()
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, reducesMotion: false, room: LayoutSize(width: 900, height: 700)) {
                StyleGridPage().environment(model)
            }
            host.settle { host.views(WinUILabelView.self).count >= 64 }
            let tClock = ContinuousClock()
            func toMs(_ d: Duration) -> Double {
                Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
            }

            var styleTurn = 0.0, styleFrame = 0.0
            let styleMs = Self.measureMs("StyleStateUpdates(30 steps / 32 cards)") {
                for step in 1...30 {
                    model.activeIndex = step % 32
                    model.highlighted = (step % 2 == 0)
                    styleTurn += toMs(tClock.measure { host.runtime.pump.turn() })
                    styleFrame += toMs(tClock.measure { host.frame() })
                }
            }
            print("[BENCH][WinUI]   -> StyleState: turn=\((styleTurn*10).rounded()/10)ms frame=\((styleFrame*10).rounded()/10)ms")

            var animStyleFrame = 0.0
            let animStyleMs = Self.measureMs("StyleAnimation(60 frames / 32 cards)") {
                withAnimation(.easeInOut(duration: 1.0)) {
                    model.activeIndex = 15
                    model.highlighted = true
                }
                host.runtime.pump.turn()
                for _ in 0..<60 {
                    clock.now += 16.67
                    animStyleFrame += toMs(tClock.measure { host.frame() })
                }
            }
            print("[BENCH][WinUI]   -> StyleAnim: frames=\((animStyleFrame*10).rounded()/10)ms")
            XCTAssertGreaterThan(styleMs + animStyleMs, 0)
        }
    }
}
