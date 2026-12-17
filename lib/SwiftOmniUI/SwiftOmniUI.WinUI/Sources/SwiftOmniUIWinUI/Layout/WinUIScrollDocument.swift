//
//  WinUIScrollDocument.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// What a ScrollView's scroller moves: its content where the core's scroll arithmetic puts it, in a document the
/// scroller makes at least as large as its viewport.
/// Design: docs/design/platforms/winui/layout.md#scrolling
@MainActor
final class WinUIScrollDocument: WinUILayoutView {
    override var canHostDisplayList: Bool { false }
    /// The ScrollView this document is the content of; a lazy run under it
    /// climbs to it for the window.
    weak var scrollView: WinUIScrollView?

    /// The room inside the scroller's own edge, in DIPs.
    var padding = EdgeInsets(0) {
        didSet {
            guard padding != oldValue else { return }
            // When WinUIScrollView commits `layoutPadding` after a pass that
            // already measured and arranged this document with that exact
            // padding, skip redundant native invalidation.
            if padding == layoutPadding, arrangedLayoutPadding == padding { return }
            invalidateMeasurements()
        }
    }

    /// The pass's resolved padding; assigning it has no native side effects.
    var layoutPadding = EdgeInsets(0)
    private var arrangedLayoutPadding: EdgeInsets?
    var consumedInsets = EdgeInsets(0)

    var orientation = Axis.vertical {
        didSet { if orientation != oldValue { invalidateMeasurements() } }
    }

    /// The scroller's own measure stands on this document: a change beneath forgets it too, or the presenter
    /// keeps the extent it read last.
    override func invalidateOwnMeasurements() {
        scrollView?.subtreeInvalidationGen &+= 1
        super.invalidateOwnMeasurements()
        scrollView?.scroller.invalidateMeasure()
    }

    override func invalidateNativeMeasure() {
        scrollView?.subtreeInvalidationGen &+= 1
        super.invalidateNativeMeasure()
    }

    override func contentSize(width: Double?) -> LayoutSize {
        ScrollArithmetic.contentSize(of: items.first, padding: layoutPadding, orientation: orientation, width: width)
    }

    override var hasNativeProposals: Bool { true }
    override var retainsArithmeticOnNativeMeasure: Bool { true }
    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        guard let item = items.first, item.isShown else { return [] }
        let arranged = ScrollArithmetic.arrange(item, padding: layoutPadding, orientation: orientation,
                                                in: LayoutSize(width: width ?? size.width, height: size.height))
        return [NativeProposal(view: item.view, place: arranged.place)]
    }

    var contentPlacedSize: (width: Double, height: Double) {
        guard let place = items.first?.view.placed else { return (0, 0) }
        return (place.width, place.height)
    }

    override var passesPresentedRoom: Bool {
        scrollView?.isTravellingViewport == true
    }

    /// Its own size is the document's: never smaller than the viewport, which the scroller sees to.
    override func arrange(in bounds: Rect) {
        arrangedLayoutPadding = layoutPadding
        for proposal in preparedLayoutPlan(in: bounds) { proposal.view?.layout(proposal.place) }
        scrollView?.onGeometryChanged?()
    }
    override func context(for child: WinUIView, at place: Rect) -> SafeAreaContext {
        // The document's margins consumed the viewport's contributions.
        // Scrolling cannot make those contributions reappear in inner readers.
        SafeAreaContext(bounds: Rect(0, 0, place.width, place.height),
                        consumed: consumedInsets)
    }

}
