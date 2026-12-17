//
//  WinUIElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// The WinUI half of a mounted element: its native element and everything hung on it.
/// Design: docs/design/host/tree.md#the-native-half
@MainActor
final class WinUIElement: NativeElement {
    /// Optional focused-test instrumentation; ordinary mounting reads no clock.
    static var workObserver: ((String, NodeType, Double) -> Void)?
    /// The element of the mounted tree this is the WinUI half of; it owns this half.
    unowned let element: MountedElement

    /// The element's view; nil for an element drawn by its parent's, or none.
    private(set) var view: WinUIView?

    weak var host: WinUIRenderer?

    /// Whether a label shows its spans' runs in place of its own words.
    var hasRuns = false

    /// Whether the view was last given a context menu, and whether its menu changed in this patch.
    var hadContextMenu = false
    var contextMenuChanged = false
    var scrollGeometryReportPending = false
    var lastReportedLayoutGen: UInt64 = .max
    private var isFollowingFrame = false
    private var subtreeBlocksFlattening = false
    private var cachedInContextMenu: Bool?
    private var cachedInPopover: Bool?
    private weak var cachedWindow: WinUIWindow?

    private var isInContextMenu: Bool {
        if let cached = cachedInContextMenu { return cached }
        let value = type == .contextMenu || (parent?.isInContextMenu ?? false)
        cachedInContextMenu = value
        return value
    }

    private var isInPopover: Bool {
        if let cached = cachedInPopover { return cached }
        let value = type == .popover || (parent?.isInPopover ?? false)
        cachedInPopover = value
        return value
    }

    var owningWindow: WinUIWindow? {
        if let cached = cachedWindow { return cached }
        let found = parent?.owningWindow ?? host?.controller(of: element)?.window
        cachedWindow = found
        return found
    }

    private func activeRecyclePool() -> WinUIRecyclePool? {
        guard !isInContextMenu, !isInPopover,
              let window = owningWindow,
              !window.isClosed else { return nil }
        return window.recyclePool
    }

    /// Child layout inputs, separate from descendant paint and event changes.
    var layoutItemsDirty = true
    private(set) var layoutItemCollections = 0
    private var cachedLayoutValues: LayoutValues?
    var hasAppliedProperties = false
    private var hasLeftTree = false
    private(set) var layoutInputResolutions = 0

    private struct PendingLayout {
        let element: MountedElement
        let depth: Int
    }
    private static var pendingLayouts: [ObjectIdentifier: PendingLayout] = [:]
    private static var layoutCommitScheduled = false

    /// Every property read by MountedElement.layoutValues, including derived
    /// expansion/scroll axes inherited from children.
    private static let layoutInputs = MountedElement.arrangedProperties.union([
        .backgroundExtendsSafeArea, .flex, .isFrameContent, .isLayoutDecoration, .orientation,
        .horizontalAlignmentDefault, .verticalAlignmentDefault,
        .layoutPriority, .horizontalGuide, .verticalGuide,
        ImageContract.isResizable.token, ImageElementContract.aspect.token, .aspectFit,
    ])

    /// Properties that can change whether a mounted view is eligible to stay flattened (`isLayoutOnly`).
    private static let flatteningSensitiveProperties: Set<Prop> = layoutFlatteningDisqualifiers.union([
        .opacity, .scaleX, .scaleY, .rotation, .pivotX, .pivotY,
        .isVisible, .isEnabled, .allowDrop, .selectionActive, .blendMode,
        .safeAreaPadding, .safeAreaInsetEdge, .ignoresSafeArea,
        TextContract.textRenderer.token, TextContract.selectable.token,
        ShapeContract.renderTransform.token, ShapeContract.aspect.token,
        .fill, .stroke, .strokeWidth, .flex,
        GridContract.scrollHeader.token, GridContract.scrollRuler.token, GridContract.scrollBootstrap.token,
        .background, .clipsContent, .shape, .zIndex,
    ])

    private static func geometryLanes(affectedBy properties: Set<Prop>) -> AnimationLanes {
        // Size samples own dimensions. Structural layout can move the same
        // branch independently, so it must retain its placement journey.
        var lanes: AnimationLanes = []
        for property in properties where layoutInputs.contains(property) {
            switch property {
            case .height, .minimumHeight, .maximumHeight: lanes.insert(.height)
            default: lanes.formUnion([.width, .height])
            }
        }
        return lanes
    }

