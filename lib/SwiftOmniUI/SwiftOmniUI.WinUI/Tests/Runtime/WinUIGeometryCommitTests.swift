// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

@MainActor private final class GeometryCommitProbe: WinUIView {
    var commits: [Rect] = []
    init() { super.init { swiftomniui_winui_panel_make($0) } }
    override func commitGeometry(in bounds: Rect) { commits.append(bounds) }
}

@MainActor private final class NativeMeasurementProbe: WinUILayoutView {
    var reportedHeight = 40.0
    private(set) var lastContentSize: LayoutSize?
    override func contentSize(width: Double?) -> LayoutSize {
        let size = LayoutSize(width: width ?? 240, height: reportedHeight)
        lastContentSize = size
        return size
    }
}

final class WinUIGeometryCommitTests: XCTestCase {
    func testAnimationSamplesDoNotDrawAtAnUncommittedNativeSize() {
        onUIThread {
            let view = GeometryCommitProbe()
            let first = Rect(0, 0, 240, 40), next = Rect(0, 0, 240, 128)
            view.prepareMeasure(width: first.width, height: first.height)
            view.withNativeArrange { view.layout(first) }
            XCTAssertEqual(view.commits, [first])
            XCTAssertEqual(view.committedFrame, first)

            view.placedFrame = next
            XCTAssertEqual(view.placedFrame, next, "the animator retains its current sample")
            XCTAssertEqual(view.committedFrame, first)
            XCTAssertEqual(view.commits, [first], "sampling is not a drawing commit")
            var brushSizes: [LayoutSize] = []
            view.paint("probe", followsSize: true) { brushSizes.append($0) }
            XCTAssertEqual(brushSizes, [LayoutSize(width: 240, height: 40)])

            view.prepareMeasure(width: next.width, height: next.height)
            view.withNativeArrange { view.layout(next) }
            XCTAssertEqual(view.committedFrame, next)
            XCTAssertEqual(view.commits, [first, next])
            XCTAssertEqual(brushSizes.last, LayoutSize(width: 240, height: 128))
            view.withNativeArrange { view.layout(next) }
            XCTAssertEqual(brushSizes.count, 2, "an unchanged allocation does not repaint size-dependent brushes")
        }
    }

    func testNativeOwnedLayoutCommitsItsOwnGeometryOnTheFirstArrange() {
        onUIThread {
            let layout = NativeMeasurementProbe()
            var brushes: [LayoutSize] = []
            layout.paint("probe", followsSize: true) { brushes.append($0) }
            let revision = layout.measurementRevision
            layout.arrange(width: 300, height: 200)
            XCTAssertEqual(layout.committedFrame, Rect(0, 0, 300, 200))
            XCTAssertEqual(brushes.last, LayoutSize(width: 300, height: 200))
            layout.arrange(width: 600, height: 200)
            XCTAssertEqual(brushes.last, LayoutSize(width: 600, height: 200))
            XCTAssertEqual(layout.measurementRevision, revision,
                           "a committed allocation is output, not another content invalidation")
        }
    }

    func testNativeOwnedDrawingCommitsBeforeItsNativeChildrenAreArranged() {
        onUIThread {
            let view = GeometryCommitProbe()
            view.prepareMeasure(width: 240, height: 80)
            swiftomniui_winui_arrange(view.handle, 0, 0, 240, 80)
            XCTAssertEqual(view.committedFrame, Rect(0, 0, 240, 80))
            XCTAssertEqual(view.commits, [Rect(0, 0, 240, 80)])
        }
    }

    func testAllocationMeasurementsDoNotPublishAnotherContentInvalidation() {
        onUIThread {
            let parent = WinUIStackView(axis: .vertical)
            let child = NativeMeasurementProbe()
            parent.setItems([WinUILayoutItem(view: child)])
            WinUIDoorbell.commitPending()

            @MainActor func place(_ height: Double) {
                let frame = Rect(0, 0, 240, height)
                child.prepareMeasure(width: frame.width, height: frame.height)
                parent.withNativeArrange { child.layout(frame) }
                WinUIDoorbell.commitPending()
                XCTAssertEqual(child.committedFrame, frame)
                XCTAssertEqual(child.laidOutFrame.width, frame.width)
                XCTAssertEqual(child.laidOutFrame.height, frame.height)
                XCTAssertTrue(child.placingLayout === parent)
                XCTAssertEqual(child.lastContentSize, LayoutSize(width: 240, height: 40))
            }

            place(40)
            let revisions = [parent.measurementRevision, child.measurementRevision]
            for height in [54.0, 84, 112, 128, 84, 40] {
                place(height)
                XCTAssertEqual([parent.measurementRevision, child.measurementRevision], revisions)
            }

            // A real intrinsic edit discovered at the same native proposal
            // is not a new allocation. Both cached natural sizes must change.
            child.prepareMeasure(width: 240, height: 128)
            WinUIDoorbell.commitPending()
            XCTAssertEqual([parent.measurementRevision, child.measurementRevision], revisions)
            child.reportedHeight = 84
            swiftomniui_winui_invalidate_measure(child.layoutHandle)
            child.prepareMeasure(width: 240, height: 128)
            WinUIDoorbell.commitPending()
            XCTAssertEqual(child.lastContentSize, LayoutSize(width: 240, height: 84))
            let contentChange = revisions.map { $0 + 1 }
            XCTAssertEqual([parent.measurementRevision, child.measurementRevision], contentChange)
            XCTAssertEqual(child.committedFrame, Rect(0, 0, 240, 40), "measuring an edit does not commit its allocation")
            child.prepareMeasure(width: 240, height: 128)
            WinUIDoorbell.commitPending()
            XCTAssertEqual([parent.measurementRevision, child.measurementRevision], contentChange)
        }
    }
}
