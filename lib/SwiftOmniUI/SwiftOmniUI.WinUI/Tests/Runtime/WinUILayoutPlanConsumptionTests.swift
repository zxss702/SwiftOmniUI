// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import CSwiftOmniUIWinUI
import XCTest

/// Records real native MeasureOverride callbacks, including any speculative
/// proposal a parent incorrectly commits while consuming an allocation plan.
@MainActor
private final class PlanConsumptionChild: WinUILayoutView {
    var nativeMeasurements: [ProposedViewSize] = []
    var extent = 40.0
    private(set) var nativeArrangements = 0

    override func measure(width: Double, height: Double) -> LayoutSize {
        nativeMeasurements.append(ProposedViewSize(width: width, height: height))
        return super.measure(width: width, height: height)
    }

    override func arrange(in bounds: Rect) {
        nativeArrangements += 1
        super.arrange(in: bounds)
    }

    override func contentSize(width: Double?) -> LayoutSize {
        LayoutSize(width: 80, height: extent)
    }
}

@MainActor
private final class PresentedLayoutOwner: WinUISingleChildView {
    var nativeMeasures = 0
    var nativeArrangements = 0

    override func measure(width: Double, height: Double) -> LayoutSize {
        nativeMeasures += 1
        return super.measure(width: width, height: height)
    }

    override func arrange(in bounds: Rect) {
        nativeArrangements += 1
        super.arrange(in: bounds)
    }
}

/// Observes the same native Arrange pass that draws the decoration and then
/// allocates its content, before a later XAML layout can repair the result.
@MainActor
private final class PlanConsumptionStack: WinUIZStackView {
    var afterArrange: ((Rect) -> Void)?

    override func arrange(in bounds: Rect) {
        super.arrange(in: bounds)
        afterArrange?(bounds)
    }
}

final class WinUILayoutPlanConsumptionTests: XCTestCase {
    func testDrawingAResizedBackgroundDoesNotInterruptTheFollowingNativeAllocation() throws {
        try onUIThread {
            let background = WinUIPathView()
            background.draw(.rectangle([20, 20, 20, 20], transform: nil))
            let content = PlanConsumptionChild()
            let root = PlanConsumptionStack()
            var fill = WinUILayoutItem(view: background)
            fill.values.isLayoutDecoration = true
            fill.values.horizontal = 3
            fill.values.vertical = 3
            var body = WinUILayoutItem(view: content)
            body.values.horizontal = 3
            body.values.vertical = 3
            root.setItems([fill, body]) // The drawing deliberately precedes content.
            let owner = WinUISingleChildView()
            var child = WinUILayoutItem(view: root)
            child.values.width = 300
            child.values.height = 128
            owner.setItems([child])
            WinUITestHost.window.show(owner)
            defer { WinUITestHost.window.show(nil) }
            WinUITestHost.pump()

            for width in [320.0, 368, 320, 351.25, 368] {
                var first = true
                root.afterArrange = { bounds in
                    guard first else { return }
                    first = false
                    // Inspect the first native arrangement itself. Another
                    // pass could consume a measurement dirtied by Path.Data.
                    XCTAssertEqual(bounds.width, width, accuracy: 0.001)
                    XCTAssertEqual(bounds.height, 128, accuracy: 0.001)
                    XCTAssertEqual(background.laidOutFrame.width, width, accuracy: 0.001)
                    XCTAssertEqual(content.allocatedBounds.width, width, accuracy: 0.001)
                    XCTAssertEqual(content.laidOutFrame.width, width, accuracy: 0.001)
                    XCTAssertEqual(content.laidOutFrame.height, 128, accuracy: 0.001)
                    XCTAssertEqual(background.desiredSize, LayoutSize(width: 0, height: 0))
                }
                child.values.width = width
                owner.setItems([child])
                swiftomniui_winui_update_layout(owner.handle)
                root.afterArrange = nil
                XCTAssertFalse(first, "the native parent must arrange the child at its new slot")
            }
        }
    }

