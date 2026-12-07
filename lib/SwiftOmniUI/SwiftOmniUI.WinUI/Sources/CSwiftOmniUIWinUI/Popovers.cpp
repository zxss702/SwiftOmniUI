// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// A popover: WinUI's Flyout beside the view it hangs off, its content the popover's own layout, sized as that layout
// says. A click beside it or Escape takes it away, told through `presented`.

#include "Relay.h"

#include <limits>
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

    void open(controls::Flyout const &flyout, xaml::FrameworkElement const &anchor, int32_t edge) {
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
        flyout.Opened(guarded("handling a popover's Opened",
            [view](IInspectable const &, IInspectable const &) { callbacks.presented(view, true); }));
        flyout.Closed(guarded("handling a popover's Closed",
            [view, flyoutKey](IInspectable const &, IInspectable const &) {
                clearProxy(flyoutKey);
                callbacks.presented(view, false);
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
        clearProxy(handle);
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
