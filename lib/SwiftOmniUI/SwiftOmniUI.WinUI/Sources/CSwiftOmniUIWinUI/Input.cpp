// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// What the user does to any element - taps, the pointer, a press dragged, a
// pinch, the keyboard coming in - heard where a view listens for it. Each
// handler names its view by number and holds nothing of the element it hangs
// on.
// Design: docs/design/platforms/winui/input.md

#include "Relay.h"

#include <cmath>
#include <optional>
#include <unordered_map>

#include <winrt/Windows.UI.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Provider.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Microsoft.UI.Content.h>

using namespace swiftomniui;
using winrt::Windows::Foundation::Point;
namespace input = winrt::Microsoft::UI::Xaml::Input;
namespace peers = winrt::Microsoft::UI::Xaml::Automation::Peers;
namespace provider = winrt::Microsoft::UI::Xaml::Automation::Provider;

namespace {
    /// One view's listening: what it listens for, the run of taps it heard, the press it holds, whether the host
    /// said that became a drag and whether the view is yet to hold the pointer, and the handlers hung on its element.
    struct Listening {
        uint32_t hearing = 0;

        int32_t run = 0;
        ULONGLONG lastTap = 0;

        uint32_t pointer = 0;
        bool dragging = false;
        bool capturing = false;
        bool captured = false;

        winrt::event_token tapped, doubleTapped, entered, exited, movedToken, pressed, released, lost, canceled,
            started, delta, completed, wheel, contextRequested;
    };

    std::unordered_map<int64_t, Listening> listening;

    /// How many sets of handlers hang on elements: each listening view's, and a view's that stopped listening, until
    /// they come off.
    int32_t hung = 0;

    Listening *listener(int64_t view, uint32_t what) {
        auto found = listening.find(view);
        return found != listening.end() && (found->second.hearing & what) ? &found->second : nullptr;
    }

    void tell(int64_t view, SwiftOmniUIHeard what, int32_t phase, Point point, double scale = 0) {
        callbacks.heard(view, what, phase, point.X, point.Y, scale);
    }

    /// The highest UIElement ancestor in `element`'s visual tree (e.g., the window's root or a Flyout's presenter).
    /// Measuring drags there avoids moving with the dragged view while staying in the same visual tree even inside
    /// a windowed Flyout (`ShouldConstrainToRootBounds(false)`). Stops before `Popup` since `Popup` itself is not
    /// in its `Child`'s `TransformToVisual` / `GetCurrentPoint` tree.
    xaml::UIElement visualRoot(xaml::UIElement const &element) {
        xaml::UIElement root = element;
        for (xaml::DependencyObject at = element; at; at = xaml::Media::VisualTreeHelper::GetParent(at)) {
            if (at.try_as<controls::Primitives::Popup>()) break;
            if (auto ui = at.try_as<xaml::UIElement>()) {
                root = ui;
                if (ui.try_as<controls::FlyoutPresenter>()) break;
            }
        }
        return root;
    }

    /// Where the pointer is on the visual tree's root: a drag measured there is not moved by the view it moves.
    Point onContent(IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
        auto element = sender.try_as<xaml::UIElement>();
        return args.GetCurrentPoint(element ? visualRoot(element) : nullptr).Position();
    }

    /// A point of `sender` as shares of its size.
    Point shares(IInspectable const &sender, Point point) {
        auto element = sender.as<xaml::FrameworkElement>();
        auto width = element.ActualWidth(), height = element.ActualHeight();
        return {width > 0 ? static_cast<float>(point.X / width) : 0.5f,
                height > 0 ? static_cast<float>(point.Y / height) : 0.5f};
    }

    /// A tap, its place in a quick run: a tap soon after the last continues the run, and WinUI tells a second tap
    /// as a double tap in place of a tap.
    template <typename Args>
    void tap(int64_t view, IInspectable const &sender, Args const &args, bool second) {
        auto *entry = listener(view, SwiftOmniUIHearingTaps);
        if (!entry) return;
        args.Handled(true);
        // A nested native button or menu already owns this activation through Click.
        // Its label can be the original source of the tap bubbling to a plain button.
        auto host = sender.as<xaml::UIElement>();
        for (auto at = args.OriginalSource().template try_as<xaml::DependencyObject>();
             at && at != host; at = xaml::Media::VisualTreeHelper::GetParent(at)) {
            if (at.template try_as<controls::Primitives::ButtonBase>()) return;
        }
        auto point = args.GetPosition(host);
        auto now = GetTickCount64();
        entry->run = second || now - entry->lastTap <= GetDoubleClickTime() ? entry->run + 1 : 1;
        entry->lastTap = now;
        tell(view, SwiftOmniUIHeardTap, entry->run, point);
    }

