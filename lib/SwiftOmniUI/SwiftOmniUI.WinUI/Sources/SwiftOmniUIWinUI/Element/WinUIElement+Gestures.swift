//
//  WinUIElement+Gestures.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// The user's input to the view, heard by the host layer's rule (`MountedElement.hearing`, `hear`).
/// Design: docs/design/platforms/winui/input.md
extension WinUIElement {
    func configureGestures() {
        guard let view else { return }
        if let plainButton = view as? WinUIPlainButtonView {
            let combined = element.hearing.union([.taps, .pointer])
            view.hear(combined) { [weak self, weak plainButton] heard in
                plainButton?.handleInput(heard)
                guard let self, let host else { return }
                if !self.element.events.isEmpty {
                    self.element.hear(heard, in: host.runtime)
                }
            }
            return
        }
        if element.events.isEmpty && view.hearing.isEmpty { return }
        view.hear(element.hearing) { [weak self] heard in
            guard let self, let host else { return }
            element.hear(heard, in: host.runtime)
        }
    }
}
