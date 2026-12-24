//
//  WinUIMaskedView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/12.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A live XAML source and alpha source composited by Windows, including every
/// descendant's drawing, opacity and transform. The original controls stay
/// attached for layout and input; the native alpha host suppresses mask input.
/// Design: docs/design/platforms/winui/drawing.md#a-mask
@MainActor
final class WinUIMaskedView: WinUIZStackView {
    override var canHostFlattenedChildren: Bool { false }
    override var canHostDisplayList: Bool { false }
    private var maskView: WinUIView?

    override init() {
        super.init { number in swiftomniui_winui_masked_panel_make(number) }
    }

    isolated deinit { swiftomniui_winui_masked_panel_clear(handle) }

    @discardableResult
    override func setItems(_ items: [WinUILayoutItem]) -> Bool {
        let current = items.filter { !$0.departing }
        maskView = current.count > 1 ? current.last?.view : nil
        return super.setItems(items)
    }

    override func holdNativeChildren(_ handles: [SwiftOmniUIObjectRef?]) {
        swiftomniui_winui_masked_panel_set_children(handle, handles, Int32(handles.count), maskView?.presentationHandle)
    }

    /// A mask uses the source's allocation; its own intrinsic size must not
    /// enlarge the content that it is masking.
    override func contentSize(width: Double?) -> LayoutSize {
        ZStackArithmetic.size(of: Array(items.filter { !$0.departing }.prefix(1)),
                              padding: padding, width: width)
    }

    // The source is centred inside the mask. When a branch slides in, animating
    // the mask from the old width would add a second, opposite translation.
    var movingContentLanes: AnimationLanes {
        var node = sourceElement
        while let current = node {
            var next: MountedElement?
            for child in current.children where child.bool(.isLayoutDecoration) != true {
                if let transition = child.transition,
                   let edge = (child.isDeparting ? transition.removal : transition.insertion).move {
                    return edge == .leading || edge == .trailing ? [.x, .width] : [.y, .height]
                }
                if child.isDeparting { continue }
                if next != nil { return [] }
                next = child
            }
            guard next?.type != .scrollView, next?.type != .list else { break }
            node = next
        }
        return []
    }

    override func detach() {
        super.detach()
        swiftomniui_winui_masked_panel_clear(handle)
        maskView = nil
    }
}
