//
//  WinUINavigationView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/6.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A NavigationStack: its top page across its whole frame. The pages below are kept by their elements and held by
/// no view, so each keeps what it showed for when the user comes back to it. The stack's furniture - the top page's
/// title, the way back and the page's actions - is the window's chrome, which the window composes from the visible
/// arrangement, so WinUI is given no second navigation model to reconcile with SwiftOmniUI's path.
/// Design: docs/design/platforms/winui/pages.md#a-navigation-stack
@MainActor
final class WinUINavigationView: WinUILayoutView {
    private var depth = 0
    private(set) weak var presentedPage: WinUIView?
    private var chromeDirection: Int32 = 0
    private(set) var lastNavigationDirection: Int32 = 0
    var onPagePresented: (() -> Void)?
    private var presentationSerial: Int64 = 0
    private var departures: [Int64: () -> Void] = [:]
    private var outgoingPages: [Int64: WinUIView] = [:]
    private var activeItems: [WinUILayoutItem] {
        items.filter { !$0.departing || $0.view.sourceElement?.isDeparting == false }
    }

    func beginDeparture(of page: WinUIView, finished: @escaping () -> Void) -> Bool {
        let serial = page === presentedPage ? presentationSerial : outgoingPages.first { $0.value === page }?.key
        guard let serial else { return false }
        departures[serial] = finished
        return true
    }

    func cancelDeparture(of page: WinUIView) {
        if page === presentedPage { departures.removeValue(forKey: presentationSerial) }
        for (serial, outgoing) in outgoingPages where outgoing === page {
            departures.removeValue(forKey: serial)
            outgoingPages.removeValue(forKey: serial)
        }
    }

    private func finishedDeparture(of number: Int64) {
        outgoingPages.removeValue(forKey: number)
        let finished = departures.removeValue(forKey: number)
        finished?()
    }

    func takeChromeDirection() -> Int32 {
        defer { chromeDirection = 0 }
        return chromeDirection
    }

    override init() {
        super.init { swiftomniui_winui_navigation_make($0) }
    }

    @discardableResult
    override func setItems(_ items: [WinUILayoutItem]) -> Bool {
        let surviving = Set(items.map { ObjectIdentifier($0.view) })
        for previous in self.items where !surviving.contains(ObjectIdentifier(previous.view)) {
            release(previous.view)
        }
        let changed = super.setItems(items)
        for item in items { bindPageLayout(item.view) }
        return changed
    }

    private func bindPageLayout(_ page: WinUIView) {
        // The native viewport measures and places this page as a single subtree.
        page.placingLayout = nil
        guard page.nativeLayoutOwner !== self else { return }
        page.nativeLayoutOwner = self
        page.rootSafeAreaContext = { [weak self, weak page] bounds in
            guard let self, let page else { return SafeAreaContext(bounds: bounds) }
            // Undo the native viewport's extension before deriving the safe area.
            let inherited = self.layoutSafeArea(in: bounds).bounds
            let top = max(0, bounds.y - inherited.y)
            let bottom = max(0, inherited.y + inherited.height - bounds.y - bounds.height)
            let proposal = Rect(0, 0, bounds.width, max(0, bounds.height - top - bottom))
            let frame = Rect(0, -top, bounds.width, bounds.height)
            return self.layoutSafeArea(in: proposal)
                .child(in: frame, preservingOutsets: page.carriesSafeAreaOutsets)
                .resizedLayout(to: bounds)
        }
        page.safeAreaContext = nil
    }

    override func holdNativeChildren(_ handles: [SwiftOmniUIObjectRef?]) {
        let pages = activeItems
        let page = pages.last?.view
        // The first native proposal must already include the inset bar's safe area.
        if let page { bindPageLayout(page) }
        let animated = depth > 0 && page !== presentedPage && sourceElement?.winUI.host?.runtime.reducesMotion() != true
        var outgoingSerial: Int64 = 0
        if presentedPage !== page {
            if let previous = presentedPage {
                outgoingSerial = presentationSerial
                outgoingPages[outgoingSerial] = previous
            }
            presentationSerial += 1
        }
        let direction = swiftomniui_winui_navigation_set(handle, boxView?.presentationHandle, page?.presentationHandle,
                                                         animated, pages.count < depth, outgoingSerial) { number, page in
            MainActor.assumeIsolated {
                (WinUIView.find(number) as? WinUINavigationView)?.finishedDeparture(of: page)
            }
        }
        depth = pages.count
        if presentedPage !== page {
            presentedPage = page
            chromeDirection = direction
            lastNavigationDirection = direction
            onPagePresented?()
        }
    }

    override func heldViews() -> [WinUIView] {
        activeItems.last.map { [$0.view] } ?? []
    }

    override var contentSizeDependsOnHeight: Bool { true }

    override func contentSize(width: Double?) -> LayoutSize {
        Self.querySize { SingleChildArithmetic.size(of: activeItems.last, padding: EdgeInsets(0), width: width) }
    }

    override func contentSize(proposal: ProposedViewSize) -> LayoutSize {
        updateViewport(in: Rect(0, 0, proposal.width ?? 0, proposal.height ?? 0))
        // Inside a native owner (e.g. SplitView or Window) with a finite proposal,
        // `WinUILayoutView.measure` always returns the offered slot and
        // `SwiftOmniUIPanel::MeasureOverride` immediately measures `navigationViewport`
        // directly. Pre-probing the page's intrinsic size here would walk the entire
        // detail subtree twice and populate child caches with pre-preparation extents.
        if Self.queryingSize == 0, nativeLayoutOwner != nil || rootSafeAreaContext != nil,
           let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite {
            return LayoutSize(width: width, height: height)
        }
        return contentSize(width: proposal.width)
    }

    override func safeAreaChanged() {
        super.safeAreaChanged()
        if let page = activeItems.last?.view {
            if isReceivingLayoutContext { page.withLayoutContext { page.safeAreaChanged() } }
            else { page.safeAreaChanged() }
        }
    }

    private func release(_ page: WinUIView) {
        guard page.nativeLayoutOwner === self else { return }
        page.nativeLayoutOwner = nil
        page.rootSafeAreaContext = nil
        page.safeAreaContext = nil
    }

    override func arrange(in bounds: Rect) {
        updateViewport(in: bounds)
    }

    private func updateViewport(in bounds: Rect) {
        // Preserve the horizontal column clip while admitting ScrollView ink
        // beneath inherited native chrome above/below the page allocation.
        let context = layoutSafeArea(in: bounds)
        let whole = context.bounds
        let top = max(0, bounds.y - whole.y)
        let bottom = max(0, whole.y + whole.height - bounds.y - bounds.height)
        swiftomniui_winui_navigation_set_vertical_outsets(handle, top, bottom)
    }

    override func detach() {
        departures.removeAll()
        outgoingPages.removeAll()
        for item in items { release(item.view) }
        super.detach()
        swiftomniui_winui_navigation_clear(handle)
    }
}
