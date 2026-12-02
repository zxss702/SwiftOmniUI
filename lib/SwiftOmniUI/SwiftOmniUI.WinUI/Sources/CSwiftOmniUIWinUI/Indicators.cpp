// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// What shows work: a progress bar, how far along from 0 to 1, and a spinner,
// WinUI's ProgressRing, turning while its work runs.

#include "Relay.h"
#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>

using namespace swiftomniui;

namespace {
    bool smoothSpinnerEdges(xaml::UIElement const &player) {
        auto visual = xaml::Hosting::ElementCompositionPreview::GetElementChildVisual(player);
        if (!visual) return false;
        // Preserve fractional coverage on the native arc, including when a SafeBar captures it.
        visual.BorderMode(winrt::Microsoft::UI::Composition::CompositionBorderMode::Soft);
        return true;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_progress_bar_make(void) {
    try {
        controls::ProgressBar bar;
        bar.Minimum(0);
        bar.Maximum(1);
        // A value assigned before WinUI loads the template can leave its
        // determinate indicator at zero width. Reapply it once the template is
        // attached so every bar paints its initial fraction.
        bar.Loaded(guarded("presenting a loaded progress bar", [](IInspectable const &sender, auto const &) {
            auto loaded = sender.as<controls::ProgressBar>();
            auto value = loaded.Value();
            loaded.Value(value == loaded.Minimum() ? loaded.Maximum() : loaded.Minimum());
            loaded.Value(value);
        }));
        return detach(bar);
    } catch (...) {
        report("making a progress bar");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_progress_bar_set(SwiftOmniUIObjectRef handle, double progress) {
    try {
        borrow<controls::ProgressBar>(handle).Value(progress);
    } catch (...) {
        report("moving a progress bar");
    }
}

extern "C" void swiftomniui_winui_progress_bar_set_circular(SwiftOmniUIObjectRef handle, bool circular) {
    try {
        auto bar = borrow<controls::ProgressBar>(handle);
        auto property = controls::Control::TemplateProperty();
        if (bar.ReadLocalValue(property).try_as<controls::ControlTemplate>() != nullptr && circular) return;
        if (!circular) {
            bar.ClearValue(property);
            return;
        }
        // Keep the ProgressBar's native range peer and all of its attached
        // accessibility properties. The ring is only the native drawing.
        bar.Template(xaml::Markup::XamlReader::Load(
            LR"(<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                                 xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ProgressBar">
                <ProgressRing IsActive="True" IsIndeterminate="False"
                              Minimum="{TemplateBinding Minimum}" Maximum="{TemplateBinding Maximum}"
                              Value="{TemplateBinding Value}" Foreground="{TemplateBinding Foreground}"
                              AutomationProperties.AccessibilityView="Raw"
                              HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </ControlTemplate>)").as<controls::ControlTemplate>());
    } catch (...) {
        report("changing progress style");
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_progress_bar_ring(SwiftOmniUIObjectRef handle) {
    try {
        auto bar = borrow<controls::ProgressBar>(handle);
        auto ring = first<controls::ProgressRing>(bar);
        return ring && !ring.IsIndeterminate() && ring.IsActive() ? detach(ring) : nullptr;
    } catch (...) {
        report("reading determinate circular progress");
        return nullptr;
    }
}

extern "C" double swiftomniui_winui_progress_ring_value(SwiftOmniUIObjectRef handle) {
    try {
        return borrow<controls::ProgressRing>(handle).Value();
    } catch (...) {
        report("reading circular progress");
        return 0;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_progress_ring_make(void) {
    try {
        controls::ProgressRing ring;
        ring.MinWidth(0);
        ring.MinHeight(0);
        ring.Width(24);
        ring.Height(24);
        ring.IsActive(false);
        ring.Loaded(guarded("smoothing spinner edges", [](IInspectable const &sender, auto const &) {
            auto player = first<controls::AnimatedVisualPlayer>(sender.as<controls::ProgressRing>());
            if (!player || smoothSpinnerEdges(player)) return;
            // The player may attach its composition visual in its own Loaded handler.
            player.Loaded(guarded("smoothing spinner animation edges", [](IInspectable const &sender, auto const &) {
                smoothSpinnerEdges(sender.as<controls::AnimatedVisualPlayer>());
            }));
        }));
        return detach(ring);
    } catch (...) {
        report("making a spinner");
        return nullptr;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_progress_ring_allocation_make(SwiftOmniUIObjectRef handle) {
    try {
        controls::Grid allocation;
        allocation.Children().Append(borrow<controls::ProgressRing>(handle));
        return detach(allocation);
    } catch (...) {
        report("making the spinner allocation");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_progress_ring_set_running(SwiftOmniUIObjectRef handle, bool running) {
    try {
        borrow<controls::ProgressRing>(handle).IsActive(running);
    } catch (...) {
        report("turning a spinner");
    }
}

extern "C" void swiftomniui_winui_progress_ring_set_size(SwiftOmniUIObjectRef handle, double diameter) {
    try {
        auto ring = borrow<controls::ProgressRing>(handle);
        if (ring.ReadLocalValue(controls::Control::TemplateProperty()).try_as<controls::ControlTemplate>()) {
            ring.MinWidth(diameter);
            return;
        }
        ring.MinWidth(0);
        ring.MinHeight(0);
        ring.Width(diameter);
        ring.Height(diameter);
    } catch (...) {
        report("sizing a spinner");
    }
}

extern "C" bool swiftomniui_winui_progress_ring_set_linear(SwiftOmniUIObjectRef handle, bool linear, double diameter) {
    try {
        auto ring = borrow<controls::ProgressRing>(handle);
        if (linear) {
            // The ProgressRing keeps its own indeterminate automation peer and
            // active state. Only its native drawing template changes.
            auto bar = xaml::Markup::XamlReader::Load(
                LR"(<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                                     xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ProgressRing">
                    <Grid>
                        <VisualStateManager.VisualStateGroups>
                            <VisualStateGroup>
                                <VisualState x:Name="Running">
                                    <VisualState.StateTriggers>
                                        <StateTrigger IsActive="{Binding IsActive, RelativeSource={RelativeSource TemplatedParent}}"/>
                                    </VisualState.StateTriggers>
                                    <VisualState.Setters>
                                        <Setter Target="Track.Opacity" Value="1"/>
                                    </VisualState.Setters>
                                </VisualState>
                            </VisualStateGroup>
                        </VisualStateManager.VisualStateGroups>
                        <ProgressBar x:Name="Track" VerticalAlignment="Center" Opacity="0"
                                     IsIndeterminate="{TemplateBinding IsActive}"
                                     Foreground="{TemplateBinding Foreground}"
                                     AutomationProperties.AccessibilityView="Raw"/>
                    </Grid>
                </ControlTemplate>)").as<controls::ControlTemplate>();
            ring.Template(bar);
            ring.ClearValue(xaml::FrameworkElement::WidthProperty());
            ring.ClearValue(xaml::FrameworkElement::HeightProperty());
            ring.MinWidth(diameter);
        } else {
            ring.ClearValue(controls::Control::TemplateProperty());
            ring.MinWidth(0);
            ring.Width(diameter);
            ring.Height(diameter);
        }
        return true;
    } catch (...) {
        report("changing activity indicator style");
        return false;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_progress_ring_bar(SwiftOmniUIObjectRef handle, bool *running) {
    try {
        auto bar = first<controls::ProgressBar>(borrow<controls::ProgressRing>(handle));
        if (running) *running = bar && bar.IsIndeterminate() && bar.Opacity() > 0;
        return bar ? detach(bar) : nullptr;
    } catch (...) {
        report("reading the native activity indicator bar");
        return nullptr;
    }
}

extern "C" double swiftomniui_winui_progress_bar_value(SwiftOmniUIObjectRef handle) {
    try {
        return borrow<controls::ProgressBar>(handle).Value();
    } catch (...) {
        report("reading how far along");
        return 0;
    }
}

extern "C" bool swiftomniui_winui_progress_ring_running(SwiftOmniUIObjectRef handle) {
    try {
        return borrow<controls::ProgressRing>(handle).IsActive();
    } catch (...) {
        report("reading whether a spinner turns");
        return false;
    }
}
