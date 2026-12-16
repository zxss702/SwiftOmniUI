//
//  WinUIItemCell.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A cell of a List: a lightweight (zero-COM flattened when pure GPU) container
/// holding one entry's subtree inside `WinUIItemsView`'s `LazyStack`-based stack.
@MainActor
final class WinUIItemCell: WinUISingleChildView, ItemsHolding {
    /// The identity held, where the cell holds one.
    private(set) var identity: String?

    /// The entry whose subtree the cell shows, where it shows one.
    private(set) weak var shown: MountedElement?

    /// Whether the cell is as tall as the list, and asks for its width - in a row.
    var across = false

    /// The list the cell stands in.
    weak var owner: WinUIItemsView?

    /// The row's accessible spoken name, updated as its entry changes.
    private(set) var spokenName = ""

    override init() {
        super.init(flattened: true)
    }

    func hold(_ identity: String, _ item: MountedElement?) {
        self.identity = identity
        guard item !== shown || items.isEmpty != (item == nil) else { return }
        shown = item
        setItems(item?.winUI.layoutItem.map { [$0] } ?? [])
    }

    func letGo() {
        identity = nil
        shown = nil
        spokenName = ""
        setItems([])
    }

    override func arrange(in bounds: Rect) {
        super.arrange(in: bounds)
        spokenName = shown?.spokenWords ?? ""
    }

    override func measure(width: Double, height: Double) -> LayoutSize {
        let size = super.measure(width: width, height: height)
        guard across, height.isFinite else { return size }
        return LayoutSize(width: size.width, height: height)
    }

    override func contentSize(width: Double?) -> LayoutSize {
        guard shown != nil, !items.isEmpty else {
            return across ? LayoutSize(width: 44, height: 0) : LayoutSize(width: width ?? 0, height: 44)
        }
        return super.contentSize(width: width)
    }
}
