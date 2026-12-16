//
//  AndroidLayoutItem.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// One child as its Android layout places it: its view, and what the layout reads of it.
@MainActor
struct AndroidLayoutItem: LayoutChild {
    /// The child's view.
    let view: AndroidView

    /// What the layout reads of the child.
    var values = LayoutValues()

    /// Whether the child is shown; a hidden child takes no room.
    var isShown = true

    /// The mounted element the view presents, whose place its layout animates; 0 for none.
    var mount: UInt64 = 0

    /// Fades the view in as it joins a standing layout; nil for a view that simply appears.
    var fadeIn: ((Animation, Rect) -> Void)?

    /// Whether the view animates out where it stood: kept in the subviews, taking no room.
    var departing = false

    /// The view's size for the width offered to it, its stated sizes and bounds applied. A stated width is the
    /// width it is measured at, so words wrap to it; a most width bounds the offer.
    func size(offered width: Double?) -> LayoutSize {
        let widthSpec: Int32
        if let stated = values.width {
            widthSpec = ViewConstants.spec(ViewConstants.exactly, view.pixels(values.boundedWidth(stated)))
        } else if let limit = [width, values.maximumWidth].compactMap(\.self).min() {
            widthSpec = ViewConstants.spec(ViewConstants.atMost, view.pixels(limit))
        } else {
            widthSpec = ViewConstants.unspecified
        }
        let measured = view.measure(width: widthSpec, height: ViewConstants.unspecified)

        return LayoutSize(
            width: values.boundedWidth(values.width ?? Double(measured.width) / view.density),
            height: values.boundedHeight(values.height ?? Double(measured.height) / view.density))
    }

    /// Whether a parent would place this item as it places `other`.
    func arranges(like other: AndroidLayoutItem) -> Bool {
        view === other.view && values == other.values && isShown == other.isShown
    }
}
