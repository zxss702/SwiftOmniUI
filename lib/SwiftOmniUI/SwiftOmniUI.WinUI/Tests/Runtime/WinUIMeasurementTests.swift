//
//  WinUIMeasurementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest
import CSwiftOmniUIWinUI

/// Counts actual arithmetic work, including work re-entered through XAML's MeasureOverride.
private final class CountedMeasureLayout: WinUILayoutView {
    override var hasNativeProposals: Bool { true }
    var extent = 40.0
    var calls: [Double?: Int] = [:]
    var arrangements = 0
    var invalidations = 0
    var nativeInvalidations = 0

    override func invalidateNativeMeasure() {
        nativeInvalidations += 1
        super.invalidateNativeMeasure()
    }

    override func invalidateOwnMeasurements() {
        invalidations += 1
        super.invalidateOwnMeasurements()
    }

    override func arrange(in bounds: Rect) { arrangements += 1 }

    override func contentSize(width: Double?) -> LayoutSize {
        calls[width, default: 0] += 1
        return LayoutSize(width: width ?? 80, height: extent)
    }
}

/// Simulates a streamed native child whose proposal changes again before the
/// enclosing Measure pass can observe a stable dependency revision.
private final class ContinuouslyDirtyPreparationLayout: WinUILayoutView {
    var preparations = 0

    override func prepareMeasure(width: Double, height: Double? = nil) {
        super.prepareMeasure(width: width, height: height)
        preparations += 1
        measurementRevision &+= 1
    }
}

/// Lets a real XAML ArrangeOverride ask a descendant for a new measurement.
private final class NativeArrangementMeasureProbe: WinUILayoutView {
    var onArrange: ((Rect) -> Void)?

    override func contentSize(width: Double?) -> LayoutSize {
        LayoutSize(width: width ?? 400, height: 240)
    }

    override func arrange(in bounds: Rect) { onArrange?(bounds) }
}

/// Records the proposals delivered through the same panel callbacks as an
/// authored layout, without replacing the native Measure entry point.
private final class NativeProposalMeasureProbe: WinUILayoutView {
    override var contentSizeDependsOnHeight: Bool { true }
    var proposals: [ProposedViewSize] = []
    var onMeasure: ((ProposedViewSize) -> Void)?

    override func contentSize(proposal: ProposedViewSize) -> LayoutSize {
        proposals.append(proposal)
        onMeasure?(proposal)
        return LayoutSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 80,
                          height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 40)
    }
}

private final class NativeOwnedArrangeProbe: WinUISingleChildView {
    var finiteMeasurements = 0

    override func measure(width: Double, height: Double) -> LayoutSize {
        if width.isFinite, height.isFinite { finiteMeasurements += 1 }
        return super.measure(width: width, height: height)
    }
}

private final class DistinctProposalTestLayout: Layout, @unchecked Sendable {
    typealias Cache = Void
    var proposals: [ProposedViewSize] = []

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
        proposals.append(proposal)
        return proposal == .infinity ? Size(width: 180, height: 140) : Size(width: 80, height: 40)
    }

    func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {}
}

/// Words `depth` grids deep, each grid with words and a stack of its own beside them.
@MainActor
private func nest(_ depth: Int, _ words: String) -> Node {
    guard depth > 0 else { return Text(words).padding(2).node }

    return Grid {
        nest(depth - 1, words)
        Text("beside \(depth)").gridRow(1)
        VStack {
            Text("a \(depth)")
            Text("b \(depth)")
        }
        .gridColumn(1)
    }
    .rows(.auto, .auto)
    .columns(.auto, .fill)
    .padding(2)
    .node
}

final class WinUIMeasurementTests: XCTestCase {
    func testExistingBackgroundColourChangesDoNotRearrangeContent() {
        onUIThread {
            let panel = CountedMeasureLayout()
            // An alpha-zero fill deliberately has no painted native box.
            panel.setBackground(Color("#0000FF").propValue)
            WinUITestHost.window.show(panel)
            defer { WinUITestHost.window.show(nil) }
            WinUITestHost.pump()
            swiftomniui_winui_update_layout(panel.handle)
            XCTAssertEqual(panel.pixels(at: [(10, 10)]), [0xFF00_00FF])
            let arrangements = panel.arrangements
            let revision = panel.measurementRevision
            let box = panel.boxView
            XCTAssertNotNil(box)
            panel.setBackground(Color("#FF0000").propValue)
            swiftomniui_winui_update_layout(panel.handle)
            XCTAssertEqual(panel.arrangements, arrangements)
            XCTAssertEqual(panel.measurementRevision, revision)
            XCTAssertTrue(panel.boxView === box)
            XCTAssertEqual(panel.pixels(at: [(10, 10)]), [0xFFFF_0000])
        }
    }

