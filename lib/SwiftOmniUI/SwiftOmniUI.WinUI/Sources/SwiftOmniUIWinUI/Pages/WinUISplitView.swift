//
//  WinUISplitView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A NavigationSplitView: the sidebar page in WinUI's own navigation pane - beside the detail page where the window is wide,
/// over it and closed by a click beside it where it is narrow - which WinUI places, as it places any Windows app's.
/// Whether the sidebar shows is SwiftOmniUI's binding, which the window's chrome toggles and which follows what WinUI
/// shows. An automatic presentation can open in a wide first room; an explicit
/// application preference owns the initial presentation as well.
/// Design: docs/design/platforms/winui/pages.md#a-split-view
@MainActor
final class WinUISplitView: WinUILayoutView {
    /// Whether the sidebar shows.
    private(set) var isPresented = false
    var automaticallyOpensSidebar = true

    /// What the split does when the sidebar shows or hides of its own accord - its first room, a click beside it,
    /// the window's room changing.
    var onPresentationChanged: ((Bool) -> Void)?

    /// What the split does when the user moves which of three columns show.
    var onVisibilityChanged: ((NavigationSplitViewVisibility) -> Void)?

    /// WinUI's split view, whose pane is the sidebar.
    let sidebar = WinUISidebarView()

    /// The inner split keeps the main content flexible and the auxiliary detail in a trailing pane.
    let middle = WinUISidebarView(trailing: true)

    /// Whether the content column shows, where three columns can.
    private(set) var isContentPresented = true

    /// The sidebar's [minimum, ideal, maximum] width the tree asks: the
    /// pane's open length is the ideal, or the minimum it has alone.
    var sidebarPaneLength: [Double]? {
        didSet { if sidebarPaneLength != oldValue { configure() } }
    }

    /// The content column's [minimum, ideal, maximum] width, as
    /// `sidebarPaneLength` is the sidebar's.
    var contentPaneLength: [Double]? {
        didSet { if contentPaneLength != oldValue { configure() } }
    }

    var detailWidthBounds: [Double]? {
        didSet { if detailWidthBounds != oldValue { configure(); invalidateMeasurements() } }
    }

    /// The sidebar page and the detail page, as the tree gives them, and the row across the detail.
    private var pages: [WinUILayoutItem] = []
    private(set) weak var detailRow: WinUIView?

    private var adaptation = SidebarAdaptation()
    private let reducesMotion: () -> Bool
    private var configurationPending = false
    private struct NativeSlot {
        let owner: WinUISidebarView
        let position: Int // pane, toolbar row, content
        let view: WinUIView
    }
    private var ownedSlots: [NativeSlot] = []

    init(reducesMotion: @escaping () -> Bool = { !swiftomniui_winui_animations_enabled() }) {
        self.reducesMotion = reducesMotion
        super.init()
        sidebar.placingLayout = self
        middle.nativeLayoutOwner = self
        sidebar.onPresented = { [weak self] open in
            guard let self, open != isPresented else { return }
            isPresented = open
            if let visibility = effectiveVisibility {
                onVisibilityChanged?(visibility)
            } else {
                onPresentationChanged?(open)
            }
        }
        setChildren([sidebar])
    }

    /// Whether a content column stands between the sidebar and the detail.
    var hasContentColumn: Bool { pages.count > 2 }
    var showsDetailColumn: Bool { hasContentColumn && SplitColumnWidth(detailWidthBounds, defaultIdeal: 320).maximum != 0 }

    /// Which columns stand shown on screen, where three can.
    private var effectiveVisibility: NavigationSplitViewVisibility? {
        guard hasContentColumn else { return nil }
        switch (isPresented, isContentPresented) {
        case (true, true): return .all
        case (false, true): return .doubleColumn
        case (false, false): return .detailOnly
        case (true, false): return .all
        }
    }

