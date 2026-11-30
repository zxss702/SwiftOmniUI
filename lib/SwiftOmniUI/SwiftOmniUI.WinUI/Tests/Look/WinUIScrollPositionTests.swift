// SPDX-FileCopyrightText: 2026 Pawe? Krzywdzi?ski and Contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

final class WinUIScrollPositionTests: XCTestCase {
    @MainActor private static func read(_ scroll: WinUIScrollView, _ fact: String) -> String {
        WinUIStrings.read { swiftomniui_winui_read(scroll.scroller.handle, fact, $0, $1) }
    }

    func testDisablingNativeInputKeepsInitialAnchorAndProgrammaticVerticalScrolling() throws {
        try onUIThread {
            let disabled = State(wrappedValue: true)
            let position = State(wrappedValue: ScrollPosition())
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 260)
                        Text("destination").id("destination")
                        Color.clear.frame(height: 500)
                    }
                }
                .setValue(ScrollViewContract.defaultScrollAnchor, UnitPoint.bottom)
                .scrollPosition(position.projectedValue)
                .scrollDisabled(disabled.wrappedValue)
                .frame(width: 200, height: 100)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let native = scroll.scroller.handle
            host.settle { scroll.document.drawnOpacity == 1 && Self.read(scroll, "scrollComputedModes") == "00" }
            let reach = scroll.scroller.standing.reach
            XCTAssertGreaterThan(reach.y, 650)
            XCTAssertEqual(scroll.scroller.standing.offset.y, reach.y, accuracy: 0.5)
            XCTAssertEqual(scroll.document.drawnOpacity, 1)
            XCTAssertEqual(Self.read(scroll, "scrollInputDisabled"), "1")
            XCTAssertEqual(Self.read(scroll, "scrollComputedModes"), "00")
            XCTAssertEqual(Self.read(scroll, "scrollContentOrientation"), "vertical")

            position.wrappedValue.scrollTo(y: 90)
            host.settle { abs(scroll.scroller.standing.offset.y - 90) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.y, 90, accuracy: 0.5)
            let child = try XCTUnwrap(host.view(id: .manual("destination")))
            scroll.scroll(toDescendant: child, anchorX: nil, anchorY: 0)
            host.settle { abs(scroll.scroller.standing.offset.y - 260) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.y, 260, accuracy: 0.5)
            XCTAssertEqual(Self.read(scroll, "scrollComputedModes"), "00")

            disabled.wrappedValue = false
            host.settle { Self.read(scroll, "scrollComputedModes") == "01" }
            XCTAssertEqual(Self.read(scroll, "scrollInputDisabled"), "0")
            XCTAssertEqual(Self.read(scroll, "scrollComputedModes"), "01")
            XCTAssertEqual(scroll.scroller.standing.reach, reach)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 260, accuracy: 0.5)
            XCTAssertTrue(host.views(WinUIScrollView.self).first === scroll)
            XCTAssertEqual(scroll.scroller.handle, native)
            XCTAssertTrue(host.view(id: .manual("destination")) === child)
        }
    }

    func testInheritedDisableKeepsNestedNativeAxesAndPinnedEdge() throws {
        try onUIThread {
            let disabled = State(wrappedValue: false)
            let height = State(wrappedValue: 650.0)
            let position = State(wrappedValue: ScrollPosition(edge: .bottom))
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    VStack(spacing: 0) {
                        ScrollView(.horizontal) {
                            Color.red.frame(width: 600, height: 50)
                        }.frame(width: 200, height: 50)
                        Color.clear.frame(height: height.wrappedValue)
                    }
                }
                .scrollPosition(position.projectedValue)
                .frame(width: 200, height: 150)
                .scrollDisabled(disabled.wrappedValue)
            }
            let all = host.views(WinUIScrollView.self)
            let outer = try XCTUnwrap(all.first { Self.read($0, "scrollContentOrientation") == "vertical" })
            let inner = try XCTUnwrap(all.first { Self.read($0, "scrollContentOrientation") == "horizontal" })
            host.settle { outer.scroller.standing.reach.y > 500 &&
                abs(outer.scroller.standing.offset.y - outer.scroller.standing.reach.y) < 0.5 }
            let initialRange = outer.scroller.standing.reach.y
            XCTAssertGreaterThan(initialRange, 500)
            XCTAssertEqual(outer.scroller.standing.offset.y, initialRange, accuracy: 0.5)
            XCTAssertGreaterThan(inner.scroller.standing.reach.x, 390)
            XCTAssertEqual(Self.read(outer, "scrollComputedModes"), "01")
            XCTAssertEqual(Self.read(inner, "scrollComputedModes"), "10")

            disabled.wrappedValue = true
            host.settle { Self.read(outer, "scrollComputedModes") == "00" && Self.read(inner, "scrollComputedModes") == "00" }
            XCTAssertEqual(Self.read(outer, "scrollInputDisabled"), "1")
            XCTAssertEqual(Self.read(inner, "scrollInputDisabled"), "1")
            XCTAssertEqual(Self.read(outer, "scrollComputedModes"), "00")
            XCTAssertEqual(Self.read(inner, "scrollComputedModes"), "00")
            inner.scroller.move(to: Point(95, 0))
            host.settle { abs(inner.scroller.standing.offset.x - 95) < 0.5 }
            XCTAssertEqual(inner.scroller.standing.offset.x, 95, accuracy: 0.5)
            height.wrappedValue = 730
            host.settle { outer.scroller.standing.offset.y > initialRange + 79 }
            XCTAssertEqual(outer.scroller.standing.reach.y, initialRange + 80, accuracy: 0.5)
            XCTAssertEqual(outer.scroller.standing.offset.y, initialRange + 80, accuracy: 0.5)

            disabled.wrappedValue = false
            host.settle { Self.read(outer, "scrollComputedModes") == "01" && Self.read(inner, "scrollComputedModes") == "10" }
            XCTAssertEqual(Self.read(outer, "scrollInputDisabled"), "0")
            XCTAssertEqual(Self.read(inner, "scrollInputDisabled"), "0")
            XCTAssertEqual(Self.read(outer, "scrollComputedModes"), "01")
            XCTAssertEqual(Self.read(inner, "scrollComputedModes"), "10")
            XCTAssertEqual(outer.scroller.standing.offset.y, initialRange + 80, accuracy: 0.5)
            XCTAssertEqual(inner.scroller.standing.offset.x, 95, accuracy: 0.5)
            XCTAssertTrue(host.views(WinUIScrollView.self).contains { $0 === outer })
            XCTAssertTrue(host.views(WinUIScrollView.self).contains { $0 === inner })
        }
    }

    func testShortDocumentWithDefaultBottomDoesNotWaitForNonzeroReach() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                ScrollView { Color("#FF0000").frame(height: 20) }
                    .setValue(ScrollViewContract.defaultScrollAnchor, UnitPoint.bottom)
                    .frame(width: 200, height: 100)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            host.settle { scroll.document.drawnOpacity == 1 }
            XCTAssertEqual(scroll.scroller.standing.reach.y, 0)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 0)
            XCTAssertGreaterThan(scroll.document.laidOutFrame.height, 0)
            XCTAssertEqual(scroll.document.drawnOpacity, 1)
        }
    }

    func testInitialDefaultBottomDoesNotReapplyWhenTheUserScrolls() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                ScrollView { Color("#FF0000").frame(height: 800) }
                    .setValue(ScrollViewContract.defaultScrollAnchor, UnitPoint.bottom)
                    .frame(width: 200, height: 300)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            host.settle { scroll.document.drawnOpacity == 1 }
            XCTAssertEqual(scroll.document.drawnOpacity, 1)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 500)
            scroll.scroller.move(to: Point(0, 200))
            host.settle { scroll.scroller.standing.offset.y == 200 }
            host.layOut()
            XCTAssertEqual(scroll.scroller.standing.offset.y, 200)
            XCTAssertEqual(scroll.document.drawnOpacity, 1)
            XCTAssertTrue(host.views(WinUIScrollView.self).first === scroll)
        }
    }
    func testScrollPositionModifierScopesToTheScrollViewWithTheModifier() {
        onUIThread {
            let position = State(wrappedValue: ScrollPosition(edge: .bottom))
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView { Text("content").frame(height: 1000) }
                    .scrollPosition(position.projectedValue)
                    .frame(width: 240, height: 200)
            }
            XCTAssertEqual(host.views(WinUIScrollView.self).count, 1)
            XCTAssertFalse(position.wrappedValue.isPositionedByUser)
        }
    }

    func testOnScrollGeometryChangeReportsContainerSizeAndContentUpdates() {
        onUIThread {
            let clock = TestClock()
            var reportedWidths: [(CGFloat, CGFloat)] = []
            var reportedOffsets: [(CGFloat, CGFloat)] = []
            let width = State(wrappedValue: 240.0)
            let position = State(wrappedValue: ScrollPosition())
            let host = WinUIRenderer.running(clock: clock, reducesMotion: true) {
                VStack {
                    Button("Wider").onClicked { width.wrappedValue = 320 }
                    Button("Scroll").onClicked { position.wrappedValue.scrollTo(x: 120) }
                    ScrollView(.horizontal) {
                        Text("wide content").frame(width: 800, height: 40)
                    }
                    .scrollPosition(position.projectedValue)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.containerSize.width
                    } action: { old, new in
                        reportedWidths.append((old, new))
                    }
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.x
                    } action: { old, new in
                        reportedOffsets.append((old, new))
                    }
                    .frame(width: width.wrappedValue, height: 80)
                }
            }

            clock.now += 16
            host.frame()
            XCTAssertEqual(reportedWidths.count, 1)
            XCTAssertEqual(reportedWidths.first?.0 ?? -1, 0, accuracy: 0.5)
            XCTAssertEqual(reportedWidths.first?.1 ?? -1, 240, accuracy: 0.5)

            let buttons = host.views(WinUIButtonView.self)
            buttons[0].invoke()
            clock.now += 16
            host.frame()
            XCTAssertEqual(reportedWidths.count, 2)
            XCTAssertEqual(reportedWidths.last?.0 ?? -1, 240, accuracy: 0.5)
            XCTAssertEqual(reportedWidths.last?.1 ?? -1, 320, accuracy: 0.5)

            buttons[1].invoke()
            for _ in 0..<20 {
                WinUITestHost.pump(0.01)
                clock.now += 16
                host.frame()
                if (reportedOffsets.last?.1 ?? 0) >= 119 { break }
            }
            XCTAssertEqual(reportedOffsets.last?.0 ?? -1, 0, accuracy: 0.5)
            XCTAssertEqual(reportedOffsets.last?.1 ?? -1, 120, accuracy: 0.5)
        }
    }

    func testPointScrollWaitsForDocumentGrowthAndReportsAnInsetRelativeOrigin() throws {
        try onUIThread {
            let length = State(wrappedValue: 160.0)
            let position = State(wrappedValue: ScrollPosition())
            var offset: CGPoint?
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack {
                    Button("Grow and jump").onClicked {
                        length.wrappedValue = 1_200
                        position.wrappedValue.scrollTo(point: CGPoint(x: 680, y: 540))
                    }
                    ScrollView([.horizontal, .vertical]) {
                        Color.red.frame(width: length.wrappedValue, height: length.wrappedValue)
                    }
                    .contentPadding(EdgeInsets(16))
                    .scrollIndicators(.hidden)
                    .scrollPosition(position.projectedValue)
                    .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, value in
                        offset = value
                    }
                    .frame(width: 240, height: 240)
                }
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            host.settle { offset != nil }
            XCTAssertEqual(offset, CGPoint(x: -16, y: -16))
            XCTAssertEqual(scroll.scroller.standing.reach.x, 0, accuracy: 0.5)

            try XCTUnwrap(host.views(WinUIButtonView.self).first).invoke()
            host.settle { (offset?.x ?? 0) >= 663 && (offset?.y ?? 0) >= 523 }
            XCTAssertEqual(scroll.scroller.standing.offset.x, 680, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 540, accuracy: 0.5)
            XCTAssertEqual(offset?.x ?? .nan, 664, accuracy: 0.5)
            XCTAssertEqual(offset?.y ?? .nan, 524, accuracy: 0.5)
        }
    }

    func testOffsetNotificationDoesNotCancelAPointAwaitingResolution() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView { Color.red.frame(height: 800) }
                    .scrollIndicators(.hidden)
                    .frame(width: 240, height: 200)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            host.settle { scroll.scroller.standing.reach.y >= 400 }
            XCTAssertGreaterThanOrEqual(scroll.scroller.standing.reach.y, 400)

            let request = try XCTUnwrap(ScrollPositionRequest(propValue: .values([
                .string("point"), .nothing, .nothing, .nothing, .number(400), .nothing,
            ])))
            scroll.apply(orientation: .vertical, padding: EdgeInsets(0), verticalBar: .hidden,
                         horizontalBar: .hidden, defaultAnchor: nil, offset: nil,
                         bounce: .automatic, bounceAxes: .vertical, position: request)
            // A ViewChanged arriving before the deferred resolver need not be input.
            scroll.scroller.onScrolled?(Point(0, 30))
            XCTAssertEqual(scroll.offset.y, 30)

            host.settle { abs(scroll.scroller.standing.offset.y - 400) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.y, 400, accuracy: 0.5)
        }
    }

    func testScrollPositionEdgeBottomWorksInsideViewModifierAndFollowsGrowth() {
        onUIThread {
            struct BottomPinnedModifier: ViewModifier {
                @State private var position = ScrollPosition(edge: .bottom)
                let onGeometry: (ScrollGeometry) -> Void
                func body(content: Content) -> some View {
                    content
                        .scrollPosition($position, anchor: .bottom)
                        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, _ in }
                        .onScrollGeometryChange(for: CGFloat.self) { $0.visibleRect.maxY } action: { _, _ in }
                }
            }
            let clock = TestClock()
            let height = State(wrappedValue: 800.0)
            let host = WinUIRenderer.running(clock: clock, reducesMotion: true) {
                ScrollView {
                    Text("messages").frame(height: height.wrappedValue)
                }
                .modifier(BottomPinnedModifier { _ in })
                .frame(width: 240, height: 200)
            }
            var firstVisibleMessage: WinUILabelView?
            var firstBottom: Double?
            var initialReady = false
            host.settle {
                clock.now += 16
                host.frame()
                guard let scroll = host.views(WinUIScrollView.self).first else { return false }
                if firstVisibleMessage == nil, scroll.document.isAttached, scroll.document.drawnOpacity > 0,
                   let message = host.views(WinUILabelView.self).first(where: { $0.text == "messages" }),
                   message.isAttached, message.laidOutFrame.height > 0,
                   case .ready(let viewport) = scroll.scroller.viewport(of: scroll.document),
                   viewport.height > 0 {
                    firstVisibleMessage = message
                    firstBottom = scroll.document.laidOutFrame.height - viewport.y - viewport.height
                }
                initialReady = firstVisibleMessage != nil && scroll.initialEdge == nil
                    && !swiftomniui_winui_scroller_jump_pending(scroll.scroller.handle)
                    && abs(scroll.scroller.standing.offset.y - scroll.scroller.standing.reach.y) < 1
                    && scroll.scroller.standing.reach.y >= 590
                return initialReady
            }
            let scroll = host.views(WinUIScrollView.self).first
            XCTAssertNotNil(scroll)
            XCTAssertTrue(initialReady, "initial bottom request must complete without another content write")
            XCTAssertEqual(firstBottom ?? .infinity, 0, accuracy: 1,
                "the first visible native document must already reach the viewport bottom")
            guard initialReady, let firstVisibleMessage else { return }
            XCTAssertGreaterThanOrEqual(scroll?.scroller.standing.offset.y ?? 0, 590,
                "first screen with ScrollPosition(edge: .bottom) in a ViewModifier must anchor at the bottom")

            height.wrappedValue = 1200.0
            for _ in 0..<20 {
                WinUITestHost.pump(0.01)
                clock.now += 16
                host.frame()
                if let scroll = host.views(WinUIScrollView.self).first,
                   scroll.scroller.standing.offset.y >= 990 { break }
            }
            XCTAssertGreaterThanOrEqual(scroll?.scroller.standing.offset.y ?? 0, 990,
                "growing content while pinned to .bottom must keep following the bottom edge")
            XCTAssertTrue(host.views(WinUILabelView.self).contains { $0 === firstVisibleMessage },
                "growth keeps the initially presented native message view")
        }
    }

    func testReplacingABottomPinnedConversationShowsItsFirstContentAtTheBottom() throws {
        try onUIThread {
            struct Conversation: View {
                let selection: Int
                @State private var position = ScrollPosition(edge: .bottom)

                var body: some View {
                    ScrollView {
                        LazyVStack {
                            ForEach(0..<(selection == 2 ? 1 : 40)) { row in
                                Text("Conversation \(selection), message \(row)")
                                    .frame(height: 28)
                                    .transition(.offset(y: 80))
                            }
                        }
                    }
                    .scrollPosition($position, anchor: .bottom)
                    .task { position.scrollTo(edge: .bottom) }
                }
            }

            let selection = State(wrappedValue: 0)
            let host = WinUIRenderer.running {
                VStack {
                    Conversation(selection: selection.wrappedValue)
                        .id(selection.wrappedValue)
                }
                .overlay(alignment: .top) {
                    Text("Selected \(selection.wrappedValue)")
                        .offset(x: Double(selection.wrappedValue) * 12)
                        .animation(.snappy, value: selection.wrappedValue)
                }
            }
            for value in [1, 2] {
                let previous = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                selection.wrappedValue = value
                var visible = false
                for _ in 0..<40 {
                    host.step()
                    host.frame()
                    guard let scroll = host.views(WinUIScrollView.self).first,
                          scroll !== previous, scroll.scroller.laidOutFrame.height > 0,
                          scroll.document.drawnOpacity > 0 else { continue }
                    let standing = scroll.scroller.standing
                    if value == 1 { XCTAssertGreaterThan(standing.reach.y, 0) }
                    XCTAssertEqual(standing.offset.y, standing.reach.y, accuracy: 1)
                    visible = true
                    break
                }
                XCTAssertTrue(visible, "the new conversation must become visible, including when it fits")
            }
        }
    }

    func testInitialTrailingEdgeTakesPrecedenceOverDefaultAnchor() throws {
        try onUIThread {
            let position = State(wrappedValue: ScrollPosition(edge: .trailing))
            var reportedOffsets: [CGFloat] = []
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView(.horizontal) {
                    Text("Wide document").frame(width: 800, height: 40)
                }
                .scrollPosition(position.projectedValue)
                .defaultScrollAnchor(.topLeading)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, new in
                    reportedOffsets.append(new)
                }
                .frame(width: 240, height: 80)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            host.settle { scroll.document.drawnOpacity > 0 && !reportedOffsets.isEmpty }
            let standing = scroll.scroller.standing
            XCTAssertGreaterThan(standing.reach.x, 0)
            XCTAssertEqual(standing.offset.x, standing.reach.x, accuracy: 1)
            XCTAssertEqual(try XCTUnwrap(reportedOffsets.first), standing.reach.x, accuracy: 1)
            XCTAssertEqual(scroll.scroller.drawnOpacity, 1)
            XCTAssertEqual(scroll.document.drawnOpacity, 1)
            XCTAssertFalse(position.wrappedValue.isPositionedByUser)
        }
    }
}
