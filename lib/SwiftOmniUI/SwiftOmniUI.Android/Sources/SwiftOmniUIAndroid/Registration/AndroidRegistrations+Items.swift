//
//  AndroidRegistrations+Items.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension AndroidRegistrations {
    /// An List: AndroidX's recycler, which the host makes itself - its cells ask the tree for what they hold
    /// (`ItemsCells`). Its entries, layout and choice; the user's choosing, opening and reaching the end; and the
    /// cells it holds.
    static func items(_ registry: Registry<AndroidView>) {
        registry.add(ListContract.self, madeByHost: AndroidItemsView.self) { list in
            list.applies([
                ListContract.items, ListContract.itemsLayout, ListContract.selectionMode,
                ListContract.selectedItems, ListContract.endReachedWithin,
            ]) { view, values in
                view.apply(
                    layout: values[ListContract.itemsLayout] ?? .list(),
                    mode: values[ListContract.selectionMode] ?? .none)
            }
            list.raises(ListContract.selectionChanged)
            list.raises(ListContract.itemActivated)
            list.raises(ListContract.endReached)
            list.raises(ListContract.realizedChanged)
        }
    }
}