    /// The pages go in WinUI's split view, which places them; the panel holds it alone.
    @discardableResult
    override func setItems(_ items: [WinUILayoutItem]) -> Bool {
        guard items.count != pages.count || !zip(items, pages).allSatisfy({ $0.arranges(like: $1) }) else { return false }

        for page in pages where !items.contains(where: { $0.view === page.view }) {
            release(page.view)
        }
        pages = items
        for page in items {
            let view = page.view
            view.placingLayout = nil
            guard view.nativeLayoutOwner !== self else { continue }
            view.nativeLayoutOwner = self
            // A SplitView places its pages in XAML, so `WinUIView.layout` never
            // passes them the enclosing safe region. Resolve that region when
            // the native page is arranged, using its actual column position.
            view.rootSafeAreaContext = { [weak self, weak view] bounds in
                guard let self, let view else { return SafeAreaContext(bounds: bounds) }
                return self.safeArea(for: view, in: bounds)
            }
            view.safeAreaContext = nil
        }
        configure()
        invalidateMeasurements()
        return true
    }

    override func heldViews() -> [WinUIView] {
        [sidebar]
    }

    /// Shows a row across the top of the detail - the tabs of a tabbed view standing in it - or takes it away.
    func setDetailRow(_ row: WinUIView?) {
        guard row !== detailRow else { return }
        detailRow = row
        configure()
    }

    /// Applies the tree's value without echoing it back as a user's change.
    func present(_ presented: Bool) {
        guard presented != isPresented else { return }

        isPresented = presented
        configure()
    }

    /// The columns the tree says show, without echoing them back as the
    /// user's change: `.all` shows all three, `.doubleColumn` drops the
    /// sidebar of three or keeps two of two, `.detailOnly` drops all but the
    /// detail, and `.automatic` asks nothing.
    func present(visibility: NavigationSplitViewVisibility) {
        let threeColumns = hasContentColumn
        switch visibility {
        case .automatic:
            break
        case .all:
            isPresented = true
            isContentPresented = true
        case .doubleColumn:
            isPresented = !threeColumns
            isContentPresented = true
        case .detailOnly:
            isPresented = false
            isContentPresented = false
        }
        configure()
    }

    override var contentSizeDependsOnHeight: Bool { true }

    /// Before the native SplitView has a live template, even a complete
    /// proposal can yield an unavailable zero. Never reuse that as a
    /// measured answer after the window presents the native pane. XAML's own
    /// Measure cache remains scoped to the template that owns the panes.
    override var retainsIntrinsicSizeAnswers: Bool { false }

    /// Each intrinsic query measures this native split at that complete
    /// proposal. A result from its last native callback belongs to another
    /// query, and is zero before the first callback has even run.
    override func contentSize(width: Double?) -> LayoutSize {
        contentSize(proposal: ProposedViewSize(width: width))
    }

    override func contentSize(proposal: ProposedViewSize) -> LayoutSize {
        let bounds = Rect(0, 0, proposal.width ?? 0, proposal.height ?? 0)
        let extra = verticalOutset(in: bounds)
        let size = sidebar.measure(width: proposal.width, height: proposal.height.map { $0 + extra })
        return LayoutSize(width: size.width, height: max(0, size.height - extra))
    }

    private func verticalOutset(in bounds: Rect) -> Double {
        let whole = layoutSafeArea(in: bounds).bounds
        return max(0, bounds.y - whole.y) + max(0, whole.y + whole.height - bounds.height)
    }

    /// A live SplitView already has both viewport dimensions for preparation.
    /// Probing the same stock template first would cache that constraint in
    /// the page's arithmetic-only Measure, without preparing its children.
    override func readingPreparedNativeContentSize(in bounds: Rect) -> (() -> LayoutSize)? {
        guard sidebar.isAttached else { return nil }
        return { [self] in
            let size = sidebar.desiredSize
            return LayoutSize(width: size.width, height: max(0, size.height - verticalOutset(in: bounds)))
        }
    }

