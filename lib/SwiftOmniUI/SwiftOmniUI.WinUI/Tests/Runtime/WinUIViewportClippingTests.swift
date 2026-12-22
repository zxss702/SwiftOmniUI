//
//  WinUIViewportClippingTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/19.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUIViewportClippingTests: XCTestCase {
    func testNativePresentationClipPreservesTheLayoutWindowAndMountedRows() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<100) { Text("Row \($0)").frame(height: 28) }
                    }
                }.frame(width: 260, height: 220)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            XCTAssertEqual(WinUIStrings.read { swiftomniui_winui_read(scroll.scroller.layoutHandle, "clipped", $0, $1) }, "1")
            let nativeSize = scroll.scroller.laidOutFrame
            @MainActor func viewport() -> [Double] {
                var value = [Double](repeating: .nan, count: 6)
                XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &value),
                               SwiftOmniUIViewportReady)
                return value
            }
            let full = viewport()
            let identities = lazy.mounted.mapValues { $0.view.number }
            let built = lazy.cells.built
            for width in [100.0, 0, 100, 260] {
                swiftomniui_winui_set_native_clip_for_testing(scroll.scroller.handle, true, 10, 20, width, 60, 15, 25)
                lazy.viewportReported(Rect(0, 0, 0, 0))
                WinUIDoorbell.commitPending()
                XCTAssertEqual(viewport(), full, "presentation clipping does not change the scroll allocation")
                XCTAssertEqual(lazy.cells.built, built)
                XCTAssertEqual(lazy.mounted.mapValues { $0.view.number }, identities)
                XCTAssertEqual(scroll.scroller.laidOutFrame, nativeSize)
            }
            swiftomniui_winui_set_native_clip_for_testing(scroll.scroller.handle, false, 0, 0, 0, 0, 0, 0)
            XCTAssertEqual(viewport(), full)
        }
    }

    func testScrollClipFollowsTheViewportUnderBothBars() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                NavigationStack {
                    ScrollView { Text("Document").frame(height: 1600) }
                        .safeAreaInset(edge: .top, spacing: 0) { Text("Header").frame(height: 40) }
                        .safeAreaInset(edge: .bottom, spacing: 0) { Text("Footer").frame(height: 32) }
                }
            }
            for _ in 0..<8 { host.step(); host.frame() }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            XCTAssertEqual(WinUIStrings.read { swiftomniui_winui_read(scroll.handle, "clipped", $0, $1) }, "0")
            XCTAssertEqual(WinUIStrings.read { swiftomniui_winui_read(scroll.scroller.layoutHandle, "clipped", $0, $1) }, "1")
            let context = scroll.layoutSafeArea(in: Rect(0, 0, scroll.laidOutFrame.width, scroll.laidOutFrame.height))
            let insets = SafeAreaContext.insets(of: context.safe, in: context.bounds)
            XCTAssertGreaterThanOrEqual(insets.top, 40)
            XCTAssertGreaterThanOrEqual(insets.bottom, 32)
            XCTAssertEqual(scroll.scroller.laidOutFrame.height, context.bounds.height, accuracy: 1)
        }
    }

    func testOnlyScrollViewportsClipByDefault() throws {
        try onUIThread {
            for disabled in [false, true] {
                let host = WinUIRenderer.running {
                    ScrollView { Text("Document").frame(height: 800) }
                        .scrollClipDisabled(disabled)
                        .frame(width: 200, height: 100)
                }
                let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
                XCTAssertEqual(WinUIStrings.read { swiftomniui_winui_read(scroll.scroller.layoutHandle, "clipped", $0, $1) }, disabled ? "0" : "1")
            }
        }
    }

    func testTravellingClipIsNeverInstalled() {
        onUIThread {
            let panel = WinUIStackView(axis: .vertical)
            panel.arrange(width: 200, height: 100)
            @MainActor func clipped() -> String {
                WinUIStrings.read { swiftomniui_winui_read(panel.handle, "clipped", $0, $1) }
            }
            panel.travels(to: Rect(0, 0, 260, 120))
            XCTAssertEqual(clipped(), "0")
            panel.travels(to: nil)
            XCTAssertEqual(clipped(), "0")

            panel.travels(to: Rect(0, 0, 260, 100))
            XCTAssertEqual(clipped(), "0")
            panel.travels(to: Rect(0, 0, 200, 120))
            XCTAssertEqual(clipped(), "0")
            panel.travels(to: Rect(0, 0, 200, 100))
            XCTAssertEqual(clipped(), "0")
        }
    }

    func testReadingAndClearingAnUnauthoredClipLeavesNativeScaleAvailable() {
        onUIThread {
            let panel = WinUIGridView()
            @MainActor func clipped() -> String {
                WinUIStrings.read { swiftomniui_winui_read(panel.handle, "clipped", $0, $1) }
            }
            XCTAssertEqual(clipped(), "0")
            swiftomniui_winui_set_clip(panel.handle, false, SwiftOmniUIOutlineRectangle, 0, 200, 100)
            swiftomniui_winui_path_clip_attach(panel.handle, nil)
            XCTAssertTrue(swiftomniui_winui_set_scale_for_testing(panel.handle, 1.25, 1.25),
                          "a read or empty clear must not claim the native element's handout Visual")

            // Exercise the opposite order too: a native owner can begin using
            // its facades before SOUI inspects or clears an absent clip.
            XCTAssertEqual(clipped(), "0")
            swiftomniui_winui_set_clip(panel.handle, false, SwiftOmniUIOutlineRectangle, 0, 200, 100)
            swiftomniui_winui_path_clip_attach(panel.handle, nil)
            XCTAssertTrue(swiftomniui_winui_set_scale_for_testing(panel.handle, 1, 1))
        }
    }

    func testViewportQueriesPreserveNativeScrollContentScaleBeforeAndAfterScrolling() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<100) { number in Text("Row \(number)").frame(height: 28) }
                    }
                }.frame(width: 260, height: 220)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let document = try XCTUnwrap(lazy.placingLayout as? WinUIScrollDocument)
            let identity = document.handle
            for offset in [0.0, 280, 0] {
                if offset != 0 || scroll.scroller.standing.offset.y != 0 {
                    scroll.scroller.move(to: Point(0, offset))
                    host.settle { abs(scroll.scroller.standing.offset.y - offset) < 1 }
                }
                var viewport = [Double](repeating: .nan, count: 6)
                XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &viewport),
                               SwiftOmniUIViewportReady)
                XCTAssertGreaterThan(viewport[2], 0)
                XCTAssertGreaterThan(viewport[3], 0)
                XCTAssertFalse(lazy.mounted.isEmpty, "the first visible window must be mounted without a scroll")
                XCTAssertEqual(WinUIStrings.read {
                    swiftomniui_winui_read(document.handle, "clipped", $0, $1)
                }, "0")
                XCTAssertTrue(swiftomniui_winui_set_scale_for_testing(document.handle, 1, 1),
                              "viewport inspection must leave ScrollPresenter's Scale facade available")
                XCTAssertEqual(document.handle, identity)
            }
        }
    }

    func testNativeViewportFailureIsDistinctFromPendingAndPreservesTheOutput() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView { Text("Content") }.frame(width: 260, height: 220)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            // This is a valid native object but cannot be a visual descendant.
            let nonVisual = try XCTUnwrap(swiftomniui_winui_path_clip_make(scroll.handle))
            defer { swiftomniui_winui_release(nonVisual) }
            var viewport = [Double](repeating: 123, count: 6)
            XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, nonVisual, &viewport),
                           SwiftOmniUIViewportFailed)
            XCTAssertEqual(viewport, [Double](repeating: 123, count: 6),
                           "a failed conversion cannot publish fabricated viewport geometry")
            for _ in 0..<4 { host.step(); host.frame() }
        }
    }

    func testNestedVerticalScrollersRealizeOnlyTheirVisibleIntersection() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    VStack(spacing: 0) {
                        Text("Before").frame(height: 80)
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(0..<300) { number in
                                    Text("Row \(number)").frame(height: 28)
                                }
                            }
                        }.frame(height: 600)
                        Text("After").frame(height: 80)
                    }
                }.frame(width: 260, height: 220)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scrolls = host.views(WinUIScrollView.self)
            let outer = try XCTUnwrap(scrolls.first)
            let inner = try XCTUnwrap(scrolls.dropFirst().first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            XCTAssertGreaterThan(inner.scroller.laidOutFrame.height, outer.scroller.laidOutFrame.height)

            inner.scroller.move(to: Point(0, 280))
            host.settle { abs(inner.scroller.standing.offset.y - 280) < 1 }
            for target in [0.0, 200, 500, 0] {
                let bounded = min(target, outer.scroller.standing.reach.y)
                outer.scroller.move(to: Point(0, target))
                host.settle { abs(outer.scroller.standing.offset.y - bounded) < 1 }
                for _ in 0..<10 { host.step(); host.frame() }

                let top = max(outer.scroller.origin.y, inner.scroller.origin.y)
                let bottom = min(outer.scroller.origin.y + outer.scroller.laidOutFrame.height,
                                 inner.scroller.origin.y + inner.scroller.laidOutFrame.height)
                let visibleHeight = max(0, bottom - top)
                XCTAssertGreaterThan(visibleHeight, 0)
                var viewport = [Double](repeating: .nan, count: 6)
                XCTAssertEqual(swiftomniui_winui_scroller_viewport(inner.scroller.handle, lazy.handle, &viewport),
                               SwiftOmniUIViewportReady)
                XCTAssertEqual(viewport[1], top - lazy.origin.y, accuracy: 1)
                XCTAssertEqual(viewport[3], visibleHeight, accuracy: 1)

                let span = try XCTUnwrap(lazy.span)
                XCTAssertEqual(span.upperBound - span.lowerBound, visibleHeight, accuracy: 1)
                // Deliver an old, larger EffectiveViewport after the ancestor
                // moved. It is a notification, not another geometry snapshot.
                lazy.viewportReported(Rect(viewport[0], viewport[1], viewport[2], 600))
                XCTAssertEqual(lazy.span?.upperBound, span.upperBound)
                XCTAssertEqual(lazy.span?.lowerBound, span.lowerBound)
                XCTAssertLessThan(lazy.mounted.count, 40,
                                  "the 600-DIP inner viewport must not replace its visible intersection")
                let built = lazy.cells.built
                let measurements = lazy.cells.measurements
                for _ in 0..<8 { host.step(); host.frame() }
                XCTAssertEqual(lazy.cells.built, built)
                XCTAssertEqual(lazy.cells.measurements, measurements,
                               "retelling unchanged geometry must preserve the clipped window")
            }
        }
    }

    func testFullyOffscreenNestedScrollerRetiresItsWindowAndResumesWithoutInnerScrolling() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    VStack(spacing: 0) {
                        Text("Before").frame(height: 500)
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(0..<100) { number in Text("Row \(number)").frame(height: 28) }
                            }
                        }.frame(height: 300)
                        Text("After").frame(height: 500)
                    }
                }.frame(width: 260, height: 220)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let scrolls = host.views(WinUIScrollView.self)
            let outer = try XCTUnwrap(scrolls.first)
            let inner = try XCTUnwrap(scrolls.dropFirst().first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            for target in [500.0, 0, 500] {
                outer.scroller.move(to: Point(0, target))
                host.settle { abs(outer.scroller.standing.offset.y - target) < 1 }
                for _ in 0..<12 { host.step(); host.frame() }
                var viewport = [Double](repeating: .nan, count: 6)
                XCTAssertEqual(swiftomniui_winui_scroller_viewport(inner.scroller.handle, lazy.handle, &viewport),
                               SwiftOmniUIViewportReady)
                XCTAssertFalse(lazy.isWaitingForViewport,
                               "a ready empty intersection must not become an attachment request")
                XCTAssertEqual(inner.scroller.standing.offset.y, 0, accuracy: 1)
                if target == 0 {
                    XCTAssertEqual(viewport[3], 0)
                    XCTAssertNil(lazy.span)
                    XCTAssertTrue(lazy.cells.built.isEmpty)
                } else {
                    XCTAssertGreaterThan(viewport[3], 0)
                    XCTAssertNotNil(lazy.span)
                    XCTAssertFalse(lazy.cells.built.isEmpty)
                }
            }
        }
    }

    func testCompositionClipResizesPreserveTheAllocatedScrollWindow() throws {
        try onUIThread {
            let height = State(wrappedValue: 180.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(0..<300) { number in Text("Row \(number)").frame(height: 28) }
                            }
                        }.frame(height: 600)
                    }
                    .frame(width: 260, height: height.wrappedValue)
                    .clipped()
                    .id("clip")
                    Spacer()
                }.frame(width: 300, height: 500)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let clip = try XCTUnwrap(host.view(id: .manual("clip")))
            for expected in [180.0, 260, 0, 120, 180] {
                height.wrappedValue = expected
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertEqual(clip.laidOutFrame.height, expected, accuracy: 1)
                XCTAssertGreaterThan(scroll.scroller.laidOutFrame.height, expected)
                var viewport = [Double](repeating: .nan, count: 6)
                XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &viewport),
                               SwiftOmniUIViewportReady)
                XCTAssertEqual(viewport[3], 600, accuracy: 1)
                let span = try XCTUnwrap(lazy.span)
                XCTAssertEqual(span.upperBound - span.lowerBound, 600, accuracy: 1)
                XCTAssertFalse(lazy.cells.built.isEmpty)
                XCTAssertFalse(lazy.isWaitingForViewport)
                XCTAssertLessThan(lazy.mounted.count, 40)
            }
        }
    }

    func testZeroWidthClipKeepsTheVerticalLazyAllocationReady() throws {
        try onUIThread {
            let width = State(wrappedValue: 180.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<100) { number in Text("Row \(number)").frame(height: 28) }
                        }
                    }.frame(width: 260, height: 220)
                }
                .frame(width: width.wrappedValue, height: 220)
                .clipped()
                .id("zero-width-clip")
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let clip = try XCTUnwrap(host.view(id: .manual("zero-width-clip")))
            let start = scroll.scroller.standing.offset.y
            let firstSpan = try XCTUnwrap(lazy.span)
            let mounted = lazy.mounted.mapValues { $0.view.number }
            XCTAssertFalse(mounted.isEmpty)
            for expected in [180.0, 0, 180] {
                width.wrappedValue = expected
                for _ in 0..<12 { host.step(); host.frame() }
                var viewport = [Double](repeating: .nan, count: 6)
                XCTAssertEqual(swiftomniui_winui_scroller_viewport(scroll.scroller.handle, lazy.handle, &viewport),
                               SwiftOmniUIViewportReady)
                var native = [0.0, 0, 0, 0]
                swiftomniui_winui_frame(scroll.scroller.handle, &native)
                XCTAssertEqual(clip.laidOutFrame.width, expected, accuracy: 1)
                XCTAssertEqual(native[2], expected, accuracy: 1)
                XCTAssertEqual(viewport[3], native[3], accuracy: 1)
                let accessible = swiftomniui_winui_reaches(scroll.scroller.handle, 5, 20)
                XCTAssertEqual(accessible, expected > 0, "a zero-width clip has no reachable surface")
                // This fixture changes the actual width of the clip's frame.
                // A native presenter can still have a minimum-width viewport
                // while the enclosing zero-width surface is not hittable.
                if expected > 0 { XCTAssertEqual(viewport[2], native[2], accuracy: 1) }
                XCTAssertFalse(lazy.isWaitingForViewport)
                XCTAssertEqual(lazy.span, firstSpan)
                XCTAssertEqual(scroll.scroller.standing.offset.y, start, accuracy: 1)
                XCTAssertEqual(lazy.mounted.mapValues { $0.view.number }, mounted)
                XCTAssertFalse(lazy.cells.built.isEmpty)
            }
        }
    }
}
