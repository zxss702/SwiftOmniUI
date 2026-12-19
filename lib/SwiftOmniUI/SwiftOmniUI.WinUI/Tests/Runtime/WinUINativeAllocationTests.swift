//
//  WinUINativeAllocationTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/20.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

@MainActor
private final class NativeAllocationContent: WinUILayoutView {
    var nativeMeasures = 0
    var naturalHeight = 40.0
    var arrangedHeights: [Double] = []

    override func measure(width: Double, height: Double) -> LayoutSize {
        if WinUILayoutView.queryingSize == 0 { nativeMeasures += 1 }
        return super.measure(width: width, height: height)
    }

    override func contentSize(width: Double?) -> LayoutSize {
        LayoutSize(width: 80, height: naturalHeight)
    }

    override func arrange(in bounds: Rect) {
        arrangedHeights.append(bounds.height)
    }
}

final class WinUINativeAllocationTests: XCTestCase {
    func testSOUIOwnedPanelDoesNotTurnItsMeasuredDestinationIntoANativeMinimum() {
        onUIThread {
            let parent = WinUIStackView(axis: .vertical)
            let child = NativeAllocationContent()
            child.naturalHeight = 128
            parent.setItems([WinUILayoutItem(view: child)])
            child.prepareMeasure(width: 320, height: 128)
            XCTAssertEqual(child.naturalSize(width: 320), LayoutSize(width: 80, height: 128))
            XCTAssertEqual(child.desiredSize, .zero,
                           "the Swift parent already reads intrinsic size and owns the actual native slot")
            let measures = child.nativeMeasures
            for height in [40.0, 52, 84, 128, 84, 40] {
                swiftomniui_winui_arrange(child.handle, 0, 0, 320, height)
                XCTAssertEqual(child.arrangedHeights.last, height,
                               "XAML must pass the presentation slot to ArrangeOverride, rather than expand it to 128")
                XCTAssertEqual(child.laidOutFrame.height, height, accuracy: 0.01)
                XCTAssertEqual(child.nativeMeasures, measures,
                               "a presentation allocation does not require a compensating native Measure")
            }
        }
    }

    func testScrollDocumentStillPublishesItsExtentToItsNativeOwner() {
        onUIThread {
            let child = NativeAllocationContent()
            child.naturalHeight = 1000
            let document = WinUIScrollDocument()
            document.setItems([WinUILayoutItem(view: child)])
            document.prepareMeasure(width: 320)
            XCTAssertEqual(document.desiredSize.height, 1000)
            XCTAssertEqual(child.desiredSize, .zero)
        }
    }

    func testNativeMeasurementContractChangesWithOwnershipAtTheSameProposal() {
        onUIThread {
            let parent = WinUIStackView(axis: .vertical)
            let child = NativeAllocationContent()
            child.prepareMeasure(width: 320, height: 128)
            let intrinsic = child.desiredSize
            XCTAssertEqual(intrinsic, LayoutSize(width: 80, height: 40))
            parent.setItems([WinUILayoutItem(view: child)])
            child.prepareMeasure(width: 320, height: 128)
            XCTAssertEqual(child.desiredSize, .zero)
            XCTAssertFalse(parent.setItems([WinUILayoutItem(view: child)]),
                           "the ownership observer must be included in the stored child revision snapshot")
            parent.setItems([])
            child.prepareMeasure(width: 320, height: 128)
            XCTAssertEqual(child.desiredSize, intrinsic,
                           "leaving SOUI allocation must restore the native owner's intrinsic contract")
        }
    }

