//
//  WinUIElement+Layout.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// Children placed: the layout item each child gives its parent.
extension WinUIElement {
    /// An explicit visibility change refreshes only already-mounted insets in
    /// this scope. This is not part of scrolling or per-frame geometry work.
    func refreshSafeBarBackgrounds() {
        let key = Prop.hiddenSafeBarBackground
        func refresh(_ node: MountedElement) {
            if node.safeAreaInsetEdge != nil, let inset = node.winUI.view as? WinUIZStackView {
                inset.holdChildren()
                inset.invalidateMeasurements()
            }
            for child in node.currentChildren where child.value(key) == nil { refresh(child) }
        }
        refresh(element)
    }

    /// The view lays out, and its control writes, in the element's direction.
    func directionChanged() {
        view?.setDirection(element.layoutDirection)
    }

    /// Hands a layout its children's items, in order - a page's slots furnish it and stand in none of its room - and
    /// a label the runs of its spans.
    func arrangeChildren() {
        collectedLayoutItems()
        guard let view else { return }
        if let label = view as? WinUILabelView {
            if element.children.isEmpty && !hasRuns { return }
            return arrangeRuns(of: label)
        }
        if let items = view as? WinUIItemsView { return items.childrenChanged() }
        if let lazy = view as? WinUILazyView {
            let contentChanged = lazy.cells.takeItems()
            lazy.direction = element.layoutDirection
            lazy.setItems(element.arrangedChildren.compactMap { child in
                guard case .manual(let identity) = child.id, let item = child.winUI.layoutItem
                else { return nil }
                return (child.lazyIdentity ?? identity, item)
            }, contentChanged: contentChanged)
            return
        }
        if !(view is WinUILayoutView) && !(view is WinUIButtonView) && !(view is WinUIMenuButtonView) {
            return
        }
        if let layout = view as? WinUILayoutView,
           layout is WinUIStackView || layout is WinUIGridView || layout is WinUIZStackView
               || layout is WinUIScrollView {
            layout.direction = element.layoutDirection
            if !element.flatLeafSlots.isEmpty,
               element.slot != .none,
               let arena = element.slotArena,
               (layout is WinUIStackView || layout is WinUIGridView || layout is WinUIZStackView) {
                let childSlots = arena.children[Int(element.slot)]
                let mounted = element.arrangedChildren
                var bySlot: [SlotId: MountedElement] = Dictionary(minimumCapacity: mounted.count)
                for m in mounted where m.slot != .none { bySlot[m.slot] = m }
                var items: [WinUILayoutItem] = []
                items.reserveCapacity(childSlots.count)
                for cs in childSlots {
                    if element.flatLeafSlots.contains(cs) {
                        items.append(WinUILayoutItem(flatSlot: cs, arena: arena, parentType: element.type))
                    } else if let child = bySlot[cs], let item = child.winUI.layoutItem {
                        items.append(item)
                    }
                }
                for m in mounted where m.slot == .none || !childSlots.contains(m.slot) {
                    if let item = m.winUI.layoutItem { items.append(item) }
                }
                layout.setItems(items)
                return
            }
            let source = element.arrangedChildren
            var items: [WinUILayoutItem] = []
            items.reserveCapacity(source.count)
            for child in source {
                if let item = child.winUI.layoutItem { items.append(item) }
            }
            layout.setItems(items)
            return
        }
        let arranged = (type == .navigationStack ? element.stackedChildren : element.arrangedChildren).map(\.winUI)

        if let button = view as? WinUIButtonView {
            // The bar's button draws its picture in its own icon slot: the label child stands nowhere.
            if !button.isToolbarControl {
                button.setFace(arranged.first?.view)
            }
            return
        }

        if let menu = view as? WinUIMenuButtonView {
            // The menu is a slot's - the layout never places it, so it is read among the element's own children.
            menu.setFace(arranged.first?.view)
            menu.show(WinUIMenu(element.children.first { $0.type == .contextMenu }?.winUI))
            return
        }
        if let split = view as? WinUISplitView {
            split.detailWidthBounds = arranged.count > 2
                ? arranged.last?.element.pageValue(.preferredColumnWidth)?.numbers : nil
            split.sidebarPaneLength = arranged.first?.element.pageValue(.preferredColumnWidth)?.numbers
            split.contentPaneLength = arranged.count > 2
                ? arranged[1].element.pageValue(.preferredColumnWidth)?.numbers
                : nil
        }
        if let custom = view as? WinUICustomLayoutView {
            custom.direction = element.layoutDirection
            custom.setItems(
                arranged.compactMap(\.layoutItem),
                layout: CoreLink().customLayout(for: element.id))
            return
        }
        let layout = view as? WinUILayoutView
        layout?.direction = element.layoutDirection
        layout?.setItems(arranged.compactMap(\.layoutItem))
    }

    /// A label's spans as runs of its words (`MountedElement.textRuns`); without spans, its own words, once the runs
    /// are gone.
    private func arrangeRuns(of label: WinUILabelView) {
        guard let runs = element.textRuns else {
            if hasRuns {
                hasRuns = false
                if label.setRuns(nil) {
                    invalidateMeasurements()
                }
            }
            return
        }
        hasRuns = true
        if label.setRuns(runs) {
            invalidateMeasurements()
        }
    }

    /// What this element gives the layout it stands in: its view, or the first view of an element drawn by its parent.
    var layoutItem: WinUILayoutItem? {
        // A popover's card stands in no layout: its flyout holds it.
        guard type != .popover else { return nil }
        guard let view else {
            // What a departing element passes up departs with it.
            guard var item = children.lazy.compactMap(\.layoutItem).first else { return nil }
            if element.isDeparting { item.departing = true; item.isShown = false }
            if item.matchedGeometry == nil { item.matchedGeometry = element.value(.matchedGeometry)?.string }
            return item
        }

        // A child riding its removal transition stands where it last stood, outside the layout's room.
        var item = WinUILayoutItem(view: view, values: resolvedLayoutValues, isShown: isShown && !element.isDeparting)
        item.element = element
        item.mount = element.mount
        item.codeId = element.id
        item.matchedGeometry = element.value(.matchedGeometry)?.string
        item.departing = element.isDeparting
        if fadesIn {
            item.fadeIn = { [weak self] animation, room in self?.fadeIn(under: animation, room: room) }
        }
        return item
    }

    /// Whether the view is shown: as the tree says, or while it fades out.
    var isShown: Bool {
        element.standsShown
    }

    /// The element whose layout places this one: the nearest above it with a view.
    var layoutParent: WinUIElement? {
        guard let parent else { return nil }
        return parent.view != nil ? parent : parent.layoutParent
    }
}