    var resolvedLayoutValues: LayoutValues {
        if let cachedLayoutValues { return cachedLayoutValues }
        let values = element.layoutValues(readingChildren: { $0.winUI.resolvedLayoutValues })
        layoutInputResolutions += 1
        cachedLayoutValues = values
        return values
    }

    func layoutItemChanged(followingPresentation: Bool = false, presentedLanes: AnimationLanes = []) {
        cachedLayoutValues = nil
        if followingPresentation || !presentedLanes.isEmpty {
            (view as? WinUITravellingLayout)?.followsPresentationFrame(lanes: presentedLanes, sample: followingPresentation)
        }
        var owners: [WinUIElement] = []
        var queuedAncestorDepth = 0
        let coalesces = ProgramWrite.isWriting && !followingPresentation && presentedLanes.isEmpty
        // Only the branch whose intrinsic extent depends on this property
        // gives up its geometry lanes. A sibling can reorder on the same axis.
        var branch = view != nil ? element.mount : layoutItem?.mount
        var owner = parent
        while let each = owner {
            // Mounting applies children before their parent. A fresh parent
            // will collect the complete child list in its own first apply,
            // then propagate its derived inputs to its parent. Do not queue
            // every ancestor once more for each leaf of a new lazy row.
            if coalesces, !each.hasAppliedProperties {
                each.layoutItemsDirty = true
                each.cachedLayoutValues = nil
                break
            }
            // This branch's previous write already dirtied every ancestor.
            // Stop at an unread queued owner instead of walking the same path
            // for every Text/Image in a newly mounted compound row. A value
            // read during the batch, or an animation lane, still walks through.
            if coalesces, each.layoutItemsDirty, each.cachedLayoutValues == nil,
               let queued = Self.pendingLayouts[ObjectIdentifier(each)] {
                queuedAncestorDepth = queued.depth
                break
            }
            each.layoutItemsDirty = true
            each.cachedLayoutValues = nil
            if followingPresentation || !presentedLanes.isEmpty {
                (each.view as? WinUITravellingLayout)?.followsPresentationFrame(
                    lanes: presentedLanes, sample: followingPresentation, item: branch)
            }
            if each.view != nil { branch = each.element.mount }
            owners.append(each)
            // A reader's allocation comes from its parent. A frame animated
            // inside its content cannot own any of that outer allocation.
            if each.element.isGeometryReader { break }
            owner = each.parent
        }
        guard ProgramWrite.isWriting, !owners.isEmpty else { return }
        for (index, each) in owners.enumerated() {
            Self.pendingLayouts[ObjectIdentifier(each)] = PendingLayout(
                element: each.element, depth: queuedAncestorDepth + owners.count - index)
        }
        guard !Self.layoutCommitScheduled else { return }
        Self.layoutCommitScheduled = true
        ProgramWrite.afterWrites {
            let pending = Self.pendingLayouts.values.sorted { $0.depth > $1.depth }
            Self.pendingLayouts.removeAll(keepingCapacity: true)
            Self.layoutCommitScheduled = false
            // Frame traversal arranges the nearest native parent only. Derived
            // layout values farther up still need publishing in this batch,
            // including after the animation's final frame or a removal landing.
            ProgramWrite.perform {
                for entry in pending {
                    let element = entry.element.winUI
                    guard element.layoutItemsDirty, element.view?.isDetached != true else { continue }
                    element.arrangeChildren()
                }
            }
        }
    }

    func collectedLayoutItems() {
        layoutItemsDirty = false
        layoutItemCollections += 1
    }

    init(_ element: MountedElement, host: WinUIRenderer) {
        let started = Self.workObserver == nil ? 0 : WinUIFrameClock.monotonic()
        defer { Self.workObserver?("make", element.type, WinUIFrameClock.monotonic() - started) }
        self.element = element
        self.host = host
        let pool = activeRecyclePool()
        let previousPool = WinUIRecyclePool.current
        WinUIRecyclePool.current = pool
        view = makeView()
        WinUIRecyclePool.current = previousPool
        if let pool, let view { view.owningRecyclePool = pool }
        view?.sourceElement = element
        let transition = element.transition
        let insertionBlur = transition?.insertion.blur ?? 0
        let removalBlur = transition?.removal.blur ?? 0
        view?.transitionBlurReserve = max(insertionBlur, removalBlur)
        let hasTransitionBlur = transition?.insertion.blur != nil
            || transition?.removal.blur != nil
        var inLazyContainer = false
        if hasTransitionBlur {
            var ancestor = element.parent
            while let current = ancestor {
                if current.type == .lazyVStack || current.type == .lazyHStack
                    || current.type == .lazyVGrid || current.type == .lazyHGrid {
                    inLazyContainer = true
                    break
                }
                ancestor = current.parent
            }
        }
        if element.value(.blur) != nil
            || (hasTransitionBlur && !inLazyContainer) {
            view?.prepareBlur()
        }
    }

