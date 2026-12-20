//
//  WinUITiledDisplayTests.swift
//  SwiftOmniUI
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUITiledDisplayTests: XCTestCase {
    func testReplacementListRetiresEmptyStripsWithoutScrolling() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 360, height: 760)) {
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
            let viewport = Rect(x: 0, y: 0, width: 360, height: 680)
            let points = [(120.0, 180.0), (120.0, 612.0)]
            let strips: [DisplayItem] = [80.0, 520.0, 1300.0].map { y in
                .roundedRect(rect: Rect(x: 0, y: y, width: 320, height: 190),
                             topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
                             fill: .solid(0xFFFF0000), stroke: .none, strokeWidth: 0, opacity: 1)
            }
            // A replay of the display list cannot detect stale Composition sprites.
            for (items, expected) in [([strips[0], strips[1]], [true, true]),
                                      ([strips[1]], [false, true]), ([strips[2]], [false, false])] {
                lazy.commitViewportDisplayList(DisplayList(items), viewport: viewport)
                host.settle {
                    lazy.presentedPixels(at: points, in: window).map { $0 == 0xFFFF0000 } == expected
                }
                let colors = lazy.presentedPixels(at: points, in: window)
                XCTAssertEqual(colors.map { $0 == 0xFFFF0000 }, expected, "presented strips: \(colors)")
            }
        }
    }
}
