//
//  WinUIZStackViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

/// Three layers, one inside another: red 10 wide, blue 20, green 30. A button raises blue by a described `zIndex`,
/// another green by a bound one.
struct LayeredBoxes: View {
    @State private var blueInFront = false
    @State private var green = 0.0

    var body: some View {
        VStack {
            nativeBox(width: 40, height: 40) {
                Color("#FF0000").frame(width: 10).zIndex(blueInFront ? 0 : 1)
                Color("#0000FF").frame(width: 20).zIndex(blueInFront ? 1 : 0)
                Color("#008000").frame(width: 30).zIndex(green)
            }
            .horizontalAlignment(.start)

            Button("Blue").onClicked { blueInFront = true }
            Button("Green").onClicked { green = 5 }
        }
    }
}

/// Fix the layout itself, rather than wrapping a naturally-sized ZStack
/// with a separate frame whose painted extent the test is not inspecting.
@MainActor private func nativeBox<Contents: View>(width: Double, height: Double, @ViewBuilder _ contents: @escaping () -> Contents) -> ZStack {
    var stack = ZStack { contents() }
    stack.node.write(VisualElementContract.width, width)
    stack.node.write(VisualElementContract.height, height)
    return stack
}

private let red: UInt32 = 0xFFFF_0000
private let green: UInt32 = 0xFF00_8000
private let blue: UInt32 = 0xFF00_00FF

final class WinUIZStackViewTests: XCTestCase {
    /// The drawing order is by `zIndex`, ties as written - restacked by a described `zIndex`, and by a bound one in
    /// the frame: the middle of the three shows the one in front.
    func testAZStackDrawsItsChildrenInTheirOrder() throws {
        try onUIThread {
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) { LayeredBoxes() }
            let layout = try XCTUnwrap(host.views(WinUIZStackView.self).first)
            let middle = [(20.0, 20.0)]
            XCTAssertEqual(layout.pixels(at: middle), [red], "red in front")

            let buttons = host.views(WinUIButtonView.self)
            buttons[0].invoke()
            XCTAssertEqual(layout.pixels(at: middle), [blue], "blue in front")

            buttons[1].invoke()
            clock.now = 16
            host.frame()
            XCTAssertEqual(layout.pixels(at: middle), [green], "green in front, from the frame")
        }
    }

    /// A layout paints its own box - the outline, the fill inside it, a rounded corner left empty - and cuts what
    /// it holds to that shape where it clips, and not where it does not.
    func testALayoutPaintsItsBoxAndCutsWhatItHoldsWhereItClips() {
        onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    nativeBox(width: 100, height: 80) { Color("#FF0000") }
                        .contentPadding(10)
                        .background(Color("#00FF00"))
                        .stroke(Color("#0000FF"))
                        .setValue(ShapeContract.strokeWidth, 2)
                        .shape(.roundedRectangle(20))
                        .clipped()
                        .horizontalAlignment(.start)
                    nativeBox(width: 100, height: 80) { Color("#FF0000") }
                        .shape(.roundedRectangle(20))
                        .horizontalAlignment(.start)
                    nativeBox(width: 100, height: 80) { Color("#FF0000") }
                        .shape(.roundedRectangle(20))
                        .clipped()
                        .horizontalAlignment(.start)
                }
                .verticalAlignment(.start)
            }

            let layouts = host.views(WinUIZStackView.self)
            XCTAssertEqual(layouts.count, 3)
            guard layouts.count == 3 else { return }
            XCTAssertTrue(layouts[0].frame == (0, 0, 100, 80), "\(layouts[0].frame)")
            let box = layouts[0].items.first?.view
            XCTAssertNotNil(box)
            if let box { XCTAssertTrue(box.frame == (10, 10, 80, 60), "\(box.frame)") }

            let drawn = layouts[0].pixels(at: [(50, 0.5), (50, 5), (0.5, 0.5), (50, 40)])
            XCTAssertEqual(drawn, [blue, 0xFF00_FF00, 0, red], drawn.map { String($0, radix: 16) }.description)
            XCTAssertEqual(layouts[1].pixels(at: [(0.5, 0.5)]), [red], "a layout that does not clip cuts nothing")
            XCTAssertEqual(
                layouts[2].pixels(at: [(0.5, 0.5), (50, 40)]), [0, red], "one that clips cuts its child's corner")
        }
    }
}