    // MARK: - The element's tree, read through its mounted element

    var type: NodeType { element.type }
    var parent: WinUIElement? { element.parent?.winUI }
    var children: [WinUIElement] { element.children.map(\.winUI) }
    func value(_ property: Prop) -> HostValue? { element.value(property) }

    // MARK: - The native half's part in a patch

    var presentsView: Bool { view != nil }

    func standingValue(_ property: Prop) -> HostValue? {
        switch (type, property) {
        case (_, .opacity): view.map { .number($0.opacity) }
        case (_, .blur): view.map { .number($0.blur) }
        case (.slider, .value): (view as? WinUISliderView).map { .number($0.value) }
        default: nil
        }
    }

    func animates(_ property: Prop) -> Bool {
        (presentsView && (property == .blur || TransitionSurface.presentsDrawing(property)))
            || TransitionSurface.presents(property, on: type)
    }

    func applied(changed: Set<Prop>, wasDescribed: Bool) {
        defer { hasAppliedProperties = true }
        var started = Self.workObserver == nil ? 0 : WinUIFrameClock.monotonic()
        if !wasDescribed || element.childOrderChanged || !changed.isDisjoint(with: Self.layoutInputs) {
            // A described height owns dependent vertical geometry, not every
            // sibling's animation. Width may also reflow height; other layout
            // inputs can affect both axes.
            var presented: Set<Prop> = []
            if host?.runtime.animator.isMoving == true {
                for property in changed where Self.layoutInputs.contains(property) {
                    guard host?.runtime.animator.animation(
                        for: .described(DescribedKey(mount: element.mount, property: property))) != nil else { continue }
                    presented.insert(property)
                }
            }
            layoutItemChanged(presentedLanes: Self.geometryLanes(affectedBy: presented))
        }
        if wasDescribed, changed.contains(.transition) {
            let transition = element.transition
            view?.transitionBlurReserve = max(transition?.insertion.blur ?? 0, transition?.removal.blur ?? 0)
        }
        if wasDescribed, changed.contains(.isVisible) { crossVisibility() }
        if let observe = Self.workObserver {
            observe("derive", type, WinUIFrameClock.monotonic() - started)
            started = WinUIFrameClock.monotonic()
        }
        applyProperties(changed: changed, wasDescribed: wasDescribed)
        if let observe = Self.workObserver {
            observe("properties", type, WinUIFrameClock.monotonic() - started)
            started = WinUIFrameClock.monotonic()
        }
        defer { Self.workObserver?("applied", type, WinUIFrameClock.monotonic() - started) }
        if changed.contains(.hiddenSafeBarBackground) { refreshSafeBarBackgrounds() }
        if !element.children.isEmpty, let view, let host {
            element.applyDrawnChildren(to: view, through: WinUIRegistrations.registry, in: host.runtime)
        }
        if let label = view as? WinUITextView, label.needsRecycleReset {
            label.finishReclaim(applied: changed, hasRuns: hasRuns)
        }
        if !wasDescribed || element.eventsChanged || changed.contains(.panTouchCount) {
            configureGestures()
        }
        let needsFlatteningUpdate = !wasDescribed
            || element.childrenChanged
            || childFlatteningChanged
            || element.childOrderChanged
            || contextMenuChanged
            || element.isDeparting
            || element.eventsChanged
            || !changed.isDisjoint(with: Self.flatteningSensitiveProperties)
        childFlatteningChanged = false
        if needsFlatteningUpdate {
            updateSubtreeBlocksFlattening()
            if let path = view as? WinUIPathView {
                // Empty Spacers and pure visual shapes draw on their enclosing local
                // host panel's GPU DisplayLayer with zero XAML PathPanel COM objects.
                let container = parent?.nearestView
                let arithmeticParent = container is WinUIStackView || container is WinUIGridView || container is WinUIZStackView
                let emptySpace = arithmeticParent && type == .rectangle && element.value(.flex) != nil && !path.drawsInk
                    && element.events.isEmpty && !element.readsOwnFrame && element.children.isEmpty
                    && element.value(.hint) == nil && element.value(.pointerStyle) == nil
                    && MountedElement.accessibilityProperties.allSatisfy { element.value($0) == nil }
                    && path.nativeContentOwner == nil && path.nativeLayoutOwner == nil && path.nativeSafeBarOwner == nil
                let gpuDrawn = path.canDrawInDisplayList && canDrawLeafIntoHostDisplayList(path)
                path.setLayoutOnly(emptySpace || gpuDrawn)
            } else if let divider = view as? WinUIDividerView {
                divider.setLayoutOnly(canDrawLeafIntoHostDisplayList(divider))
            } else if let image = view as? WinUIImageView {
                image.setLayoutOnly(image.canDrawInDisplayList && canDrawLeafIntoHostDisplayList(image))
            } else if let label = view as? WinUILabelView {
                let hasCustomTextBoundary = element.value(TextContract.textRenderer.token) != nil
                    || element.value(TextContract.selectable.token)?.bool == true
                label.setLayoutOnly(!hasCustomTextBoundary
                                    && label.canDrawInDisplayList && canDrawLeafIntoHostDisplayList(label))
            } else if let layout = view as? WinUILayoutView,
                      !(layout is WinUIMaskedView),
                      (layout is WinUIStackView || layout is WinUIGridView || layout is WinUIZStackView
                      || layout is WinUIPlainButtonView) {
                // Pure arithmetic containers and plain GPU buttons with no own
                // drawing, clipping, group visual effects, or unroutable input stay
                // detached from XAML; their display items and pointer/tap hit rects
                // are hosted by the nearest native host panel.
                let followsScroll = element.value(GridContract.scrollHeader.token) != nil
                    || element.value(GridContract.scrollRuler.token) != nil
                    || element.value(GridContract.scrollBootstrap.token) != nil
                layout.setLayoutOnly(!followsScroll && canFlattenLayout(layout))
            }
        }
        if let label = view as? WinUITextView, !wasDescribed || changed.contains(TextContract.reportsLayout.token) {
            let reportsLayout = element.value(TextContract.reportsLayout.token)?.bool == true
            if reportsLayout {
                if label.onTextLayout == nil {
                    label.onTextLayout = { [weak self] report in
                        guard let self, let host = self.host else { return }
                        self.element.reportTextLayout(report, in: host.runtime)
                    }
                }
            } else if label.onTextLayout != nil {
                label.onTextLayout = nil
            }
        }
        if !wasDescribed || element.eventsChanged {
            if wasDescribed || element.handler(.isFocusedChanged) != nil {
                view?.setFocusChanged(element.handler(.isFocusedChanged) == nil ? nil : { [weak self] focused in
                    self?.send(.isFocusedChanged, [.bool(focused)])
                })
            }
        }
        configureLayoutMotion()
        let plainLayout = view is WinUIStackView || view is WinUIZStackView || view is WinUIGridView
            || view is WinUILazyView || view is WinUIScrollView || view is WinUISingleChildView
        if !plainLayout || !wasDescribed || layoutItemsDirty || element.childOrderChanged
            || element.childrenNeedArranging
            || changed.contains(.layoutDirection) {
            arrangeChildren()
        } else if let lazy = view as? WinUILazyView {
            // A sparse patch can acknowledge a window or change row content
            // without changing the parent's list of layout items.
            lazy.refreshContent()
        }
        arrangePages(changed: changed)
        if changed.contains(.preferredColumnWidth) || (element.childrenChanged && parent?.type == .navigationSplitView),
           let split = element.parent?.enclosing(type: .navigationSplitView)?.winUI {
            split.arrangeChildren()
        }
        if isInContextMenu {
            var declared = element.enclosing(type: .contextMenu)
            while let owner = declared?.parent?.winUI {
                owner.contextMenuChanged = true
                declared = owner.element.parent?.enclosing(type: .contextMenu)
            }
        }
        refreshContextMenu()
        if let view, (!wasDescribed || element.eventsChanged || readsFrame != isFollowingFrame),
           readsFrame || isFollowingFrame {
            if readsFrame { view.ensureSizeChangedSubscribed() }
            isFollowingFrame = readsFrame
            host?.runtime.frames.follow(self, order: view.number, reads: readsFrame)
        }
    }

