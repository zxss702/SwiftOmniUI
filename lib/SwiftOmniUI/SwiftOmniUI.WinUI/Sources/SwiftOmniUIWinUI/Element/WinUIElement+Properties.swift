//
//  WinUIElement+Properties.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// The native element: made, and given the element's properties.
extension WinUIElement {
    /// Gives the view its context menu again once the menu changed or went.
    /// Design: docs/design/platforms/winui/pages.md#menus
    func refreshContextMenu() {
        guard contextMenuChanged || hadContextMenu, let view else { return }
        let menu = element.children.first { $0.type == .contextMenu }?.winUI
        guard contextMenuChanged || (hadContextMenu && menu == nil) else { return }
        contextMenuChanged = false
        hadContextMenu = menu != nil
        let nativeHost = view.nearestNativeHost
            ?? flatteningParentLayout.flatMap { resolvedFlatteningNativeHost(from: $0) }
        if hadContextMenu && view.isLayoutOnly && !(nativeHost is WinUILazyView) {
            view.setLayoutOnly(false)
        }
        view.setContextMenu(WinUIMenu(menu))
    }

    /// Whether the element stands on the window's chrome - under a toolbar's items or a title view - where a
    /// control is the bar's own.
    var standsInToolbar: Bool {
        var ancestor = element.parent
        while let each = ancestor {
            // A popover's card is no part of the bar its anchor stands on.
            if each.type == .popover { return false }
            if each.type == .toolbarItems || each.type == .titleView { return true }
            ancestor = each.parent
        }
        return false
    }

    private func canCreatePlainGPUButton() -> Bool {
        guard type == .button, !standsInToolbar else { return false }
        guard let rawStyle = element.value(ButtonContract.buttonStyle.token)?.enumeration,
              rawStyle == ButtonStyleKind.plain.rawValue || rawStyle == ButtonStyleKind.borderless.rawValue else {
            return false
        }
        guard element.value(.text) == nil,
              element.value(.icon) == nil,
              element.value(ButtonContract.isOn.token) == nil,
              element.value(ButtonContract.shortcut.token) == nil else {
            return false
        }
        return true
    }

    func makeView() -> WinUIView? {
        if type == .button, standsInToolbar, element.value(.icon) != nil || element.value(.text) != nil {
            // The bar's own button, made here as the list is: the registration's members still reach it. A button
            // with only a view of the author's for a label is the platform's, carried in the bar's container.
            let button = WinUIButtonView(toolbar: true)
            button.onClicked = { [weak self] in self?.send(.clicked, []) }
            button.onToggled = { [weak self] on in self?.report(.isOn, .toggled, .bool(on)) }
            button.onPressed = { [weak self] in self?.send(.pressed, []) }
            button.onReleased = { [weak self] in self?.send(.released, []) }
            return button
        }
        if canCreatePlainGPUButton() {
            let button = canCreateZeroComPlainButton()
                ? WinUIRecyclePool.dequeueZeroComPlainButton()
                : WinUIRecyclePool.dequeuePlainButton()
            button.onClicked = { [weak self] in self?.send(.clicked, []) }
            button.onPressed = { [weak self] in self?.send(.pressed, []) }
            button.onReleased = { [weak self] in self?.send(.released, []) }
            return button
        }
        if type == .menuButton, standsInToolbar { return WinUIMenuButtonView(toolbar: true) }
        if element.isLayoutDivider {
            return canCreateZeroComGPULeaf()
                ? WinUIRecyclePool.dequeueZeroComDivider()
                : WinUIRecyclePool.dequeueDivider()
        }
        if canCreateZeroComGPULeaf() {
            switch type {
            case .text: return WinUIRecyclePool.dequeueZeroComLabel()
            case .image: return WinUIRecyclePool.dequeueZeroComImage()
            case .rectangle, .ellipse, .path: return WinUIRecyclePool.dequeueZeroComPath()
            default: break
            }
        }
        if canCreateZeroComFlattenedLayout() {
            switch type {
            case .vStack: return WinUIRecyclePool.dequeueZeroComStack(axis: .vertical)
            case .hStack: return WinUIRecyclePool.dequeueZeroComStack(axis: .horizontal)
            case .zStack: return WinUIRecyclePool.dequeueZeroComZStack()
            case .grid: return WinUIRecyclePool.dequeueZeroComGrid()
            default: break
            }
        }
        if type == .list, let host {
            return WinUIItemsView(cells: ItemsCells(element, in: host.runtime), reducesMotion: { [weak host] in
                host?.runtime.reducesMotion() ?? false
            })
        }
        if type == .lazyVStack || type == .lazyHStack, let host {
            return WinUILazyStackView(
                axis: type == .lazyVStack ? .vertical : .horizontal,
                cells: LazyCells(element, in: host.runtime))
        }
        if type == .lazyVGrid || type == .lazyHGrid, let host {
            return WinUILazyGridView(
                axis: type == .lazyVGrid ? .vertical : .horizontal,
                cells: LazyCells(element, in: host.runtime))
        }
        // A child its parent's view draws - a map's marker - has no view of its own.
        if element.isDrawnByParent(in: WinUIRegistrations.registry) { return nil }
        if let registered = WinUIRegistrations.registry.makeView(
            for: type,
            sending: { [weak self] event, values in self?.send(event, values) },
            reporting: { [weak self] property, event, value in self?.report(property, event, value) }
        ) {
            if let scroll = registered as? WinUIScrollView { follow(scroll) }
            if let popover = registered as? WinUIPopoverView { popover.anchor = { [weak self] in self?.popoverAnchor } }
            return registered
        }
        guard !NodeType.viewlessTypes.contains(type) else { return nil }

        switch type {
        case .page, .overlay: return WinUISingleChildView()
        case .navigationStack: return WinUINavigationView()
        case .navigationSplitView:
            return WinUISplitView(reducesMotion: { [weak self] in
                self?.host?.runtime.reducesMotion() ?? false
            })
        case .tabView: return WinUITabbedView()
        default: return WinUIUnsupportedView(type)
        }
    }