    func testNativeOwnedPageReportsItsAllocatedFrameWhileKeepingItsNaturalSize() {
        onUIThread {
            let owner = WinUINavigationView()
            let child = NativeAllocationContent()
            let page = WinUISingleChildView()
            page.setItems([WinUILayoutItem(view: child)])
            owner.setItems([WinUILayoutItem(view: page)])

            page.prepareMeasure(width: 320, height: 240)

            XCTAssertEqual(page.naturalSize(width: 320).height, 40)
            XCTAssertEqual(page.desiredSize, LayoutSize(width: 320, height: 240),
                           "XAML must see the same page allocation that was used to prepare its child plan")
            let measures = child.nativeMeasures
            swiftomniui_winui_arrange(page.handle, 0, 0, 320, 240)
            XCTAssertEqual(child.nativeMeasures, measures,
                           "the first native Arrange must not switch from an intrinsic frame to the allocated frame")
            XCTAssertEqual(child.placedFrame, Rect(0, 0, 320, 240))

            page.prepareMeasure(width: 320)
            XCTAssertEqual(page.desiredSize.height, 40,
                           "an unspecified axis still reports its real intrinsic extent")
            page.prepareMeasure(width: 120, height: 80)
            XCTAssertEqual(page.desiredSize, LayoutSize(width: 120, height: 80))
            XCTAssertEqual(page.naturalSize(width: 120).height, 40)
        }
    }

    func testAContentSizedNativeLabelDoesNotClaimItsMaximumAvailableSpace() {
        onUIThread {
            let label = WinUISingleChildView()
            label.setItems([WinUILayoutItem(view: NativeAllocationContent())])
            label.prepareMeasure(width: 320, height: 240)
            XCTAssertEqual(label.desiredSize.height, 40,
                           "a native button/flyout label still requests its content's height")
            XCTAssertLessThan(label.desiredSize.width, 320)
        }
    }

    func testSplitQueriesMeasureTheirOwnCompleteProposalBeforeAnySplitCallback() throws {
        try onUIThread {
            let split = WinUISplitView(reducesMotion: { true })
            let detailContent = NativeAllocationContent()
            let paneContent = NativeAllocationContent()
            let detail = WinUISingleChildView()
            let pane = WinUISingleChildView()
            detail.setItems([WinUILayoutItem(view: detailContent)])
            pane.setItems([WinUILayoutItem(view: paneContent)])
            split.setItems([WinUILayoutItem(view: pane), WinUILayoutItem(view: detail)])

            let window = WinUIWindow()
            defer { window.close() }
            window.request(WindowFrame(width: 480, height: 240))
            window.show(split, present: false)
            let first = ProposedViewSize(width: 480, height: 240)
            XCTAssertFalse(split.sidebar.isAttached)
            XCTAssertEqual(detailContent.naturalSize(width: nil), LayoutSize(width: 80, height: 40))
            XCTAssertEqual(paneContent.naturalSize(width: nil), LayoutSize(width: 80, height: 40))
            let cold = split.naturalSize(proposal: first)
            XCTAssertEqual(cold, WinUILayoutView.querySize { split.sidebar.measure(width: 480, height: 240) },
                           "before attachment the split may report that its native template isn't ready")
            XCTAssertEqual(detailContent.nativeMeasures, 0)
            XCTAssertTrue(detailContent.arrangedHeights.isEmpty)

            window.prepareFirstPresentation(split: split)
            window.presentContent()
            WinUITestHost.pump()
            XCTAssertTrue(split.sidebar.isAttached)
            XCTAssertTrue(detailContent.isAttached)
            XCTAssertGreaterThan(detailContent.nativeMeasures, 0)
            XCTAssertGreaterThan(detailContent.laidOutFrame.height, 0)
            let native = split.sidebar.handle
            let frame = detailContent.laidOutFrame
            let measurements = detailContent.nativeMeasures
            for (width, height) in [(480.0, 240.0), (480, 80), (320, 160), (480, 240)] {
                let size = split.naturalSize(proposal: ProposedViewSize(width: width, height: height))
                XCTAssertEqual(size, LayoutSize(width: width, height: height),
                               "the first attached and repeated proposal must not reuse the pre-template answer")
                XCTAssertEqual(split.sidebar.handle, native)
                XCTAssertEqual(detailContent.laidOutFrame, frame)
            }
            XCTAssertEqual(detailContent.nativeMeasures, measurements,
                           "an intrinsic query must not prepare a different rectangle on the presented detail")
        }
    }

