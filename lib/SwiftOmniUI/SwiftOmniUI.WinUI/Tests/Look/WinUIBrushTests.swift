// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import CSwiftOmniUIWinUI
import WinSDK
import XCTest

private let red: UInt32 = 0xFFFF_0000
private let blue: UInt32 = 0xFF00_00FF

/// Red out to 0.6 of the reach from the middle, blue past it: the edge between says how far the gradient reaches.
private let circle = Brush.radialGradient([
    GradientStop(Color("#FF0000"), 0), GradientStop(Color("#FF0000"), 0.6),
    GradientStop(Color("#0000FF"), 0.6), GradientStop(Color("#0000FF"), 1),
])

final class WinUIBrushTests: XCTestCase {
    func testColorBoxFillsItsNativeFrameAndKeepsItsIdentityAcrossColorAndCorners() throws {
        try onUIThread {
            let color = State(wrappedValue: Color("#FF0000"))
            let corner = State(wrappedValue: 20.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack {
                    ColorPicker().color(color.projectedValue)
                        .revised { $0.drive(ColorPickerContract.cornerRadius.token, on: corner.projectedValue, mode: .out, kind: .property) }
                        .frame(width: 80).frame(height: 80).id("swatch-frame")
                    Rectangle().fill(Color("#0000FF")).frame(width: 36, height: 32)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let swatch = try XCTUnwrap(host.views(WinUIColorBoxView.self).first)
            let framed = try XCTUnwrap(host.view(id: .manual("swatch-frame")))
            let rectangle = try XCTUnwrap(host.views(WinUIPathView.self).first)
            let nativeSwatch = swatch.handle
            let natural = WinUIColorBoxView()
            XCTAssertEqual(natural.measure(width: nil, height: nil), .zero,
                           "a bare native swatch demands no intrinsic room")
            let points = [(1.0, 1.0), (40.0, 40.0), (78.0, 78.0)]
            @MainActor func verify(_ expected: [UInt32]) {
                var actual = [0.0, 0.0, 0.0, 0.0]
                swiftomniui_winui_frame(nativeSwatch, &actual)
                XCTAssertEqual(actual[2], 80, accuracy: 0.01)
                XCTAssertEqual(actual[3], 80, accuracy: 0.01)
                var offset = [0.0, 0.0]
                XCTAssertTrue(swiftomniui_winui_layout_offset(nativeSwatch, framed.handle, &offset))
                XCTAssertEqual(offset, [0, 0])
                XCTAssertEqual(swatch.pixels(at: points), expected)
                XCTAssertTrue(host.views(WinUIColorBoxView.self).first === swatch)
                XCTAssertEqual(swatch.handle, nativeSwatch)
            }

            verify([0, red, 0])
            color.wrappedValue = Color("#0000FF")
            host.step(); host.frame()
            verify([0, blue, 0])
            corner.wrappedValue = 0
            host.step(); host.frame()
            verify([blue, blue, blue])
            XCTAssertEqual(rectangle.laidOutFrame.width, 36, accuracy: 0.01)
            XCTAssertEqual(rectangle.laidOutFrame.height, 32, accuracy: 0.01)
        }
    }

    @MainActor private static func ownedPixelWindow(_ host: WinUIRenderer) throws -> (WinUIWindow, () -> Void) {
        let window = try XCTUnwrap(host.window)
        let title = "SOUI radial brush (GetCurrentProcessId())-(window.number)"
        window.setTitle(title)
        let name = Array(title.utf16) + [0]
        let found = try XCTUnwrap(name.withUnsafeBufferPointer { FindWindowW(nil, $0.baseAddress) })
        var process: DWORD = 0
        _ = GetWindowThreadProcessId(found, &process)
        let hwnd = try XCTUnwrap(process == GetCurrentProcessId() ? found : nil, "only touch the owned test window")
        let flags = UINT(SWP_NOSIZE | SWP_NOACTIVATE)
        XCTAssertTrue(SetWindowPos(hwnd, HWND(bitPattern: -1), 32, 32, 0, 0, flags))
        return (window, { _ = SetWindowPos(hwnd, HWND(bitPattern: -2), 0, 0, 0, 0, flags | UINT(SWP_NOMOVE)) })
    }
    /// A radial gradient is a circle whatever it paints: on a box 200 by 100 it reaches 100 down as across, so 40
    /// above the middle is red - an ellipse would reach 50 down and paint it blue.
    func testARadialGradientIsACircleOnAWideBox() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 480, height: 520)) {
                VStack {
                    ZStack {}.background(circle).modified { $0.write(VisualElementContract.width, 200); $0.write(VisualElementContract.height, 100) }
                    Rectangle().fill(circle).modified { $0.write(VisualElementContract.width, 200); $0.write(VisualElementContract.height, 100) }
                    Text("").background(circle).modified { $0.write(VisualElementContract.width, 200); $0.write(VisualElementContract.height, 100) }
                    Button("").background(circle).modified { $0.write(VisualElementContract.width, 200); $0.write(VisualElementContract.height, 100) }
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let (window, restore) = try Self.ownedPixelWindow(host)
            defer { restore(); window.close() }
            let painted: [WinUIView] = [
                try XCTUnwrap(host.views(WinUIZStackView.self).first), try XCTUnwrap(host.views(WinUIPathView.self).first),
                try XCTUnwrap(host.views(WinUILabelView.self).first), try XCTUnwrap(host.views(WinUIButtonView.self).first),
            ]
            let points = [(100.0, 10.0), (30.0, 50.0)]
            host.settle { painted.allSatisfy { $0.presentedPixels(at: points, in: window) == [red, blue] } }
            for view in painted {
                XCTAssertEqual(view.laidOutFrame.width, 200, accuracy: 0.5)
                XCTAssertEqual(view.laidOutFrame.height, 100, accuracy: 0.5)
                XCTAssertEqual(view.presentedPixels(at: points, in: window), [red, blue], "(type(of: view))")
            }
        }
    }

    /// A box that changes its size is painted again for the new one: turned 100 by 200, 40 left of the middle is
    /// red.
    func testARadialGradientIsPaintedAgainAtANewSize() throws {
        try onUIThread {
            let tall = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 480, height: 520)) {
                VStack {
                    ZStack {}.background(circle).modified { $0.write(VisualElementContract.width, tall.wrappedValue ? 100 : 200); $0.write(VisualElementContract.height, tall.wrappedValue ? 200 : 100) }
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let box = try XCTUnwrap(host.views(WinUIZStackView.self).first)
            let wide = [(100.0, 10.0), (30.0, 50.0)]
            host.settle { box.pixels(at: wide) == [red, blue] }
            XCTAssertEqual(box.laidOutFrame.width, 200, accuracy: 0.5)
            XCTAssertEqual(box.laidOutFrame.height, 100, accuracy: 0.5)
            XCTAssertEqual(box.pixels(at: wide), [red, blue])

            tall.wrappedValue = true
            let high = [(10.0, 100.0), (50.0, 170.0)]
            host.settle {
                host.layOut()
                return box.laidOutFrame.height == 200 && box.pixels(at: high) == [red, blue]
            }
            XCTAssertTrue(host.views(WinUIZStackView.self).first === box)
            XCTAssertEqual(box.laidOutFrame.width, 100, accuracy: 0.5)
            XCTAssertEqual(box.laidOutFrame.height, 200, accuracy: 0.5)
            XCTAssertEqual(box.pixels(at: high), [red, blue])
        }
    }
}