    func presentFrame(_ changed: Set<Prop>) {
        if let view, changed.isSubset(of: MountedElement.fastDrawingFrameProperties) {
            var transforms = false
            for property in changed {
                switch property {
                case .opacity: view.setOpacity(element.number(.opacity) ?? 1)
                case .blur: view.setBlur(element.number(.blur) ?? 0)
                default: transforms = true
                }
            }
            if transforms { view.setTransform(element.drawingTransform) }
            return
        }
        if !changed.isDisjoint(with: Self.layoutInputs) {
            layoutItemChanged(followingPresentation: true, presentedLanes: Self.geometryLanes(affectedBy: changed))
        }
        applyProperties(changed: changed, followingPresentation: true)
    }

    private func recordMatchedGeometrySourceIfNeeded() {
        guard !hasLeftTree,
              let key = element.value(.matchedGeometry)?.string,
              element.value(.matchedGeometrySource)?.bool != false,
              let view, let layoutMotion = host?.runtime.layoutMotion else { return }
        let windowOrigin = view.origin
        let placed = view.placedFrame
        let actual = view.laidOutFrame
        let frame = Rect(
            x: windowOrigin.x,
            y: windowOrigin.y,
            width: placed.width > 0 ? placed.width : actual.width,
            height: placed.height > 0 ? placed.height : actual.height)
        _ = layoutMotion.recordMatchedGeometrySource(frame, for: key)
    }