    func testInvalidationReachesTheLayoutOwnerBeneathAnIdleBlurPresenter() {
        onUIThread {
            let content = WinUIZStackView()
            let owner = PresentedLayoutOwner()
            owner.setItems([WinUILayoutItem(view: content)])
            owner.prepareBlur()
            let root = WinUISingleChildView()
            root.setItems([WinUILayoutItem(view: owner)])
            root.prepareMeasure(width: 320, height: 128)
            swiftomniui_winui_arrange(root.handle, 0, 0, 320, 128)

            let arrangements = owner.nativeArrangements
            owner.invalidateArrange()
            // Enter through the native ancestor at the same rectangle. Do not
            // call owner.arrange or invalidate its ancestor to repair the path.
            swiftomniui_winui_arrange(root.handle, 0, 0, 320, 128)
            XCTAssertGreaterThan(owner.nativeArrangements, arrangements,
                                 "a clean presentation wrapper must not swallow its layout owner's invalidation")
            XCTAssertEqual(content.committedFrame, Rect(0, 0, 320, 128))

            let measures = owner.nativeMeasures
            owner.invalidateMeasure()
            root.prepareMeasure(width: 320, height: 128)
            swiftomniui_winui_arrange(root.handle, 0, 0, 320, 128)
            XCTAssertGreaterThan(owner.nativeMeasures, measures,
                                 "Measure must reach the inner panel even when the wrapper's proposal is unchanged")
            XCTAssertEqual(content.committedFrame, Rect(0, 0, 320, 128))
        }
    }

    func testWidthOnlyAllocationObservesAWritingBatchsSecondLayoutChange() throws {
        try onUIThread {
            let input = WinUIZStackView()
            let controls = WinUIZStackView()
            var inputItem = WinUILayoutItem(view: input)
            inputItem.values.expandingAxes = .horizontal
            inputItem.values.height = 128
            var controlsItem = WinUILayoutItem(view: controls)
            controlsItem.values.width = 40
            controlsItem.values.height = 40
            let row = WinUIStackView(axis: .horizontal)
            row.setItems([inputItem, controlsItem])

            try ProgramWrite.perform {
                row.spacing = 8
                // Allocation can consume arithmetic without a native Measure.
                row.prepareAllocation(in: Rect(0, 0, 320, 128))
                // The container and both children's declared heights stay put.
                // A second layout write must discard the just-prepared plan.
                row.spacing = 24
                row.arrange(width: 320, height: 128)
                let inputFrame = try XCTUnwrap(input.committedFrame)
                let controlsFrame = try XCTUnwrap(controls.committedFrame)
                XCTAssertEqual(inputFrame, Rect(0, 0, 256, 128))
                XCTAssertEqual(controlsFrame.x, 280)
                XCTAssertEqual(controlsFrame.width, 40)
                XCTAssertEqual(controlsFrame.x - inputFrame.width, 24)
            }
        }
    }

