//
//  GTKSwitchView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIGTK

/// A Switch: a `GtkSwitch`.
@MainActor
final class GTKSwitchView: GTKToggleView {
    init() {
        super.init({ gtk_switch_new() }, turning: "active")
    }

    override var isOn: Bool { gtk_switch_get_active(widget.opaque) != 0 }

    override func setOn(_ on: Bool) {
        gtk_switch_set_active(widget.opaque, on ? 1 : 0)
    }
}
