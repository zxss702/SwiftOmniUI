//
//  WinUIScrollViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest
import CSwiftOmniUIWinUI

final class WinUIScrollViewTests: XCTestCase {
    func testBottomBoundTallMessageKeepsItsSeatAcrossFirstDragAndReversal() throws {
        try onUIThread {
            final class Counts { var tail = 0 }
            let counts = Counts()
            let height = State(wrappedValue: 1200.0)
            let position = State(wrappedValue: ScrollPosition(edge: .bottom))
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(0..<3) { index in
                            let _ = index == 2 ? (counts.tail += 1) : ()
                            Text("Message \(index)").frame(width: 200, height: index == 2 ? height.wrappedValue : 64)
                        }
                    }
                }
                .scrollPosition(position.projectedValue)
                .frame(width: 240, height: 240)
            }
            for _ in 0..<20 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let scroller = scroll.scroller
            let identity = try XCTUnwrap(lazy.cells.orderedIdentities.last)
            let tail = try XCTUnwrap(lazy.mounted[identity]?.view)
            let end = scroller.standing.reach.y
            XCTAssertGreaterThan(end, 950)
            XCTAssertEqual(scroller.standing.offset.y, end, accuracy: 1)
            let builds = counts.tail
            scroller.held(true)
            for distance in [10.0, 124, 300, 640, 400, 96] {
                swiftomniui_winui_scroller_move(scroller.handle, 0, end - distance, false)
                host.frame()
                host.step()
                XCTAssertTrue(lazy.mounted[identity]?.view === tail)
                XCTAssertEqual(scroller.standing.reach.y - scroller.standing.offset.y, distance, accuracy: 1)
            }
            scroller.held(false)
            host.frame()
            XCTAssertTrue(position.wrappedValue.isPositionedByUser)
            XCTAssertEqual(counts.tail, builds, "A scroll binding update should not rebuild an unchanged visible message")
            height.wrappedValue += 80
            host.settle { tail.laidOutFrame.height > 1279 }
            XCTAssertGreaterThan(counts.tail, builds)
            XCTAssertEqual(tail.laidOutFrame.height, 1280, accuracy: 1)
        }
    }

    func testColdRowGrowthBeyondOldReachPreservesFurtherUpwardInput() throws {
        try onUIThread {
            let height = State(wrappedValue: 1000.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    Color("#FF0000").frame(width: 200, height: height.wrappedValue)
                }.frame(width: 240, height: 240)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let scroller = scroll.scroller
            host.settle { scroller.standing.reach.y > 400 }
            let end = scroller.standing.reach.y
            swiftomniui_winui_scroller_move(scroller.handle, 0, end - 96, false)
            // A synchronous lazy fill reports its displacement before the
            // document has published the corresponding new DesiredSize.
            swiftomniui_winui_scroller_compensate_anchor(scroller.handle, 0, 320)
            swiftomniui_winui_scroller_invalidate_anchor_layout(scroller.handle)
            host.step()
            XCTAssertEqual(scroller.standing.offset.y, end, accuracy: 1)
            swiftomniui_winui_scroller_move(scroller.handle, 0, end - 24, false)
            height.wrappedValue += 320
            host.settle { scroller.standing.reach.y > end + 319 }
            XCTAssertEqual(scroller.standing.reach.y, end + 320, accuracy: 1)
            XCTAssertEqual(scroller.standing.offset.y, end + 320 - 96 - 24, accuracy: 1)
        }
    }

    func testNativeScrollIndicatorsKeepIndependentAxisPolicies() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                ScrollView([.vertical, .horizontal]) {
                    Color("#FF0000").frame(width: 1_000, height: 1_000)
                }.frame(width: 240, height: 240)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let native = scroll.scroller.handle
            func indication(_ name: String) throws -> String {
                let length = swiftomniui_winui_read(native, name, nil, 0)
                XCTAssertGreaterThan(length, 0)
                let count = try XCTUnwrap(length > 0 ? Int(length) : nil)
                var bytes = [CChar](repeating: 0, count: count + 1)
                _ = swiftomniui_winui_read(native, name, &bytes, Int32(bytes.count))
                return String(decoding: bytes.prefix(count).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
            for (axis, vertical, horizontal, expectedV, expectedH) in [
                (Axis.both, ScrollIndicatorVisibility.visible, ScrollIndicatorVisibility.hidden, "visible", "hidden"),
                (.both, .automatic, .visible, "automatic", "visible"),
                (.vertical, .visible, .visible, "visible", "hidden"),
                (.horizontal, .visible, .automatic, "hidden", "automatic"),
            ] {
                scroll.apply(orientation: axis, padding: EdgeInsets(0),
                             verticalBar: vertical, horizontalBar: horizontal, defaultAnchor: nil, offset: nil,
                             bounce: .automatic, bounceAxes: [.vertical, .horizontal])
                XCTAssertEqual(try indication("scrollViewVerticalBar"), expectedV)
                XCTAssertEqual(try indication("scrollViewHorizontalBar"), expectedH)
                XCTAssertEqual(scroll.scroller.handle, native)
            }
        }
    }

    func testBounceConfigurationNeverEnablesAnUnrequestedAxis() throws {
        try onUIThread {
            for axis in [Axis.vertical, .horizontal, .both, .neither] {
                let axes: Axis.Set = axis == .vertical ? .vertical : axis == .horizontal ? .horizontal
                    : axis == .both ? [.vertical, .horizontal] : []
                let host = WinUIRenderer.running {
                    ScrollView(axes) { Color("#FF0000").frame(width: 1_000, height: 1_000) }
                        .frame(width: 240, height: 240)
                }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                for bounce in [ScrollBounceBehavior.always, .basedOnSize] {
                    scroll.apply(orientation: axis, padding: EdgeInsets(0), verticalBar: .automatic,
                                 horizontalBar: .automatic, defaultAnchor: nil, offset: nil,
                                 bounce: bounce, bounceAxes: [.vertical, .horizontal])
                    var modes = [Int32](repeating: -1, count: 2)
                    swiftomniui_winui_scroller_read_modes(scroll.scroller.handle, &modes)
                    let allowed: Int32 = bounce == .basedOnSize ? 2 : 1
                    XCTAssertEqual(modes[0], axis == .horizontal || axis == .neither ? 0 : allowed)
                    XCTAssertEqual(modes[1], axis == .vertical || axis == .neither ? 0 : allowed)
                }
            }
        }
    }

    /// A scroller shows its content through its viewport: what is scrolled away is cut off at its edges, where any
    /// other SwiftOmniUI layout draws past them.
    func testAScrollerCutsItsContentOffAtItsEdges() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    ScrollView { Rectangle().fill(Color("#FF0000")).frame(height: 2000) }.frame(height: 100)
                }
                .frame(height: 300, alignment: .top)
                .verticalAlignment(.start)
            }
            let stack = try XCTUnwrap(host.views(WinUIStackView.self).first)

            XCTAssertEqual(stack.pixels(at: [(5, 50), (5, 150)]), [0xFFFF_0000, 0], "red inside, nothing below")
        }
    }

    /// A scroller outlines itself on its shape and cuts what it shows to that shape.
    func testAScrollerOutlinesItselfAndCutsWhatItShowsToItsShape() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                ScrollView {
                    Rectangle().fill(Color("#FF0000")).frame(height: 400)
                }
                .contentPadding(10)
                .shape(.roundedRectangle(20))
                .stroke(Color("#0000FF"))
                .setValue(ShapeContract.strokeWidth, 2)
                .frame(width: 100)
                .frame(height: 80)
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }

            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            XCTAssertEqual(
                scroll.pixels(at: [(50, 0.5), (50, 40), (0.5, 0.5)]), [0xFF00_00FF, 0xFFFF_0000, 0],
                "the outline at the top edge, the content inside, the corner cut")
        }
    }
}