    /// The press ends, `phase` saying how: 2 let go, 3 taken away. The host says whether a drag ends with it.
    void letGo(int64_t view, int32_t phase) {
        auto found = listening.find(view);
        if (found == listening.end() || !found->second.pointer) return;
        auto &entry = found->second;
        entry.pointer = 0;
        entry.dragging = false;
        entry.capturing = false;
        entry.captured = false;
        tell(view, SwiftOmniUIHeardPress, phase, {});
    }

    void pointer(int64_t view, SwiftOmniUIHeard what, IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
        if (listener(view, SwiftOmniUIHearingPointer))
            tell(view, what, 0, args.GetCurrentPoint(sender.as<xaml::UIElement>()).Position());
    }

    /// Hangs every handler once; each asks what the view listens for as it runs.
    void listen(xaml::UIElement const &element, int64_t view, Listening &entry) {
        entry.tapped = element.Tapped(guarded("handling Tapped",
            [view](IInspectable const &sender, input::TappedRoutedEventArgs const &args) {
            tap(view, sender, args, false);
        }));
        entry.doubleTapped = element.DoubleTapped(
            guarded("handling DoubleTapped",
                [view](IInspectable const &sender, input::DoubleTappedRoutedEventArgs const &args) {
                tap(view, sender, args, true);
            }));
        entry.entered = element.PointerEntered(guarded("handling PointerEntered",
            [view](IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
            if (listener(view, SwiftOmniUIHearingPassivePointer)) return;
            pointer(view, SwiftOmniUIHeardPointerEntered, sender, args);
        }));
        entry.exited = element.PointerExited(guarded("handling PointerExited",
            [view](IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
            if (listener(view, SwiftOmniUIHearingPassivePointer)) return;
            if (!listener(view, SwiftOmniUIHearingPointer)) return;
            // WinUI raises a spurious PointerExited when a child under the cursor
            // is detached, reparented, or toggles zero-COM flattening. If the live
            // cursor still hits this element in the visual tree, ignore the exit.
            if (auto el = sender.try_as<xaml::UIElement>()) {
                auto ref = reinterpret_cast<SwiftOmniUIObjectRef>(winrt::get_abi(el));
                double place[2] = {};
                if (swiftomniui_winui_pointer_place(ref, place)
                    && swiftomniui_winui_content_reaches(ref, place[0], place[1])) {
                    return;
                }
            }
            pointer(view, SwiftOmniUIHeardPointerExited, sender, args);
        }));
        entry.pressed = element.PointerPressed(guarded("handling PointerPressed",
            [view](IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
            // Pressed bubbles from the tap host to a surrounding drag gesture.
            // Keep the release on that host until a drag is actually recognized.
            static thread_local std::optional<uint64_t> tapPress;
            auto point = args.GetCurrentPoint(nullptr);
            auto press = (uint64_t{point.FrameId()} << 32) | point.PointerId();
            bool childHandlesTap = tapPress == press;
            if (listener(view, SwiftOmniUIHearingTaps)) tapPress = press;
            pointer(view, SwiftOmniUIHeardPointerPressed, sender, args);
            auto *entry = listener(view, SwiftOmniUIHearingDrags);
            if (!entry || !point.Properties().IsLeftButtonPressed()) return;
            if (args.Pointer().PointerDeviceType() == winrt::Microsoft::UI::Input::PointerDeviceType::Touch
                && hasSelectionInteraction(view)) return;
            entry->pointer = args.Pointer().PointerId();
            entry->dragging = false;
            entry->capturing = false;
            entry->captured = false;
            // A narrow resize grip can be left before the recognition
            // threshold is crossed. Capture mouse presses immediately, before
            // Swift callbacks can resize/move the grip. Touch still waits for
            // drag recognition so the surrounding scroller keeps its gesture.
            if (!childHandlesTap && args.Pointer().PointerDeviceType() == winrt::Microsoft::UI::Input::PointerDeviceType::Mouse) {
                auto captured = sender.as<xaml::UIElement>().CapturePointer(args.Pointer());
                entry = listener(view, SwiftOmniUIHearingDrags);
                if (!entry || entry->pointer != args.Pointer().PointerId()) return;
                if (!captured) { letGo(view, 3); return; }
                entry->captured = true;
                args.Handled(true);
            }
            tell(view, SwiftOmniUIHeardPress, 0, onContent(sender, args));
        }));
        entry.movedToken = element.PointerMoved(guarded("handling PointerMoved",
            [view](IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
            pointer(view, SwiftOmniUIHeardPointerMoved, sender, args);
            auto *entry = listener(view, SwiftOmniUIHearingDrags);
            if (!entry || entry->pointer != args.Pointer().PointerId()) return;
            if (args.Pointer().PointerDeviceType() == winrt::Microsoft::UI::Input::PointerDeviceType::Mouse
                && !args.GetCurrentPoint(sender.as<xaml::UIElement>()).Properties().IsLeftButtonPressed()) {
                // Recover a missed release without reporting another resize
                // from hover coordinates. letGo clears state before callbacks.
                letGo(view, 2);
                sender.as<xaml::UIElement>().ReleasePointerCapture(args.Pointer());
                return;
            }
            tell(view, SwiftOmniUIHeardPress, 1, onContent(sender, args));
            // The host said, as it heard the move, whether the press is a drag: the view holds the pointer from there.
            entry = listener(view, SwiftOmniUIHearingDrags);
            if (!entry || !entry->dragging) return;
            if (entry->capturing) {
                entry->capturing = false;
                if (!entry->captured && !sender.as<xaml::UIElement>().CapturePointer(args.Pointer())) {
                    letGo(view, 3);
                    return;
                }
                entry = listener(view, SwiftOmniUIHearingDrags);
                if (!entry || entry->pointer != args.Pointer().PointerId()) return;
                entry->captured = true;
            }
            args.Handled(true);
        }));
        entry.released = element.PointerReleased(guarded("handling PointerReleased",
            [view](IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
            pointer(view, SwiftOmniUIHeardPointerReleased, sender, args);
            auto *entry = listener(view, SwiftOmniUIHearingDrags);
            if (!entry || entry->pointer != args.Pointer().PointerId()) return;
            letGo(view, 2);
            sender.as<xaml::UIElement>().ReleasePointerCapture(args.Pointer());
        }));
        entry.lost = element.PointerCaptureLost(guarded("handling PointerCaptureLost",
            [view](IInspectable const &, input::PointerRoutedEventArgs const &args) {
            auto *entry = listener(view, SwiftOmniUIHearingDrags);
            if (!entry || entry->pointer != args.Pointer().PointerId()) return;
            letGo(view, 3);
        }));
        entry.canceled = element.PointerCanceled(guarded("handling PointerCanceled",
            [view](IInspectable const &sender, input::PointerRoutedEventArgs const &args) {
            auto *entry = listener(view, SwiftOmniUIHearingDrags);
            if (!entry || entry->pointer != args.Pointer().PointerId()) return;
            letGo(view, 3);
            sender.as<xaml::UIElement>().ReleasePointerCapture(args.Pointer());
        }));
        entry.wheel = element.PointerWheelChanged(guarded("handling PointerWheelChanged",
            [view](IInspectable const &, input::PointerRoutedEventArgs const &args) {
            if (!listener(view, SwiftOmniUIHearingScroll)) return;
            auto properties = args.GetCurrentPoint(nullptr).Properties();
            // WinUI reports wheel units (120 per notch) even for fractional steps.
            auto const delta = properties.MouseWheelDelta() * (40.0 / 120.0);
            if (delta == 0) return;
            args.Handled(true);
            bool const horizontal = properties.IsHorizontalMouseWheel();
            callbacks.heard(view, SwiftOmniUIHeardScroll, 0, horizontal ? delta : 0, horizontal ? 0 : -delta, 0);
        }));
        entry.started = element.ManipulationStarted(
            guarded("handling ManipulationStarted",
                [view](IInspectable const &sender, input::ManipulationStartedRoutedEventArgs const &args) {
                if (listener(view, SwiftOmniUIHearingPinches)) tell(view, SwiftOmniUIHeardPinch, 0, shares(sender, args.Position()), 1);
            }));
        entry.delta = element.ManipulationDelta(
            guarded("handling ManipulationDelta",
                [view](IInspectable const &sender, input::ManipulationDeltaRoutedEventArgs const &args) {
                if (!listener(view, SwiftOmniUIHearingPinches)) return;
                args.Handled(true);
                tell(view, SwiftOmniUIHeardPinch, 1, shares(sender, args.Position()), args.Delta().Scale);
            }));
        entry.completed = element.ManipulationCompleted(
            guarded("handling ManipulationCompleted",
                [view](IInspectable const &sender, input::ManipulationCompletedRoutedEventArgs const &args) {
                if (listener(view, SwiftOmniUIHearingPinches)) tell(view, SwiftOmniUIHeardPinch, 2, shares(sender, args.Position()), 1);
            }));
        entry.contextRequested = element.ContextRequested(
            guarded("handling ContextRequested",
                [view](IInspectable const &sender, input::ContextRequestedEventArgs const &args) {
                if (!listener(view, SwiftOmniUIHearingContextMenu)) return;
                winrt::Windows::Foundation::Point pos{};
                if (!args.TryGetPosition(sender.as<xaml::UIElement>(), pos)) return;
                args.Handled(true);
                tell(view, SwiftOmniUIHeardContextRequested, 0, pos);
            }));
        ++hung;
    }