    override var hasNativeProposals: Bool { true }

    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let bounds = Rect(0, 0, width ?? size.width, size.height)
        let whole = layoutSafeArea(in: bounds).bounds
        // Extend the native SplitView itself, not just a descendant scroller:
        // its template clips the pane/content to its own allocation.
        return [NativeProposal(view: sidebar, place: Rect(0, whole.y, bounds.width, whole.height))]
    }

    override func arrange(in bounds: Rect) {
        adaptToFirstRoom(width: bounds.width)
        for proposal in preparedLayoutPlan(in: bounds) { proposal.view?.layout(proposal.place) }

        // Pure-memory single-pass column arrangement inside WinUILayoutEngine:
        // drives sidebar & detail page layouts directly with exact window-space origin & clip
        // without waiting for XAML SplitPanel -> MeasureOverride -> ArrangeOverride cascades.
        let engine = WinUILayoutEngine.shared
        guard engine.runningPass, !pages.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        let whole = layoutSafeArea(in: bounds).bounds
        var rects = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        guard swiftomniui_winui_split_column_rects(sidebar.handle, bounds.width, whole.height, &rects) else { return }
        let paneX = rects[0], paneW = rects[1], detailX = rects[2], detailW = rects[3]
        let isBeside = rects[4] > 0.5, visTrack = rects[5]
        let baseOrigin = engine.currentWindowOrigin
        let baseClip = engine.currentWindowClip
        let rowH = detailRow?.laidOutFrame.height ?? 0

        if let sidebarPage = pages.first?.view as? WinUILayoutView,
           !sidebarPage.isDetached, !sidebarPage.isPooled,
           paneW > 0.5, whole.height > 0.5 {
            let visiblePaneW = isBeside ? visTrack : (isPresented ? paneW : 0)
            if visiblePaneW > 0.5 {
                let colOrigin = Point(x: baseOrigin.x + paneX, y: baseOrigin.y + whole.y)
                let colClip = Rect(x: baseOrigin.x + max(0, paneX), y: baseOrigin.y + whole.y,
                                   width: visiblePaneW, height: whole.height)
                let prevOrigin = engine.currentWindowOrigin
                let prevClip = engine.currentWindowClip
                engine.currentWindowOrigin = colOrigin
                engine.currentWindowClip = baseClip.map { Self.intersectRect($0, colClip) } ?? colClip
                engine.recordGeometry(
                    viewNumber: sidebarPage.number,
                    windowOrigin: colOrigin,
                    frame: Rect(x: 0, y: 0, width: paneW, height: whole.height))
                sidebarPage.arrange(width: paneW, height: whole.height)
                if !(sidebarPage is WinUINavigationView) {
                    engine.markArrangedInCurrentPass(sidebarPage.number, width: paneW, height: whole.height)
                }
                engine.currentWindowOrigin = prevOrigin
                engine.currentWindowClip = prevClip
            }
        }

        if pages.count == 2, let detailPage = pages[1].view as? WinUILayoutView,
           !detailPage.isDetached, !detailPage.isPooled,
           detailW > 0.5, whole.height > rowH + 0.5 {
            let colH = max(0, whole.height - rowH)
            let colOrigin = Point(x: baseOrigin.x + detailX, y: baseOrigin.y + whole.y + rowH)
            let colClip = Rect(x: colOrigin.x, y: colOrigin.y, width: detailW, height: colH)
            let prevOrigin = engine.currentWindowOrigin
            let prevClip = engine.currentWindowClip
            engine.currentWindowOrigin = colOrigin
            engine.currentWindowClip = baseClip.map { Self.intersectRect($0, colClip) } ?? colClip
            engine.recordGeometry(
                viewNumber: detailPage.number,
                windowOrigin: colOrigin,
                frame: Rect(x: 0, y: 0, width: detailW, height: colH))
            detailPage.arrange(width: detailW, height: colH)
            if !(detailPage is WinUINavigationView) {
                engine.markArrangedInCurrentPass(detailPage.number, width: detailW, height: colH)
            }
            engine.currentWindowOrigin = prevOrigin
            engine.currentWindowClip = prevClip
        } else if pages.count > 2, detailW > 0.5, whole.height > rowH + 0.5 {
            var midRects = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
            let midH = max(0, whole.height - rowH)
            if swiftomniui_winui_split_column_rects(middle.handle, detailW, midH, &midRects) {
                let midBaseX = baseOrigin.x + detailX
                let midBaseY = baseOrigin.y + whole.y + rowH
                // Inner trailing split: detail slot is content column (pages[1]), pane slot is auxiliary detail (pages[2]).
                let contentX = midRects[2], contentW = midRects[3]
                let auxX = midRects[0], auxW = midRects[1], auxVis = midRects[5]
                if let contentPage = pages[1].view as? WinUILayoutView,
                   !contentPage.isDetached, !contentPage.isPooled, contentW > 0.5 {
                    let colOrigin = Point(x: midBaseX + contentX, y: midBaseY)
                    let colClip = Rect(x: colOrigin.x, y: colOrigin.y, width: contentW, height: midH)
                    let prevOrigin = engine.currentWindowOrigin
                    let prevClip = engine.currentWindowClip
                    engine.currentWindowOrigin = colOrigin
                    engine.currentWindowClip = baseClip.map { Self.intersectRect($0, colClip) } ?? colClip
                    engine.recordGeometry(
                        viewNumber: contentPage.number,
                        windowOrigin: colOrigin,
                        frame: Rect(x: 0, y: 0, width: contentW, height: midH))
                    contentPage.arrange(width: contentW, height: midH)
                    if !(contentPage is WinUINavigationView) {
                        engine.markArrangedInCurrentPass(contentPage.number, width: contentW, height: midH)
                    }
                    engine.currentWindowOrigin = prevOrigin
                    engine.currentWindowClip = prevClip
                }
                if let auxPage = pages[2].view as? WinUILayoutView,
                   !auxPage.isDetached, !auxPage.isPooled, auxW > 0.5, auxVis > 0.5 {
                    let colOrigin = Point(x: midBaseX + auxX, y: midBaseY)
                    let colClip = Rect(x: colOrigin.x, y: colOrigin.y, width: auxVis, height: midH)
                    let prevOrigin = engine.currentWindowOrigin
                    let prevClip = engine.currentWindowClip
                    engine.currentWindowOrigin = colOrigin
                    engine.currentWindowClip = baseClip.map { Self.intersectRect($0, colClip) } ?? colClip
                    engine.recordGeometry(
                        viewNumber: auxPage.number,
                        windowOrigin: colOrigin,
                        frame: Rect(x: 0, y: 0, width: auxW, height: midH))
                    auxPage.arrange(width: auxW, height: midH)
                    if !(auxPage is WinUINavigationView) {
                        engine.markArrangedInCurrentPass(auxPage.number, width: auxW, height: midH)
                    }
                    engine.currentWindowOrigin = prevOrigin
                    engine.currentWindowClip = prevClip
                }
            }
        }
    }

    private static func intersectRect(_ a: Rect, _ b: Rect) -> Rect {
        let x0 = max(a.x, b.x)
        let y0 = max(a.y, b.y)
        let x1 = min(a.x + a.width, b.x + b.width)
        let y1 = min(a.y + a.height, b.y + b.height)
        return Rect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    /// A newly created window already knows its client width before activation.
    /// Establish a wide window's initial pane while it is still detached, so
    /// its first native frame has the sidebar content instead of a closed pane.
    func prepareFirstPresentation(width: Double) {
        guard width.isFinite, width > 0 else { return }
        // Select Inline/Overlay before opening the pane or activating XAML.
        // ActualWidth is still zero while this window is detached.
        sidebar.prepareFirstRoom(width: width)
        if width >= WinUISidebarView.expandsAt { adaptToFirstRoom(width: width) }
    }

    private func safeArea(for page: WinUIView, in bounds: Rect) -> SafeAreaContext {
        // The native page proposal already includes the extended viewport.
        // Convert that proposal, never the last Arrange's height/Y: after an
        // auxiliary-detail toggle those metrics belong to the previous native
        // parent and can silently remove/double the toolbar contribution.
        let whole = layoutSafeArea(in: bounds).bounds
        let top = max(0, bounds.y - whole.y)
        let bottom = max(0, whole.y + whole.height - bounds.y - bounds.height)
        let row = pages.dropFirst().first?.view === page ? (detailRow?.laidOutFrame.height ?? 0) : 0
        let offset = isAttached && page.isAttached ? page.layoutOffset(relativeTo: self) : nil
        let width = offset == nil ? bounds.width : max(bounds.width, contextBounds.width)
        let proposal = Rect(0, 0, width, max(0, bounds.height - top - bottom + row))
        let x = max(0, min(offset?.x ?? 0, max(0, width - bounds.width)))
        let place = Rect(x, -top + row, bounds.width, bounds.height)
        return layoutSafeArea(in: proposal)
            .child(in: place, preservingOutsets: page.carriesSafeAreaOutsets)
            .resizedLayout(to: bounds)
    }

    override func safeAreaChanged() {
        super.safeAreaChanged()
        // Native pages have no `placingLayout` to receive the usual context
        // assignment. Their root closures read the new region on arrangement.
        for page in pages {
            if isReceivingLayoutContext { page.view.withLayoutContext { page.view.safeAreaChanged() } }
            else { page.view.safeAreaChanged() }
        }
    }

    private func release(_ page: WinUIView) {
        guard page.nativeLayoutOwner === self else { return }
        page.nativeLayoutOwner = nil
        page.rootSafeAreaContext = nil
        page.safeAreaContext = nil
    }

    /// The host's one adaptation: a window wide enough for both panes opens with its sidebar shown, and says so.
    private func adaptToFirstRoom(width: Double) {
        let opens = adaptation.room(width, breakpoint: WinUISidebarView.expandsAt, shown: isPresented)
        guard automaticallyOpensSidebar, opens else { return }

        present(true)
        if let visibility = effectiveVisibility { onVisibilityChanged?(visibility) }
        else { onPresentationChanged?(true) }
    }

    private func configure() {
        if WinUIView.arranging > 0 || WinUIView.measuring > 0 {
            guard !configurationPending else { return }
            configurationPending = true
            WinUIDoorbell.afterPass { [weak self] in
                guard let self else { return }
                self.configurationPending = false
                guard !self.isDetached else { return }
                self.configure()
            }
            return
        }
        ProgramWrite.perform {
            let three = pages.count > 2 && SplitColumnWidth(detailWidthBounds, defaultIdeal: 320).maximum != 0
            var next: [NativeSlot] = []
            if let pane = pages.first?.view { next.append(NativeSlot(owner: sidebar, position: 0, view: pane)) }
            if three {
                next.append(NativeSlot(owner: sidebar, position: 2, view: middle))
                next.append(NativeSlot(owner: middle, position: 0, view: pages[2].view))
                next.append(NativeSlot(owner: middle, position: 2, view: pages[1].view))
            } else if pages.count > 1 {
                next.append(NativeSlot(owner: sidebar, position: 2, view: pages[1].view))
            }
            if let detailRow { next.append(NativeSlot(owner: three ? middle : sidebar, position: 1, view: detailRow)) }
            let moved = next.filter { new in
                !ownedSlots.contains { old in
                    old.owner === new.owner && old.position == new.position && old.view === new.view
                }
            }.map(\.view)
            // Detach only changed slots, before attaching any moved page. Replacing
            // the detail must not unload an unchanged pane and its scroll presenter.
            for old in ownedSlots where !next.contains(where: {
                $0.owner === old.owner && $0.position == old.position && $0.view === old.view
            }) {
                old.owner.remove(old.view)
            }
            ownedSlots = next
            if three {
                let detail = SplitColumnWidth(detailWidthBounds, defaultIdeal: 320)
                let content = SplitColumnWidth(contentPaneLength)
                middle.set(
                    sidebar: pages[2].view, detail: pages[1].view, row: detailRow, open: true,
                    widths: detail, contentShown: isContentPresented, contentWidths: content)
                sidebar.set(
                    sidebar: pages.first?.view, detail: middle, row: nil,
                    open: isPresented, widths: SplitColumnWidth(sidebarPaneLength),
                    contentWidths: SplitColumnWidth([middle.minimumRoom, -1, -1]), animated: !reducesMotion())
            } else {
                sidebar.set(
                    sidebar: pages.first?.view, detail: pages.dropFirst().first?.view, row: detailRow,
                    open: isPresented, widths: SplitColumnWidth(sidebarPaneLength),
                    contentWidths: SplitColumnWidth(contentPaneLength), animated: !reducesMotion())
            }
            // Register semantic pages, not the nested native SplitView wrappers:
            // main content and trailing detail must remain separate blur sources.
            let columns: [OpaquePointer?] = pages.prefix(three ? 3 : 2).map { $0.view.handle }
            columns.withUnsafeBufferPointer {
                swiftomniui_winui_material_columns(handle, $0.baseAddress, Int32($0.count))
            }
            // A two/three-column switch reparents the retained NavigationStack.
            // Its old native proposal/context is no longer valid even if the
            // Swift owner and eventual page dimensions are unchanged.
            for view in moved where view.nativeLayoutOwner === self {
                view.safeAreaContext = nil
                view.nativeParentChanged()
                view.safeAreaChanged()
            }
        }
    }

    override func detach() {
        swiftomniui_winui_material_columns(handle, nil, 0)
        for page in pages { release(page.view) }
        sidebar.clear()
        middle.clear()
        ownedSlots = []
        super.detach()
        onPresentationChanged = nil
        onVisibilityChanged = nil
        middle.detach()
        sidebar.detach()
    }
}
