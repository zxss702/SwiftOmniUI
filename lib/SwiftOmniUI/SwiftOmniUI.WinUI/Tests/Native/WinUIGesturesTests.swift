//
//  WinUIGesturesTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

/// A row that counts its taps - `count` of them in a quick run make one - beside a stack that answers nothing.
private struct TapsPage: View {
    let count: Int
    @State private var taps = 0
    @State private var shown = true

    var body: some View {
        VStack {
            Text("taps \(taps)")
            if shown {
                HStack { Text("row").id("tap-caption") }
                    .frame(width: 200)
                    .frame(height: 40)
                    .onTapGesture(count: count) { taps += 1 }
                    .id("tap-target")
            }
            HStack { Text("plain") }
                .frame(width: 200)
                .frame(height: 40)
                .id("plain-target")
            Button("Hide").onClicked { shown = false }
        }
        .horizontalAlignment(.start)
        .verticalAlignment(.start)
    }
}

final class WinUIGesturesTests: XCTestCase {
    func testTheLoadedViewChangesItsActualCaretCursorToAnArrow() throws {
        try onUIThread {
            let caret = State(wrappedValue: true)
            let host = WinUIRenderer.running {
                ColorPicker(.red)
                    .frame(width: 100, height: 48)
                    .pointerStyle(caret.wrappedValue ? .text : .default)
                    .id("cursor-target")
            }
            let view = try XCTUnwrap(host.view(id: .manual("cursor-target")))
            let driver = WinUIDriver()
            XCTAssertEqual(try driver.read(view, "pointerStyle"), "1")
            caret.wrappedValue = false
            host.settle { (try? driver.read(view, "pointerStyle")) == "0" }
            XCTAssertTrue(host.view(id: .manual("cursor-target")) === view)
            XCTAssertEqual(try driver.read(view, "pointerStyle"), "0")
        }
    }

    /// A row that answers a tap is pressed by assistive technology as a tap; a stack that answers nothing is not.
    func testATappedRowIsPressedByAssistiveTechnology() throws {
        try onUIThread {
            let host = WinUIRenderer.running { TapsPage(count: 1) }
            let (row, plain) = try gestureTargets(in: host)

            XCTAssertTrue(row.press())
            XCTAssertTrue(row.press())
            XCTAssertFalse(plain.press(), "a stack answering nothing is no button")
            host.settle { host.texts.first == "taps 2" }

            XCTAssertEqual(host.texts.first, "taps 2")
        }
    }

    /// A row that answers a tap is hit where it draws nothing, past its words; a stack that answers nothing is not.
    func testATappedRowIsHitWhereItDrawsNothing() throws {
        try onUIThread {
            let host = WinUIRenderer.running { TapsPage(count: 1) }
            let (row, plain) = try gestureTargets(in: host)
            let caption = try XCTUnwrap(host.view(id: .manual("tap-caption")))

            let x = row.frame.width - 10
            let y = row.frame.height / 2
            XCTAssertGreaterThan(x, caption.origin.x - row.origin.x + caption.laidOutFrame.width,
                                 "sample empty room past the caption")
            XCTAssertTrue(row.hits(x, y))
            XCTAssertFalse(plain.hits(x, y))
            XCTAssertFalse(row.hits(row.frame.width + 1, y), "outside the row is not its hit area")
        }
    }

    /// The relay listens by the host layer's own bits, which a view hands it as they are.
    func testTheRelayListensByTheHostLayersBits() {
        XCTAssertEqual(Hearing.taps.rawValue, UInt32(SwiftOmniUIHearingTaps.rawValue))
        XCTAssertEqual(Hearing.pointer.rawValue, UInt32(SwiftOmniUIHearingPointer.rawValue))
        XCTAssertEqual(Hearing.drags.rawValue, UInt32(SwiftOmniUIHearingDrags.rawValue))
        XCTAssertEqual(Hearing.pinches.rawValue, UInt32(SwiftOmniUIHearingPinches.rawValue))
    }

    /// A view listens for what its handlers ask, and stops once it leaves the tree.
    func testAViewListensForWhatItsHandlersAskAndStopsAsItLeaves() throws {
        try onUIThread {
            let host = WinUIRenderer.running { TapsPage(count: 1) }
            let (row, _) = try gestureTargets(in: host)
            let listening = swiftomniui_winui_listeners()

            try XCTUnwrap(host.views(WinUIButtonView.self).first).invoke()
            host.settle { swiftomniui_winui_listeners() == listening - 1 }

            XCTAssertEqual(swiftomniui_winui_listeners(), listening - 1)
            XCTAssertEqual(row.hearing, [])
            XCTAssertNil(host.view(id: .manual("tap-target")))
            XCTAssertNotNil(host.view(id: .manual("plain-target")))
        }
    }

    /// A view that stops listening keeps its handlers until the event running is over, and they come off once the
    /// thread's queue runs. WinUI raising a routed event reads the element's list of handlers after each one
    /// returns: a tap that closes what was tapped - the inspector's ✕ - took them off under it, and XAML read past
    /// the list's end and crashed the application.
    func testAViewThatStopsListeningLetsTheEventRunningEnd() throws {
        try onUIThread {
            let host = WinUIRenderer.running { TapsPage(count: 1) }
            let (row, _) = try gestureTargets(in: host)
            let hung = swiftomniui_winui_hung_handlers()
            XCTAssertGreaterThan(hung, 0)

            row.hear([]) { _ in }

            XCTAssertEqual(swiftomniui_winui_hung_handlers(), hung, "taken off inside the call that stopped the listening")
            host.settle { swiftomniui_winui_hung_handlers() == hung - 1 }
            XCTAssertEqual(swiftomniui_winui_hung_handlers(), hung - 1, "never taken off")
        }
    }

}

/// The gesture and identifier attach to the outer framed view; the HStack
/// that draws its caption is a different, untapped native element.
@MainActor private func gestureTargets(in host: WinUIRenderer) throws -> (WinUIView, WinUIView) {
    let row = try XCTUnwrap(host.view(id: .manual("tap-target")))
    let plain = try XCTUnwrap(host.view(id: .manual("plain-target")))
    XCTAssertFalse(row === plain)
    XCTAssertEqual(row.frame.width, 200)
    XCTAssertEqual(row.frame.height, 40)
    XCTAssertEqual(plain.frame.width, row.frame.width)
    XCTAssertEqual(plain.frame.height, row.frame.height)
    XCTAssertEqual(row.hearing, .taps)
    XCTAssertEqual(plain.hearing, [])
    return (row, plain)
}

private extension WinUIRenderer {
    /// The words every label shows, in order.
    var texts: [String] {
        views(WinUILabelView.self).map(\.text)
    }
}