    func testOpeningTabbedScrollContentInAWindowReachesAnIdleNativeLayout() {
        onUIThread {
            for extent in [40.0, 2000] {
                let child = PlanConsumptionChild()
                child.extent = extent
                let scroll = WinUIScrollView()
                scroll.setItems([WinUILayoutItem(view: child)])
                let tabs = WinUITabbedView()
                tabs.setItems([WinUILayoutItem(view: scroll)])
                tabs.show(["Content"], requested: 0)
                let window = WinUITestHost.window
                window.show(tabs)
                defer { window.show(nil) }

                // Native attachment and the first layout are dispatched by
                // the window, not by a detached child's UpdateLayout call.
                for _ in 0..<25 {
                    WinUITestHost.pump(0.02)
                    if tabs.isAttached && scroll.isAttached && child.isAttached
                        && child.nativeArrangements > 0 && child.laidOutFrame.width > 0 { break }
                }
                guard window.content === tabs, tabs.isAttached, scroll.isAttached, child.isAttached,
                      child.nativeArrangements > 0 else {
                    XCTFail("the test window did not deliver a native allocation for extent \(extent)")
                    continue
                }

                for _ in 0..<8 {
                    swiftomniui_winui_update_layout(tabs.handle)
                    WinUIDoorbell.commitPending()
                }
                XCTAssertGreaterThan(child.laidOutFrame.width, 0)
                XCTAssertEqual(child.laidOutFrame.height, extent, accuracy: 1)
                let allocations = [tabs.laidOutFrame, scroll.laidOutFrame, child.laidOutFrame]
                let measurements = child.nativeMeasurements.count
                XCTAssertGreaterThan(measurements, 0)
                let arrangements = child.nativeArrangements
                let sizings = WinUILayoutView.sizings
                for _ in 0..<4 {
                    swiftomniui_winui_update_layout(tabs.handle)
                    WinUIDoorbell.commitPending()
                }
                XCTAssertEqual(child.nativeMeasurements.count, measurements,
                               "opening the window must not keep restarting native measurement")
                XCTAssertEqual(child.nativeArrangements, arrangements,
                               "an idle tab must not arrange the same scroll content again")
                XCTAssertEqual([tabs.laidOutFrame, scroll.laidOutFrame, child.laidOutFrame], allocations)
                XCTAssertEqual(WinUILayoutView.sizings, sizings)
            }
        }
    }

    func testScrollDocumentArrangeKeepsThePreparedFiniteChildProposal() {
        onUIThread {
            let child = PlanConsumptionChild()
            let document = WinUIScrollDocument()
            document.setItems([WinUILayoutItem(view: child)])
            document.prepareMeasure(width: 320, height: 240)
            document.arrange(width: 320, height: 240)
            child.nativeMeasurements.removeAll()

            for _ in 0..<3 { document.arrange(width: 320, height: 240) }

            XCTAssertEqual(child.placedFrame, Rect(0, 0, 320, 40))
            XCTAssertTrue(child.nativeMeasurements.allSatisfy { $0.height == 40 },
                          "Arrange must consume its plan without alternating unbounded and allocated child heights")
        }
    }

    func testTabbedArrangeKeepsThePreparedFiniteProposalOfAnIntrinsicPage() {
        onUIThread {
            let child = PlanConsumptionChild()
            var page = WinUILayoutItem(view: child)
            page.values.horizontal = 0
            page.values.vertical = 0
            let tabs = WinUITabbedView()
            tabs.setItems([page])
            tabs.show(["First"], requested: 0)
            tabs.prepareMeasure(width: 320, height: 240)
            tabs.arrange(width: 320, height: 240)
            child.nativeMeasurements.removeAll()

            for _ in 0..<3 { tabs.arrange(width: 320, height: 240) }

            XCTAssertEqual(child.placedFrame.width, 80)
            XCTAssertEqual(child.placedFrame.height, 40)
            XCTAssertEqual(child.placedFrame.y, tabs.row.placedFrame.height)
            XCTAssertTrue(child.nativeMeasurements.allSatisfy { $0.width == 80 && $0.height == 40 },
                          "the intrinsic page must not be remeasured at an unbounded height during tab arrangement")
        }
    }

    func testWindowHostedTabsLeaveNoLocalTabRowInThePlan() {
        onUIThread {
            let child = PlanConsumptionChild()
            let tabs = WinUITabbedView()
            tabs.setItems([WinUILayoutItem(view: child)])
            tabs.show(["First"], requested: 0)
            tabs.tabsShownByWindow = true
            tabs.prepareMeasure(width: 320, height: 240)
            tabs.arrange(width: 320, height: 240)
            child.nativeMeasurements.removeAll()

            for _ in 0..<3 { tabs.arrange(width: 320, height: 240) }

            XCTAssertEqual(child.placedFrame, Rect(0, 0, 320, 240))
            XCTAssertTrue(child.nativeMeasurements.allSatisfy { $0.width == 320 && $0.height == 240 })
        }
    }
}