    func departureChanged() {
        if let view {
            if element.isDeparting {
                if view.isLayoutOnly, view is WinUILayoutView { view.setLayoutOnly(false) }
                recordMatchedGeometrySourceIfNeeded()
                var frame = view.placedFrame
                var ancestor = element.parent
                while let parent = ancestor {
                    if let view = parent.winUI.view {
                        frame.x += view.placedFrame.x
                        frame.y += view.placedFrame.y
                    }
                    ancestor = parent.parent
                }
                view.departureFrame = frame
                view.departureSeat = (view.placingLayout as? WinUILazyView)?.captureDepartureSeat(for: view)
            } else {
                view.departureFrame = nil
                view.departureSeat = nil
            }
        }
        layoutItemChanged()
        if element.isDeparting, element.transition?.removal.blur != nil {
            view?.prepareBlur()
        }
        view?.setIgnoresInput(element.isDeparting || element.value(.ignoresInput)?.bool == true)
    }

    private var selfBlocksFlattening: Bool {
        switch type {
        case .textEditor, .textField,
             .scrollView, .list, .lazyVStack, .lazyHStack, .lazyVGrid, .lazyHGrid:
            return true
        default:
            return element.isDeparting || element.handler(.isFocusedChanged) != nil
        }
    }

    private var childFlatteningChanged = false

    private func updateSubtreeBlocksFlattening() {
        var blocks = selfBlocksFlattening
        if !blocks {
            for child in element.children where child.type != .popover && child.type != .contextMenu {
                if child.winUI.subtreeBlocksFlattening {
                    blocks = true
                    break
                }
            }
        }
        if blocks != subtreeBlocksFlattening {
            subtreeBlocksFlattening = blocks
            parent?.childFlatteningChanged = true
        }
    }

    func resolvedFlatteningNativeHost(from parentLayout: WinUILayoutView) -> WinUILayoutView? {
        var host: WinUILayoutView? = parentLayout
        while let current = host, current.isLayoutOnly {
            host = current.placingLayout ?? current.sourceElement?.winUI.flatteningParentLayout
        }
        return host
    }

    private func allowsManualIdFlattening(in parentLayout: WinUILayoutView) -> Bool {
        if element.isForEachIdentity { return true }
        if parentLayout is WinUILazyView { return true }
        var cursor: WinUILayoutView? = parentLayout
        while let current = cursor {
            if current.placingLayout is WinUIScrollDocument { return true }
            if let parentEl = current.sourceElement?.parent,
               parentEl.type == .scrollView || parentEl.winUI.view is WinUIScrollDocument {
                return true
            }
            if !current.isLayoutOnly { return false }
            cursor = current.placingLayout ?? current.sourceElement?.winUI.flatteningParentLayout
        }
        return false
    }

