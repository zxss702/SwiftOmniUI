//
//  WinUIPlainButtonView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A `.buttonStyle(.plain)` / `.borderless` button with a custom SwiftUI label,
/// hosted directly on a lightweight `SwiftOmniUIPanel` (zero WinUI `controls::Button`
/// COM objects or XAML ControlTemplates). Its label subtree flattens into this
/// panel's GPU `DisplayLayer` while taps, presses, releases, and UIA `Invoke`
/// route through the panel's native input surface.
@MainActor
final class WinUIPlainButtonView: WinUISingleChildView {
    override var canHostFlattenedChildren: Bool { true }
    var onClicked: (() -> Void)?
    var onPressed: (() -> Void)?
    var onReleased: (() -> Void)?

    override init() {
        super.init()
    }

    override init(flattened: Bool) {
        super.init(flattened: flattened)
    }

    override var controlStateOpacity: Double { enabled ? 1 : 0.5 }
    override var allowsHearingOnRecycle: Bool { true }
    override var canRecycle: Bool { isLayoutOnly ? canRecycleBase : super.canRecycle }

    func invoke() {
        handleInput(.tap(run: 1))
    }

    func handleInput(_ heard: HeardInput) {
        guard enabled else { return }
        switch heard {
        case .tap:
            onClicked?()
        case .pointer(let event, _):
            if event == .pointerPressed {
                onPressed?()
            } else if event == .pointerReleased {
                onReleased?()
            }
        default:
            break
        }
    }

    override func prepareForRecycle() {
        onClicked = nil
        onPressed = nil
        onReleased = nil
        if !hearing.isEmpty { hear([]) { _ in } }
        super.prepareForRecycle()
    }

    override func detach() {
        onClicked = nil
        onPressed = nil
        onReleased = nil
        super.detach()
    }
}
