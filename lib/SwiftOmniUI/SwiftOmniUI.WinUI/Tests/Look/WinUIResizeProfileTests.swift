//
//  WinUIResizeProfileTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import CSwiftOmniUIWinUI
import XCTest

@MainActor enum ResizeWork {
    static var totals: [String: (count: Int, ms: Double)] = [:]
    static var depth = 0
    static func add(_ key: String, _ ms: Double) {
        let old = totals[key] ?? (0, 0)
        totals[key] = (old.count + 1, old.ms + ms)
    }
    static func timed(_ key: String, _ body: () -> Void) {
        let start = WinUIFrameClock.monotonic()
        depth += 1
        body()
        depth -= 1
        let ms = WinUIFrameClock.monotonic() - start
        add(key, ms)
        if depth == 0 { add("root-" + key, ms) }
    }
    static func install() {
        var callbacks = WinUICallbacks.table
        callbacks.measure = { view, width, height, size in
            MainActor.assumeIsolated { ResizeWork.timed("measure") { WinUICallbacks.table.measure?(view, width, height, size) } }
        }
        callbacks.arrange = { view, width, height in
            MainActor.assumeIsolated { ResizeWork.timed("arrange") { WinUICallbacks.table.arrange?(view, width, height) } }
        }
        callbacks.layoutCommitted = {
            MainActor.assumeIsolated { ResizeWork.timed("layoutCommitted") { WinUICallbacks.table.layoutCommitted?() } }
        }
        callbacks.viewportChanged = { view, x, y, width, height, a, b in
            MainActor.assumeIsolated { ResizeWork.timed("viewportChanged") { WinUICallbacks.table.viewportChanged?(view, x, y, width, height, a, b) } }
        }
        callbacks.scrolling = { view, x, y, fx, fy in
            MainActor.assumeIsolated { ResizeWork.timed("scrolling") { WinUICallbacks.table.scrolling?(view, x, y, fx, fy) } }
        }
        callbacks.scrolled = { view, x, y in
            MainActor.assumeIsolated { ResizeWork.timed("scrolled") { WinUICallbacks.table.scrolled?(view, x, y) } }
        }
        callbacks.turn = {
            MainActor.assumeIsolated { ResizeWork.timed("turn") { WinUICallbacks.table.turn?() } }
        }
        XCTAssertEqual(swiftomniui_winui_embed(&callbacks), 0)
        totals = [:]
    }
    static func finish() -> String {
        var callbacks = WinUICallbacks.table
        _ = swiftomniui_winui_embed(&callbacks)
        return totals.sorted { $0.value.ms > $1.value.ms }
            .map { "\($0.key)=\(String(format: "%.1f", $0.value.ms))ms/\($0.value.count)" }.joined(separator: " ")
    }
}

/// Temporary resize benchmark: a Git-like list of plain buttons and a list of
/// wrapped paragraphs, each resized over many widths.
final class WinUIResizeProfileTests: XCTestCase {
    func testProfileResizeGitRows() throws { try profile(wrapped: false) }
    func testProfileResizeWrappedText() throws { try profile(wrapped: true) }

    private func profile(wrapped: Bool) throws {
        try onUIThread {
            let width = State(wrappedValue: 360.0)
            let host = WinUIRenderer.running(room: LayoutSize(width: 900, height: 800)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: wrapped ? 8 : 0) {
                        ForEach(0..<300, id: \.self) { index in
                            if wrapped {
                                Text("Paragraph \(index): 终端任务的求解本质上是高熵状态空间中的长程试错搜索, and the rest of this sentence keeps going long enough to wrap over several lines at sidebar widths.")
                                    .lineSpacing(4)
                            } else {
                                Button {} label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "\u{E8A5}").frame(width: 16, height: 16)
                                        Text("Sources/LogorythiaUI/SiderBar/GitControl/File\(index)View.swift")
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Text("M").frame(width: 16)
                                    }
                                    .padding(.horizontal, 8)
                                }
                                .buttonStyle(.plain)
                                .frame(height: 28)
                            }
                        }
                    }
                    .padding(wrapped ? 16 : 0)
                }
                .frame(width: width.wrappedValue)
            }
            for _ in 0..<24 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let liveBefore = WinUIView.liveCount
            ResizeWork.install()
            var total = 0.0, slowest = 0.0, turnMs = 0.0, layoutMs = 0.0
            let steps = 25
            for step in 0..<steps {
                width.wrappedValue = 360 - Double(step % 2 == 0 ? step * 5 : step * 5 + 2)
                let start = WinUIFrameClock.monotonic()
                host.runtime.pump.turn()
                let turned = WinUIFrameClock.monotonic()
                host.layOut()
                let elapsed = WinUIFrameClock.monotonic() - start
                turnMs += turned - start
                layoutMs += WinUIFrameClock.monotonic() - turned
                total += elapsed
                slowest = max(slowest, elapsed)
            }
            let breakdown = ResizeWork.finish()
            let summary = "RESIZE_PROFILE wrapped=\(wrapped) mounted=\(lazy.mounted.count) live=\(liveBefore) avgms=\(total / Double(steps)) slowestms=\(slowest) coreTurnMs=\(turnMs) updateLayoutMs=\(layoutMs) | \(breakdown)"
            print(summary)
            XCTAssertGreaterThan(lazy.mounted.count, 0, summary)
            XCTAssertGreaterThan(liveBefore, 0, summary)
        }
    }
}