    func testOnePatchInvalidatesSharedAncestorsOnceAcrossDifferentElements() throws {
        try onUIThread {
            let fresh = CountedMeasureLayout()
            ProgramWrite.perform {
                fresh.extent = 55
                fresh.invalidateMeasurements()
                // An arithmetic read must not be mistaken for native Measure.
                XCTAssertEqual(fresh.naturalSize(width: 160).height, 55)
                fresh.extent = 65
                fresh.invalidateMeasurements()
            }
            XCTAssertEqual(fresh.nativeInvalidations, 0)
            XCTAssertEqual(fresh.naturalSize(width: 160).height, 65)
            fresh.prepareMeasure(width: 160)
            XCTAssertEqual(fresh.desiredSize.height, 65)
            let before = fresh.nativeInvalidations
            ProgramWrite.perform {
                fresh.extent = 95
                fresh.invalidateMeasurements()
                fresh.invalidateMeasurements()
            }
            XCTAssertEqual(fresh.nativeInvalidations, before + 1)
            fresh.prepareMeasure(width: 160)
            XCTAssertEqual(fresh.desiredSize.height, 95)

            // Native controls keep invalidation even before an explicit SOUI
            // measurement: their templates may already have measured them.
            XCTAssertTrue(WinUILabelView().requiresNativeMeasureInvalidation)
            let host = WinUIRenderer.running {
                VStack { Text("First").id("first"); Text("Second").id("second") }
            }
            host.layOut()
            let first = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("first")))
            let second = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("second")))
            let stack = try XCTUnwrap(host.views(WinUIStackView.self).first)
            let revision = stack.measurementRevision
            ProgramWrite.perform {
                first.winUI.invalidateMeasurements()
                second.winUI.invalidateMeasurements()
                XCTAssertEqual(stack.measurementRevision, revision + 1)
            }
            XCTAssertEqual(stack.measurementRevision, revision + 1)
        }
    }

    func testMeasurementBetweenWritesRearmsInvalidationInTheSameBatch() {
        onUIThread {
            // A fixed-size ancestor can read its cache without consulting the
            // child. That read must still reopen the child's propagation path.
            let leaf = CountedMeasureLayout()
            let branch = CountedMeasureLayout()
            let root = CountedMeasureLayout()
            branch.setItems([WinUILayoutItem(view: leaf)])
            root.setItems([WinUILayoutItem(view: branch)])
            let before = root.invalidations
            ProgramWrite.perform {
                leaf.invalidateMeasurements()
                leaf.invalidateMeasurements()
                XCTAssertEqual(root.invalidations, before + 1)
                _ = root.naturalSize(width: 320)
                leaf.invalidateMeasurements()
                XCTAssertEqual(root.invalidations, before + 2)
                let other = CountedMeasureLayout()
                branch.placingLayout = other
                let moved = other.invalidations
                leaf.invalidateMeasurements()
                XCTAssertEqual(other.invalidations, moved + 1,
                               "a reparent must not retain a completed walk of the old ancestry")
            }
            let child = CountedMeasureLayout()
            let parent = WinUIStackView(axis: .vertical)
            parent.setItems([WinUILayoutItem(view: child)])
            XCTAssertEqual(parent.naturalSize(width: 320).height, 40)
            let revision = parent.measurementRevision
            ProgramWrite.perform {
                child.extent = 60
                child.invalidateMeasurements()
                child.invalidateMeasurements()
                XCTAssertEqual(parent.measurementRevision, revision + 1)
                XCTAssertEqual(parent.naturalSize(width: 320).height, 60)
                child.extent = 90
                child.invalidateMeasurements()
                XCTAssertEqual(parent.measurementRevision, revision + 2)
                XCTAssertEqual(parent.naturalSize(width: 320).height, 90)
            }
        }
    }

    func testNativePreparationDoesNotRepeatNestedContentArithmetic() {
        onUIThread {
            let stable = WinUIStackView(axis: .vertical)
            stable.setItems([WinUILayoutItem(view: CountedMeasureLayout())])
            stable.prepareMeasure(width: 320, height: 40)
            let calls = WinUILayoutView.sizings
            // Native ancestor invalidation alone must not discard unchanged
            // arithmetic. Enter through XAML, outside prepareMeasure's scope.
            swiftomniui_winui_invalidate_measure(stable.handle)
            var nativeSize = [0.0, 0.0]
            swiftomniui_winui_measure(stable.handle, 320, 40, &nativeSize)
            XCTAssertEqual(WinUILayoutView.sizings, calls)

            let label = WinUILabelView()
            label.setText("Native changes still invalidate the completed row plan")
            let row = WinUIStackView(axis: .vertical)
            row.setItems([WinUILayoutItem(view: label)])
            row.prepareMeasure(width: 160)
            let original = row.desiredSize.height
            // Change the native font without a Swift cache notification. The
            // plan must discover the new DesiredSize during child preparation.
            swiftomniui_winui_set_font(label.handle, 36, false, false, nil, -1, 0)
            swiftomniui_winui_measure(row.handle, 160, .infinity, &nativeSize)
            XCTAssertGreaterThan(nativeSize[1], original)

            let child = CountedMeasureLayout()
            var root: WinUILayoutView = child
            for _ in 0..<8 {
                let stack = WinUIStackView(axis: .vertical)
                stack.setItems([WinUILayoutItem(view: root)])
                root = stack
            }
            for width in [320.0, 120, 320, 120, 320] {
                XCTAssertEqual(root.naturalSize(width: width).height, 40)
                root.prepareMeasure(width: width)
            }
            XCTAssertEqual(child.calls[320], 1)
            XCTAssertEqual(child.calls[120], 1)
            child.extent = 80
            child.invalidateMeasurements()
            XCTAssertEqual(root.naturalSize(width: 320).height, 80)
            root.prepareMeasure(width: 320)
            XCTAssertEqual(child.calls[320], 2)
        }
    }

    func testNativePreparationReturnsWhenAStreamingChildNeverSettles() {
        onUIThread {
            let child = ContinuouslyDirtyPreparationLayout()
            let parent = WinUIStackView(axis: .vertical)
            parent.setItems([WinUILayoutItem(view: child)])

            parent.prepareMeasure(width: 320, height: 240)

            XCTAssertLessThanOrEqual(child.preparations, 32,
                                     "a native Measure pass must yield to WinUI instead of spinning forever")
            XCTAssertTrue(parent.desiredSize.width.isFinite)
            XCTAssertTrue(parent.desiredSize.height.isFinite)
        }
    }

    func testLoadedTextRefreshesNativeProposalsWithoutInvalidatingAnUnchangedView() {
        onUIThread {
            let label = WinUILabelView()
            label.setText("Unchanged words")
            let wide = label.measure(width: 280, height: nil)
            let narrow = label.measure(width: 80, height: nil)
            let revision = label.measurementRevision

            XCTAssertFalse(label.refreshMeasurementsAfterAttachment())
            XCTAssertEqual(label.measurementRevision, revision)
            WinUIView.arranging += 1
            XCTAssertEqual(label.measure(width: 280, height: nil), wide)
            XCTAssertEqual(label.measure(width: 80, height: nil), narrow)
            WinUIView.arranging -= 1

            // A native change at Loaded invalidates XAML's layout but does
            // not run Swift's property-change path, which clears proposals.
            swiftomniui_winui_text_set_text(label.handle, "Words that now occupy several lines in the narrow proposal")
            XCTAssertTrue(label.refreshMeasurementsAfterAttachment())
            XCTAssertEqual(label.measurementRevision, revision + 1)
            WinUIView.arranging += 1
            XCTAssertNotEqual(label.measure(width: 80, height: nil), narrow,
                              "all remembered proposals must be refreshed before a later resize")
            WinUIView.arranging -= 1
        }
    }

    func testLoadedTextInvalidatesSharedLayoutAncestorsOncePerBatch() {
        onUIThread {
            let first = WinUIStackView(axis: .vertical)
            let second = WinUIStackView(axis: .vertical)
            let root = WinUIStackView(axis: .horizontal)
            first.setItems([WinUILayoutItem(view: WinUILabelView())])
            second.setItems([WinUILayoutItem(view: WinUILabelView())])
            root.setItems([WinUILayoutItem(view: first), WinUILayoutItem(view: second)])
            let revisions = [first, second, root].map(\.measurementRevision)

            WinUILayoutView.commitAttachedTextMeasurements([first, first, second])

            XCTAssertEqual(first.measurementRevision, revisions[0] + 1)
            XCTAssertEqual(second.measurementRevision, revisions[1] + 1)
            XCTAssertEqual(root.measurementRevision, revisions[2] + 1,
                           "both changed labels share one ancestor invalidation")
        }
    }

    func testLoadedTextCallbacksCoalesceAndKeepNativeLabels() {
        onUIThread {
            let first = WinUILabelView()
            let second = WinUILabelView()
            first.setText("First")
            second.setText("Second")
            let parent = CountedMeasureLayout()
            parent.setItems([WinUILayoutItem(view: first), WinUILayoutItem(view: second)])
            let labels = [first, second]
            let proposal = 97.0
            let beforeAttachment = labels.map { label in
                XCTAssertFalse(label.isAttached)
                return label.measure(width: proposal, height: 183)
            }

            let detachedRevisions = labels.map(\.measurementRevision)

            // Model a native resource/content change at attachment without a
            // Swift property write, which would discard the proposals.
            swiftomniui_winui_text_set_text(first.handle, "First label now wraps into several lines")
            swiftomniui_winui_text_set_text(second.handle, "Second label also wraps into several lines")
            let window = WinUITestHost.window
            window.show(parent)
            defer { window.show(nil) }
            let before = parent.invalidations
            WinUITestHost.pump()
            for label in labels { XCTAssertTrue(label.isAttached) }
            WinUIDoorbell.turn()
            XCTAssertEqual(parent.invalidations, before + 1,
                           "two changed labels invalidate their shared parent once")
            for index in labels.indices {
                XCTAssertGreaterThan(labels[index].measurementRevision, detachedRevisions[index])
                XCTAssertGreaterThan(labels[index].measure(width: proposal, height: 183).height,
                                     beforeAttachment[index].height)
            }
            XCTAssertEqual(parent.attachedChildren.map(ObjectIdentifier.init), labels.map(ObjectIdentifier.init))

            let settled = parent.invalidations
            for label in labels {
                label.nativeTextLoaded()
                label.nativeTextLoaded()
            }
            WinUIDoorbell.turn()
            XCTAssertEqual(parent.invalidations, settled,
                           "repeated Loaded callbacks cannot invalidate unchanged labels")
        }
    }

    func testAPropertyInvalidatesEachMountedAndPlacingAncestorOnce() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                ScrollView {
                    VStack { HStack { VStack { Text("File") } } }
                }
                .frame(width: 320, height: 240)
            }
            let text = try XCTUnwrap(host.runtime.tree.root?.first(type: .text))
            let layouts = host.views(WinUILayoutView.self)
            let revisions = layouts.map(\.measurementRevision)
            text.winUI.invalidateMeasurements()
            for (layout, revision) in zip(layouts, revisions) {
                XCTAssertEqual(layout.measurementRevision, revision + 1,
                               "the mounted-parent and placing-parent paths must not invalidate the same layout twice")
            }
        }
    }

    func testNativePreparationReusesArithmeticAtTheSameWidth() {
        onUIThread {
            let child = CountedMeasureLayout()
            let parent = WinUIStackView(axis: .vertical)
            parent.setItems([WinUILayoutItem(view: child)])
            let revision = child.measurements.revision

            let size = parent.naturalSize(width: 320)
            XCTAssertEqual(size.height, 40)
            XCTAssertEqual(child.calls[320], 1, "XAML preparation must not recompute the child's just-sized subtree")
            XCTAssertEqual(child.measurements.revision, revision, "preparation is not content invalidation")
            child.prepareMeasure(width: 320)
            child.prepareMeasure(width: 320)
            XCTAssertEqual(child.calls[320], 1)

            child.extent = 96
            child.invalidateMeasurements()
            XCTAssertEqual(parent.naturalSize(width: 320).height, 96)
            XCTAssertEqual(child.calls[320], 2, "real content changes still discard the preparation and arithmetic")
        }
    }

    func testIndependentNativeMeasurementsStillRefreshAndReportChangedContent() {
        onUIThread {
            let child = CountedMeasureLayout()
            let parent = WinUIStackView(axis: .vertical)
            parent.setItems([WinUILayoutItem(view: child)])
            XCTAssertEqual(parent.naturalSize(width: 320).height, 40)
            let revision = child.measurements.revision

            // Model a size change WinUI observed independently of a Swift property patch.
            child.extent = 96
            _ = child.measure(width: Double(320), height: Double.infinity)
            XCTAssertGreaterThan(child.measurements.revision, revision)
            XCTAssertEqual(parent.naturalSize(width: 320).height, 96, "native size changes still reach the placing parent")
            XCTAssertEqual(child.calls[320], 2)
        }
    }

    func testColdNestedLayoutsSizeEachWidthOnceBeforeNativePreparation() {
        onUIThread {
            for depth in [2, 6, 12] {
                let child = CountedMeasureLayout()
                var root: WinUILayoutView = child
                for level in 0..<depth {
                    let parent: WinUILayoutView
                    switch level % 3 {
                    case 0: parent = WinUIStackView(axis: .vertical)
                    case 1: parent = WinUIZStackView()
                    default: parent = WinUISingleChildView()
                    }
                    parent.setItems([WinUILayoutItem(view: root)])
                    root = parent
                }
                let before = WinUILayoutView.sizings
                XCTAssertEqual(root.naturalSize(width: 320).height, 40)
                XCTAssertEqual(child.calls[320], 1, "depth \(depth) must not multiply native and arithmetic work")
                XCTAssertLessThanOrEqual(WinUILayoutView.sizings - before, depth + 1)
                _ = root.naturalSize(width: 240)
                let sized = WinUILayoutView.sizings
                for width in [320.0, 240, 320, 240] { _ = root.naturalSize(width: width) }
                XCTAssertEqual(child.calls[320], 1)
                XCTAssertEqual(child.calls[240], 1)
                XCTAssertEqual(WinUILayoutView.sizings, sized, "known proposals reuse the subtree")
            }
        }
    }

    func testReturningToACachedWidthPreparesNativeTextAtThatWidth() {
        onUIThread {
            let label = WinUILabelView()
            label.setText("A cached wide proposal must restore these native words after a narrow measurement")
            label.setTextFont(size: 17, attributes: nil, family: nil)
            let layout = WinUIStackView(axis: .vertical)
            layout.setItems([WinUILayoutItem(view: label)])

            _ = layout.naturalSize(width: 320)
            layout.prepareMeasure(width: 320)
            let wide = label.desiredSize
            _ = layout.naturalSize(width: 40)
            layout.prepareMeasure(width: 40)
            XCTAssertGreaterThan(label.desiredSize.height, wide.height)

            _ = layout.naturalSize(width: 320)
            layout.prepareMeasure(width: 320)
            XCTAssertEqual(label.desiredSize, wide, "XAML retains its last proposal, not all cached natural widths")
        }
    }

    func testOpeningAndExpandingDeepLazyRowsDoesBoundedSizingWork() throws {
        try onUIThread {
            let items = State(wrappedValue: Array(0..<10_000))
            let opening = WinUILayoutView.sizings
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items.wrappedValue) { number in
                            ModifiedContent(node: nest(3, "Row \(number)"))
                        }
                        .transition(.opacity)
                    }
                }
                .frame(width: 480, height: 320)
            }
            for _ in 0..<8 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            XCTAssertLessThan(lazy.mounted.count, 80)
            // Count subtree sizings rather than wall time: a few width proposals per
            // visible layout are bounded independently of the ten-thousand-row source.
            XCTAssertLessThanOrEqual(WinUILayoutView.sizings - opening, host.views(WinUILayoutView.self).count * 12)

            let expanding = WinUILayoutView.sizings
            items.wrappedValue.insert(contentsOf: [10_000, 10_001], at: 2)
            for _ in 0..<8 { host.step() }
            XCTAssertLessThan(lazy.mounted.count, 80)
            XCTAssertLessThanOrEqual(WinUILayoutView.sizings - expanding, host.views(WinUILayoutView.self).count * 12)
            let settled = WinUILayoutView.sizings
            for _ in 0..<4 { host.step() }
            XCTAssertEqual(WinUILayoutView.sizings, settled, "the native layout must settle after expansion")
        }
    }

    func testArrangementUsesTheMeasurementForTheRequestedWidth() {
        onUIThread {
            let label = WinUILabelView()
            label.setText("Animate me")
            label.setTextFont(size: 17, attributes: nil, family: nil)
            let ancestor = NativeArrangementMeasureProbe()
            ancestor.setItems([WinUILayoutItem(view: label)])
            let unconstrained = label.measure(width: nil, height: nil)
            let wide = label.measure(width: 400, height: nil)
            let narrow = label.measure(width: 40, height: nil)
            XCTAssertGreaterThan(narrow.height, wide.height)
            XCTAssertLessThan(narrow.width, wide.width)
            let clipped = label.measure(width: 400, height: 1)
            XCTAssertLessThan(clipped.height, wide.height)
            let rounded = label.measure(width: 399.7142857, height: nil)
            XCTAssertEqual(rounded, wide)
            label.prepareMeasure(width: 400, height: nil)

            var queried = false
            ancestor.onArrange = { _ in
                queried = true
                XCTAssertTrue(ancestor.isNativeArranging)
                XCTAssertFalse(label.isNativeArranging)
                let prepared = label.desiredSize
                XCTAssertEqual(label.measure(width: nil, height: nil), unconstrained)
                XCTAssertEqual(label.measure(width: 400, height: nil), wide)
                XCTAssertEqual(label.measure(width: 399.7142857, height: nil), wide,
                               "the exact rounded proposal is measured before this Arrange returns")
                XCTAssertEqual(label.measure(width: 40, height: nil), narrow)
                // An arithmetic query can use an already measured answer;
                // it does not replace the prepared native allocation.
                XCTAssertEqual(label.desiredSize, prepared)
            }
            ancestor.prepareMeasure(width: 500, height: 240)
            swiftomniui_winui_arrange(ancestor.handle, 0, 0, 500, 240)
            XCTAssertTrue(queried)
            ancestor.onArrange = nil
        }
    }

    func testANewArrangementWidthCompletesItsAncestorsDuringThePass() {
        onUIThread {
            let label = WinUILabelView()
            label.setText("Animate me")
            label.setTextFont(size: 17, attributes: nil, family: nil)
            let parent = WinUIZStackView()
            var item = WinUILayoutItem(view: label)
            item.values.margin = EdgeInsets(24, 16)
            parent.setItems([item])
            let grandparent = WinUIStackView(axis: .vertical)
            grandparent.setItems([WinUILayoutItem(view: parent)])
            let ancestor = NativeArrangementMeasureProbe()
            ancestor.setItems([WinUILayoutItem(view: grandparent)])
            let narrow = grandparent.naturalSize(width: 88)

            var wide: LayoutSize?
            ancestor.onArrange = { _ in
                XCTAssertTrue(ancestor.isNativeArranging)
                let measured = grandparent.naturalSize(width: 448)
                wide = measured
                XCTAssertGreaterThan(measured.width, narrow.width)
                XCTAssertLessThan(measured.height, narrow.height)
                XCTAssertEqual(parent.naturalSize(width: 448), measured)
                let sizings = WinUILayoutView.sizings
                XCTAssertEqual(grandparent.naturalSize(width: 448), measured)
                XCTAssertEqual(WinUILayoutView.sizings, sizings,
                               "the new proposal is already complete without a dispatcher repair")
            }
            ancestor.prepareMeasure(width: 500, height: 240)
            swiftomniui_winui_arrange(ancestor.handle, 0, 0, 500, 240)
            XCTAssertNotNil(wide)
            XCTAssertEqual(grandparent.naturalSize(width: 448), wide)
            ancestor.onArrange = nil
        }
    }

    func testChildMeasureRetainsTheAncestorsArrangePhase() {
        onUIThread {
            let child = NativeProposalMeasureProbe()
            let ancestor = NativeArrangementMeasureProbe()
            ancestor.setItems([WinUILayoutItem(view: child)])
            var measuredDuringArrangement = false
            child.onMeasure = { proposal in
                measuredDuringArrangement = true
                XCTAssertEqual(proposal, ProposedViewSize(width: 160, height: 80))
                XCTAssertGreaterThan(WinUIView.arranging, 0,
                                     "native hierarchy mutation remains forbidden while an ancestor arranges")
                XCTAssertTrue(ancestor.isNativeArranging)
                XCTAssertTrue(child.isNativeMeasuring)
                XCTAssertFalse(child.isNativeArranging)
            }
            ancestor.onArrange = { _ in
                child.prepareMeasure(width: 160, height: 80)
                XCTAssertFalse(child.isNativeMeasuring)
                XCTAssertTrue(ancestor.isNativeArranging)
            }

            ancestor.prepareMeasure(width: 500, height: 240)
            swiftomniui_winui_arrange(ancestor.handle, 0, 0, 500, 240)

            XCTAssertTrue(measuredDuringArrangement)
            XCTAssertFalse(ancestor.isNativeArranging)
            XCTAssertFalse(child.isNativeMeasuring)
            child.onMeasure = nil
            ancestor.onArrange = nil
        }
    }

    func testNativeOwnedRootPreparesChildrenAtItsFirstActualAllocation() {
        onUIThread {
            let child = WinUILabelView()
            child.setText("A native-owned page")
            let root = NativeOwnedArrangeProbe()
            root.setItems([WinUILayoutItem(view: child)])

            // Model a native owner's ArrangeOverride callback directly. Calling
            // UIElement.Arrange here could first invoke XAML Measure for us.
            root.arrange(width: 300, height: 100)
            XCTAssertEqual(root.finiteMeasurements, 0)
            XCTAssertEqual(child.placedFrame, Rect(0, 0, 300, 100))
            XCTAssertEqual(child.laidOutFrame.width, 300, accuracy: 0.5)
            XCTAssertEqual(child.laidOutFrame.height, 100, accuracy: 0.5)

            root.arrange(width: 480, height: 160)
            XCTAssertEqual(root.finiteMeasurements, 0)
            XCTAssertEqual(child.placedFrame, Rect(0, 0, 480, 160))
            XCTAssertEqual(child.laidOutFrame.width, 480, accuracy: 0.5)
            XCTAssertEqual(child.laidOutFrame.height, 160, accuracy: 0.5)
        }
    }

    func testNativePreparationCorrectionReflowsThePlanAtUnchangedBounds() {
        onUIThread {
            let words = WinUILabelView()
            words.setText("Short")
            words.setTextFont(size: 17, attributes: nil, family: nil)
            let trailing = WinUILabelView()
            trailing.setText("End")
            var fixed = WinUILayoutItem(view: trailing)
            fixed.values.width = 40
            let root = WinUIStackView(axis: .horizontal)
            root.spacing = 0
            root.setItems([WinUILayoutItem(view: words), fixed])
            // Establish the native allocation before simulating a dirty
            // parent pass at the same proposal, as XAML does before Arrange.
            root.prepareMeasure(width: 320, height: 100)
            root.arrange(width: 320, height: 100)
            XCTAssertLessThan(words.placedFrame.width, 280)
            let revision = words.measurementRevision

            // A native template/content change can invalidate XAML without a
            // Swift property patch. Keep the prior arithmetic deliberately.
            swiftomniui_winui_text_set_text(words.handle, String(repeating: "Native words changed ", count: 20))
            XCTAssertEqual(words.measurementRevision, revision)
            // Model the native dirty parent pass, bypassing Swift invalidation.
            swiftomniui_winui_invalidate_measure(root.handle)
            _ = root.measure(width: 320, height: 100)
            root.arrange(width: 320, height: 100)

            XCTAssertEqual(words.placedFrame, Rect(0, 0, 280, 100),
                           "native preparation must rebuild stale rectangles before stamping their dependencies")
            XCTAssertEqual(trailing.placedFrame, Rect(280, 0, 40, 100))
            XCTAssertEqual(words.laidOutFrame.width, 280, accuracy: 0.5)
            XCTAssertEqual(trailing.laidOutFrame.width, 40, accuracy: 0.5)
            root.arrange(width: 320, height: 100)
            XCTAssertEqual(trailing.placedFrame.x, 280)
        }
    }

    func testHostedStackRestoresNativeWidthAfterNativeTextChanges() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                HStack(spacing: 0) {
                    Text("Short").font(.system(size: 17)).id("correction-words")
                    Text("End").frame(width: 40).id("correction-end")
                }.frame(width: 320, height: 100).id("correction-owner")
            }
            for _ in 0..<8 { host.step(); host.layOut() }
            let owner = try XCTUnwrap(host.view(id: .manual("correction-owner")))
            let words = try XCTUnwrap(host.view(id: .manual("correction-words")))
            let end = try XCTUnwrap(host.view(id: .manual("correction-end")))
            XCTAssertLessThan(words.laidOutFrame.width, 280)
            let previousHeight = words.laidOutFrame.height
            let revision = words.measurementRevision
            // Change native content without marking Swift arithmetic dirty.
            swiftomniui_winui_text_set_text(words.handle, String(repeating: "Native words changed ", count: 20))
            XCTAssertEqual(words.measurementRevision, revision)
            swiftomniui_winui_invalidate_measure(owner.handle)
            for _ in 0..<8 { host.step(); host.layOut() }
            XCTAssertTrue(host.view(id: .manual("correction-words")) === words)
            XCTAssertEqual(words.placedFrame.width, 280, accuracy: 0.5)
            XCTAssertEqual(words.laidOutFrame.width, 280, accuracy: 0.5)
            XCTAssertGreaterThan(words.laidOutFrame.height, previousHeight)
            XCTAssertLessThanOrEqual(words.desiredSize.width, 280.5)
            XCTAssertEqual(end.laidOutFrame.x, 280, accuracy: 0.5)
            XCTAssertEqual(end.laidOutFrame.width, 40, accuracy: 0.5)
        }
    }

    func testHeightBoundsReachTheChildBeforeNativeMeasurement() {
        onUIThread {
            let child = NativeProposalMeasureProbe()
            var item = WinUILayoutItem(view: child)
            item.values.height = 120
            item.values.maximumHeight = 80

            let explicit = item.size(offered: ProposedViewSize(width: 200, height: 160))
            XCTAssertEqual(explicit.height, 80)
            XCTAssertFalse(child.proposals.isEmpty)
            XCTAssertTrue(child.proposals.allSatisfy { $0.height == 80 },
                          "an explicit height is bounded before either arithmetic or native measurement")

            child.invalidateMeasure()
            child.proposals.removeAll()
            item.values.height = nil
            let bounded = item.size(offered: ProposedViewSize(width: 200, height: 160))
            XCTAssertEqual(bounded.height, 80)
            XCTAssertFalse(child.proposals.isEmpty)
            XCTAssertTrue(child.proposals.allSatisfy { $0.height == 80 },
                          "a maximum height also caps an otherwise unspecified child height")
        }
    }

    func testCustomChildDistinguishesInfiniteAndUnspecifiedProposals() {
        onUIThread {
            let layout = DistinctProposalTestLayout()
            let child = WinUICustomLayoutView()
            child.setItems([], layout: LayoutBox(layout))
            let item = WinUILayoutItem(view: child)

            let ideal = WinUILayoutView.querySize { item.size(offered: ProposedViewSize.unspecified) }
            let maximum = WinUILayoutView.querySize { item.size(offered: ProposedViewSize.infinity) }

            XCTAssertEqual(ideal, LayoutSize(width: 80, height: 40))
            XCTAssertEqual(maximum, LayoutSize(width: 180, height: 140))
            XCTAssertTrue(layout.proposals.contains(.unspecified))
            XCTAssertTrue(layout.proposals.contains(.infinity),
                          "the author's Layout must receive infinity independently of its ideal-size query")
            XCTAssertEqual(WinUILayoutView.querySize { item.size(offered: ProposedViewSize.unspecified) }, ideal)
            XCTAssertEqual(WinUILayoutView.querySize { item.size(offered: ProposedViewSize.infinity) }, maximum)
        }
    }

    func testChangedWordsAndFontDiscardMeasurementsAtOtherWidths() {
        onUIThread {
            let label = WinUILabelView()
            label.setText("short")
            label.setTextFont(size: 12, attributes: nil, family: nil)
            let ancestor = NativeArrangementMeasureProbe()
            ancestor.setItems([WinUILayoutItem(view: label)])
            let before = label.measure(width: 400, height: nil)
            label.setText("Words changed after both wide and narrow proposals were cached")
            label.setTextFont(size: 24, attributes: nil, family: nil)
            // A measured property patch invalidates its native view through WinUIElement.
            label.invalidateMeasure()
            _ = label.measure(width: 80, height: nil)

            let reference = WinUILabelView()
            reference.setText(label.text)
            reference.setTextFont(size: 24, attributes: nil, family: nil)
            let expected = reference.measure(width: 400, height: nil)
            XCTAssertNotEqual(expected, before)

            var queried = false
            ancestor.onArrange = { _ in
                queried = true
                XCTAssertEqual(label.measure(width: 400, height: nil), expected)
                XCTAssertEqual(label.desiredSize, expected,
                               "changed content has the requested native size before Arrange returns")
            }
            ancestor.prepareMeasure(width: 500, height: 240)
            swiftomniui_winui_arrange(ancestor.handle, 0, 0, 500, 240)
            XCTAssertTrue(queried)
            ancestor.onArrange = nil
        }
    }

    func testGalleryTextKeepsItsNaturalSizeAndScrollSummaryHeight() throws {
        try onUIThread {
            let width = State(wrappedValue: 480.0)
            let words = State(wrappedValue: "Animate me")
            let font = State(wrappedValue: 17.0)
            let summary = "Fade, move, scale and spin a view - a state write inside withAnimation."
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    VStack {
                        Text(summary).font(.system(size: 15)).id("summary")
                        Text("Example")
                        ZStack {
                            VStack {
                                ZStack {
                                    Text(words.wrappedValue)
                                        .font(.system(size: font.wrappedValue))
                                        .padding(EdgeInsets(24, 16))
                                        .id("animated-label")
                                }
                                .background(Color("#4828D6"))
                                .shape(.roundedRectangle(32))
                                .clipped()
                                .horizontalAlignment(.center)
                                .id("capsule")
                                HStack { Button("Fade"); Button("Move"); Button("Scale"); Button("Spin") }
                                    .setValue(StackBaseContract.spacing, 8)
                                    .horizontalAlignment(.center)
                            }
                            .setValue(StackBaseContract.spacing, 12)
                            .contentPadding(16)
                        }
                        Text("Notes below the example").frame(height: 900)
                    }
                    .setValue(StackBaseContract.spacing, 24)
                    .contentPadding(24)
                }
                .frame(width: width.wrappedValue)
                .horizontalAlignment(.start)
            }
            let label = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == words.wrappedValue })
            let heading = try XCTUnwrap(host.view(id: .manual("summary")) as? WinUILabelView)
            let capsule = try XCTUnwrap(host.view(id: .manual("capsule")))
            let probe = WinUILabelView()
            let summaryProbe = WinUILabelView()
            summaryProbe.setText(summary)
            summaryProbe.setTextFont(size: 15, attributes: nil, family: nil)

            for (index, offered) in [480.0, 280.0, 480.0].enumerated() {
                withAnimation(nil) {
                    width.wrappedValue = offered
                    if index == 2 {
                        words.wrappedValue = "Animate again"
                        font.wrappedValue = 20
                    }
                }
                for _ in 0..<8 { host.step(); host.layOut() }
                probe.setText(words.wrappedValue)
                probe.setTextFont(size: font.wrappedValue, attributes: nil, family: nil)
                let oneLine = probe.measure(width: nil, height: nil)
                let expectedSummary = summaryProbe.measure(width: offered - 48, height: nil)
                let labelPlace = try XCTUnwrap(label.placed)
                let summaryPlace = try XCTUnwrap(heading.placed)
                let capsulePlace = try XCTUnwrap(capsule.placed)

                XCTAssertEqual(labelPlace.width, oneLine.width, accuracy: 1, "padding must not narrow the words")
                XCTAssertEqual(labelPlace.height, oneLine.height, accuracy: 1, "the capsule stays on one line")
                XCTAssertEqual(capsulePlace.width, oneLine.width + 48, accuracy: 1)
                XCTAssertEqual(capsulePlace.height, oneLine.height + 32, accuracy: 1)
                XCTAssertEqual(summaryPlace.height, expectedSummary.height, accuracy: 1, "no clipped summary")
                XCTAssertEqual(heading.laidOutFrame.height, expectedSummary.height, accuracy: 1)
                XCTAssertEqual(summaryPlace.y, 24, accuracy: 1)
                let sizings = WinUILayoutView.sizings
                for _ in 0..<4 { host.step(); host.layOut() }
                XCTAssertEqual(WinUILayoutView.sizings, sizings, "the text layout must settle")
            }
        }
    }

    /// A change sizes only the layouts above it, each once for each width it is asked about: words changing six
    /// grids deep leave every layout beside them as it was sized - a layout measured at every width asked of it
    /// sized its whole subtree again each time.
    func testAChangeSizesOnlyTheLayoutsAboveIt() {
        onUIThread {
            let words = State(wrappedValue: "short")
            let host = WinUIRenderer.running { ModifiedContent(node: nest(6, words.wrappedValue)) }
            host.layOut()

            let before = WinUILayoutView.sizings
            words.wrappedValue = "words a good deal longer"
            host.settle { host.views(WinUILabelView.self).contains { $0.text == "words a good deal longer" } }
            host.layOut()

            XCTAssertLessThanOrEqual(WinUILayoutView.sizings - before, 60, "a few for each grid above it, none beside")
        }
    }
}
