// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUIRadioButtonViewTests: XCTestCase {
    /// A direct placement holds the native control; it is not an outer frame wrapping it.
    func testDirectRadioUsesItsCellAndAreaWithoutStealingTheNeighboringRoom() throws {
        try onUIThread {
            let width = State(wrappedValue: 30.0)
            let selected = State(wrappedValue: false)
            let host = WinUIRenderer.running {
                VStack {
                    Grid {
                        RadioButton("Cell")
                            .gridColumn(1).gridRow(1)
                    }
                    .columns(.fixed(40), .fixed(60)).rows(.fixed(30), .fixed(50))
                    ZStack {
                        Rectangle().fill(Color("#0000FF"))
                        RadioButton("Ready")
                            .isOn(selected.projectedValue)
                            .accessibilityLabel("Ready to go")
                            .background(Color("#FF0000"))
                            .area(.absolute(10, 0, width.wrappedValue, 40))
                    }
                    .modified {
                        $0.write(VisualElementContract.width, 240)
                        $0.write(VisualElementContract.height, 40)
                    }
                    Button("Widen").onClicked { width.wrappedValue = 100 }
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let radios = host.views(WinUIRadioButtonView.self)
            let cell = try XCTUnwrap(radios.first { $0.text == "Cell" })
            let ready = try XCTUnwrap(radios.first { $0.text == "Ready" })
            let stack = try XCTUnwrap(host.views(WinUIZStackView.self).first)
            let widen = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            let red: UInt32 = 0xFFFF_0000
            let blue: UInt32 = 0xFF00_00FF
            let selectorPoints: [(Double, Double)] = [(6, 12), (10, 14), (10, 17), (10, 20), (14, 17)]
            @MainActor func verifyArea(_ expected: Double) {
                XCTAssertEqual(ready.placedFrame.width, expected, accuracy: 0.01)
                XCTAssertEqual(ready.laidOutFrame.width, expected, accuracy: 0.01)
                XCTAssertTrue(ready.reaches(10, 18), "the native selector accepts a hit in the slot")
                XCTAssertFalse(ready.reaches(expected + 5, 18), "the native control does not own its neighbor's point")
                XCTAssertEqual(stack.pixels(at: [(10 + expected - 2, 34), (10 + expected + 5, 34)]), [red, blue])
                XCTAssertEqual(ready.automationWords.name, "Ready to go")
            }

            XCTAssertEqual(cell.placedFrame.width, 60, accuracy: 0.01)
            XCTAssertEqual(cell.laidOutFrame.width, 60, accuracy: 0.01)
            verifyArea(30)
            widen.invoke()
            host.settle { ready.placedFrame.width == 100 }
            XCTAssertTrue(host.views(WinUIRadioButtonView.self).contains { $0 === ready })
            verifyArea(100)

            XCTAssertFalse(ready.isOn)
            let unchecked = ready.pixels(at: selectorPoints)
            ready.toggle()
            host.settle { selected.wrappedValue }
            XCTAssertTrue(ready.isOn)
            XCTAssertTrue(selected.wrappedValue)
            XCTAssertNotEqual(ready.pixels(at: selectorPoints), unchecked, "the native selection mark still paints")
            XCTAssertEqual(ready.automationWords.name, "Ready to go")
        }
    }

    func testUnconstrainedRadioStillMeasuresAndDrawsItsCaption() throws {
        try onUIThread {
            let caption = "Ready for the next operation"
            let host = WinUIRenderer.running {
                VStack {
                    RadioButton("A")
                    RadioButton(caption)
                    RadioButton("Framed").frame(width: 200, height: 40)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let radios = host.views(WinUIRadioButtonView.self)
            let short = try XCTUnwrap(radios.first { $0.text == "A" })
            let long = try XCTUnwrap(radios.first { $0.text == caption })
            XCTAssertGreaterThan(short.laidOutFrame.width, 20, "the short control has room for its selector")
            XCTAssertGreaterThan(long.laidOutFrame.width, short.laidOutFrame.width + 60,
                                 "the native caption still determines the ideal width")
            XCTAssertTrue(short.reaches(10, 18))
            XCTAssertTrue(long.reaches(10, 18))
            let captionPoints = stride(from: 48.0, to: min(140.0, long.laidOutFrame.width), by: 2.0)
                .flatMap { x in stride(from: 6.0, to: min(30.0, long.laidOutFrame.height), by: 2.0).map { (x, $0) } }
            XCTAssertFalse(captionPoints.isEmpty)
            XCTAssertTrue(long.pixels(at: captionPoints).contains { $0 >> 24 > 0 },
                          "WinUI drew part of the full caption outside the selector")
            XCTAssertEqual(long.automationWords.name, caption)
            let framed = try XCTUnwrap(radios.first { $0.text == "Framed" })
            XCTAssertLessThan(framed.laidOutFrame.width, 190,
                              "the fixed outer frame does not stretch the native radio to the sampled point")
        }
    }

    /// A radio button is drawn over the background it is given, and the one checked wears its Checked wash, which
    /// moves with the user's choice.
    func testTheCheckedWashFollowsTheUsersChoice() {
        onUIThread {
            let ready = State(wrappedValue: true)
            let busy = State(wrappedValue: false)
            let red: [UInt32] = [0xFFFF_0000]
            let host = WinUIRenderer.running {
                VStack {
                    RadioButton("Ready").isOn(ready.projectedValue)
                        .visualState(.checked) { $0.background(Color("#FF0000")) }
                        .modified {
                            $0.write(VisualElementContract.width, 200)
                            $0.write(VisualElementContract.height, 40)
                        }
                    RadioButton("Busy").isOn(busy.projectedValue)
                        .visualState(.checked) { $0.background(Color("#FF0000")) }
                        .modified {
                            $0.write(VisualElementContract.width, 200)
                            $0.write(VisualElementContract.height, 40)
                        }
                }
                .horizontalAlignment(.start)
            }
            let radios = host.views(WinUIRadioButtonView.self)
            XCTAssertEqual(radios.count, 2)
            XCTAssertTrue(radios.allSatisfy { abs($0.laidOutFrame.width - 200) < 0.01 })
            XCTAssertEqual(radios[0].pixels(at: [(190, 20)]), red, "the checked one")
            XCTAssertNotEqual(radios[1].pixels(at: [(190, 20)]), red)

            radios[1].toggle()
            host.settle { radios[1].pixels(at: [(190, 20)]) == red }
            XCTAssertEqual(radios[1].pixels(at: [(190, 20)]), red, "the one the user chose")
            XCTAssertNotEqual(radios[0].pixels(at: [(190, 20)]), red, "and not the one before")
        }
    }
}
