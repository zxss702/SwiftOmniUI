// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

private struct OffsetParameterLayout: Layout {
    typealias Cache = Void
    let offset: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
        proposal.replacingUnspecifiedDimensions(by: Size(width: 240, height: 160))
    }

    func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for subview in subviews {
            subview.place(at: Point(bounds.x + offset, bounds.y),
                          proposal: ProposedViewSize(width: 40, height: 32))
        }
    }
}

private enum OffsetTag: LayoutValueKey {
    static let defaultValue = 0.0
}

private struct OffsetTaggedChild: View {
    let offset: State<Double?>

    var body: some View {
        var content = ModifiedContent(node: Rectangle().frame(width: 40, height: 32).id("tagged-child").node)
        if let offset = offset.wrappedValue {
            content = content.layoutValue(key: OffsetTag.self, value: offset)
        }
        return content
    }
}

private struct OffsetTagLayout: Layout {
    typealias Cache = Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
        proposal.replacingUnspecifiedDimensions(by: Size(width: 240, height: 80))
    }

    func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for subview in subviews {
            subview.place(at: Point(bounds.x + subview[OffsetTag.self], bounds.y),
                          proposal: ProposedViewSize(width: 40, height: 32))
        }
    }
}

final class WinUICustomLayoutUpdatesTests: XCTestCase {
    func testChildLayoutValueChangesMoveTheRetainedViewWithoutRefreshingItsSibling() throws {
        try onUIThread {
            let offset = State<Double?>(wrappedValue: nil)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack {
                    OffsetTagLayout {
                        OffsetTaggedChild(offset: offset).id("tagged-child")
                    }.id("tag-owner")
                    OffsetTagLayout {
                        Rectangle().frame(width: 40, height: 32).id("other-child")
                    }.id("other-owner")
                }
            }
            let owner = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("tag-owner")))
            let sibling = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("other-owner")))
            let custom = try XCTUnwrap(host.views(WinUICustomLayoutView.self).first { $0.sourceElement === owner })
            let child = try XCTUnwrap(host.view(id: .manual("tagged-child")))
            let siblingRevision = sibling.customLayoutRevision
            let originalBox = try XCTUnwrap(CoreLink().customLayout(for: owner.id))
            var ownerRevision = owner.customLayoutRevision

            let values: [Double?] = [24, 96, nil]
            for next in values {
                offset.wrappedValue = next
                host.runtime.pump.turn()
                host.layOut()
                XCTAssertTrue(host.views(WinUICustomLayoutView.self).contains { $0 === custom })
                XCTAssertTrue(host.view(id: .manual("tagged-child")) === child)
                XCTAssertTrue(CoreLink().customLayout(for: owner.id) === originalBox)
                XCTAssertGreaterThan(owner.customLayoutRevision, ownerRevision)
                XCTAssertEqual(sibling.customLayoutRevision, siblingRevision)
                XCTAssertEqual(child.placedFrame.x, next ?? OffsetTag.defaultValue, accuracy: 1)
                XCTAssertEqual(child.laidOutFrame.width, 40, accuracy: 1)
                XCTAssertEqual(child.laidOutFrame.height, 32, accuracy: 1)
                ownerRevision = owner.customLayoutRevision
            }
        }
    }

    func testLayoutParameterChangesMoveAnUnchangedNativeChild() throws {
        try onUIThread {
            let offset = State(wrappedValue: 10.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                OffsetParameterLayout(offset: offset.wrappedValue) {
                    Rectangle().frame(width: 40, height: 32).id("child")
                }.frame(width: 240, height: 160).id("layout")
            }
            let layout = try XCTUnwrap(host.views(WinUICustomLayoutView.self).first)
            let child = try XCTUnwrap(host.view(id: .manual("child")))
            XCTAssertEqual(child.placedFrame.x, 10, accuracy: 1)

            for next in [80.0, 20, 120] {
                offset.wrappedValue = next
                host.runtime.pump.turn()
                host.layOut()
                XCTAssertTrue(host.views(WinUICustomLayoutView.self).first === layout)
                XCTAssertTrue(host.view(id: .manual("child")) === child)
                XCTAssertEqual(child.placedFrame.x, next, accuracy: 1)
                XCTAssertEqual(child.laidOutFrame.width, 40, accuracy: 1)
                XCTAssertEqual(child.laidOutFrame.height, 32, accuracy: 1)
            }
        }
    }
}

