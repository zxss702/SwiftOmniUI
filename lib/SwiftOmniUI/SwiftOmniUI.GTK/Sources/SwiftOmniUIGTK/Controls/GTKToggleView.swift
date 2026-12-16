//
//  GTKToggleView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIGTK

/// A control that stands on or off - a switch, a check box, a radio button - and the turn the user makes, told
/// through one road.
/// Design: docs/design/platforms/gtk/controls.md#on-or-off
@MainActor
class GTKToggleView: GTKView {
    /// What the control does when it turns, handed whether it stands on.
    var onToggled: ((Bool) -> Void)?

    /// Makes the control; `property` is the one its turn notifies.
    init(_ make: @escaping () -> GTKWidget?, turning property: String) {
        super.init { _ in make() }
        notify(property) { _, _, data in
            MainActor.assumeIsolated {
                guard let view = GTKView.find(viewNumber(data)) as? GTKToggleView else { return }
                view.onToggled?(view.isOn)
            }
        }
    }

    /// Whether the control stands on.
    var isOn: Bool { false }

    /// Turns the control on or off.
    func setOn(_ on: Bool) {}

    override func detach() {
        super.detach()
        onToggled = nil
    }
}