    /// Whether the host shows an entry as unsupported: no registration makes it, and it is no page's, no part of
    /// another view and no structure.
    static func showsUnsupported(_ type: NodeType) -> Bool {
        !WinUIRegistrations.registry.realization.elements.contains(type.name)
            && !NodeType.viewlessTypes.contains(type) && !NodeType.pageTypes.contains(type) && type != .overlay
    }

    /// Puts the changed properties on the element - a patch's or a frame's, the program's write either way: its
    /// registration's first, then what every element takes.
    /// Design: docs/design/host/patches.md#program-write
    func applyProperties(changed: Set<Prop>, followingPresentation: Bool = false, wasDescribed: Bool = true) {
        guard !changed.isEmpty else { return }
        guard let view else {
            if !changed.isDisjoint(with: MountedElement.arrangedProperties) { parent?.invalidateMeasurements() }
            return
        }
        if changed.count == 1, changed.first == .opacity {
            view.setOpacity(value(.opacity)?.number ?? 1)
            return
        }

        let taken = WinUIRegistrations.registry.apply(
            changed, to: view, of: type,
            reading: { [element] in element.value($0) })

        var transformChanged = false
        var accessibilityChanged = false
        var registeredLayoutChanged = false
        var ownPlacementChanged = false
        var needsMeasureInvalidation = false
        let registeredPropsAffectSize = view.registeredPropertiesAffectSize
        let registeredLayoutProps = view.registeredLayoutProperties
        let hasRegisteredLayoutProps = !registeredLayoutProps.isEmpty
        let hasTaken = !taken.isEmpty
        let allTaken = hasTaken && taken.count == changed.count

        for property in changed {
            if hasRegisteredLayoutProps, !registeredLayoutChanged, registeredLayoutProps.contains(property) {
                registeredLayoutChanged = true
            }
            let isArranged = MountedElement.arrangedProperties.contains(property)
            if !ownPlacementChanged, isArranged {
                ownPlacementChanged = true
            }
            let isTaken = allTaken || (hasTaken && taken.contains(property))
            if !needsMeasureInvalidation,
               (registeredPropsAffectSize || !isTaken || isArranged),
               !MountedElement.unmeasuredProperties.contains(property) {
                needsMeasureInvalidation = true
            }
            guard !isTaken else { continue }
            if !transformChanged, MountedElement.transformProperties.contains(property) {
                transformChanged = true
            }
            if !accessibilityChanged, MountedElement.accessibilityProperties.contains(property) {
                accessibilityChanged = true
            }
            switch property {
            case .allowDrop: view.setFileDrop(value(.allowDrop)?.bool == true)
            case .opacity: view.setOpacity(value(.opacity)?.number ?? 1)
            case .blur: view.setBlur(value(.blur)?.number ?? 0)
            case .blendMode: view.setMultiplyBlend(value(.blendMode)?.enumeration == BlendMode.multiply.rawValue)
            case .isEnabled: view.setEnabled(value(.isEnabled)?.bool ?? true)
            case .isVisible: view.setShown(isShown)
            // Ignored, the view and all in it are passed over: a click goes to what is under it.
            case .ignoresInput: view.setIgnoresInput(element.bool(.ignoresInput) == true)
            case .selectionActive, .selectionDragPoint:
                view.updateSelectionInteraction(active: value(.selectionActive)?.bool ?? false,
                    point: value(.selectionDragPoint)?.numbers ?? [],
                    send: { [weak self] event, values in self?.send(event, values) })
            case .pointerStyle:
                swiftomniui_winui_set_pointer_style(view.handle, value(.pointerStyle)?.enumeration ?? -1)
            case .hint:
                if let hint = value(.hint)?.string {
                    hint.withCString { swiftomniui_winui_set_tooltip(view.handle, $0) }
                } else {
                    swiftomniui_winui_set_tooltip(view.handle, nil)
                }
            case .background: (view as? WinUILayoutView)?.setBackground(value(.background))
            case .contentPadding where type == .page:
                (view as? WinUISingleChildView)?.padding = element.insets(.contentPadding)
            default: break
            }
        }
        if transformChanged { view.setTransform(element.drawingTransform) }
        if accessibilityChanged {
            view.setAccessibility(element.accessibilityWords)
        }
        if let layers = view as? WinUIZStackView { _ = layers }

        if registeredLayoutChanged || needsMeasureInvalidation {
            // During initial mount of a new subtree (cold load / lazy row scroll-in),
            // children apply before their brand-new parent (`!parent.hasAppliedProperties`),
            // which will collect all children and invalidate once in its own `applied()`.
            if wasDescribed || parent?.hasAppliedProperties != false {
                invalidateMeasurements(ownPlacementChanged: ownPlacementChanged,
                                       followingPresentation: followingPresentation)
            }
        }
    }