    void unhook(xaml::UIElement const &element, Listening const &entry) {
        element.Tapped(entry.tapped);
        element.DoubleTapped(entry.doubleTapped);
        element.PointerEntered(entry.entered);
        element.PointerExited(entry.exited);
        element.PointerPressed(entry.pressed);
        element.PointerMoved(entry.movedToken);
        element.PointerReleased(entry.released);
        element.PointerCaptureLost(entry.lost);
        element.PointerCanceled(entry.canceled);
        element.PointerWheelChanged(entry.wheel);
        element.ManipulationStarted(entry.started);
        element.ManipulationDelta(entry.delta);
        element.ManipulationCompleted(entry.completed);
        element.ContextRequested(entry.contextRequested);
        --hung;
    }

    /// Takes a view's handlers off its element once the event running now is over: WinUI raising a routed event
    /// reads the element's list of handlers after each one returns, and a list shortened inside one - a tap that
    /// closes what was tapped - is read past its end. Until then each asks what the view listens for, and answers
    /// nothing.
    /// Design: docs/design/platforms/winui/input.md#listening
    void unhookLater(xaml::UIElement const &element, Listening const &entry) {
        element.ManipulationMode(input::ManipulationModes::System);
        auto queue = winrt::Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
        queue.TryEnqueue(guarded("handling TryEnqueue", [element, entry] { unhook(element, entry); }));
    }

