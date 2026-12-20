// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// A popover: WinUI's Flyout beside the view it hangs off, its content the popover's own layout, sized as that layout
// says. A click beside it or Escape takes it away, told through `presented`.

#include "Relay.h"

#include <functional>
#include <limits>
#include <memory>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <unordered_map>

#include <winrt/Windows.UI.Xaml.Interop.h>

using namespace swiftomniui;
namespace primitives = winrt::Microsoft::UI::Xaml::Controls::Primitives;

namespace {
    /// The anchors a popover waits on to be loaded before it opens beside them, by the popover's handle.
    std::unordered_map<SwiftOmniUIObjectRef, xaml::FrameworkElement::Loaded_revoker> waiting;

    /// Transient anchor proxy attached to a host panel only while a popover
    /// anchored to a zero-COM flattened (`isLayoutOnly`) view is open.
    struct PopoverProxy {
        winrt::weak_ref<controls::Panel> host;
        winrt::weak_ref<controls::Border> element;
        winrt::Windows::Foundation::Rect rect{};
    };
    std::unordered_map<SwiftOmniUIObjectRef, PopoverProxy> proxies;

    void clearProxy(SwiftOmniUIObjectRef key) {
        auto it = proxies.find(key);
        if (it == proxies.end()) return;
        auto host = it->second.host.get();
        auto elem = it->second.element.get();
        proxies.erase(it);
        if (host && elem) {
            uint32_t idx = 0;
            if (host.Children().IndexOf(elem, idx)) {
                host.Children().RemoveAt(idx);
            }
        }
    }

    /// The flyout's placement for the edge of the anchor its card prefers - `Edge`'s raw values.
    primitives::FlyoutPlacementMode placement(int32_t edge) {
        switch (edge) {
        case 2: return primitives::FlyoutPlacementMode::Left;
        case 4: return primitives::FlyoutPlacementMode::Bottom;
        case 8: return primitives::FlyoutPlacementMode::Right;
        default: return primitives::FlyoutPlacementMode::Top;
        }
    }

    // IsOpen falls before Closed. Queue a new ShowAt until WinUI has retired the old popup.
    std::unordered_map<SwiftOmniUIObjectRef, std::function<void()>> closing;

    void open(controls::Flyout const &flyout, xaml::FrameworkElement const &anchor, int32_t edge) {
        auto key = reinterpret_cast<SwiftOmniUIObjectRef>(winrt::get_abi(flyout));
        if (auto it = closing.find(key); it != closing.end()) {
            it->second = [weak = winrt::make_weak(flyout), anchor, edge] {
                if (auto current = weak.get()) open(current, anchor, edge);
            };
            return;
        }
        primitives::FlyoutShowOptions options;
        options.Placement(placement(edge));
        options.ShowMode(primitives::FlyoutShowMode::Standard);
        flyout.ShowAt(anchor, options);
    }

    void openWithProxy(SwiftOmniUIObjectRef handle, controls::Flyout const &flyout,
                       controls::Panel const &host, int32_t edge,
                       float x, float y, float width, float height) {
        clearProxy(handle);
        controls::Border proxy;
        proxy.IsHitTestVisible(false);
        proxy.UseLayoutRounding(false);
        proxy.Tag(winrt::box_value(L"SwiftOmniUIPopoverProxy"));
        float w = std::max(1.0f, width);
        float h = std::max(1.0f, height);
        proxy.Width(w);
        proxy.Height(h);
        winrt::Windows::Foundation::Rect rect{x, y, w, h};
        proxies[handle] = PopoverProxy{winrt::make_weak(host), winrt::make_weak(proxy), rect};
        host.Children().Append(proxy);
        host.UpdateLayout();
        proxy.Measure(winrt::Windows::Foundation::Size{w, h});
        proxy.Arrange(rect);
        open(flyout, proxy, edge);
    }
}

