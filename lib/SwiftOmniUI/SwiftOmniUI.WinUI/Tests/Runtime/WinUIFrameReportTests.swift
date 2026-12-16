//
//  WinUIFrameReportTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/28.
//  Update by 知阳 on 2026/11/30.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

/// Where a view stands, as its handler hears it.
final class WinUIFrameReportTests: XCTestCase {
    /// A view says nothing of where it stands before a layout places it: the first report its handler hears is
    /// where it is laid out.
    func testAViewSaysNothingBeforeItIsLaidOut() {
        onUIThread {
            let heard = Received<[Double]>()
            let host = WinUIRenderer.running {
                VStack {
                    ColorPicker(.steelBlue).frame(width: 120).frame(height: 60)
                        .onEvent(ViewContract.frameChanged) { heard.values.append($0) }
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            host.settle { !heard.values.isEmpty }

            XCTAssertEqual(heard.values.first.map { Array($0.prefix(4)) }, [0, 0, 120, 60])
        }
    }

    /// A view that joins a shown page says nothing before its layout either: a display frame comes before the
    /// layout pass that places it.
    func testAViewThatJoinsSaysNothingBeforeItIsLaidOut() throws {
        try onUIThread {
            let heard = Received<(report: [Double], native: [Double]?)>()
            let shown = State(wrappedValue: false)
            let id = ElementId.manual("joining-frame-reporter")
            let host = WinUIRenderer.running {
                VStack(spacing: 0) {
                    Text("above").frame(height: 20)
                    if shown.wrappedValue {
                        ColorPicker(.steelBlue).frame(width: 120).frame(height: 60)
                            .id("joining-frame-reporter")
                            .onEvent(ViewContract.frameChanged) { report in
                                await MainActor.run {
                                    let native = WinUIRenderer.shared.flatMap { host -> [Double]? in
                                        guard let view = host.view(id: id),
                                              let stack = host.views(WinUIStackView.self).first else { return nil }
                                        var origin = [0.0, 0.0]
                                        guard swiftomniui_winui_translation_in(view.handle, stack.handle, &origin) else { return nil }
                                        return origin + [view.laidOutFrame.width, view.laidOutFrame.height]
                                    }
                                    heard.values.append((report, native))
                                }
                            }
                    }
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            XCTAssertNil(host.view(id: id), "the reporter has not joined")
            XCTAssertTrue(heard.values.isEmpty, "nothing was reported before joining")

            shown.wrappedValue = true
            host.settle { !heard.values.isEmpty }

            let initial = try XCTUnwrap(heard.values.first)
            let expected = [0.0, 20.0, 120.0, 60.0]
            XCTAssertEqual(Array(initial.report.prefix(4)), expected)
            XCTAssertEqual(initial.native, expected, "the reporting view is laid out when its first event is heard")
        }
    }

    func testStandaloneNativeControlReportsItsFirstWindowAllocationOnce() throws {
        try onUIThread {
            let heard = Received<[Double]>()
            let replacementFrames = Received<[Double]>()
            let replace = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true) {
                if replace.wrappedValue {
                    return CheckBox().onEvent(ViewContract.frameChanged) { replacementFrames.values.append($0) }
                        .id("replacement-frame-reader")
                }
                return CheckBox().onEvent(ViewContract.frameChanged) { heard.values.append($0) }
                    .id("direct-frame-reader")
            }
            let window = try XCTUnwrap(host.window)
            let view = try XCTUnwrap(host.view(id: .manual("direct-frame-reader")))
            host.settle { !heard.values.isEmpty }
            let native = view.laidOutFrame
            XCTAssertTrue(view.isAttached)
            XCTAssertGreaterThan(native.width, 0)
            XCTAssertGreaterThan(native.height, 0)
            XCTAssertEqual(heard.values.map { Array($0.prefix(4)) },
                           [[native.x, native.y, native.width, native.height]])
            for _ in 0..<4 {
                host.layOut()
                host.step()
            }
            XCTAssertEqual(heard.values.count, 1, "unchanged turns must not announce a new allocation")
            replace.wrappedValue = true
            host.settle { !replacementFrames.values.isEmpty }
            let next = try XCTUnwrap(host.view(id: .manual("replacement-frame-reader")))
            XCTAssertTrue(host.window === window)
            XCTAssertFalse(next === view)
            XCTAssertFalse(view.isAttached)
            XCTAssertTrue(next.isAttached)
            let nextFrame = next.laidOutFrame
            XCTAssertGreaterThan(nextFrame.width, 0)
            XCTAssertGreaterThan(nextFrame.height, 0)
            XCTAssertEqual(replacementFrames.values.map { Array($0.prefix(4)) },
                           [[nextFrame.x, nextFrame.y, nextFrame.width, nextFrame.height]])
            XCTAssertEqual(heard.values.count, 1, "replacing must not report the removed control")
            window.close()
            host.step()
            XCTAssertEqual(replacementFrames.values.count, 1, "closing must not publish an empty frame")
        }
    }
}
