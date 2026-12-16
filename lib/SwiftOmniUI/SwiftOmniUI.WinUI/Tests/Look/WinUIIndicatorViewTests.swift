//
//  WinUIIndicatorViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/7.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

/// A spinner a click stops.
private struct SpinnerPage: View {
    @State private var running = true

    var body: some View {
        VStack {
            ActivityIndicator(running)
            Button("Stop").onClicked { running = false }
        }
    }
}

final class WinUIIndicatorViewTests: XCTestCase {
    /// Bare and labelled progress views share the native spinner's compact size.
    func testSpinnersMeasureAndDrawAt24Points() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    ProgressView()
                    ProgressView("Loading")
                    ActivityIndicator(true)
                    ProgressView().frame(width: 64, height: 64)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let spinners = host.views(WinUIActivityIndicatorView.self)
            XCTAssertEqual(spinners.count, 4)
            for spinner in spinners {
                let measured = spinner.measure(width: nil, height: nil)
                XCTAssertEqual(measured.width, 24, accuracy: 0.01)
                XCTAssertEqual(measured.height, 24, accuracy: 0.01)
                var ring = [Double](repeating: 0, count: 4)
                swiftomniui_winui_frame(spinner.handle, &ring)
                XCTAssertEqual(ring[2], 24, accuracy: 0.01)
                XCTAssertEqual(ring[3], 24, accuracy: 0.01)
                XCTAssertTrue(spinner.isRunning)
            }
            let label = try XCTUnwrap(host.views(WinUILabelView.self).first)
            let labelledSpinner = try XCTUnwrap(spinners.dropFirst().first)
            XCTAssertEqual(label.text, "Loading")
            XCTAssertEqual(labelledSpinner.origin.y - label.origin.y - label.laidOutFrame.height, 6, accuracy: 0.01)
        }
    }

    func testTheSpinnerFrameAllocatesItsRoomWithoutScalingTheRing() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    ActivityIndicator(true).modified {
                        $0.write(VisualElementContract.width, 64)
                        $0.write(VisualElementContract.height, 40)
                    }
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let spinner = try XCTUnwrap(host.views(WinUIActivityIndicatorView.self).first)
            let outer = spinner.laidOutFrame
            XCTAssertEqual(outer.width, 64, accuracy: 0.01)
            XCTAssertEqual(outer.height, 40, accuracy: 0.01)
            var actual = [Double](repeating: 0, count: 4)
            swiftomniui_winui_frame(spinner.handle, &actual)
            XCTAssertEqual(actual[0], 20, accuracy: 0.01)
            XCTAssertEqual(actual[1], 8, accuracy: 0.01)
            XCTAssertEqual(actual[2], 24, accuracy: 0.01)
            XCTAssertEqual(actual[3], 24, accuracy: 0.01)
        }
    }

    /// The native ring keeps its tint and responds to a state change after sizing.
    func testACompactSpinnerKeepsItsTintAndStops() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) { SpinnerPage() }
            let spinner = try XCTUnwrap(host.views(WinUIActivityIndicatorView.self).first)
            XCTAssertTrue(spinner.isRunning)
            spinner.setTint(.color(red: 255, green: 0, blue: 0, alpha: 255))
            var bytes = [CChar](repeating: 0, count: 32)
            let length = swiftomniui_winui_read(spinner.handle, "tint", &bytes, Int32(bytes.count))
            XCTAssertGreaterThan(length, 0)
            let tint = String(decoding: bytes.prefix(Int(max(0, length))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            XCTAssertEqual(tint, "#FFFF0000")

            try XCTUnwrap(host.views(WinUIButtonView.self).first).invoke()
            host.settle { !spinner.isRunning }
            XCTAssertFalse(spinner.isRunning)
            XCTAssertTrue(host.views(WinUIActivityIndicatorView.self).first === spinner)
        }
    }

    func testLinearActivityUsesNativeIndeterminateBarWithoutReplacingTheSpinner() throws {
        try onUIThread {
            let linear = State(wrappedValue: false)
            let running = State(wrappedValue: true)
            let host = WinUIRenderer.running {
                ActivityIndicator(running.wrappedValue)
                    .modified { node in
                        node.write(ActivityIndicatorContract.progressStyle, linear.wrappedValue ? "linear" : "automatic")
                    }
                    .controlSize(.small)
                    .tint(Color("#FF0000"))
                    .accessibilityLabel("Loading files")
                    .accessibilityIdentifier("loading-files")
                    .frame(width: 120, height: 32)
            }
            let indicator = try XCTUnwrap(host.views(WinUIActivityIndicatorView.self).first)
            let handle = indicator.handle
            let allocation = indicator.layoutHandle
            let activeName = indicator.automationWords.name
            // The native peer prefixes the authored label with a localized busy status.
            XCTAssertTrue(activeName.contains("Loading files"))
            XCTAssertEqual(indicator.automationWords.identifier, "loading-files")
            XCTAssertEqual(indicator.nativeProgressStyle, "spinner")
            XCTAssertTrue(indicator.isRunning)
            XCTAssertEqual(indicator.measure(width: nil, height: nil).height, 16, accuracy: 0.001)

            linear.wrappedValue = true
            host.step(); host.frame()
            var active = false
            let bar = try XCTUnwrap(swiftomniui_winui_progress_ring_bar(handle, &active))
            defer { swiftomniui_winui_release(bar) }
            XCTAssertTrue(active, "the actual native bar is visible and indeterminate")
            var bounds = [Double](repeating: 0, count: 4)
            swiftomniui_winui_frame(bar, &bounds)
            XCTAssertGreaterThan(bounds[3], 0)
            XCTAssertGreaterThan(bounds[2], bounds[3])
            var tint = [CChar](repeating: 0, count: 32)
            let count = swiftomniui_winui_read(bar, "tint", &tint, Int32(tint.count))
            XCTAssertEqual(String(decoding: tint.prefix(max(0, Int(count))).map { UInt8(bitPattern: $0) }, as: UTF8.self),
                           "#FFFF0000")
            XCTAssertEqual(indicator.automationWords.name, activeName)
            XCTAssertEqual(indicator.automationWords.identifier, "loading-files")

            for shouldRun in [false, true] {
                running.wrappedValue = shouldRun
                host.step(); host.frame()
                let stillMounted = try XCTUnwrap(swiftomniui_winui_progress_ring_bar(handle, &active))
                defer { swiftomniui_winui_release(stillMounted) }
                XCTAssertEqual(stillMounted, bar)
                XCTAssertEqual(active, shouldRun)
            }

            linear.wrappedValue = false
            host.step(); host.frame()
            XCTAssertEqual(indicator.nativeProgressStyle, "spinner")
            XCTAssertTrue(indicator.isRunning)
            XCTAssertEqual(indicator.measure(width: nil, height: nil).height, 16, accuracy: 0.001)
            XCTAssertEqual(indicator.automationWords.name, activeName)
            XCTAssertEqual(indicator.automationWords.identifier, "loading-files")
            XCTAssertEqual(indicator.handle, handle)
            XCTAssertEqual(indicator.layoutHandle, allocation)
            XCTAssertTrue(host.views(WinUIActivityIndicatorView.self).first === indicator)
        }
    }

    func testLabeledSettingsRowWithHiddenToggleAndLinearProgress() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Fast")
                        Toggle(isOn: Binding(get: { true }, set: { _ in })) { Text("Duplicate fast label") }
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Usage")
                            Spacer()
                            Text("Reset time")
                        }
                        ProgressView(value: 70, total: 100)
                            .progressViewStyle(.linear)
                            .tint(Color("#FF0000"))
                    }
                    .frame(width: 200)
                }
            }
            XCTAssertFalse(host.views(WinUILabelView.self).contains { $0.text == "Duplicate fast label" })
            XCTAssertEqual(host.views(WinUISwitchView.self).count, 1)
            let bar = try XCTUnwrap(host.views(WinUIProgressBarView.self).first)
            XCTAssertEqual(bar.progress, 0.7, accuracy: 0.001)
            XCTAssertEqual(bar.laidOutFrame.width, 200, accuracy: 0.01)
            XCTAssertGreaterThan(bar.laidOutFrame.height, 0)
            guard bar.laidOutFrame.width >= 180, bar.laidOutFrame.height > 0 else { return }
            let y = bar.laidOutFrame.height / 2
            // Observe the brush separately from the rendered bitmap so a
            // missing inherited tint is distinguishable from native rendering.
            var nativeTint = [CChar](repeating: 0, count: 32)
            let tintLength = swiftomniui_winui_read(bar.handle, "tint", &nativeTint, Int32(nativeTint.count))
            let appliedTint = String(decoding: nativeTint.prefix(Int(max(0, tintLength))).map { UInt8(bitPattern: $0) },
                                     as: UTF8.self)
            XCTAssertEqual(appliedTint, "#FFFF0000", "the composite's tint reaches the actual native bar")
            host.settle { bar.pixels(at: [(20, y)]) == [0xFFFF_0000] }
            let track = bar.pixels(at: [(20, y), (180, y)])
            XCTAssertGreaterThan(bar.placedFrame.height, 0, "a native track must have room in its layout slot")
            XCTAssertEqual(track.map { $0 == 0xFFFF_0000 }, [true, false],
                           "filled and unfilled native pixels: \(track.map { String($0, radix: 16) })")
        }
    }

    func testInsertedLinearProgressRowsPaintTheirOwnFractions() throws {
        try onUIThread {
            let loaded = State(wrappedValue: false)
            let host = WinUIRenderer.running {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        Text("Account")
                        if loaded.wrappedValue {
                            HStack(alignment: .top, spacing: 12) {
                                Text("Limits").frame(width: 80, height: 40, alignment: .trailing)
                                VStack(alignment: .leading, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack { Text("Five hours"); Spacer(); Text("Reset time") }
                                        ProgressView(value: 100, total: 100).progressViewStyle(.linear)
                                            .tint(Color("#00FF00"))
                                    }
                                    Divider()
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack { Text("Weekly"); Spacer(); Text("Reset time") }
                                        ProgressView(value: 37, total: 100).progressViewStyle(.linear)
                                            .tint(Color("#00FF00"))
                                    }
                                }
                                .padding(.horizontal, 16).padding(.vertical, 12)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .background(.background).clipShape(RoundedRectangle(cornerRadius: 20))
                            }
                        }
                    }
                }
            }
            XCTAssertTrue(host.views(WinUIProgressBarView.self).isEmpty)
            withAnimation(.snappy) { loaded.wrappedValue = true }
            host.step(); host.frame()
            host.settle { host.views(WinUIProgressBarView.self).filter { $0.laidOutFrame.width > 30 }.count == 2 }
            let bars = host.views(WinUIProgressBarView.self)
            let window = try XCTUnwrap(host.window)
            let restore = try WinUITestHost.raiseForPresentedPixels(window)
            defer { restore() }
            XCTAssertEqual(bars.map(\.progress), [1, 0.37])
            for (index, bar) in bars.enumerated() {
                let frame = bar.laidOutFrame
                XCTAssertGreaterThan(frame.width, 30)
                XCTAssertGreaterThan(frame.height, 0)
                let y = frame.height / 2
                let samples = [(0.15 * frame.width, y), (0.70 * frame.width, y)]
                let expected = [true, index == 0]
                host.settle { bar.pixels(at: samples).map { $0 == 0xFF00_FF00 } == expected }
                host.settle { bar.presentedPixels(at: samples, in: window).map { $0 == 0xFF00_FF00 } == expected }
                let presented = bar.presentedPixels(at: samples, in: window)
                XCTAssertEqual(presented.map { $0 == 0xFF00_FF00 }, expected,
                               "presented row \(index): \(presented.map { String($0, radix: 16) })")
                let pixels = bar.pixels(at: samples)
                XCTAssertEqual(pixels.map { $0 == 0xFF00_FF00 }, expected,
                               "row \(index), frame \(frame), pixels \(pixels.map { String($0, radix: 16) })")
            }
        }
    }

    func testProgressTintIsIndependentOfModifierOrderAndKeepsAnExplicitControlTint() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    ProgressView(value: 0.5, total: 1).progressViewStyle(.linear).tint(Color("#FF0000"))
                    ProgressView(value: 0.5, total: 1).tint(Color("#0000FF")).progressViewStyle(.linear)
                    VStack {
                        ProgressBar(0.5).accessibilityIdentifier("explicit").tint(Color("#00FF00"))
                    }.padding(2).tint(Color("#FF0000"))
                }
            }
            let bars = host.views(WinUIProgressBarView.self)
            XCTAssertEqual(bars.count, 3)
            let tints: [String] = bars.map { bar in
                var bytes = [CChar](repeating: 0, count: 32)
                let count = swiftomniui_winui_read(bar.handle, "tint", &bytes, Int32(bytes.count))
                return String(decoding: bytes.prefix(Int(max(0, count))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
            XCTAssertEqual(tints, ["#FFFF0000", "#FF0000FF", "#FF00FF00"])
        }
    }

    func testDeterminateCircularProgressUsesNativeRingAndKeepsItsRangeControl() throws {
        try onUIThread {
            let circular = State(wrappedValue: false)
            let value = State(wrappedValue: 0.25)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ProgressBar(value.wrappedValue)
                    .modified { node in
                        node.write(ProgressBarContract.progressStyle, circular.wrappedValue ? "circular" : "linear")
                    }
                    .tint(Color("#FF0000"))
                    .accessibilityLabel("Download")
                    .accessibilityIdentifier("download-progress")
                    .frame(width: 100, height: 80)
            }
            let bar = try XCTUnwrap(host.views(WinUIProgressBarView.self).first)
            let originalHandle = bar.handle
            XCTAssertEqual(bar.nativeProgressStyle, "bar")
            circular.wrappedValue = true
            host.step(); host.frame()
            let ring = try XCTUnwrap(swiftomniui_winui_progress_bar_ring(bar.handle))
            defer { swiftomniui_winui_release(ring) }
            XCTAssertEqual(swiftomniui_winui_progress_ring_value(ring), 0.25, accuracy: 0.001)
            var bounds = [Double](repeating: 0, count: 4)
            swiftomniui_winui_frame(ring, &bounds)
            XCTAssertGreaterThan(bounds[2], 0)
            XCTAssertEqual(bounds[2], bounds[3], accuracy: 1)
            var tint = [CChar](repeating: 0, count: 32)
            let n = swiftomniui_winui_read(ring, "tint", &tint, Int32(tint.count))
            XCTAssertEqual(String(decoding: tint.prefix(max(0, Int(n))).map { UInt8(bitPattern: $0) }, as: UTF8.self),
                           "#FFFF0000")
            XCTAssertEqual(bar.automationWords.name, "Download")
            XCTAssertEqual(bar.automationWords.identifier, "download-progress")

            value.wrappedValue = 0.75
            host.step(); host.frame()
            XCTAssertEqual(swiftomniui_winui_progress_ring_value(ring), 0.75, accuracy: 0.001)
            XCTAssertEqual(bar.progress, 0.75, accuracy: 0.001)
            circular.wrappedValue = false
            host.step(); host.frame()
            XCTAssertEqual(bar.nativeProgressStyle, "bar")
            XCTAssertEqual(bar.progress, 0.75, accuracy: 0.001)
            XCTAssertEqual(bar.automationWords.name, "Download")
            XCTAssertEqual(bar.automationWords.identifier, "download-progress")
            XCTAssertEqual(bar.handle, originalHandle)
            XCTAssertTrue(host.views(WinUIProgressBarView.self).first === bar)
        }
    }

    /// A bar fills in its tint as far as its work went, and no further; a fraction past the end is the end.
    func testABarFillsInItsTintAsFarAsItsWorkWent() {
        onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    ProgressBar(0.5).tint(Color("#FF0000")).frame(width: 200).frame(height: 8)
                    ProgressBar(1.5).frame(width: 200).frame(height: 8)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let bars = host.views(WinUIProgressBarView.self)
            // The authored frame is taller than the native track's intrinsic
            // height. Sample inside the track, not at the wrapper's midpoint.
            let y = bars[0].laidOutFrame.height / 2
            XCTAssertGreaterThan(y, 0)
            XCTAssertEqual(bars[0].progress, 0.5, accuracy: 0.001)
            XCTAssertEqual(bars[1].progress, 1, accuracy: 0.001)
            host.settle { bars[0].pixels(at: [(20, y)]) == [0xFFFF_0000] }

            XCTAssertEqual(bars[0].pixels(at: [(20, y), (180, y)]).map { $0 == 0xFFFF_0000 }, [true, false])
        }
    }
}
