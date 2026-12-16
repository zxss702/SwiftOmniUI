//
//  WinUITabbedView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A TabView: the chosen tab's page, under a row of tabs - WinUI's `SelectorBar` - of its own, or under the
/// window's where its tabs are the window's.
/// Design: docs/design/platforms/winui/pages.md#tabs
@MainActor
final class WinUITabbedView: WinUILayoutView {
    /// Which tab the view shows, by the host layer's rule.
    private(set) var choice = TabChoice()

    /// What the view does when the user chooses a tab, handed the one it showed and the one it shows.
    var onSelection: ((_ previous: Int, _ selected: Int) -> Void)?

    /// Whether its tabs stand in the window's row, beneath the window's chrome, rather than in a row of its own.
    var tabsShownByWindow = false {
        didSet {
            guard tabsShownByWindow != oldValue else { return }
            holdChildren()
            invalidateMeasurements()
        }
    }

    /// The tabs' titles, as the tree says them.
    private(set) var titles: [String] = []

    /// The row of tabs of its own, shown where the window shows none.
    let row = WinUITabsView()

    override init() {
        super.init()
        row.onChosen = { [weak self] index in self?.selectByUser(index) }
    }

    override func heldViews() -> [WinUIView] {
        (tabsShownByWindow ? [] : [row]) + (selectedItem.map { [$0.view] } ?? [])
    }

    /// The tab the view shows, as an index into its titles; -1 for none.
    var shownIndex: Int { choice.shown(among: titles.count) ?? -1 }

    /// Shows the tabs' titles and the tab the tree asks for, where the user has not chosen another since.
    func show(_ titles: [String], requested: Int?) {
        if choice.request(requested) {
            holdChildren()
            invalidateMeasurements()
        }
        self.titles = titles
        row.show(titles, chosen: shownIndex)
    }

    /// The user chose a tab: it shows, and the view says so.
    func selectByUser(_ index: Int) {
        guard let previous = choice.choose(index, of: items.count) else { return }

        row.show(titles, chosen: index)
        holdChildren()
        invalidateMeasurements()
        onSelection?(previous, index)
    }

    private var selectedItem: WinUILayoutItem? {
        choice.shown(among: items.count).map { items[$0] }
    }

    override func contentSize(width: Double?) -> LayoutSize {
        RowEdge.size(
            page: SingleChildArithmetic.size(of: selectedItem, padding: EdgeInsets(0), width: width),
            row: rowHeight(width: width))
    }

    override var hasNativeProposals: Bool { true }

    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let (rowRoom, room) = RowEdge.top.split(
            Rect(0, 0, width ?? size.width, size.height), row: rowHeight(width: width))
        var proposals = tabsShownByWindow ? [] : [NativeProposal(view: row, place: rowRoom)]
        if let page = selectedItem {
            proposals.append(NativeProposal(view: page.view, place: SingleChildArithmetic.place(
                of: page, in: room, padding: EdgeInsets(0), direction: direction)))
        }
        return proposals
    }

    override func arrange(in bounds: Rect) {
        for proposal in preparedLayoutPlan(in: bounds) { proposal.view?.layout(proposal.place) }
    }

    /// The own row's height for `width` DIPs; none where the window shows the tabs.
    private func rowHeight(width: Double?) -> Double {
        tabsShownByWindow ? 0 : row.measure(width: width, height: nil).height
    }

    override func detach() {
        super.detach()
        onSelection = nil
        row.detach()
    }
}
