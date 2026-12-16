//
//  WinUIRegistrations+Items.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WinUIRegistrations {
    /// An List: WinUI's own List, which the host makes itself - its cells ask the tree for what they hold
    /// (`ItemsCells`). Its entries, layout and choice; the user's choosing, invoking and reaching the end; and the
    /// cells it holds.
    static func items(_ registry: Registry<WinUIView>) {
        registry.add(ListContract.self, madeByHost: WinUIItemsView.self) { list in
            list.applies([
                ListContract.items, ListContract.itemsLayout, ListContract.listStyle,
                ListContract.selectionMode,
                ListContract.selectedItems, ListContract.endReachedWithin,
            ]) { view, values in
                view.apply(
                    layout: values[ListContract.itemsLayout] ?? .list(),
                    style: values[ListContract.listStyle] ?? .automatic,
                    mode: values[ListContract.selectionMode] ?? .none)
            }
            list.raises(ListContract.selectionChanged)
            list.raises(ListContract.itemActivated)
            list.raises(ListContract.endReached)
            list.raises(ListContract.realizedChanged)
        }
    }
}