namespace swiftomniui {
    void arrangePopoverProxies(controls::Panel const &owner) {
        if (proxies.empty()) return;
        for (auto const &entry : proxies) {
            auto host = entry.second.host.get();
            if (!host || host != owner) continue;
            auto elem = entry.second.element.get();
            if (!elem) continue;
            auto const &r = entry.second.rect;
            elem.Measure(winrt::Windows::Foundation::Size{r.Width, r.Height});
            elem.Arrange(r);
        }
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_popover_make(int64_t view, SwiftOmniUIObjectRef content) {
    try {
        controls::Flyout flyout;
        flyout.ShouldConstrainToRootBounds(false);
        // The card sizes to its content without extra platform padding or its own scroller.
        // The flyout can extend beyond the window bounds.
        xaml::Style style{winrt::xaml_typename<controls::FlyoutPresenter>()};
        auto own = xaml::Application::Current().Resources().TryLookup(winrt::box_value(L"DefaultFlyoutPresenterStyle"));
        if (own) style.BasedOn(own.as<xaml::Style>());
        auto unbounded = winrt::box_value(std::numeric_limits<double>::infinity());
        auto setters = style.Setters();
        setters.Append(xaml::Setter(xaml::FrameworkElement::MaxWidthProperty(), unbounded));
        setters.Append(xaml::Setter(xaml::FrameworkElement::MaxHeightProperty(), unbounded));
        setters.Append(xaml::Setter(controls::Control::PaddingProperty(), winrt::box_value(xaml::Thickness{0, 0, 0, 0})));
        setters.Append(xaml::Setter(controls::ScrollViewer::HorizontalScrollModeProperty(),
                                    winrt::box_value(controls::ScrollMode::Disabled)));
        setters.Append(xaml::Setter(controls::ScrollViewer::HorizontalScrollBarVisibilityProperty(),
                                    winrt::box_value(controls::ScrollBarVisibility::Disabled)));
        setters.Append(xaml::Setter(controls::ScrollViewer::VerticalScrollModeProperty(),
                                    winrt::box_value(controls::ScrollMode::Disabled)));
        setters.Append(xaml::Setter(controls::ScrollViewer::VerticalScrollBarVisibilityProperty(),
                                    winrt::box_value(controls::ScrollBarVisibility::Disabled)));
        flyout.FlyoutPresenterStyle(style);
        auto card = as<xaml::FrameworkElement>(content);
        flyout.Content(card);
        // Flyout content is arranged in the popup tree. Commit its layout
        // feedback just as the window root does, before painting a frame
        // with a GeometryReader whose content has not yet been realized.
        card.LayoutUpdated(guarded("committing settled popover layout",
            [weakCard = winrt::make_weak(card)](IInspectable const &, IInspectable const &) {
                auto card = weakCard.get();
                if (!card || !card.IsLoaded() || !card.XamlRoot()) return;
                if (callbacks.layoutCommitted) callbacks.layoutCommitted();
            }));
        // The card opening and closing over what it was made beside: the views under it hold their hover while it stands.
        auto flyoutKey = reinterpret_cast<SwiftOmniUIObjectRef>(winrt::get_abi(flyout));
        namespace animation = xaml::Media::Animation;
        auto fade = std::make_shared<animation::Storyboard>(nullptr);
        flyout.Opened(guarded("handling a popover's Opened",
            [view, flyoutKey, fade](IInspectable const &sender, IInspectable const &) {
                if (!sender.as<controls::Flyout>().IsOpen()) return;
                // A newly opened presentation owns its own dismissal, even if the old Closed is late.
                if (closing.erase(flyoutKey) && *fade) {
                    (*fade).Stop();
                    *fade = nullptr;
                }
                callbacks.presented(view, true);
            }));
        flyout.Closing(guarded("handling a popover's Closing",
            [weak = winrt::make_weak(card), fade, view, flyoutKey](IInspectable const &sender,
                primitives::FlyoutBaseClosingEventArgs const &args) {
                if (closing.count(flyoutKey)) return;
                if (*fade) {
                    args.Cancel(true);
                    return;
                }
                auto flyout = sender.as<controls::Flyout>();
                auto card = weak.get();
                if (!card || !card.IsLoaded() || !swiftomniui_winui_animations_enabled()) {
                    closing.try_emplace(flyoutKey);
                    callbacks.presented(view, false);
                    return;
                }
                // Animate the whole presenter, including its background, before releasing the card.
                xaml::DependencyObject target = card;
                xaml::DependencyObject parent = card;
                while ((parent = xaml::Media::VisualTreeHelper::GetParent(parent))) {
                    if (parent.try_as<controls::FlyoutPresenter>()) {
                        target = parent;
                        break;
                    }
                }
                animation::Storyboard storyboard;
                animation::DoubleAnimation opacity;
                opacity.To(0.0);
                opacity.Duration(xaml::Duration{std::chrono::milliseconds(120), xaml::DurationType::TimeSpan});
                animation::Storyboard::SetTarget(opacity, target);
                animation::Storyboard::SetTargetProperty(opacity, L"Opacity");
                storyboard.Children().Append(opacity);
                storyboard.Completed(guarded("finishing a popover dismissal",
                    [weak = winrt::make_weak(flyout), view, flyoutKey](IInspectable const &, IInspectable const &) {
                        auto flyout = weak.get();
                        if (!flyout || !flyout.IsOpen()) return;
                        closing.try_emplace(flyoutKey);
                        flyout.Hide();
                        callbacks.presented(view, false);
                    }));
                storyboard.Begin();
                *fade = storyboard;
                args.Cancel(true);
            }));
        flyout.Closed(guarded("handling a popover's Closed",
            [view, flyoutKey, fade](IInspectable const &sender, IInspectable const &) {
                if (sender.as<controls::Flyout>().IsOpen()) return;
                if (*fade) (*fade).Stop();
                *fade = nullptr;
                auto pending = closing.extract(flyoutKey);
                if (pending && pending.mapped()) return pending.mapped()();
                clearProxy(flyoutKey);
                if (!pending) callbacks.presented(view, false);
            }));
        return detach(flyout);
    } catch (...) {
        report("making a popover");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_popover_show(SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef anchorHandle, int32_t edge) {
    try {
        waiting.erase(handle);
        clearProxy(handle);
        auto flyout = borrow<controls::Flyout>(handle);
        auto anchor = as<xaml::FrameworkElement>(anchorHandle);
        if (anchor.IsLoaded() && anchor.XamlRoot()) return open(flyout, anchor, edge);
        // An anchor not in its window yet - made in the patch that opens the card: it opens once the anchor is.
        waiting[handle] = anchor.Loaded(winrt::auto_revoke, guarded("opening a popover once its anchor loaded",
            [weak = winrt::make_weak(flyout), handle, edge](IInspectable const &sender, xaml::RoutedEventArgs const &) {
                // Read before the wait is let go of: letting it go revokes this handler, and what it holds with it.
                auto flyout = weak.get();
                auto anchor = sender.as<xaml::FrameworkElement>();
                auto side = edge;
                auto key = handle;
                waiting.erase(key);
                if (flyout && anchor.XamlRoot()) open(flyout, anchor, side);
            }));
    } catch (...) {
        report("opening a popover");
    }
}

extern "C" void swiftomniui_winui_popover_show_at_rect(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef anchorHandle, int32_t edge,
    double x, double y, double width, double height
) {
    try {
        waiting.erase(handle);
        auto flyout = borrow<controls::Flyout>(handle);
        auto anchor = as<xaml::FrameworkElement>(anchorHandle);
        auto hostPanel = anchor.try_as<controls::Panel>();
        if (!hostPanel) {
            return swiftomniui_winui_popover_show(handle, anchorHandle, edge);
        }
        float fx = static_cast<float>(x);
        float fy = static_cast<float>(y);
        float fw = static_cast<float>(width);
        float fh = static_cast<float>(height);
        if (hostPanel.IsLoaded() && hostPanel.XamlRoot()) {
            return openWithProxy(handle, flyout, hostPanel, edge, fx, fy, fw, fh);
        }
        waiting[handle] = hostPanel.Loaded(winrt::auto_revoke, guarded("opening a popover once its host anchor loaded",
            [weak = winrt::make_weak(flyout), handle, edge, fx, fy, fw, fh](IInspectable const &sender, xaml::RoutedEventArgs const &) {
                auto flyout = weak.get();
                auto host = sender.try_as<controls::Panel>();
                auto key = handle;
                waiting.erase(key);
                if (flyout && host && host.XamlRoot()) openWithProxy(key, flyout, host, edge, fx, fy, fw, fh);
            }));
    } catch (...) {
        report("opening a popover at rect");
    }
}

extern "C" void swiftomniui_winui_popover_hide(SwiftOmniUIObjectRef handle) {
    try {
        waiting.erase(handle);
        if (auto it = closing.find(handle); it != closing.end()) it->second = {};
        borrow<controls::Flyout>(handle).Hide();
    } catch (...) {
        report("closing a popover");
    }
}

extern "C" bool swiftomniui_winui_popover_is_open(SwiftOmniUIObjectRef handle) {
    try {
        return borrow<controls::Flyout>(handle).IsOpen();
    } catch (...) {
        report("reading whether a popover is open");
        return false;
    }
}