    /// The clear brush a panel is painted with to be hit, told from an author's by being this one.
    xaml::Media::SolidColorBrush const &clear() {
        // Kept for the process's life: no XAML object is let go of after XAML has shut down.
        static auto const *brush = new std::optional(xaml::Media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        return **brush;
    }
}

namespace swiftomniui {
    bool hearsTaps(int64_t view) {
        return listener(view, SwiftOmniUIHearingTaps) != nullptr;
    }

    void press(int64_t view) {
        if (hearsTaps(view)) tell(view, SwiftOmniUIHeardTap, 0, {});
    }

    void holdHitArea(xaml::UIElement const &element, int64_t view) {
        auto panel = element.try_as<controls::Panel>();
        if (!panel) return;
        auto found = listening.find(view);
        bool wanted = hasContextMenu(view)
            || (found != listening.end() && !(found->second.hearing & SwiftOmniUIHearingPassivePointer));
        auto background = panel.Background();
        if (wanted && !background) panel.Background(clear());
        else if (!wanted && background == clear()) panel.Background(nullptr);
    }
}

extern "C" void swiftomniui_winui_hear(SwiftOmniUIObjectRef handle, int64_t view, uint32_t hearing) {
    try {
        auto element = as<xaml::UIElement>(handle);
        auto found = listening.find(view);
        if (!hearing) {
            if (found == listening.end()) return;
            unhookLater(element, found->second);
            listening.erase(found);
            holdHitArea(element, view);
            return;
        }
        if (found == listening.end()) {
            found = listening.emplace(view, Listening{}).first;
            listen(element, view, found->second);
        }
        auto &entry = found->second;
        entry.hearing = hearing;
        element.ManipulationMode(
            hearing & SwiftOmniUIHearingPinches ? input::ManipulationModes::Scale : input::ManipulationModes::System);
        holdHitArea(element, view);
    } catch (...) {
        report("listening for the user's input");
    }
}

extern "C" void swiftomniui_winui_press_dragged(int64_t view) {
    try {
        auto found = listening.find(view);
        if (found == listening.end() || !found->second.pointer) return;
        found->second.dragging = true;
        found->second.capturing = true;
    } catch (...) {
        report("holding a dragged press");
    }
}

extern "C" void swiftomniui_winui_drag_distance(double *distance) {
    try {
        distance[0] = GetSystemMetricsForDpi(SM_CXDRAG, USER_DEFAULT_SCREEN_DPI);
        distance[1] = GetSystemMetricsForDpi(SM_CYDRAG, USER_DEFAULT_SCREEN_DPI);
    } catch (...) {
        report("reading the drag distance");
    }
}

extern "C" bool swiftomniui_winui_press(SwiftOmniUIObjectRef handle) {
    try {
        auto peer = peers::FrameworkElementAutomationPeer::CreatePeerForElement(as<xaml::UIElement>(handle));
        auto pattern = peer ? peer.GetPattern(peers::PatternInterface::Invoke) : nullptr;
        auto invoke = pattern ? pattern.try_as<provider::IInvokeProvider>() : nullptr;
        if (!invoke) return false;
        invoke.Invoke();
        return true;
    } catch (...) {
        report("pressing an element");
        return false;
    }
}

extern "C" bool swiftomniui_winui_point_from_root(SwiftOmniUIObjectRef handle, double x, double y, double *local) {
    try {
        auto element = as<xaml::UIElement>(handle);
        auto inverse = element.TransformToVisual(visualRoot(element)).Inverse();
        if (!inverse) return false;
        auto point = inverse.TransformPoint(Point(static_cast<float>(x), static_cast<float>(y)));
        local[0] = point.X;
        local[1] = point.Y;
        return true;
    } catch (...) { report("converting a pointer to local coordinates"); return false; }
}

extern "C" bool swiftomniui_winui_hits(SwiftOmniUIObjectRef handle, double x, double y) {
    try {
        auto element = as<xaml::UIElement>(handle);
        auto point = element.TransformToVisual(nullptr).TransformPoint(
            Point(static_cast<float>(x), static_cast<float>(y)));
        for (auto const &hit : xaml::Media::VisualTreeHelper::FindElementsInHostCoordinates(point, element))
            if (hit == element) return true;
        return false;
    } catch (...) {
        report("finding what a click hits");
        return false;
    }
}

extern "C" bool swiftomniui_winui_reaches(SwiftOmniUIObjectRef handle, double x, double y) {
    try {
        if (!handle) return false;
        auto element = as<xaml::UIElement>(handle);
        auto root = element.XamlRoot();
        auto content = root ? root.Content() : nullptr;
        if (!content) return false;
        auto point = element.TransformToVisual(nullptr).TransformPoint(
            Point(static_cast<float>(x), static_cast<float>(y)));
        // What the window holds at the point, the top first: the click is the top one's, or an element's it stands in.
        for (auto const &hit : xaml::Media::VisualTreeHelper::FindElementsInHostCoordinates(point, content)) {
            for (xaml::DependencyObject at = hit; at; at = xaml::Media::VisualTreeHelper::GetParent(at))
                if (at == element) return true;
            return false;
        }
        return false;
    } catch (...) {
        report("finding what a click reaches");
        return false;
    }
}

extern "C" bool swiftomniui_winui_content_reaches(SwiftOmniUIObjectRef handle, double x, double y) {
    try {
        if (!handle) return false;
        auto element = as<xaml::UIElement>(handle);
        auto root = element.XamlRoot();
        auto content = root ? root.Content() : nullptr;
        if (!content) return false;
        // The loop `reaches` runs, at a place already in the window's content: the pointer's own place is a place
        // of the content, not of the view it is being asked of.
        for (auto const &hit : xaml::Media::VisualTreeHelper::FindElementsInHostCoordinates(
                 Point(static_cast<float>(x), static_cast<float>(y)), content)) {
            for (xaml::DependencyObject at = hit; at; at = xaml::Media::VisualTreeHelper::GetParent(at))
                if (at == element) return true;
            return false;
        }
        return false;
    } catch (...) {
        report("finding what a place of the window reaches");
        return false;
    }
}

extern "C" bool swiftomniui_winui_pointer_place(SwiftOmniUIObjectRef handle, double *place) {
    try {
        if (!handle || !place) return false;
        auto element = as<xaml::UIElement>(handle).try_as<xaml::FrameworkElement>();
        if (!element) return false;
        auto root = element.XamlRoot();
        if (!root) return false;
        auto env = root.ContentIslandEnvironment();
        if (!env) return false;
        auto wid = env.AppWindowId();
        if (wid.Value == 0) return false;
        auto window = winrt::Microsoft::UI::Windowing::AppWindow::GetFromWindowId(wid);
        if (!window) return false;
        auto scale = root.RasterizationScale();
        if (!(scale > 0)) return false;
        POINT cursor{};
        if (!GetCursorPos(&cursor)) return false;
        auto hwnd = reinterpret_cast<HWND>(window.Id().Value);
        // A popup stands in a window of its own, so a pointer over one is not over this window's content: the
        // view under it is covered, and its hover is not held.
        if (!IsWindowVisible(hwnd) || GetAncestor(WindowFromPoint(cursor), GA_ROOT) != hwnd) return false;
        POINT origin{};
        if (!ClientToScreen(hwnd, &origin)) return false;
        place[0] = (cursor.x - origin.x) / scale;
        place[1] = (cursor.y - origin.y) / scale;
        return true;
    } catch (...) {
        report("reading the pointer's place");
        return false;
    }
}

namespace {
    /// One view's focus heard: whether the keyboard is in it, and the handlers hung on its element.
    struct Focus {
        bool within = false;
        winrt::event_token got, lost;
    };

