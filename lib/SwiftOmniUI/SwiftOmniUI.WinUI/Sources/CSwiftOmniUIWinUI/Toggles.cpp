// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// The controls that are on or off: a switch, a check box and a radio button,
// each turn told through `toggled`, and what they are drawn over. Which of a
// radio button's set loses its check is the host's: each button stands in a
// group of its own.
// Design: docs/design/platforms/winui/controls.md#on-or-off

#include "Automation.h"

#include <string>
#include <vector>

using namespace swiftomniui;
namespace primitives = winrt::Microsoft::UI::Xaml::Controls::Primitives;

namespace {
    /// Tells the view `view` of each check and uncheck of `button`.
    void hear(primitives::ToggleButton const &button, int64_t view) {
        button.Checked(guarded("handling Checked",
            [view](IInspectable const &, xaml::RoutedEventArgs const &) { callbacks.toggled(view, true); }));
        button.Unchecked(guarded("handling Unchecked",
            [view](IInspectable const &, xaml::RoutedEventArgs const &) { callbacks.toggled(view, false); }));
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_switch_make(int64_t view) {
    try {
        controls::ToggleSwitch toggle;
        // SOUI's Switch is the control alone; Toggle composes its caption
        // separately. Keep the native track and TogglePattern without
        // reserving space for the default On/Off state captions.
        toggle.OnContent(nullptr);
        toggle.OffContent(nullptr);
        toggle.MinWidth(0);
        toggle.Toggled(guarded("handling Toggled", [view](IInspectable const &sender, xaml::RoutedEventArgs const &) {
            callbacks.toggled(view, sender.as<controls::ToggleSwitch>().IsOn());
        }));
        return detach(toggle);
    } catch (...) {
        report("making a switch");
        return nullptr;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_check_box_make(int64_t view) {
    try {
        // The box and nothing else: a check box has no caption, so it takes no caption's room.
        controls::CheckBox box;
        box.MinWidth(0);
        box.Padding({0, 0, 0, 0});
        hear(box, view);
        return detach(box);
    } catch (...) {
        report("making a check box");
        return nullptr;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_radio_make(int64_t view) {
    try {
        controls::RadioButton radio;
        // The stock 120-DIP minimum exceeds a direct SOUI cell or area allocation.
        // The native template still measures and draws its selector and caption.
        radio.MinWidth(0);
        radio.GroupName(L"SwiftOmniUI " + std::to_wstring(view));
        hear(radio, view);
        return detach(radio);
    } catch (...) {
        report("making a radio button");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_toggle_set_on(SwiftOmniUIObjectRef handle, bool on) {
    try {
        auto control = as<IInspectable>(handle);
        if (auto toggle = control.try_as<controls::ToggleSwitch>()) {
            if (toggle.IsOn() != on) toggle.IsOn(on);
            return;
        }
        auto button = control.as<primitives::ToggleButton>();
        auto checked = button.IsChecked();
        if (!checked || checked.Value() != on) button.IsChecked(on);
    } catch (...) {
        report("turning a control on or off");
    }
}

extern "C" bool swiftomniui_winui_toggle_is_on(SwiftOmniUIObjectRef handle) {
    try {
        auto control = as<IInspectable>(handle);
        if (auto toggle = control.try_as<controls::ToggleSwitch>()) return toggle.IsOn();
        auto checked = control.as<primitives::ToggleButton>().IsChecked();
        return checked && checked.Value();
    } catch (...) {
        report("reading whether a control is on");
        return false;
    }
}

extern "C" void swiftomniui_winui_toggle_press(SwiftOmniUIObjectRef handle) {
    try {
        auto control = as<xaml::UIElement>(handle);
        if (control.try_as<controls::RadioButton>())
            pattern<provider::ISelectionItemProvider>(control, PatternInterface::SelectionItem).Select();
        else
            pattern<provider::IToggleProvider>(control, PatternInterface::Toggle).Toggle();
    } catch (...) {
        report("turning a control as the user");
    }
}

extern "C" void swiftomniui_winui_toggle_set_background(SwiftOmniUIObjectRef handle, SwiftOmniUIBrush background) {
    try {
        auto control = as<controls::Control>(handle);
        // The template paints its own backgrounds in each state, transparent until a control is given one.
        std::vector<std::wstring> named;
        if (control.try_as<controls::RadioButton>()) named = {L"RadioButtonBackground"};
        else if (control.try_as<controls::CheckBox>())
            named = {L"CheckBoxBackgroundUnchecked", L"CheckBoxBackgroundChecked", L"CheckBoxBackgroundIndeterminate"};
        else if (control.try_as<controls::ToggleSwitch>()) named = {L"ToggleSwitchContainerBackground"};

        auto fill = brush(background);
        auto resources = control.Resources();
        for (auto const &name : named) {
            for (auto suffix : {L"", L"PointerOver", L"Pressed", L"Disabled"}) {
                auto key = winrt::box_value(winrt::hstring(name + suffix));
                if (resources.HasKey(key)) resources.Remove(key);
                if (fill) resources.Insert(key, fill);
            }
        }
        if (fill) control.Background(fill);
        else control.ClearValue(controls::Control::BackgroundProperty());
        readThemeAgain(control);
    } catch (...) {
        report("painting a control that is on or off");
    }
}