    func testContentSizedWelcomeNavigationCompletesItsFirstWindowLayout() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true, application: { NativeAllocationWelcomeApp() })
            let window = try XCTUnwrap(host.window)
            XCTAssertTrue(try XCTUnwrap(window.content).isAttached)
            let navigation = try XCTUnwrap(host.views(WinUINavigationView.self).first)
            XCTAssertEqual(navigation.laidOutFrame.width, 720, accuracy: 1)
            XCTAssertEqual(navigation.laidOutFrame.height, 400, accuracy: 1)
            let frame = navigation.laidOutFrame
            let local = Rect(0, 0, frame.width, frame.height)
            let admitted = navigation.layoutSafeArea(in: local).bounds
            let pages = host.views(WinUISingleChildView.self).filter { $0.nativeLayoutOwner is WinUINavigationView }
            XCTAssertFalse(pages.isEmpty)
            for page in pages {
                XCTAssertGreaterThan(page.laidOutFrame.width, 0)
                XCTAssertGreaterThan(page.laidOutFrame.height, 0)
                XCTAssertEqual(page.desiredSize.width, page.laidOutFrame.width, accuracy: 1)
                // A real layout must measure the page, then arrange it over
                // the navigation viewport's admitted native chrome outsets.
                XCTAssertGreaterThan(page.desiredSize.height, 0)
                XCTAssertEqual(page.laidOutFrame.height, admitted.height, accuracy: 1)
                XCTAssertEqual(page.origin.y, navigation.origin.y + admitted.y, accuracy: 1)
            }
            let button = try XCTUnwrap(host.view(id: .manual("start")))
            XCTAssertGreaterThan(button.laidOutFrame.width, 0)
            WinUIDoorbell.commitPending()
            host.layOut()
            let sizings = WinUILayoutView.sizings
            for _ in 0..<4 { host.layOut() }
            XCTAssertEqual(WinUILayoutView.sizings, sizings)
            XCTAssertTrue(host.view(id: .manual("start")) === button)

            let nativeStart = try XCTUnwrap(host.views(WinUIPlainButtonView.self).first)
            let firstPage = try XCTUnwrap(navigation.presentedPage)
            nativeStart.invoke()
            host.settle {
                guard let next = navigation.presentedPage else { return false }
                return next !== firstPage && next.isAttached && next.laidOutFrame.width > 0
            }
            let next = try XCTUnwrap(navigation.presentedPage)
            XCTAssertFalse(next === firstPage)
            XCTAssertTrue(next.isAttached)
            XCTAssertGreaterThan(next.laidOutFrame.height, 0)
            XCTAssertTrue(host.views(WinUINavigationView.self).first === navigation)
            XCTAssertTrue(host.views(WinUILabelView.self).contains { $0.text == "Welcome route 1" && $0.isAttached })
        }
    }
}

private struct NativeAllocationWelcomeApp: App {
    @State private var path: [Int] = []
    var body: some Scene {
        Window("Welcome", id: "native.allocation.welcome") {
            NavigationStack($path) {
                VStack(spacing: 16) {
                    Text("Welcome").font(.system(size: 48))
                    Text("A content-sized navigation window")
                    Button { path.append(1) } label: {
                        Text("Start").frame(maxWidth: 256).frame(height: 48)
                    }.buttonStyle(.plain).padding(32).id("start")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
                .overlay(alignment: .bottom) { Text("Footer").padding(16) }
                .toolbar { ToolbarItem { Text("") } }
            } destination: { route in
                Text("Welcome route \(route)")
            }
            .frame(width: 720, height: 400)
        }
        .windowResizability(.contentSize)
    }
}
