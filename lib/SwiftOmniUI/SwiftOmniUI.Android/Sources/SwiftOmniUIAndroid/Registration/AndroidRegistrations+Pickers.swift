//
//  AndroidRegistrations+Pickers.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension AndroidRegistrations {
    /// A Picker: its options, the choice and the title shown without one, its list opened and closed, and
    /// the words' look.
    static func pickers(_ registry: Registry<AndroidView>) {
        registry.add(PickerContract.self, create: { reports in
            let picker = AndroidPickerView()
            picker.onChosen = { index in
                reports.report(PickerContract.selectedIndex, index, as: PickerContract.selectedIndexChanged)
            }
            picker.onOpened = { reports.raise(PickerContract.opened) }
            picker.onClosed = { reports.raise(PickerContract.closed) }
            return picker
        }, members: { picker in
            picker.applies([PickerContract.options, PickerContract.selectedIndex, PickerContract.title]) {
                view, values in
                view.setChoices(
                    values[PickerContract.options] ?? [], chosen: values[PickerContract.selectedIndex] ?? -1,
                    writeChosen: values.changed(PickerContract.selectedIndex), title: values[PickerContract.title] ?? "")
            }
            picker.property(PickerContract.isOpen) { view, open in
                if open == true { view.openList() }
            }
            picker.applies([
                FontElementContract.fontSize, FontElementContract.fontFamily, FontElementContract.fontAttributes,
                TextStyleElementContract.foregroundStyle, TextAlignmentElementContract.multilineTextAlignment,
            ]) { view, values in
                view.setLook(
                    TextMembers.look(of: values),
                    alignment: values[TextAlignmentElementContract.multilineTextAlignment] ?? .start)
            }
            picker.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
            picker.property(VisualElementContract.isEnabled) { view, enabled in view.setEnabled(enabled ?? true) }
            picker.raises(PickerContract.selectedIndexChanged)
            picker.raises(PickerContract.opened)
            picker.raises(PickerContract.closed)
        })
    }
}