    std::unordered_map<int64_t, Focus> focusing;

    void tellFocus(int64_t view, bool within) {
        auto found = focusing.find(view);
        if (found == focusing.end() || found->second.within == within) return;
        found->second.within = within;
        callbacks.focused(view, within);
    }
}

extern "C" void swiftomniui_winui_hear_focus(SwiftOmniUIObjectRef handle, int64_t view, bool hearing) {
    try {
        auto element = as<xaml::UIElement>(handle);
        auto found = focusing.find(view);
        if (!hearing) {
            if (found == focusing.end()) return;
            element.GotFocus(found->second.got);
            element.LostFocus(found->second.lost);
            focusing.erase(found);
            return;
        }
        if (found != focusing.end()) return;

        // Both events bubble from what stands in the element, so the keyboard is asked where it is now.
        auto &entry = focusing.emplace(view, Focus{}).first->second;
        entry.got = element.GotFocus(guarded("handling GotFocus",
            [view](IInspectable const &, xaml::RoutedEventArgs const &) { tellFocus(view, true); }));
        entry.lost = element.LostFocus(guarded("handling LostFocus",
            [view](IInspectable const &sender, xaml::RoutedEventArgs const &) {
            tellFocus(view, holdsFocus(sender.as<xaml::UIElement>()));
        }));
    } catch (...) {
        report("hearing an element's focus");
    }
}

extern "C" int32_t swiftomniui_winui_hung_handlers(void) {
    try {
        return hung;
    } catch (...) {
        report("counting the handlers hung");
        return 0;
    }
}

extern "C" int32_t swiftomniui_winui_listeners(void) {
    try {
        return static_cast<int32_t>(listening.size());
    } catch (...) {
        report("counting the listeners");
        return 0;
    }
}
