//
//  WinUITiledDisplayTests.swift
//  SwiftOmniUI
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUITiledDisplayTests: XCTestCase {
    func testNativeRowAtViewportEdgeDoesNotFreezeFlattenedPaint() throws {
        try onUIThread {
            let text = State(wrappedValue: "")
            let blue = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 360, height: 300)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        TextField("Native", text: text.projectedValue).frame(height: 80)
                        Rectangle().fill(blue.wrappedValue ? Color("#0000FF") : Color("#FF0000")).frame(height: 188)
                    }
                    .padding(.vertical, 16)
                }
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let window = try XCTUnwrap(lazy.sourceElement?.winUI.owningWindow)
            let rows = lazy.cells.orderedIdentities.compactMap { lazy.mounted[$0]?.view.isLayoutOnly }
            XCTAssertEqual(rows, [false, true])
            for value in [false, true] {
                blue.wrappedValue = value
                let expected: UInt32 = value ? 0x0000C0 : 0xC00000
                var color: UInt32 = 0
                host.settle {
                    color = (lazy.presentedPixels(at: [(120, 180)], in: window).first ?? 0) & 0xC0C0C0
                    return color == expected
                }
                XCTAssertEqual(color, expected)
            }
        }
    }

    func testReplacementListRetiresEmptyStripsWithoutScrolling() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 360, height: 400)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<40, id: \.self) { row in
                            Text("Row \(row)").frame(height: 40)
                        }
                    }
                }
            }
            for _ in 0..<12 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let window = try XCTUnwrap(lazy.sourceElement?.winUI.owningWindow)
            let viewport = Rect(x: 0, y: 0, width: 360, height: 360)
            let points = [(120.0, 180.0), (120.0, 310.0)]
            let strips: [DisplayItem] = [80.0, 280.0, 1300.0].map { y in
                .roundedRect(rect: Rect(x: 0, y: y, width: 320, height: 190),
                             topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
                             fill: .solid(0xFFFF0000), stroke: .none, strokeWidth: 0, opacity: 1)
            }
            // A replay of the display list cannot detect stale Composition sprites.
            for (items, expected) in [([strips[0], strips[1]], [true, true]),
                                      ([strips[1]], [false, true]), ([strips[2]], [false, false]),
                                      ([strips[0]], [true, false]), ([], [false, false])] {
                lazy.commitViewportDisplayList(DisplayList(items), viewport: viewport)
                var red: [Bool] = []
                host.settle {
                    red = lazy.presentedPixels(at: points, in: window).map {
                        ($0 >> 16) & 255 > 220 && ($0 >> 8) & 255 < 40 && $0 & 255 < 40
                    }
                    return red == expected
                }
                XCTAssertEqual(red, expected)
            }

            // A narrower update changes the strip behind the right edge. When
            // widening again, the small overlay alone is not the dirty region.
            let blue = DisplayItem.roundedRect(rect: Rect(x: 0, y: 80, width: 320, height: 190),
                                               topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
                                               fill: .solid(0xFF0000FF), stroke: .none, strokeWidth: 0, opacity: 1)
            let marker = DisplayItem.roundedRect(rect: Rect(x: 20, y: 100, width: 40, height: 40),
                                                 topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
                                                 fill: .solid(0xFFFF0000), stroke: .none, strokeWidth: 0, opacity: 1)
            let narrow = Rect(x: 0, y: 0, width: 260, height: 360)
            lazy.commitViewportDisplayList(DisplayList([strips[0]]), viewport: viewport)
            lazy.commitViewportDisplayList(DisplayList([blue]), viewport: narrow)
            lazy.commitViewportDisplayList(DisplayList([blue, marker]), viewport: viewport)
            let samples = [(40.0, 120.0), (300.0, 180.0)]
            var colors: [UInt32] = []
            host.settle {
                colors = lazy.presentedPixels(at: samples, in: window)
                return colors.count == 2 && (colors[0] >> 16) & 255 > 220 && colors[1] & 255 > 220
                    && colors[0] & 0xFFFF < 40 && (colors[1] >> 8) & 0xFFFF < 40
            }
            XCTAssertEqual(colors.map { $0 & 0x00C0C0C0 }, [0xC00000, 0x0000C0])
        }
    }
}
