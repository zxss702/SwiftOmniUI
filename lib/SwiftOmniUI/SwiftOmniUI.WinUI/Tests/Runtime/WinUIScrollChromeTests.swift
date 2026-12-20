//
//  WinUIScrollChromeTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUIScrollChromeTests: XCTestCase {
    func testHeaderRulerAndBootstrapKeepNativeSurfacesWithoutChangingLayoutOnScroll() throws {
        try onUIThread {
            let position = State(wrappedValue: ScrollPosition())
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack(spacing: 0) {
                    Color.clear.frame(width: 300, height: 24)
                        .overlay(alignment: .topLeading) {
                            Grid {
                                Text("Header").frame(width: 300, height: 24)
                            }
                            .setValue(GridContract.scrollHeader, "chrome")
                            .offset(x: 512)
                            .id("header")
                        }
                        .clipped()
                    ScrollView([.horizontal, .vertical]) {
                        Color.clear.frame(width: 950, height: 800)
                            .overlay(alignment: .topLeading) {
                                Grid {
                                    Text("Ruler").frame(width: 50, height: 32)
                                }
                                    .setValue(GridContract.scrollRuler, "chrome")
                                    .id("ruler")
                            }
                            .overlay(alignment: .topLeading) {
                                Grid {
                                    Text("Bootstrap").frame(width: 75, height: 32)
                                }
                                .setValue(GridContract.scrollBootstrap, "chrome")
                                .id("bootstrap")
                            }
                    }
                    .setValue(ScrollViewContract.scrollChrome, "chrome")
                    .scrollPosition(position.projectedValue)
                    .frame(width: 300, height: 200)
                }
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let header = try XCTUnwrap(host.view(id: .manual("header")) as? WinUIGridView)
            let ruler = try XCTUnwrap(host.view(id: .manual("ruler")) as? WinUIGridView)
            let bootstrap = try XCTUnwrap(host.view(id: .manual("bootstrap")) as? WinUIGridView)
            let tree = try XCTUnwrap(host.runtime.tree.root)
            XCTAssertEqual(tree.first(id: .manual("header"))?.value(GridContract.scrollHeader.token)?.string, "chrome")
            XCTAssertEqual(tree.first(id: .manual("ruler"))?.value(GridContract.scrollRuler.token)?.string, "chrome")
            XCTAssertEqual(tree.first(id: .manual("bootstrap"))?.value(GridContract.scrollBootstrap.token)?.string, "chrome")
            host.settle {
                scroll.scroller.standing.reach.x > 600 && header.isAttached && ruler.isAttached && bootstrap.isAttached
            }
            XCTAssertFalse(header.isLayoutOnly)
            XCTAssertFalse(ruler.isLayoutOnly)
            XCTAssertFalse(bootstrap.isLayoutOnly)
            let headerFrame = try XCTUnwrap(header.placedFrame)
            let rulerFrame = try XCTUnwrap(ruler.placedFrame)
            let bootstrapFrame = try XCTUnwrap(bootstrap.placedFrame)

            position.wrappedValue.scrollTo(point: .init(x: 512, y: 110))
            host.settle { abs(scroll.scroller.standing.offset.x - 512) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.x, 512, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 110, accuracy: 0.5)
            XCTAssertEqual(header.placedFrame, headerFrame)
            XCTAssertEqual(ruler.placedFrame, rulerFrame)
            XCTAssertEqual(bootstrap.placedFrame, bootstrapFrame)
        }
    }

    func testPinnedChromeAndDocumentKeepTheirPixelsAcrossBootstrapHandoff() throws {
        try onUIThread {
            let bootstrapping = State(wrappedValue: true)
            let position = State(wrappedValue: ScrollPosition())
            let host = WinUIRenderer.running(reducesMotion: true) {
                let preparing = bootstrapping.wrappedValue
                return Color.black.frame(width: 340, height: 224)
                    .overlay(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            Grid {
                                Color("#FF0000").frame(width: 340, height: 24)
                            }
                            .modified { if !preparing { $0.write(GridContract.scrollHeader, "chrome") } }
                            .frame(width: 340, height: 24, alignment: .topLeading)
                            .offset(x: preparing ? 0 : 512)
                            .frame(width: 300, height: 24, alignment: .topLeading)
                            .clipped()

                            ScrollView([.horizontal, .vertical]) {
                                Grid {
                                    Color.clear.frame(width: 950, height: 800)
                                        .overlay(alignment: .topLeading) {
                                            Color(preparing ? "#0000FF" : "#00FFFF")
                                                .frame(width: 155, height: 140)
                                                .offset(x: preparing ? 45 : 557, y: preparing ? 35 : 145)
                                        }
                                        .overlay(alignment: .topLeading) {
                                            Grid {
                                                Color("#00FF00").frame(width: 24, height: 180).clipped()
                                            }
                                            .modified { if !preparing { $0.write(GridContract.scrollRuler, "chrome") } }
                                            .frame(width: 24, height: 180, alignment: .topLeading)
                                            .offset(y: preparing ? 0 : 110)
                                        }
                                        .clipped()
                                }
                                .modified { if preparing { $0.write(GridContract.scrollBootstrap, "chrome") } }
                            }
                            .setValue(ScrollViewContract.scrollChrome, "chrome")
                            .scrollPosition(position.projectedValue)
                            .scrollDisabled(preparing)
                            .scrollIndicators(.hidden)
                            .frame(width: 300, height: 200)
                        }
                    }
                    .id("chrome-pixels")
            }
            let window = try XCTUnwrap(host.window)
            let restore = try WinUITestHost.raiseForPresentedPixels(window)
            defer { restore() }
            let root = try XCTUnwrap(host.view(id: .manual("chrome-pixels")))
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            // The last two samples straddle the fixed header viewport edge.
            let points: [(Double, Double)] = [(10, 12), (10, 80), (100, 80), (295, 12), (315, 12)]
            let projected: [UInt32] = [0xFFFF_0000, 0xFF00_FF00, 0xFF00_00FF, 0xFFFF_0000, 0xFF00_0000]
            host.settle { scroll.scroller.standing.reach.x > 600 && root.presentedPixels(at: points, in: window) == projected }
            XCTAssertEqual(root.presentedPixels(at: points, in: window), projected)

            position.wrappedValue.scrollTo(point: .init(x: 512, y: 110))
            host.settle { abs(scroll.scroller.standing.offset.x - 512) < 0.5 && abs(scroll.scroller.standing.offset.y - 110) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.x, 512, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 110, accuracy: 0.5)
            host.step()
            host.settle { root.presentedPixels(at: points, in: window) == projected }
            XCTAssertEqual(root.presentedPixels(at: points, in: window), projected)

            // Change the document color to distinguish the handoff from stale bootstrap pixels.
            bootstrapping.wrappedValue = false
            let aligned: [UInt32] = [0xFFFF_0000, 0xFF00_FF00, 0xFF00_FFFF, 0xFFFF_0000, 0xFF00_0000]
            host.settle { root.presentedPixels(at: points, in: window) == aligned }
            XCTAssertEqual(root.presentedPixels(at: points, in: window), aligned)

            position.wrappedValue.scrollTo(point: .init(x: 560, y: 130))
            let scrolled: [UInt32] = [0xFFFF_0000, 0xFF00_FF00, 0xFF00_FFFF, 0xFF00_0000, 0xFF00_0000]
            host.settle { root.presentedPixels(at: points, in: window) == scrolled }
            XCTAssertEqual(scroll.scroller.standing.offset.x, 560, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 130, accuracy: 0.5)
            XCTAssertEqual(root.presentedPixels(at: points, in: window), scrolled)
        }
    }

    func testOffsetDocumentKeepsPaintedTilesAfterHorizontalScroll() throws {
        try onUIThread {
            let position = State(wrappedValue: ScrollPosition())
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView([.horizontal, .vertical]) {
                    Color.clear.frame(width: 3600, height: 1800)
                        .overlay(alignment: .topLeading) {
                            Grid {
                                Color("#FF0000").frame(width: 240, height: 240)
                            }
                            .frame(width: 2400, height: 1200, alignment: .topLeading)
                            .offset(x: 1600, y: 400)
                            .id("offset-tile")
                        }
                }
                .scrollPosition(position.projectedValue)
                .scrollIndicators(.hidden)
                .frame(width: 320, height: 240)
                .id("offset-scroll")
            }
            let window = try XCTUnwrap(host.window)
            let restore = try WinUITestHost.raiseForPresentedPixels(window)
            defer { restore() }
            let root = try XCTUnwrap(host.view(id: .manual("offset-scroll")))
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            position.wrappedValue.scrollTo(point: .init(x: 1600, y: 400))
            host.settle {
                abs(scroll.scroller.standing.offset.x - 1600) < 0.5
                    && abs(scroll.scroller.standing.offset.y - 400) < 0.5
            }
            host.step()
            let points: [(Double, Double)] = [(40, 40), (120, 80)]
            let red: [UInt32] = [0xFFFF_0000, 0xFFFF_0000]
            host.settle { root.presentedPixels(at: points, in: window) == red }
            XCTAssertEqual(
                root.presentedPixels(at: points, in: window), red,
                "an offset document must keep its painted tiles in the scrolled viewport: \(root.presentedPixels(at: points, in: window))"
            )
        }
    }
}