    private func canFlattenLayout(_ layout: WinUILayoutView) -> Bool {
        guard !(layout is WinUIMaskedView),
              let parentLayout = layout.placingLayout ?? flatteningParentLayout,
              parentLayout.canHostFlattenedChildren,
              parentLayout.canHostDisplayList,
              let nativeHost = resolvedFlatteningNativeHost(from: parentLayout),
              nativeHost.canHostFlattenedChildren,
              nativeHost.canHostDisplayList,
              nativeHost.boxView == nil,
              layout.nativeContentOwner == nil,
              layout.nativeLayoutOwner == nil,
              layout.nativeSafeBarOwner == nil,
              layout.rootSafeAreaContext == nil else { return false }
        guard layout.boxView == nil,
              !((layout.box.clips || layout.hasPathClip || layout.needsPureGpuSubtreeForFlattening) && layout.hasNativeChildInSubtree),
              layout.isShown, layout.hasDisplayListFlattenableEffects else { return false }
        if let zstack = parentLayout as? WinUIZStackView,
           let index = zstack.items.firstIndex(where: { $0.view === layout }), index > 0,
           zstack.items[..<index].contains(where: { !$0.view.isLayoutOnly }) {
            return false
        }
        if let button = layout as? WinUIPlainButtonView, !button.enabled { return false }
        let hostSupportsFlattenedContextMenu = nativeHost is WinUILazyView
        guard !hasUnroutableNativeEvents,
              element.handler(.isFocusedChanged) == nil,
              hostSupportsFlattenedContextMenu || (!hadContextMenu && !contextMenuChanged),
              hostSupportsFlatteningParentContextMenu(hostSupportsFlattenedContextMenu),
              !subtreeBlocksFlattening,
              !element.isDeparting,
              !element.isSafeAreaBoundary,
              !hasLayoutFlatteningDisqualifyingProperties(rejectDisabled: layout is WinUIPlainButtonView),
              !layout.items.contains(where: \.departing) else { return false }
        if case .manual = element.id, !allowsManualIdFlattening(in: parentLayout) { return false }
        return true
    }

    private func hostSupportsFlatteningParentContextMenu(_ hostSupports: Bool) -> Bool {
        hostSupports || !(parent?.view == nil && parent?.element.children.contains(where: { $0.type == .contextMenu }) == true)
    }

    private static let layoutFlatteningDisqualifiers: Set<Prop> = {
        var set: Set<Prop> = [
            .blur, .shadow,
            .hint, .pointerStyle, .matchedGeometry,
            .translationX, .translationY, .rotationX, .rotationY
        ]
        set.formUnion(MountedElement.accessibilityProperties)
        return set
    }()

    private static let leafFlatteningDisqualifiers: Set<Prop> = {
        var set: Set<Prop> = [
            .blur, .shadow, .hint, .pointerStyle, .matchedGeometry,
            .translationX, .translationY, .rotationX, .rotationY
        ]
        set.formUnion(MountedElement.accessibilityProperties)
        return set
    }()

    /// O(|element.properties| + |element.drivenValues|) disqualifier check (~2-4 entries) instead of ~37 dictionary probes.
    private func hasLayoutFlatteningDisqualifyingProperties(rejectDisabled: Bool) -> Bool {
        func disqualifies(_ prop: Prop, _ val: HostValue) -> Bool {
            if Self.layoutFlatteningDisqualifiers.contains(prop) { return true }
            switch prop {
            case .isVisible where val.bool == false: return true
            case .isEnabled where rejectDisabled && val.bool == false: return true
            case .allowDrop where val.bool == true: return true
            case .selectionActive where val.bool == true: return true
            case .blendMode where val.enumeration == BlendMode.multiply.rawValue: return true
            default: return false
            }
        }
        for (prop, val) in element.properties where disqualifies(prop, val) { return true }
        return false
    }

    private func hasLeafFlatteningDisqualifyingProperties() -> Bool {
        func disqualifies(_ prop: Prop, _ val: HostValue) -> Bool {
            if Self.leafFlatteningDisqualifiers.contains(prop) { return true }
            switch prop {
            case .allowDrop where val.bool == true: return true
            case .selectionActive where val.bool == true: return true
            case .blendMode where val.enumeration == BlendMode.multiply.rawValue: return true
            default: return false
            }
        }
        for (prop, val) in element.properties where disqualifies(prop, val) { return true }
        return false
    }

    /// Whether a plain/borderless GPU button can be created directly in zero-COM
    /// flattened mode (`WinUIPlainButtonView(flattened: true)`), routing taps and
    /// pointer events through its enclosing native host panel.
    func canCreateZeroComPlainButton() -> Bool {
        guard let parentLayout = flatteningParentLayout,
              parentLayout.canHostFlattenedChildren,
              parentLayout.canHostDisplayList,
              let nativeHost = resolvedFlatteningNativeHost(from: parentLayout),
              nativeHost.canHostFlattenedChildren,
              nativeHost.canHostDisplayList else { return false }
        if case .manual = element.id, !allowsManualIdFlattening(in: parentLayout) { return false }
        guard !element.isDeparting,
              !hasLayoutFlatteningDisqualifyingProperties(rejectDisabled: true),
              !hasUnroutableNativeEvents,
              (nativeHost is WinUILazyView) || !element.children.contains(where: { $0.type == .contextMenu }),
              (nativeHost is WinUILazyView) || !(parent?.view == nil && parent?.element.children.contains(where: { $0.type == .contextMenu }) == true),
              element.handler(.isFocusedChanged) == nil,
              !element.isSafeAreaBoundary else {
            return false
        }
        return true
    }

