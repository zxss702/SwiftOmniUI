//
//  AndroidScrollDocument.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// What a ScrollView's Android scroller moves: its content where the core's scroll arithmetic puts it,
/// in a document the scroller makes at least as large as its viewport.
/// Design: docs/design/platforms/android/layout.md#scrolling
@MainActor
final class AndroidScrollDocument: AndroidLayoutView {
    /// The room inside the scroller's own edge, in points.
    var padding = EdgeInsets(0) {
        didSet { if padding != oldValue { invalidateMeasurements() } }
    }

    var orientation = Axis.vertical {
        didSet { if orientation != oldValue { invalidateMeasurements() } }
    }

    /// The document placed its children: the lazy runs among them hear where
    /// the scroller's window stands.
    var onArranged: (() -> Void)?

    override func contentSize(width: Double?) -> LayoutSize {
        ScrollArithmetic.contentSize(of: items.first, padding: padding, orientation: orientation, width: width)
    }

    /// Its own size is the document's: never smaller than the viewport, which the scroller saw to.
    override func arrange(in bounds: Rect) {
        guard let item = items.first, item.isShown else { return }

        let arranged = ScrollArithmetic.arrange(
            item, padding: padding, orientation: orientation,
            in: LayoutSize(width: bounds.width, height: bounds.height))
        item.view.layout(arranged.place)
        onArranged?()
    }
}
