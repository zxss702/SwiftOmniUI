// SPDX-FileCopyrightText: 2026 Pawe? Krzywdzi?ski and Contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
@_spi(Host) @testable import SwiftOmniUICore
import XCTest

final class ScrollPositionTests: XCTestCase {
    func testPublicConstructorsAndTypedIdentity() {
        let empty = ScrollPosition()
        XCTAssertNil(empty.edge)
        XCTAssertNil(empty.point)
        XCTAssertFalse(empty.isPositionedByUser)
        let id = UUID()
        var position = ScrollPosition(idType: UUID.self)
        position.scrollTo(id: id, anchor: .center)
        XCTAssertEqual(position.viewID(type: UUID.self), id)
        XCTAssertNil(position.viewID(type: String.self))
        position.scrollTo(edge: .bottom)
        XCTAssertEqual(position.edge, .bottom)
        XCTAssertNil(position.viewID)
        let previous = position
        position.scrollTo(edge: .bottom)
        XCTAssertNotEqual(position, previous, "a repeated command must reach the new content extent")
    }

    func testPointAndSingleAxisRequestsReplaceThePreviousDestination() {
        var position = ScrollPosition(idType: String.self, point: CGPoint(x: 20, y: 30))
        XCTAssertEqual(position.point, CGPoint(x: 20, y: 30))
        position.scrollTo(x: 50)
        XCTAssertEqual(position.x, 50)
        XCTAssertNil(position.y)
        XCTAssertNil(position.point)
        position.scrollTo(y: 80)
        XCTAssertNil(position.x)
        XCTAssertEqual(position.y, 80)
        position.scrollTo(x: 10, y: 90)
        XCTAssertEqual(position.point, CGPoint(x: 10, y: 90))
        position.scrollTo(id: "row")
        XCTAssertNil(position.point)
        XCTAssertEqual(position.viewID(type: String.self), "row")
    }

    @MainActor
    func testScrollGeometryComputesBoundsVisibleRectAndAttachesHandler() {
        var insets = EdgeInsets(0)
        insets.top = 10
        insets.left = 8
        insets.bottom = 12
        insets.right = 4
        let geometry = ScrollGeometry(
            contentOffset: CGPoint(x: 20, y: 30),
            contentSize: CGSize(width: 400, height: 600),
            contentInsets: insets,
            containerSize: CGSize(width: 240, height: 180)
        )
        XCTAssertEqual(geometry.visibleRect, CGRect(x: 20, y: 30, width: 240, height: 180))
        XCTAssertEqual(geometry.bounds, CGRect(x: -8, y: -10, width: 412, height: 622))

        let view = ScrollView(.horizontal) { Text("item") }
            .onScrollGeometryChange(for: Double.self) { $0.containerSize.width } action: { _, _ in }
        XCTAssertNotNil(view.node.events[ScrollViewContract.scrollGeometryChanged.token])
    }

    /// A tile refresh changes the action, but the mounted scroller is still
    /// waiting for the stop that belongs to the interaction already reported.
    @MainActor
    func testScrollPhaseAndGeometrySurviveARefreshOfTheSameScroller() throws {
        let renders = Renders()
        var calls: [(caption: String, old: ScrollPhase, new: ScrollPhase, rect: CGRect)] = []

        func render(_ caption: String) -> HostPatch {
            renders.render(ScrollView(.horizontal) { Text(caption) }
                .onScrollPhaseChange { old, new, context in
                    calls.append((caption, old, new, context.geometry.visibleRect))
                }.node)
        }

        func scroller(_ patch: HostPatch) -> HostPatch? {
            if patch.type == .scrollView { return patch }
            return patch.children.lazy.compactMap(scroller).first
        }

        let first = try XCTUnwrap(scroller(render("first tile")))
        let geometry = try XCTUnwrap(first.events?[.scrollGeometryChanged])
        let offset = try XCTUnwrap(first.events?[.scrollXChanged])
        let stop = try XCTUnwrap(first.events?[.scrollStopped])
        XCTAssertTrue(renders.fire(geometry, with: [.numbers([40, 15, 600, 400, 0, 0, 0, 0, 240, 180])]))
        XCTAssertTrue(renders.fire(offset, with: [.number(40)]))
        XCTAssertEqual(calls.map { $0.new }, [.interacting])

        let refreshed = try XCTUnwrap(scroller(render("next tile")))
        XCTAssertEqual(refreshed.id, first.id)
        XCTAssertFalse(refreshed.replace)
        XCTAssertTrue(renders.fire(stop), "the host still holds the same stop handler")

        XCTAssertEqual(calls.map { $0.caption }, ["first tile", "next tile"])
        XCTAssertEqual(calls.map { $0.old }, [.idle, .interacting])
        XCTAssertEqual(calls.map { $0.new }, [.interacting, .idle])
        let visible = CGRect(x: 40, y: 15, width: 240, height: 180)
        XCTAssertEqual(calls.map { $0.rect }, [visible, visible])
    }
}