    /// Forgets affected sizes through the layout that measures this view.
    /// A reader's content cannot change its own parent's layout proposal.
    func invalidateMeasurements(ownPlacementChanged: Bool = false, followingPresentation: Bool = false) {
        var invalidated: Set<ObjectIdentifier> = []
        func invalidate(_ view: WinUIView?) {
            guard let view, invalidated.insert(ObjectIdentifier(view)).inserted else { return }
            if followingPresentation { (view as? WinUITravellingLayout)?.followsPresentationFrame() }
            if let layout = view as? WinUILayoutView {
                layout.invalidateOwnMeasurements()
            } else { view.invalidateMeasure() }
        }
        var element: WinUIElement? = self
        while let each = element {
            // An entry of an List is measured by its cell; the list's own size never follows its items.
            if let items = each.parent?.view as? WinUIItemsView {
                items.remeasure(each.element)
                break
            }
            // A lazy panel's own placement can invalidate its outer owner;
            // a row's content stops here. Never merge those two boundaries.
            if !(each.view is WinUILazyView), !followingPresentation,
               !WinUILayoutUpdates.visitLogicalAncestors(each) { break }
            // A SplitView hosts its sidebar and detail columns in independent
            // native slots whose pane widths never depend on a column's inner
            // content. Stopping before invalidating the SplitView keeps a
            // detail update (e.g. composer bar text) from re-laying out the sidebar.
            if each.view is WinUISplitView, each !== self { break }
            invalidate(each.view)
            if each.element.isGeometryReader, each !== self || !ownPlacementChanged {
                if each === self { return }
                break
            }
            // The lazy panel measures its dirty rows and reports only an actual
            // change to its returned extent. Mounting a new visible Text must
            // not invalidate the whole window before that comparison.
            if each.view is WinUILazyView, each !== self || !ownPlacementChanged { break }
            // A popover's card is its own room: nothing its content asks reaches the layout its anchor stands in.
            if each.type == .popover { break }
            element = each.parent
        }

        // Logical placement can include extra layouts outside the mounted
        // ancestry. Their arithmetic caches must observe the same change.
        if view is WinUILazyView, !ownPlacementChanged { return }
        var layout = (view ?? parent?.nearestView)?.placingLayout
        while let parent = layout {
            guard followingPresentation || WinUILayoutUpdates.visitNativeAncestors(parent) else { break }
            // Most placing parents are also mounted ancestors. Only the extra
            // native layouts (notably scroll documents) need another invalidation.
            invalidate(parent)
            if parent is WinUILazyView || parent.sourceElement?.isGeometryReader == true { break }
            layout = (parent as? WinUIScrollDocument)?.scrollView ?? parent.placingLayout
        }
    }

