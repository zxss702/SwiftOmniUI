//
//  WinUITintTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

/// A ticked box whose tint a click turns from red to blue.
private struct TintedPage: View {
    @State private var blue = false

    var body: some View {
        VStack {
            CheckBox(true).tint(blue ? Color("#0000FF") : Color("#FF0000"))
            Button("Blue").onClicked { blue = true }
        }
        .horizontalAlignment(.start)
        .verticalAlignment(.start)
    }
}

final class WinUITintTests: XCTestCase {
    private static let red: UInt32 = 0xFFFF_0000

    /// Each control fills with its tint what WinUI fills with the accent: a ticked box, a switch's track while it
    /// is on, and a slider's track up to its thumb.
    func testEachControlFillsWithItsTint() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    CheckBox(true).tint(Color("#FF0000"))
                    Switch(true).tint(Color("#FF0000"))
                    Slider(0.5).tint(Color("#FF0000")).frame(width: 200)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let box = try XCTUnwrap(host.views(WinUICheckBoxView.self).first)
            let toggle = try XCTUnwrap(host.views(WinUISwitchView.self).first)
            let slider = try XCTUnwrap(host.views(WinUISliderView.self).first)
            host.settle {
                box.pixels(at: [(4, 10)]) == [Self.red]
                    && toggle.pixels(at: [(8, 19)]) == [Self.red]
                    && slider.pixels(at: [(20, 16)]) == [Self.red]
            }

            XCTAssertEqual(box.pixels(at: [(4, 10)]), [Self.red], "the ticked box")
            XCTAssertEqual(toggle.pixels(at: [(8, 19)]), [Self.red], "the track while on")
            XCTAssertEqual(slider.placedFrame.width, 200, accuracy: 0.5)
            XCTAssertGreaterThan(slider.placedFrame.height, 0)
            XCTAssertEqual(slider.pixels(at: [(20, 16)]), [Self.red], "the track up to the thumb")
        }
    }

    func testALabelHiddenToggleKeepsItsAccessibilityNameAndCompactNativeTrack() throws {
        try onUIThread {
            let enabled = State(wrappedValue: true)
            let host = WinUIRenderer.running {
                VStack {
                    Toggle("Sound", isOn: enabled.projectedValue)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .tint(Color("#FF0000"))
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let toggle = try XCTUnwrap(host.views(WinUISwitchView.self).first)
            let frame = toggle.laidOutFrame
            XCTAssertGreaterThan(frame.width, 20, "the native track still has its own width")
            XCTAssertLessThan(frame.width, 100, "the track does not reserve room for generic state captions")
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertFalse(host.views(WinUILabelView.self).contains { $0.text == "Sound" })
            XCTAssertEqual(toggle.automationWords.name, "Sound")
            host.settle { toggle.pixels(at: [(8, 19)]) == [Self.red] }
            XCTAssertEqual(toggle.pixels(at: [(8, 19)]), [Self.red])
            XCTAssertTrue(toggle.isOn)
            toggle.toggle()
            host.settle { !enabled.wrappedValue }
            XCTAssertFalse(toggle.isOn)
            XCTAssertFalse(enabled.wrappedValue)
            XCTAssertEqual(toggle.automationWords.name, "Sound")
        }
    }

    /// A tint changed after the control is drawn is drawn: its template takes its resources again.
    func testATintChangedLaterIsDrawn() throws {
        try onUIThread {
            let host = WinUIRenderer.running { TintedPage() }
            let box = try XCTUnwrap(host.views(WinUICheckBoxView.self).first)
            host.settle { box.pixels(at: [(4, 10)]) == [Self.red] }

            try XCTUnwrap(host.views(WinUIButtonView.self).first).invoke()
            host.settle { box.pixels(at: [(4, 10)]) == [0xFF00_00FF] }

            XCTAssertEqual(box.pixels(at: [(4, 10)]), [0xFF00_00FF])
        }
    }
}
