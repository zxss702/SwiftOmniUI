//
//  WinUIRegistrations+Pickers.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WinUIRegistrations {
    /// A Picker: its choices and the one chosen, what it says while none is, its words' look, and its list, which the
    /// user opens, closes and chooses from.
    static func pickers(_ registry: Registry<WinUIView>) {
        registry.add(PickerContract.self, create: { reports in
            let picker = WinUIPickerView()
            picker.onChosen = { index in
                reports.report(PickerContract.selectedIndex, index, as: PickerContract.selectedIndexChanged)
            }
            picker.onOpened = { reports.raise(PickerContract.opened) }
            picker.onClosed = { reports.raise(PickerContract.closed) }
            return picker
        }, members: { picker in
            picker.applies([
                PickerContract.options, PickerContract.selectedIndex, PickerContract.title, PickerContract.pickerStyle,
            ]) { view, values in
                view.setChoices(
                    values[PickerContract.options] ?? [], chosen: values[PickerContract.selectedIndex] ?? -1,
                    writeChosen: values.changed(PickerContract.selectedIndex), title: values[PickerContract.title] ?? "")
                view.setStyle(values[PickerContract.pickerStyle] ?? .automatic)
            }
            picker.property(PickerContract.isOpen) { view, open in view.setOpen(open ?? false) }
            picker.applies([
                FontElementContract.fontSize, FontElementContract.fontFamily, FontElementContract.fontAttributes,
            ]) { view, values in
                view.setFont(
                    size: values[FontElementContract.fontSize], attributes: values[FontElementContract.fontAttributes],
                    family: values[FontElementContract.fontFamily]?.text)
            }
            picker.property(TextStyleElementContract.foregroundStyle) { view, color in view.setForeground(color?.propValue) }
            picker.property(TextAlignmentElementContract.multilineTextAlignment) { view, alignment in
                view.setAlignment(alignment ?? .start)
            }
            picker.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
            picker.property(VisualElementContract.isEnabled) { view, enabled in view.setEnabled(enabled ?? true) }
            picker.raises(PickerContract.selectedIndexChanged)
            picker.raises(PickerContract.opened)
            picker.raises(PickerContract.closed)
        })
    }
}