    /// Whether this pure layout container can be created directly in zero-COM
    /// flattened mode at `makeView()` time (allocating zero WinRT SwiftOmniUIPanel
    /// COM objects). If it later gains a box, clip, gesture, or effect, `setLayoutOnly(false)`
    /// materializes the native panel lazily.
    func canCreateZeroComFlattenedLayout() -> Bool {
        guard type == .vStack || type == .hStack || type == .zStack || type == .grid else { return false }
        guard let parentLayout = flatteningParentLayout,
              parentLayout.canHostFlattenedChildren,
              parentLayout.canHostDisplayList,
              let nativeHost = resolvedFlatteningNativeHost(from: parentLayout),
              nativeHost.canHostFlattenedChildren,
              nativeHost.canHostDisplayList else { return false }
        if case .manual = element.id, !allowsManualIdFlattening(in: parentLayout) { return false }
        guard !element.isDeparting,
              !hasLayoutFlatteningDisqualifyingProperties(rejectDisabled: false),
              !hasUnroutableNativeEvents,
              (nativeHost is WinUILazyView) || !element.children.contains(where: { $0.type == .contextMenu }),
              (nativeHost is WinUILazyView) || !(parent?.view == nil && parent?.element.children.contains(where: { $0.type == .contextMenu }) == true),
              element.handler(.isFocusedChanged) == nil,
              !element.isSafeAreaBoundary else {
            return false
        }
        return true
    }

    /// Passive geometry and text-layout observers that are reported from Swift's
    /// laid-out coordinates and DirectWrite geometry without needing a native COM view.
    private static let passiveGeometryEvents: Set<Event> = [
        .frameChanged,
        .layoutFrameChanged,
        .namedFramesChanged,
        .safeAreaInsetsChanged,
        .drawingSizeChanged,
        .textFrameChanged,
        .textLayoutChanged,
    ]

    /// Simple pointer and tap events that can be hit-tested and routed by the
    /// enclosing native host panel (`WinUILayoutView`) without allocating a COM control.
    private static let hostRoutableInputEvents: Set<Event> = [
        .pointerEntered,
        .pointerExited,
        .pointerMoved,
        .pointerPressed,
        .pointerReleased,
        .tapGesture,
        .clicked,
        .pressed,
        .released,
    ]

    private var hasUnroutableNativeEvents: Bool {
        element.events.keys.contains {
            !Self.passiveGeometryEvents.contains($0) && !Self.hostRoutableInputEvents.contains($0)
        }
    }

    private var hasLayoutChildren: Bool {
        element.children.contains { child in
            if child.type == .popover { return false }
            if type == .text && child.type == .spans { return false }
            return true
        }
    }

    /// Whether this element can be created directly as a zero-COM GPU leaf at
    /// `makeView()` time (before any WinRT XAML control is allocated).
    func canCreateZeroComGPULeaf() -> Bool {
        switch type {
        case .text:
            guard element.value(TextContract.textRenderer.token) == nil,
                  element.value(TextContract.selectable.token)?.bool != true else { return false }
        case .image, .divider:
            break
        case .rectangle, .ellipse, .path:
            guard element.value(ShapeContract.renderTransform.token) == nil,
                  element.value(ShapeContract.aspect.token) == nil else { return false }
            if case .manual = element.id, !element.isForEachIdentity, !(parent?.nearestView is WinUILazyView) { return false }
        default:
            return false
        }
        guard let parentLayout = flatteningParentLayout else { return false }
        guard parentLayout is WinUIStackView || parentLayout is WinUIGridView
                || parentLayout is WinUIZStackView || parentLayout is WinUISingleChildView
                || parentLayout is WinUILazyView else { return false }
        if !parentLayout.isLayoutOnly {
            guard parentLayout.canHostDisplayList, parentLayout.boxView == nil else { return false }
        } else {
            var host: WinUILayoutView? = parentLayout
            while let current = host, current.isLayoutOnly {
                host = current.placingLayout ?? current.sourceElement?.winUI.flatteningParentLayout
            }
            guard let nativeHost = host, nativeHost.canHostDisplayList, nativeHost.boxView == nil else { return false }
        }
        guard !element.isDeparting,
              !hasLeafFlatteningDisqualifyingProperties(),
              !hasUnroutableNativeEvents,
              element.handler(.isFocusedChanged) == nil,
              !hasLayoutChildren else {
            return false
        }
        if view is WinUIPathView, case .manual = element.id, !element.isForEachIdentity, !(parentLayout is WinUILazyView) { return false }
        return true
    }