    /// Hands the scroller's reports to this element, and its wish for the display's frames to the renderer.
    private func follow(_ scroll: WinUIScrollView) {
        scroll.onOffsetChanged = { [weak self] old, new in self?.scrolled(from: old, to: new) }
        scroll.onScrollStopped = { [weak self, weak scroll] in
            guard let self, let host = self.host, let scroll, !scroll.isDetached else { return }
            host.runtime.performUserTransaction {
                // The deferred geometry report may not yet include the last snap offset.
                if self.element.events[.scrollGeometryChanged] != nil, let numbers = scroll.scrollGeometryNumbers {
                    self.element.reportScrollGeometry(numbers, in: host.runtime)
                }
                self.element.send(.scrollStopped, [], in: host.runtime)
            }
        }
        scroll.onGeometryChanged = { [weak self, weak scroll] in
            guard let self, let scroll, self.element.events[.scrollGeometryChanged] != nil else { return }
            self.scheduleScrollGeometryReport(for: scroll)
        }
        scroll.onFramesWanted = { [weak self, weak scroll] in
            if let scroll { self?.host?.runtime.frames.serve(scroll, order: scroll.number) }
        }
    }

    private func scheduleScrollGeometryReport(for scroll: WinUIScrollView) {
        guard !scrollGeometryReportPending else { return }
        scrollGeometryReportPending = true
        WinUIDoorbell.afterPass { [weak self, weak scroll] in
            guard let self else { return }
            self.scrollGeometryReportPending = false
            guard let host = self.host, let scroll, !scroll.isDetached,
                  self.element.events[.scrollGeometryChanged] != nil,
                  let numbers = scroll.scrollGeometryNumbers else { return }
            host.runtime.performUserTransaction {
                self.element.reportScrollGeometry(numbers, in: host.runtime)
            }
        }
    }

    /// The view of this element or the nearest one above it.
    var nearestView: WinUIView? {
        view ?? parent?.nearestView
    }

    private static let flatteningBoundaries: Set<NodeType> = [
        .toolbarItems, .toolbarItem, .titleView, .leadingContent, .trailingContent,
        .content, .titleBar, .menuBar, .menu, .modalStack, .popover, .contextMenu, .overlay
    ]

    /// The enclosing layout that actually arranges this element, stopping at
    /// chrome/slot/modal boundaries whose roots are hosted directly by WinUI
    /// chrome (e.g. TitleBar toolbar items) rather than the enclosing page.
    var flatteningParentLayout: WinUILayoutView? {
        var cursor = parent
        while let current = cursor {
            if let view = current.view { return view as? WinUILayoutView }
            if Self.flatteningBoundaries.contains(current.type) { return nil }
            cursor = current.parent
        }
        return nil
    }

    /// The view a popover's card stands beside: what the element it hangs off shows - that element's view, else
    /// the first view of its content, else the nearest view above it.
    var popoverAnchor: WinUIView? {
        guard let parent else { return nil }
        if let view = parent.view { return view }
        return parent.element.arrangedChildren.lazy.compactMap(\.presentingElement).first?.winUI.view
            ?? parent.nearestView
    }
}