private struct PriorityObservingLayout: Layout {
    typealias Cache = Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
        Size(width: 200, height: 44)
    }

    func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for child in subviews {
            child.place(at: Point(bounds.x + 40 * child.priority, bounds.y),
                        proposal: ProposedViewSize(width: 30, height: 30))
        }
    }
}

final class WinUIPriorityRenderingTests: XCTestCase {
    func testChangingChildPriorityMovesItsRetainedNativeControl() throws {
        try onUIThread {
            let priority = State(wrappedValue: 0.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                PriorityObservingLayout {
                    Button("Go").layoutPriority(priority.wrappedValue).id("priority-child")
                }.id("priority-owner")
            }
            let owner = try XCTUnwrap(host.view(id: .manual("priority-owner")))
            let child = try XCTUnwrap(host.view(id: .manual("priority-child")))
            XCTAssertEqual(child.origin.x - owner.origin.x, 0, accuracy: 0.5)
            XCTAssertTrue(child.isAttached)
            priority.wrappedValue = 1.0
            host.settle { abs((child.origin.x - owner.origin.x) - 40) < 0.5 }
            XCTAssertTrue(host.view(id: .manual("priority-child")) === child)
            XCTAssertEqual(child.origin.x - owner.origin.x, 40, accuracy: 0.5)
        }
    }
}

final class WinUILayoutClippingCoordinatesTests: XCTestCase {
    func testAHorizontalOverflowClipsWithoutHidingTheInterior() throws {
        try onUIThread {
            let clips = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack(alignment: .leading) {
                    ZStack(alignment: .topLeading) {
                        var holder = VStack(alignment: .leading) {
                            Rectangle().fill(.red).frame(width: 20, height: 20)
                                .offset(x: 30, y: 0).id("clip-source")
                        }.id("clip-holder")
                        let _ = holder.node.write(VisualElementContract.width, 40)
                        let _ = holder.node.write(VisualElementContract.height, 40)
                        let _ = holder.node.write(ViewContract.horizontalAlignment, .start)
                        let _ = holder.node.write(ViewContract.verticalAlignment, .start)
                        let _ = holder.node.write(LayoutContract.clipsContent, clips.wrappedValue)
                        holder
                    }
                    .frame(width: 100, height: 100, alignment: .topLeading)
                    .id("clip-room")
                }
            }
            let room = try XCTUnwrap(host.view(id: .manual("clip-room")))
            let holder = try XCTUnwrap(host.view(id: .manual("clip-holder")))
            let source = try XCTUnwrap(host.view(id: .manual("clip-source")))
            host.frame()

            let holderBounds = holder.laidOutFrame
            let sourceBounds = source.laidOutFrame
            let right = holder.origin.x + holderBounds.width
            let sourceRight = source.origin.x + sourceBounds.width
            let minY = max(source.origin.y, holder.origin.y)
            let maxY = min(source.origin.y + sourceBounds.height, holder.origin.y + holderBounds.height)
            // Assert the fixture actually straddles one edge; invalid placement
            // cannot turn a transparent sample into a successful clip.
            XCTAssertGreaterThan(right - source.origin.x, 2)
            XCTAssertGreaterThan(sourceRight - right, 2)
            XCTAssertGreaterThan(maxY - minY, 2)
            let y = (minY + maxY) / 2 - room.origin.y
            let points = [(right - 3 - room.origin.x, y), (right + 3 - room.origin.x, y)]
            let before = room.pixels(at: points)
            XCTAssertNotEqual(before[0] >> 24, 0)
            XCTAssertEqual(before[0], before[1], "the same solid source is visible on both sides before clipping")

            clips.wrappedValue = true
            host.step()
            host.frame()
            let after = room.pixels(at: points)
            XCTAssertEqual(after[0], before[0], "the interior paint must remain unchanged")
            XCTAssertEqual(after[1] >> 24, 0, "only the overflow is cut")
        }
    }
}