    /// Whether a pure visual leaf (shape, color, image, symbol, non-editable text)
    /// can emit GPU commands into its enclosing local host panel's `DisplayLayer`
    /// with zero native XAML COM object creation.
    func canDrawLeafIntoHostDisplayList(_ view: WinUIView) -> Bool {
        guard let parentLayout = view.placingLayout ?? flatteningParentLayout else {
            return false
        }
        guard parentLayout is WinUIStackView || parentLayout is WinUIGridView
                || parentLayout is WinUIZStackView || parentLayout is WinUISingleChildView
                || parentLayout is WinUILazyView else { return false }
        // Walk up flattened containers to the actual non-flattened native host panel
        // and reject giant virtualized/scroll document hosts (`canHostDisplayList == false`).
        let nativeHost: WinUILayoutView
        if !parentLayout.isLayoutOnly {
            guard parentLayout.canHostDisplayList, parentLayout.boxView == nil else { return false }
            nativeHost = parentLayout
        } else {
            var host: WinUILayoutView? = parentLayout
            while let current = host, current.isLayoutOnly {
                host = current.placingLayout ?? current.sourceElement?.winUI.flatteningParentLayout
            }
            guard let resolved = host, resolved.canHostDisplayList, resolved.boxView == nil else { return false }
            nativeHost = resolved
        }
        if parentLayout is WinUIZStackView || parentLayout !== nativeHost {
            var branch: WinUIView = view
            var cursor: WinUILayoutView? = parentLayout
            while let current = cursor {
                if let zstack = current as? WinUIZStackView,
                   let index = zstack.items.firstIndex(where: { $0.view === branch }), index > 0 {
                    if zstack.items[..<index].contains(where: { !$0.view.isLayoutOnly }) {
                        return false
                    }
                }
                if current === nativeHost { break }
                branch = current
                cursor = current.placingLayout ?? (current.sourceElement?.parent?.winUI.nearestView as? WinUILayoutView)
            }
        }
        guard view.nativeContentOwner == nil,
              view.nativeLayoutOwner == nil,
              view.nativeSafeBarOwner == nil,
              view.isShown,
              view.hasDisplayListCompatibleEffects,
              !element.isDeparting,
              !hasLeafFlatteningDisqualifyingProperties(),
              !hasUnroutableNativeEvents,
              element.handler(.isFocusedChanged) == nil,
              (nativeHost is WinUILazyView) || (!hadContextMenu && !contextMenuChanged),
              !hasLayoutChildren else {
            return false
        }
        if view is WinUIPathView, case .manual = element.id, !element.isForEachIdentity, !(parentLayout is WinUILazyView) { return false }
        return true
    }

    func beginNativeDeparture(_ finished: @escaping () -> Void) -> Bool {
        guard let view, let navigation = parent?.view as? WinUINavigationView else { return false }
        return navigation.beginDeparture(of: view, finished: finished)
    }

    func cancelNativeDeparture() {
        guard let view, let navigation = parent?.view as? WinUINavigationView else { return }
        navigation.cancelDeparture(of: view)
    }

    private static let customChromeProps: Set<Prop> = MountedElement.accessibilityProperties
        .union([.hint, .pointerStyle, .allowDrop])

    func leave() {
        // MountedElement leaves parents before descendants. Only the root of
        // a removed subtree can change the surviving layout; descendants still
        // release their callbacks but must not enqueue those dead ancestors.
        if !element.isDeparting { recordMatchedGeometrySourceIfNeeded() }
        if parent?.hasLeftTree != true { layoutItemChanged() }
        hasLeftTree = true
        lastReportedLayoutGen = .max
        if let view {
            if isFollowingFrame {
                isFollowingFrame = false
                host?.runtime.frames.follow(self, order: view.number, reads: false)
            }
            let hasCustomChrome = element.properties.contains { prop, val in
                if prop == .allowDrop { return val.bool == true }
                return Self.customChromeProps.contains(prop)
            }
            if !element.isDeparting, !hasCustomChrome,
               !(parent?.view is WinUILazyView),
               let pool = activeRecyclePool() {
                if view.owningRecyclePool == nil { view.owningRecyclePool = pool }
                if pool.recycle(view) { return }
            }
            view.detach()
        }
    }
}

extension MountedElement {
    /// This element's WinUI half.
    var winUI: WinUIElement { native as! WinUIElement }
}
