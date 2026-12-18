// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// The native parts of a window and its arrangements of pages: the window's
// chrome in WinUI's TitleBar, native SplitViews, and a row of tabs.
// Each says what the user chose by the view's number and the entry's place.
// Design: docs/design/platforms/winui/pages.md

#include "Relay.h"
#include "AcrylicScene.h"

#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Windows.UI.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Content.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Input.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <unordered_map>
#include <vector>
#include <winrt/Microsoft.UI.Windowing.h>

using namespace swiftomniui;
namespace media = winrt::Microsoft::UI::Xaml::Media;

namespace {
    using winrt::Windows::System::VirtualKey;
    using winrt::Windows::System::VirtualKeyModifiers;

    /// The `key`+`modifiers` accelerator on every button in `element`'s template loses it, and every element's
    /// accelerator tooltip is hidden. The window's own accelerators already answer the shortcut, and a button's
    /// own one shows its tooltip on hover - which never closes over an airspace island like a WebView, where
    /// pointer moves never reach XAML.
    void unaccelerate(xaml::DependencyObject const &element, VirtualKey key, VirtualKeyModifiers modifiers) {
        for (int32_t index = 0, count = media::VisualTreeHelper::GetChildrenCount(element); index < count; ++index) {
            auto child = media::VisualTreeHelper::GetChild(element, index);
            if (auto ui = child.try_as<xaml::UIElement>()) {
                ui.KeyboardAcceleratorPlacementMode(xaml::Input::KeyboardAcceleratorPlacementMode::Hidden);
                auto accelerators = ui.KeyboardAccelerators();
                for (uint32_t at = 0; at < accelerators.Size();) {
                    auto accelerator = accelerators.GetAt(at);
                    if (accelerator.Key() == key && accelerator.Modifiers() == modifiers)
                        accelerators.RemoveAt(at);
                    else ++at;
                }
            }
            unaccelerate(child, key, modifiers);
        }
    }

    /// The columns WinUI's TitleBar keeps at its edges for the window's own buttons, and the room those take in
    /// DIPs; null columns where the bar stands in no window yet.
    struct CaptionRoom {
        controls::ColumnDefinition leading{nullptr};
        controls::ColumnDefinition trailing{nullptr};
        double leadingRoom = 0;
        double trailingRoom = 0;
    };

    CaptionRoom captionRoom(controls::TitleBar const &bar) {
        CaptionRoom found;
        auto root = bar.XamlRoot();
        auto grid = first<controls::Grid>(bar);
        if (!root || !grid) return found;
        auto env = root.ContentIslandEnvironment();
        if (!env) return found;
        auto wid = env.AppWindowId();
        if (wid.Value == 0) return found;
        auto window = winrt::Microsoft::UI::Windowing::AppWindow::GetFromWindowId(wid);
        if (!window) return found;
        auto column = [&](wchar_t const *name) {
            auto named = grid.FindName(name);
            return named ? named.try_as<controls::ColumnDefinition>() : nullptr;
        };
        found.leading = column(L"LeftPaddingColumn");
        found.trailing = column(L"RightPaddingColumn");
        auto scale = root.RasterizationScale();
        found.leadingRoom = window.TitleBar().LeftInset() / scale;
        found.trailingRoom = window.TitleBar().RightInset() / scale;
        return found;
    }

    /// Caps the room the bar keeps for the window's own buttons at theirs: WinUI keeps it in pixels, unscaled
    /// (microsoft-ui-xaml #10344), and a cap leaves a room WinUI keeps right as it is.
    /// Design: docs/design/platforms/winui/pages.md#the-windows-chrome
    void capCaptionRoom(controls::TitleBar const &bar) {
        auto found = captionRoom(bar);
        if (found.leading) found.leading.MaxWidth(found.leadingRoom);
        if (found.trailing) found.trailing.MaxWidth(found.trailingRoom);
    }

    /// Whether the program is setting a row of tabs: a selection it makes - a tab chosen, or the row's own after
    /// the chosen tab is taken away - is heard by nobody.
    bool settingTabs = false;

    winrt::Windows::UI::Color color(uint32_t argb) {
        return {static_cast<uint8_t>(argb >> 24), static_cast<uint8_t>(argb >> 16), static_cast<uint8_t>(argb >> 8),
                static_cast<uint8_t>(argb)};
    }

    /// The title bar's right header: the page's actions, then the authored trailing content.
    controls::StackPanel rightHeader(controls::TitleBar const &bar) {
        return bar.RightHeader().as<controls::StackPanel>();
    }

    /// The title bar's left header: the app menu's button first, then the authored leading content.
    controls::StackPanel leftHeader(controls::TitleBar const &bar) {
        return bar.LeftHeader().as<controls::StackPanel>();
    }

    void fadeCommand(controls::TitleBar const &bar, xaml::UIElement const &element, bool entering) {
        try {
            using Preview = xaml::Hosting::ElementCompositionPreview;
            auto fade = Preview::GetElementVisual(bar).Compositor().CreateScalarKeyFrameAnimation();
            fade.Target(L"Opacity");
            fade.Duration(navigationSlideDuration / 2);
            fade.InsertKeyFrame(0, entering ? 0 : 1);
            fade.InsertKeyFrame(1, entering ? 1 : 0);
            if (entering) {
                Preview::SetImplicitHideAnimation(element, nullptr);
                Preview::SetImplicitShowAnimation(element, fade);
            } else {
                Preview::SetImplicitShowAnimation(element, nullptr);
                Preview::SetImplicitHideAnimation(element, fade);
            }
        } catch (...) { report("animating a toolbar command"); }
    }

    void fill(controls::ContentControl const &slot, SwiftOmniUIObjectRef element) {
        auto shown = element ? as<xaml::UIElement>(element) : xaml::UIElement{nullptr};
        if (slot.Content() != shown) {
            slot.Content(shown);
            acrylicStructureChanged(slot);
        }
    }

    // Zero-overhead column slot panel: hosts optional top row + content (+ optional ColumnAcrylic overlay).
    struct SplitSlotPanel : controls::PanelT<SplitSlotPanel> {
        xaml::UIElement row{nullptr};
        xaml::UIElement content{nullptr};

        bool isOverlayChild(xaml::UIElement const &child) const {
            if (auto fe = child.try_as<xaml::FrameworkElement>()) {
                if (auto tag = fe.Tag().try_as<winrt::hstring>(); tag && *tag == L"columnAcrylic") {
                    return true;
                }
            }
            return false;
        }

        bool setSlot(xaml::UIElement const &nextRow, xaml::UIElement const &nextContent) {
            if (row == nextRow && content == nextContent) return false;
            auto items = Children();
            std::vector<xaml::UIElement> overlays;
            for (uint32_t i = 0; i < items.Size(); ++i) {
                auto c = items.GetAt(i);
                if (isOverlayChild(c)) overlays.push_back(c);
            }
            std::vector<xaml::UIElement> desired;
            if (nextRow) desired.push_back(nextRow);
            if (nextContent) desired.push_back(nextContent);
            for (auto const &ov : overlays) desired.push_back(ov);

            // Remove departing children first without touching retained elements.
            for (uint32_t i = items.Size(); i > 0; --i) {
                auto existing = items.GetAt(i - 1);
                if (std::find(desired.begin(), desired.end(), existing) == desired.end()) {
                    items.RemoveAt(i - 1);
                }
            }
            for (size_t i = 0; i < desired.size(); ++i) {
                if (i < items.Size() && items.GetAt(static_cast<uint32_t>(i)) == desired[i]) continue;
                uint32_t oldIdx = 0;
                if (items.IndexOf(desired[i], oldIdx)) {
                    items.RemoveAt(oldIdx);
                } else {
                    if (auto parent = media::VisualTreeHelper::GetParent(desired[i]).try_as<controls::Panel>()) {
                        uint32_t pi = 0;
                        if (parent.Children().IndexOf(desired[i], pi)) parent.Children().RemoveAt(pi);
                    }
                }
                items.InsertAt(static_cast<uint32_t>(i), desired[i]);
            }
            row = nextRow;
            content = nextContent;
            InvalidateMeasure();
            InvalidateArrange();
            return true;
        }

        bool removeChild(xaml::UIElement const &child) {
            bool changed = false;
            auto nextRow = row;
            auto nextContent = content;
            if (nextRow == child) { nextRow = nullptr; changed = true; }
            if (nextContent == child) { nextContent = nullptr; changed = true; }
            if (changed) setSlot(nextRow, nextContent);
            return changed;
        }

        winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size available) {
            float availW = std::isfinite(available.Width) ? std::max(0.0f, available.Width) : 1e6f;
            float availH = std::isfinite(available.Height) ? std::max(0.0f, available.Height) : 1e6f;
            float rowH = 0.0f, rowW = 0.0f;
            if (row && row.Visibility() == xaml::Visibility::Visible) {
                row.Measure({available.Width, available.Height});
                auto ds = row.DesiredSize();
                rowW = ds.Width;
                rowH = ds.Height;
            }
            float contentW = 0.0f, contentH = 0.0f;
            if (content && content.Visibility() == xaml::Visibility::Visible) {
                float remH = std::isfinite(available.Height) ? std::max(0.0f, available.Height - rowH) : available.Height;
                content.Measure({available.Width, remH});
                auto ds = content.DesiredSize();
                contentW = ds.Width;
                contentH = ds.Height;
            }
            for (auto const &c : Children()) {
                if (c != row && c != content) c.Measure({availW, availH});
            }
            float outW = std::isfinite(available.Width) ? std::max(0.0f, available.Width) : std::max(rowW, contentW);
            float outH = std::isfinite(available.Height) ? std::max(0.0f, available.Height) : (rowH + contentH);
            return {outW, outH};
        }

        winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size final) {
            float rowH = 0.0f;
            if (row && row.Visibility() == xaml::Visibility::Visible) {
                rowH = std::min(final.Height, std::max(0.0f, row.DesiredSize().Height));
                row.Arrange({0.0f, 0.0f, final.Width, rowH});
            }
            if (content && content.Visibility() == xaml::Visibility::Visible) {
                content.Arrange({0.0f, rowH, final.Width, std::max(0.0f, final.Height - rowH)});
            }
            for (auto const &c : Children()) {
                if (c != row && c != content) c.Arrange({0.0f, 0.0f, final.Width, final.Height});
            }
            return final;
        }
    };

    // Only the transparent handle is a hit target. Its overlay contributes no
    // desired size, and the cursor follows native hit testing and drag capture.
    struct SplitGrip : controls::PanelT<SplitGrip> {
        explicit SplitGrip(bool trailing) : trailing(trailing) {}

        void resizeCursor() {
            ProtectedCursor(winrt::Microsoft::UI::Input::InputSystemCursor::Create(
                winrt::Microsoft::UI::Input::InputSystemCursorShape::SizeWestEast));
        }

        winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size room) {
            if (Children().Size() > 0) Children().GetAt(0).Measure({6, room.Height});
            return {0, 0};
        }

        winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size room) {
            auto width = std::min(6.0f, room.Width);
            if (Children().Size() > 0) Children().GetAt(0).Arrange({0.0f, 0.0f, width, room.Height});
            return room;
        }

        bool trailing;
        bool dragging = false;
        bool collapsedByDrag = false;
        uint32_t dragPointerId = 0;
        double startPointerX = 0.0;
        double startLength = 0.0;
        double savedWidth = 0.0;
    };

    struct SwiftOmniUISplitPanel;

    std::unordered_map<void *, SwiftOmniUISplitPanel *> &liveSplitPanels() {
        static std::unordered_map<void *, SwiftOmniUISplitPanel *> map;
        return map;
    }

    struct SplitRoom {
        bool beside;
        double length;
    };

    // Self-owned single-pass SplitPanel: replaces heavyweight XAML controls::SplitView
    // and ControlTemplate wrappers with direct C++ column arithmetic and layout.
    struct SwiftOmniUISplitPanel : controls::PanelT<SwiftOmniUISplitPanel> {
        int64_t view;
        void *registeredKey = nullptr;
        bool trailing;
        double minPane = 0.0;
        double idealPane = 256.0;
        double maxPane = INFINITY;
        double userWidth = 256.0;
        double expandsAt = 1008.0;
        double minContent = 0.0;
        double maxContent = INFINITY;
        bool isPaneOpen = false;
        bool contentShown = true;
        bool beside = false;
        double openPaneLength = 256.0;
        double trackWidth = 0.0;
        double animFrom = 0.0;
        double animTo = 0.0;
        std::chrono::steady_clock::time_point animStart{};
        bool animating = false;
        media::CompositionTarget::Rendering_revoker animRevoker;
        bool hasPreparedWidth = false;

        winrt::com_ptr<SplitSlotPanel> detailSlotImpl;
        winrt::com_ptr<SplitSlotPanel> paneSlotImpl;
        controls::Panel detailSlot{nullptr};
        controls::Panel paneSlot{nullptr};
        controls::Border dismissBackdrop{nullptr};
        controls::Border paneOverlaySurface{nullptr};
        winrt::com_ptr<SplitGrip> gripImpl;
        controls::Panel gripOverlay{nullptr};
        struct SlotClipCache {
            media::RectangleGeometry xamlClip{nullptr};
            float x = -1.0f, w = -1.0f, h = -1.0f;
        };
        SlotClipCache paneClipCache;
        SlotClipCache detailClipCache;
        float lastArrangedVisTrack = -1.0f;
        float lastArrangedDetailW = -1.0f;

        static void applySlotHardClip(
            controls::Panel const &slot,
            SlotClipCache &cache,
            float clipX, float clipW, float slotW, float slotH
        ) {
            if (!slot) return;
            (void)slotW;
            float clampedX = std::max(0.0f, clipX);
            float clampedW = std::max(0.0f, clipW);
            float clampedH = std::max(0.0f, slotH);
            // Do NOT acquire the handout Visual via ElementCompositionPreview::GetElementVisual(slot)
            // on paneSlot/detailSlot: that disables XAML's synchronous layout facade and causes
            // TransformToVisual(nullptr) to lag ActualSize() by 1 frame during resize.
            // Hardware InsetClip is applied directly on ViewportAcrylic::output and ColumnAcrylic visuals.
            if (!cache.xamlClip || std::abs(cache.x - clampedX) > 0.01f
                || std::abs(cache.w - clampedW) > 0.01f || std::abs(cache.h - clampedH) > 0.01f) {
                if (!cache.xamlClip) {
                    cache.xamlClip = media::RectangleGeometry();
                    slot.Clip(cache.xamlClip);
                }
                cache.xamlClip.Rect({clampedX, 0.0f, clampedW, clampedH});
                cache.x = clampedX;
                cache.w = clampedW;
                cache.h = clampedH;
            }
        }

        SwiftOmniUISplitPanel(int64_t view, double expandsAt, bool trailing)
            : view(view), trailing(trailing), expandsAt(expandsAt), beside(expandsAt == 0.0) {}

        ~SwiftOmniUISplitPanel() {
            animRevoker.revoke();
            if (registeredKey) {
                liveSplitPanels().erase(registeredKey);
                registeredKey = nullptr;
            }
        }

        SplitRoom computeRoom(double width) const {
            bool alone = !contentShown;
            bool nextBeside = beside;
            if (width > 0.0 || expandsAt == 0.0 || alone) {
                nextBeside = (expandsAt == 0.0) || alone
                    || width >= std::max(expandsAt, minPane + minContent);
            }
            double length = std::clamp(userWidth, minPane, maxPane);
            if (width > 0.0 && nextBeside) {
                double least = std::max(minPane, width - maxContent);
                double most = std::max(least, std::min(maxPane, width - minContent));
                length = alone ? width : std::min(width, std::clamp(length, least, most));
            }
            return {nextBeside, length};
        }

        void updateOpenPaneLength(double length) {
            if (openPaneLength != length) {
                openPaneLength = length;
                callbacks.paneWidthChanged(view);
            }
        }

        void stopAnimation() {
            animating = false;
            animRevoker.revoke();
            try {
                if (paneSlot) paneSlot.Translation({0.0f, 0.0f, 0.0f});
                if (detailSlot) detailSlot.Translation({0.0f, 0.0f, 0.0f});
                if (gripOverlay) gripOverlay.Translation({0.0f, 0.0f, 0.0f});
            } catch (...) {}
        }

        void startTrackAnimation(double target) {
            IInspectable selfInspectable = *this;
            auto self = selfInspectable.as<xaml::FrameworkElement>();
            double from = trackWidth;
            if (std::abs(from - target) < 0.5 || !self.IsLoaded()) {
                stopAnimation();
                trackWidth = target;
                InvalidateMeasure();
                InvalidateArrange();
                return;
            }
            // In inline `beside` mode, detailSlot's trailing edge MUST stay pinned to panelWidth
            // (`detailX + detailW == panelWidth`) on every frame as its left edge slides; animate
            // `trackWidth` smoothly while narrow overlay mode uses DirectComposition Translation.
            animFrom = from;
            animTo = target;
            animStart = std::chrono::steady_clock::now();
            animating = true;
            auto weak = winrt::make_weak(self);
            animRevoker = media::CompositionTarget::Rendering(winrt::auto_revoke,
                [weak](IInspectable const &, IInspectable const &) {
                    auto strong = weak.get();
                    if (!strong) return;
                    auto overrides = strong.try_as<xaml::IFrameworkElementOverrides>();
                    if (!overrides) return;
                    auto it = liveSplitPanels().find(winrt::get_abi(overrides));
                    if (it == liveSplitPanels().end()) return;
                    auto *sp = it->second;
                    if (!sp->animating) {
                        sp->animRevoker.revoke();
                        return;
                    }
                    double elapsedMs = std::chrono::duration<double, std::milli>(
                        std::chrono::steady_clock::now() - sp->animStart).count();
                    double t = std::clamp(elapsedMs / 240.0, 0.0, 1.0);
                    double ease = 1.0 - (1.0 - t) * (1.0 - t) * (1.0 - t);
                    sp->trackWidth = sp->animFrom + (sp->animTo - sp->animFrom) * ease;
                    if (t >= 1.0) {
                        sp->trackWidth = sp->animTo;
                        sp->stopAnimation();
                    }
                    sp->InvalidateMeasure();
                    sp->InvalidateArrange();
                });
            InvalidateMeasure();
            InvalidateArrange();
        }

        void stopOverlayCompositorSlide() {
            try {
                if (paneSlot) paneSlot.Translation({0.0f, 0.0f, 0.0f});
                if (paneOverlaySurface) paneOverlaySurface.Translation({0.0f, 0.0f, 0.0f});
                if (dismissBackdrop) dismissBackdrop.Opacity(1.0);
            } catch (...) {}
        }

        void startOverlayCompositorSlide() {
            IInspectable selfInspectable = *this;
            auto self = selfInspectable.as<xaml::FrameworkElement>();
            if (!self.IsLoaded() || !paneOverlaySurface) return;
            try {
                using Preview = xaml::Hosting::ElementCompositionPreview;
                auto comp = Preview::GetElementVisual(paneOverlaySurface).Compositor();
                float startX = static_cast<float>(trailing ? openPaneLength : -openPaneLength);
                auto ease = comp.CreateCubicBezierEasingFunction({0.1f, 0.9f}, {0.2f, 1.0f});
                auto slide = comp.CreateVector3KeyFrameAnimation();
                slide.Target(L"Translation");
                slide.Duration(std::chrono::milliseconds(240));
                slide.InsertKeyFrame(0.0f, {startX, 0.0f, 0.0f});
                slide.InsertKeyFrame(1.0f, {0.0f, 0.0f, 0.0f}, ease);
                paneOverlaySurface.Translation({0.0f, 0.0f, 0.0f});
                paneOverlaySurface.StartAnimation(slide);
                if (paneSlot) {
                    paneSlot.Translation({0.0f, 0.0f, 0.0f});
                    paneSlot.StartAnimation(slide);
                }
                if (dismissBackdrop) {
                    auto fade = comp.CreateScalarKeyFrameAnimation();
                    fade.Target(L"Opacity");
                    fade.Duration(std::chrono::milliseconds(200));
                    fade.InsertKeyFrame(0.0f, 0.0f);
                    fade.InsertKeyFrame(1.0f, 1.0f, ease);
                    dismissBackdrop.Opacity(1.0);
                    dismissBackdrop.StartAnimation(fade);
                }
            } catch (...) {}
        }

        void applyRoom(double width, bool animate = false) {
            auto [nextBeside, length] = computeRoom(width);
            beside = nextBeside;
            updateOpenPaneLength(length);
            bool alone = !contentShown;
            bool resizable = minPane < maxPane;
            bool handleShown = (isPaneOpen || (gripImpl && gripImpl->dragging)) && beside && !alone && resizable;
            auto gripVis = handleShown ? xaml::Visibility::Visible : xaml::Visibility::Collapsed;
            if (gripOverlay && gripOverlay.Visibility() != gripVis) gripOverlay.Visibility(gripVis);

            double targetTrack = (beside && !alone) ? (isPaneOpen ? length : 0.0) : 0.0;
            if (animate && beside && !alone && !trailing) {
                stopOverlayCompositorSlide();
                startTrackAnimation(targetTrack);
            } else {
                stopAnimation();
                trackWidth = targetTrack;
                if (animate && !beside && !alone && isPaneOpen) {
                    startOverlayCompositorSlide();
                } else {
                    stopOverlayCompositorSlide();
                }
            }
            InvalidateMeasure();
            InvalidateArrange();
        }

        void applyOverlaySurfaceTheme() {
            if (!paneOverlaySurface) return;
            try {
                auto resources = xaml::Application::Current().Resources();
                if (auto brush = resources.TryLookup(winrt::box_value(L"SolidBackgroundFillColorBaseBrush")).try_as<media::Brush>()) {
                    paneOverlaySurface.Background(brush);
                    return;
                }
            } catch (...) {}
            bool dark = ActualTheme() == xaml::ElementTheme::Dark;
            paneOverlaySurface.Background(media::SolidColorBrush(
                dark ? winrt::Windows::UI::Color{255, 32, 32, 32} : winrt::Windows::UI::Color{255, 243, 243, 243}));
        }

        winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size available) {
            float availW = std::isfinite(available.Width) ? std::max(0.0f, available.Width) : 0.0f;
            float availH = std::isfinite(available.Height) ? std::max(0.0f, available.Height) : 0.0f;
            if (std::isfinite(available.Width) && available.Width > 0.0f) {
                auto [nextBeside, length] = computeRoom(available.Width);
                bool modeChanged = (nextBeside != beside);
                beside = nextBeside;
                updateOpenPaneLength(length);
                if (!animating) {
                    trackWidth = (beside && contentShown) ? (isPaneOpen ? length : 0.0) : 0.0;
                } else {
                    animTo = (beside && contentShown) ? (isPaneOpen ? length : 0.0) : 0.0;
                }
                bool alone = !contentShown;
                bool resizable = minPane < maxPane;
                bool handleShown = (isPaneOpen || (gripImpl && gripImpl->dragging)) && beside && !alone && resizable;
                auto gripVis = handleShown ? xaml::Visibility::Visible : xaml::Visibility::Collapsed;
                if (gripOverlay && gripOverlay.Visibility() != gripVis) gripOverlay.Visibility(gripVis);
                if (modeChanged && !beside) applyOverlaySurfaceTheme();
            }

            bool alone = !contentShown;
            float paneW = static_cast<float>(alone && availW > 0.0f ? static_cast<double>(availW) : openPaneLength);
            float visTrack = (beside && !alone) ? static_cast<float>(std::clamp(trackWidth, 0.0, openPaneLength)) : 0.0f;
            float detailW = contentShown
                ? (std::isfinite(available.Width) ? std::max(0.0f, availW - visTrack) : available.Width)
                : 0.0f;
            if (contentShown && std::isfinite(maxContent) && detailW > maxContent) {
                detailW = static_cast<float>(maxContent);
            }

            if (paneSlot) {
                paneSlot.Measure({paneW, available.Height});
            }
            if (detailSlot) {
                auto detailVis = contentShown ? xaml::Visibility::Visible : xaml::Visibility::Collapsed;
                if (detailSlot.Visibility() != detailVis) detailSlot.Visibility(detailVis);
                if (contentShown) {
                    detailSlot.Measure({detailW, available.Height});
                }
            }
            bool showOverlay = !beside && !alone && isPaneOpen;
            auto ovVis = showOverlay ? xaml::Visibility::Visible : xaml::Visibility::Collapsed;
            if (dismissBackdrop && dismissBackdrop.Visibility() != ovVis) dismissBackdrop.Visibility(ovVis);
            if (paneOverlaySurface && paneOverlaySurface.Visibility() != ovVis) {
                paneOverlaySurface.Visibility(ovVis);
                if (showOverlay) applyOverlaySurfaceTheme();
            }
            if (showOverlay) {
                if (dismissBackdrop) dismissBackdrop.Measure({availW, availH});
                if (paneOverlaySurface) paneOverlaySurface.Measure({paneW, availH});
            }
            if (gripOverlay && gripOverlay.Visibility() == xaml::Visibility::Visible) {
                gripOverlay.Measure({6.0f, available.Height});
            }

            float outW = std::isfinite(available.Width)
                ? availW
                : static_cast<float>((isPaneOpen ? openPaneLength : 0.0)
                    + (contentShown && detailSlot ? detailSlot.DesiredSize().Width : 0.0));
            float outH = std::isfinite(available.Height)
                ? availH
                : std::max(paneSlot ? paneSlot.DesiredSize().Height : 0.0f,
                           contentShown && detailSlot ? detailSlot.DesiredSize().Height : 0.0f);
            return {outW, outH};
        }

        winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size final) {
            bool alone = !contentShown;
            float w = std::max(0.0f, final.Width);
            float h = std::max(0.0f, final.Height);
            if (w > 0.0f) {
                auto [nextBeside, length] = computeRoom(w);
                beside = nextBeside;
                updateOpenPaneLength(length);
                if (!animating) {
                    trackWidth = (beside && !alone) ? (isPaneOpen ? length : 0.0) : 0.0;
                }
            }

            float paneLen = static_cast<float>(alone ? static_cast<double>(w) : openPaneLength);
            float visTrack = (beside && !alone) ? static_cast<float>(std::clamp(trackWidth, 0.0, static_cast<double>(paneLen))) : 0.0f;
            float detailW = contentShown ? std::max(0.0f, w - visTrack) : 0.0f;
            if (contentShown && std::isfinite(maxContent) && detailW > maxContent) {
                detailW = static_cast<float>(maxContent);
            }

            if (beside) {
                if (dismissBackdrop) dismissBackdrop.Visibility(xaml::Visibility::Collapsed);
                if (paneOverlaySurface) paneOverlaySurface.Visibility(xaml::Visibility::Collapsed);
                if (!trailing) {
                    float visPaneW = alone ? (isPaneOpen ? w : 0.0f) : visTrack;
                    float hidden = std::max(0.0f, paneLen - visPaneW);
                    if (paneSlot) {
                        paneSlot.Arrange({-hidden, 0.0f, paneLen, h});
                        applySlotHardClip(paneSlot, paneClipCache, hidden, visPaneW, paneLen, h);
                        paneSlot.IsHitTestVisible(visPaneW > 0.5f || (gripImpl && gripImpl->dragging));
                    }
                    if (detailSlot && contentShown) {
                        detailSlot.Arrange({visTrack, 0.0f, detailW, h});
                        applySlotHardClip(detailSlot, detailClipCache, 0.0f, detailW, detailW, h);
                    }
                    if (gripOverlay && gripOverlay.Visibility() == xaml::Visibility::Visible) {
                        gripOverlay.Arrange({std::max(0.0f, visTrack - 6.0f), 0.0f, 6.0f, h});
                    }
                } else {
                    float visPaneW = alone ? (isPaneOpen ? w : 0.0f) : visTrack;
                    if (detailSlot && contentShown) {
                        detailSlot.Arrange({0.0f, 0.0f, detailW, h});
                        applySlotHardClip(detailSlot, detailClipCache, 0.0f, detailW, detailW, h);
                    }
                    if (paneSlot) {
                        paneSlot.Arrange({detailW, 0.0f, paneLen, h});
                        applySlotHardClip(paneSlot, paneClipCache, 0.0f, visPaneW, paneLen, h);
                        paneSlot.IsHitTestVisible(visPaneW > 0.5f || (gripImpl && gripImpl->dragging));
                    }
                    if (gripOverlay && gripOverlay.Visibility() == xaml::Visibility::Visible) {
                        gripOverlay.Arrange({detailW, 0.0f, 6.0f, h});
                    }
                }
            } else {
                // Narrow overlay mode
                if (detailSlot && contentShown) {
                    detailSlot.Arrange({0.0f, 0.0f, w, h});
                    applySlotHardClip(detailSlot, detailClipCache, 0.0f, w, w, h);
                }
                float paneX = trailing ? std::max(0.0f, w - paneLen) : 0.0f;
                if (isPaneOpen) {
                    if (dismissBackdrop) {
                        dismissBackdrop.Visibility(xaml::Visibility::Visible);
                        dismissBackdrop.Arrange({0.0f, 0.0f, w, h});
                    }
                    if (paneOverlaySurface) {
                        paneOverlaySurface.Visibility(xaml::Visibility::Visible);
                        paneOverlaySurface.Arrange({paneX, 0.0f, paneLen, h});
                    }
                    if (paneSlot) {
                        paneSlot.Arrange({paneX, 0.0f, paneLen, h});
                        applySlotHardClip(paneSlot, paneClipCache, 0.0f, paneLen, paneLen, h);
                        paneSlot.IsHitTestVisible(true);
                    }
                } else {
                    if (dismissBackdrop) dismissBackdrop.Visibility(xaml::Visibility::Collapsed);
                    if (paneOverlaySurface) paneOverlaySurface.Visibility(xaml::Visibility::Collapsed);
                    if (paneSlot) {
                        paneSlot.Arrange({-paneLen, 0.0f, paneLen, h});
                        applySlotHardClip(paneSlot, paneClipCache, paneLen, 0.0f, paneLen, h);
                        paneSlot.IsHitTestVisible(false);
                    }
                }
            }
            if (std::abs(visTrack - lastArrangedVisTrack) > 0.01f
                || std::abs(detailW - lastArrangedDetailW) > 0.01f) {
                lastArrangedVisTrack = visTrack;
                lastArrangedDetailW = detailW;
                if (hasAcrylicScrollerInsets()) {
                    markAcrylicMaterialDirty();
                }
            }
            return final;
        }
    };

    SwiftOmniUISplitPanel *trySplitPanel(xaml::DependencyObject const &obj) {
        if (!obj) return nullptr;
        auto overrides = obj.try_as<xaml::IFrameworkElementOverrides>();
        if (!overrides) return nullptr;
        auto &map = liveSplitPanels();
        auto it = map.find(winrt::get_abi(overrides));
        return it == map.end() ? nullptr : it->second;
    }

    SwiftOmniUISplitPanel *requireSplitPanel(SwiftOmniUIObjectRef handle) {
        auto *sp = trySplitPanel(borrow<controls::Panel>(handle));
        if (!sp) throw winrt::hresult_invalid_argument();
        return sp;
    }

    bool isDescendantOfNode(xaml::DependencyObject element, xaml::DependencyObject const &root) {
        for (; element; element = media::VisualTreeHelper::GetParent(element)) {
            if (element == root) return true;
        }
        return false;
    }

}

std::optional<std::string> swiftomniui::readSplitPanel(xaml::DependencyObject const &object, std::string_view what) {
    auto *sp = trySplitPanel(object);
    if (!sp) return std::nullopt;
    if (what == "paneOpen") return sp->isPaneOpen ? "1" : "0";
    if (what == "paneDisplayMode") return sp->beside ? "inline" : "overlay";
    return std::nullopt;
}

std::optional<winrt::Windows::Foundation::Rect> swiftomniui::splitPanelSlotVisibleBounds(
    xaml::FrameworkElement const &parent, xaml::FrameworkElement const &element, xaml::FrameworkElement const &root
) {
    auto *sp = trySplitPanel(parent);
    if (!sp) return std::nullopt;
    bool inPane = sp->paneSlot && isDescendantOfNode(element, sp->paneSlot);
    auto slot = (inPane ? sp->paneSlot : sp->detailSlot).try_as<xaml::FrameworkElement>();
    if (!slot) return std::nullopt;
    auto room = slot.ActualSize();
    return slot.TransformToVisual(root).TransformBounds({0, 0, room.x, room.y});
}

controls::Panel swiftomniui::splitPanelColumnOwner(
    xaml::DependencyObject const &at, xaml::FrameworkElement const &column
) {
    auto *sp = trySplitPanel(at);
    if (!sp) return nullptr;
    if (sp->paneSlot && isDescendantOfNode(column, sp->paneSlot)) return sp->paneSlot;
    return sp->detailSlot;
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_title_bar_make(int64_t view) {
    try {
        controls::TitleBar bar;
        bar.Background(xaml::Media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        // Keep an 8-DIP gap between the trailing toolbar and native caption
        // buttons instead of TitleBar's default 48-DIP drag strip.
        bar.Resources().Insert(winrt::box_value(L"TitleBarMinDragRegionWidth"), winrt::box_value(8.0));
        bar.Tag(winrt::box_value(view));
        bar.BackRequested(guarded("handling BackRequested",
            [view](controls::TitleBar const &, IInspectable const &) { callbacks.chosen(view, -1); }));
        bar.PaneToggleRequested(guarded("handling PaneToggleRequested",
            [view](controls::TitleBar const &, IInspectable const &) { callbacks.chosen(view, -2); }));
        controls::StackPanel left;
        left.Orientation(controls::Orientation::Horizontal);
        left.Spacing(4);
        left.Children().Append(controls::ContentControl());
        left.Children().Append(controls::ContentControl());
        controls::CommandBar leadingActions;
        leadingActions.Background(media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        leadingActions.VerticalAlignment(xaml::VerticalAlignment::Center);
        left.Children().Append(leadingActions);
        bar.LeftHeader(left);
        controls::ContentControl center;
        center.HorizontalAlignment(xaml::HorizontalAlignment::Center);
        center.VerticalAlignment(xaml::VerticalAlignment::Center);
        center.HorizontalContentAlignment(xaml::HorizontalAlignment::Center);
        center.VerticalContentAlignment(xaml::VerticalAlignment::Center);
        bar.Content(center);
        bar.Loaded(guarded("handling Loaded", [](IInspectable const &sender, xaml::RoutedEventArgs const &) {
            auto titleBar = sender.as<controls::TitleBar>();
            unaccelerate(titleBar, VirtualKey::Left, VirtualKeyModifiers::Menu);
            unaccelerate(titleBar, VirtualKey::GoBack, VirtualKeyModifiers::None);
            capCaptionRoom(titleBar);
        }));
        bar.SizeChanged(guarded("handling SizeChanged",
            [](IInspectable const &sender, xaml::SizeChangedEventArgs const &) {
            capCaptionRoom(sender.as<controls::TitleBar>());
        }));

        controls::CommandBar actions;
        actions.DefaultLabelPosition(controls::CommandBarDefaultLabelPosition::Right);
        actions.Background(media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        actions.VerticalAlignment(xaml::VerticalAlignment::Center);
        controls::StackPanel right;
        right.Orientation(controls::Orientation::Horizontal);
        right.Children().Append(actions);
        right.Children().Append(controls::ContentControl());
        bar.RightHeader(right);
        return detach(bar);
    } catch (...) {
        report("making a title bar");
        return nullptr;
    }
}

extern "C" double swiftomniui_winui_title_bar_layout_height(SwiftOmniUIObjectRef handle) {
    try {
        auto bar = borrow<controls::TitleBar>(handle);
        // This is TitleBar::UpdateHeight's state selection. Its template has
        // a declared row height, independent of the commands it contains.
        // Before activation, native Measure can still answer DesiredSize=0;
        // that provisional answer must not determine the window's first size.
        bool expanded = bar.Content() || bar.LeftHeader() || bar.RightHeader();
        auto key = winrt::box_value(expanded ? L"TitleBarExpandedHeight" : L"TitleBarCompactHeight");
        auto local = bar.Resources();
        if (local.HasKey(key)) return winrt::unbox_value<double>(local.Lookup(key));
        auto resources = xaml::Application::Current().Resources();
        if (resources.HasKey(key)) return winrt::unbox_value<double>(resources.Lookup(key));
        // The framework's theme dictionary supplies the default rows even
        // when it does not expose them in the application dictionary.
        return expanded ? 48.0 : 32.0;
    } catch (...) {
        report("reading a title bar's declared row height");
        return 0;
    }
}

extern "C" void swiftomniui_winui_title_bar_set(
    SwiftOmniUIObjectRef handle, bool back, bool paneToggle, bool hasBackground, uint32_t background,
    int32_t backgroundVisibility,
    bool hasForeground, uint32_t foreground, int32_t words
) {
    try {
        auto bar = borrow<controls::TitleBar>(handle);
        bar.IsBackButtonVisible(back);
        bar.IsPaneToggleButtonVisible(paneToggle);
        if (hasBackground) bar.Background(media::SolidColorBrush(color(background)));
        else bar.Background(xaml::Media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        const auto mode = hasBackground || backgroundVisibility == 2 ? AcrylicChromeMode::hidden
            : backgroundVisibility == 1 ? AcrylicChromeMode::visible : AcrylicChromeMode::automatic;
        setAcrylicTitleBarMode(bar, mode);
        if (hasForeground) bar.Foreground(media::SolidColorBrush(color(foreground)));
        else bar.ClearValue(controls::Control::ForegroundProperty());
        auto theme = words == 1 ? xaml::ElementTheme::Dark
            : words == 2 ? xaml::ElementTheme::Light : xaml::ElementTheme::Default;
        if (bar.RequestedTheme() != theme) bar.RequestedTheme(theme);
        // Navigation can replace the title-bar background in the same display
        // frame as its page transition. Make the acrylic scene sample that
        // frame again instead of retaining the previous toolbar surface.
        markAcrylicMaterialDirty();
    } catch (...) {
        report("setting a title bar");
    }
}

extern "C" void swiftomniui_winui_title_bar_set_words(
    SwiftOmniUIObjectRef handle, char const *title, char const *subtitle, int32_t
) {
    try {
        auto bar = borrow<controls::TitleBar>(handle);
        // The native title columns stay draggable; LeftHeader is a passthrough region.
        auto titleText = text(title);
        auto subtitleText = text(subtitle);
        if (bar.Title() != titleText) bar.Title(titleText);
        if (bar.Subtitle() != subtitleText) bar.Subtitle(subtitleText);
    } catch (...) {
        report("presenting the title bar's words");
    }
}

winrt::hstring swiftomniui::navigationTitleWord(controls::TitleBar const &bar, bool subtitle) {
    return subtitle ? bar.Subtitle() : bar.Title();
}

extern "C" void swiftomniui_winui_title_bar_caption_room(SwiftOmniUIObjectRef handle, double *kept, double *room) {
    try {
        auto found = captionRoom(borrow<controls::TitleBar>(handle));
        *kept = found.trailing ? found.trailing.ActualWidth() : -1;
        *room = found.trailingRoom;
    } catch (...) {
        report("reading the room a title bar keeps");
    }
}

extern "C" int32_t swiftomniui_winui_title_bar_words(SwiftOmniUIObjectRef handle) {
    try {
        switch (borrow<controls::TitleBar>(handle).RequestedTheme()) {
        case xaml::ElementTheme::Dark: return 1;
        case xaml::ElementTheme::Light: return 2;
        default: return 0;
        }
    } catch (...) {
        report("reading a title bar's words");
        return 0;
    }
}

namespace {
    /// The picture a bar's button shows: the first of its files the application's pictures hold, else the Fluent
    /// glyph its symbol is; none for words alone.
    controls::IconElement barIcon(char const *symbol, char const *icons) {
        if (auto file = pictureFile(icons); !file.empty()) {
            controls::ImageIcon image;
            image.Source(pictureSource(file));
            image.Tag(winrt::box_value(winrt::hstring(file)));
            return image;
        }
        if (symbol && *symbol) {
            controls::FontIcon glyph;
            glyph.FontFamily(media::FontFamily(L"Segoe Fluent Icons"));
            glyph.Glyph(text(symbol));
            return glyph;
        }
        return nullptr;
    }

    template <class Command>
    void captionBarButton(Command const &button, winrt::hstring const &words) {
        auto icon = button.Icon();
        bool collapsed = icon || words.empty();
        if (button.Label() != words) button.Label(words);
        button.LabelPosition(collapsed ? controls::CommandBarLabelPosition::Collapsed
                                       : controls::CommandBarLabelPosition::Default);
        if (collapsed) {
            auto width = icon ? icon.Width() : 0;
            button.Width(std::isfinite(width) ? std::max(40.0, width + 8.0) : 40.0);
        } else {
            button.ClearValue(xaml::FrameworkElement::WidthProperty());
        }
        if (icon && !words.empty()) controls::ToolTipService::SetToolTip(button, winrt::box_value(words));
    }

    void sizeBarPicture(controls::Control const &button, controls::IconElement const &icon,
                        double width, double height) {
        auto picture = icon ? icon.try_as<controls::ImageIcon>() : nullptr;
        auto source = picture ? picture.Source().try_as<xaml::Media::Imaging::BitmapSource>() : nullptr;
        bool hasWidth = std::isfinite(width) && width >= 0;
        bool hasHeight = std::isfinite(height) && height >= 0;
        bool sized = source && source.PixelWidth() > 0 && source.PixelHeight() > 0 && (hasWidth || hasHeight);
        auto resources = button.Resources();
        auto heightKey = winrt::box_value(L"AppBarButtonContentHeight");
        auto marginKey = winrt::box_value(L"AppBarButtonContentViewboxCollapsedMargin");
        auto oldHeight = resources.TryLookup(heightKey);
        if (sized) {
            // The native icon Viewbox normally scales everything to the system
            // glyph height. Use a per-button resource for a framed picture.
            auto titleBarHeight = winrt::unbox_value_or<double>(xaml::Application::Current().Resources().TryLookup(
                winrt::box_value(L"TitleBarExpandedHeight")), 48.0);
            constexpr double verticalInset = 4.0;
            auto scale = std::max(0.0, titleBarHeight - 2 * verticalInset) / source.PixelHeight();
            if (hasWidth) scale = std::min(scale, width / source.PixelWidth());
            if (hasHeight) scale = std::min(scale, height / source.PixelHeight());
            auto fittedHeight = source.PixelHeight() * scale;
            picture.Width(source.PixelWidth() * scale);
            picture.Height(fittedHeight);
            if (oldHeight && winrt::unbox_value<double>(oldHeight) == fittedHeight) return;
            auto inset = (titleBarHeight - fittedHeight) / 2;
            resources.Insert(heightKey, winrt::box_value(fittedHeight));
            resources.Insert(marginKey, winrt::box_value(xaml::Thickness{0, inset, 0, inset}));
        } else {
            if (!oldHeight) return;
            resources.Remove(heightKey);
            resources.Remove(marginKey);
        }
        if (button.IsLoaded()) readThemeAgain(button);
    }
}

bool swiftomniui::setBarButtonCaption(controls::Control const &control, winrt::hstring const &words) {
    if (auto toggle = control.try_as<controls::AppBarToggleButton>()) captionBarButton(toggle, words);
    else if (auto button = control.try_as<controls::AppBarButton>()) captionBarButton(button, words);
    else return false;
    return true;
}

extern "C" void swiftomniui_winui_toolbar_button_set_icon(
    SwiftOmniUIObjectRef handle, char const *symbol, char const *icons, double width, double height
) {
    try {
        // A picture stands in the icon slot and the words move to the tip; words alone are the label.
        auto icon = barIcon(symbol, icons);
        auto control = borrow<controls::Control>(handle);
        sizeBarPicture(control, icon, width, height);
        auto place = [&](auto const &command) {
            command.Icon(icon);
            captionBarButton(command, command.Label());
        };
        if (auto toggle = control.try_as<controls::AppBarToggleButton>()) return place(toggle);
        if (auto command = control.try_as<controls::AppBarButton>()) return place(command);
    } catch (...) {
        report("giving a toolbar button its icon");
    }
}

extern "C" void swiftomniui_winui_title_bar_set_actions(
    SwiftOmniUIObjectRef handle, char const *const *texts, char const *const *identifiers, char const *const *icons,
    char const *const *symbols, bool const *overflows, bool const *enabled, SwiftOmniUIObjectRef const *contents,
    int32_t const *kinds,
    int32_t count, int32_t leadingCount, bool animate
) {
    try {
        auto bar = borrow<controls::TitleBar>(handle);
        auto view = winrt::unbox_value<int64_t>(bar.Tag());
        auto actions = rightHeader(bar).Children().GetAt(0).as<controls::CommandBar>();
        auto leading = leftHeader(bar).Children().GetAt(2).as<controls::CommandBar>();
        using Command = controls::ICommandBarElement;
        using Commands = winrt::Windows::Foundation::Collections::IObservableVector<Command>;
        std::array<Commands, 4> lists{leading.PrimaryCommands(), leading.SecondaryCommands(),
                                     actions.PrimaryCommands(), actions.SecondaryCommands()};
        std::array<std::vector<Command>, 4> desired;
        std::vector<Command> previous;
        for (auto const &list : lists)
            for (auto const &command : list) previous.push_back(command);
        for (int32_t index = 0; index < count; ++index) {
            auto &commands = desired[index < leadingCount ? 0 : overflows[index] ? 3 : 2];
            // A spacer: the platform's gap between entries, or all the room a flexible one takes - both a
            // separator here, a CommandBar having no stretchable room of its own.
            if (kinds[index] != 0) {
                commands.push_back(controls::AppBarSeparator());
                continue;
            }
            // A view the item carries stands in the button's place: the bar's own button as a command, any other in
            // a container the bar knows.
            if (contents[index]) {
                auto content = borrow<xaml::UIElement>(contents[index]);
                if (auto command = content.try_as<controls::ICommandBarElement>()) {
                    commands.push_back(command);
                    continue;
                }
                // Reuse the container too: an element can have only one
                // parent. Replacing it unloads focused inputs and may leave
                // their content attached to a discarded container.
                controls::AppBarElementContainer container{nullptr};
                for (auto const &old : previous) {
                    auto candidate = old.try_as<controls::AppBarElementContainer>();
                    if (candidate && candidate.Content() == content) { container = candidate; break; }
                }
                if (!container) {
                    container = controls::AppBarElementContainer();
                    container.VerticalContentAlignment(xaml::VerticalAlignment::Center);
                    container.Content(content);
                }
                commands.push_back(container);
                continue;
            }
            controls::AppBarButton button;
            button.Label(text(texts[index]));
            button.IsEnabled(enabled[index]);
            if (identifiers[index] && *identifiers[index]) {
                xaml::Automation::AutomationProperties::SetAutomationId(button, text(identifiers[index]));
            }
            // An action with a picture shows the picture alone; its words name it to Narrator and in its tip. A
            // symbol is a Segoe Fluent glyph, as an Image draws one.
            auto icon = barIcon(symbols[index], icons[index]);
            if (icon) {
                button.Icon(icon);
                button.LabelPosition(controls::CommandBarLabelPosition::Collapsed);
                // As wide as the bar's own back and pane buttons - the system gives those 40. The AppBarButton
                // default is a labelled command bar's width, which an icon alone does not need.
                button.Width(40);
                controls::ToolTipService::SetToolTip(button, winrt::box_value(text(texts[index])));
            }
            button.Click(guarded("handling Click", [view, index](IInspectable const &, xaml::RoutedEventArgs const &) {
                callbacks.chosen(view, index);
            }));
            commands.push_back(button);
        }
        // Remove only departing commands before inserting their replacements.
        // Inserting a new neighbor shifts retained inputs without unloading
        // them, preserving keyboard focus, selection and composition.
        for (size_t group = 0; group < lists.size(); ++group) {
            auto const &commands = lists[group];
            auto const &next = desired[group];
            for (uint32_t at = 0; at < commands.Size();) {
                auto current = commands.GetAt(at);
                if (std::find(next.begin(), next.end(), current) == next.end()) {
                    if (animate) fadeCommand(bar, current.as<xaml::UIElement>(), false);
                    commands.RemoveAt(at);
                } else ++at;
            }
        }
        for (size_t group = 0; group < lists.size(); ++group) {
            auto const &commands = lists[group];
            auto const &next = desired[group];
            for (uint32_t at = 0; at < next.size(); ++at) {
                if (at < commands.Size() && commands.GetAt(at) == next[at]) continue;
                uint32_t old;
                if (commands.IndexOf(next[at], old)) commands.RemoveAt(old);
                if (animate && std::find(previous.begin(), previous.end(), next[at]) == previous.end()) {
                    fadeCommand(bar, next[at].as<xaml::UIElement>(), true);
                }
                commands.InsertAt(at, next[at]);
            }
        }
    } catch (...) {
        report("setting a title bar's actions");
    }
}

extern "C" void swiftomniui_winui_title_bar_set_slots(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef leading, SwiftOmniUIObjectRef center, SwiftOmniUIObjectRef trailing
) {
    try {
        auto bar = borrow<controls::TitleBar>(handle);
        fill(leftHeader(bar).Children().GetAt(1).as<controls::ContentControl>(), leading);
        fill(bar.Content().as<controls::ContentControl>(), center);
        fill(rightHeader(bar).Children().GetAt(1).as<controls::ContentControl>(), trailing);
    } catch (...) {
        report("filling a title bar");
    }
}

extern "C" void swiftomniui_winui_title_bar_set_app_menu(SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef button) {
    try {
        fill(leftHeader(borrow<controls::TitleBar>(handle)).Children().GetAt(0).as<controls::ContentControl>(),
            button);
    } catch (...) {
        report("filling a title bar's app menu");
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_split_make(int64_t view, double expandsAt, bool trailing) {
    try {
        auto impl = winrt::make_self<SwiftOmniUISplitPanel>(view, expandsAt, trailing);
        auto held = impl.as<controls::Panel>();
        held.UseLayoutRounding(false);
        auto overrides = held.as<xaml::IFrameworkElementOverrides>();
        impl->registeredKey = winrt::get_abi(overrides);
        liveSplitPanels()[impl->registeredKey] = impl.get();

        impl->detailSlotImpl = winrt::make_self<SplitSlotPanel>();
        impl->detailSlot = impl->detailSlotImpl.as<controls::Panel>();
        impl->detailSlot.UseLayoutRounding(false);

        impl->dismissBackdrop = controls::Border();
        impl->dismissBackdrop.Background(media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        impl->dismissBackdrop.Visibility(xaml::Visibility::Collapsed);

        impl->paneOverlaySurface = controls::Border();
        impl->paneOverlaySurface.IsHitTestVisible(false);
        impl->paneOverlaySurface.Visibility(xaml::Visibility::Collapsed);

        impl->paneSlotImpl = winrt::make_self<SplitSlotPanel>();
        impl->paneSlot = impl->paneSlotImpl.as<controls::Panel>();
        impl->paneSlot.UseLayoutRounding(false);

        controls::Grid grip;
        grip.Background(media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        xaml::Automation::AutomationProperties::SetName(grip, trailing ? L"Resize detail column" : L"Resize sidebar column");
        grip.VerticalAlignment(xaml::VerticalAlignment::Stretch);
        impl->gripImpl = winrt::make_self<SplitGrip>(trailing);
        impl->gripOverlay = impl->gripImpl.as<controls::Panel>();
        impl->gripOverlay.Visibility(xaml::Visibility::Collapsed);
        impl->gripOverlay.Children().Append(grip);
        impl->gripOverlay.Loaded(guarded("setting a split resize cursor",
            [](IInspectable const &sender, xaml::RoutedEventArgs const &) {
                winrt::get_self<SplitGrip>(sender.as<xaml::IFrameworkElementOverrides>())->resizeCursor();
            }));

        held.Children().Append(impl->detailSlot);
        held.Children().Append(impl->dismissBackdrop);
        held.Children().Append(impl->paneOverlaySurface);
        held.Children().Append(impl->paneSlot);
        held.Children().Append(impl->gripOverlay);

        auto weak = winrt::make_weak(held);
        auto weakOverlay = winrt::make_weak(impl->gripOverlay);

        impl->dismissBackdrop.PointerPressed(guarded("dismissing overlay split pane",
            [weak, view](IInspectable const &, xaml::Input::PointerRoutedEventArgs const &args) {
                if (auto panel = weak.get()) {
                    if (auto *sp = trySplitPanel(panel); sp && sp->isPaneOpen && !sp->beside) {
                        sp->isPaneOpen = false;
                        sp->applyRoom(panel.ActualWidth(), false);
                        callbacks.presented(view, false);
                        args.Handled(true);
                    }
                }
            }));

        auto endDrag = [weak, weakOverlay](xaml::UIElement const &target, xaml::Input::Pointer const &pointer) {
            auto overlay = weakOverlay.get();
            if (!overlay) return;
            auto *state = winrt::get_self<SplitGrip>(overlay.as<xaml::IFrameworkElementOverrides>());
            if (!state->dragging) return;
            if (pointer && pointer.PointerId() != state->dragPointerId) return;
            state->dragging = false;
            state->collapsedByDrag = false;
            if (pointer) target.ReleasePointerCapture(pointer);
            if (auto panel = weak.get()) {
                if (auto *sp = trySplitPanel(panel)) {
                    sp->applyRoom(panel.ActualWidth(), false);
                }
            }
        };
        grip.PointerPressed(guarded("starting a split column resize",
            [weak, weakOverlay](IInspectable const &sender, xaml::Input::PointerRoutedEventArgs const &args) {
                auto panel = weak.get();
                auto overlay = weakOverlay.get();
                if (!panel || !overlay) return;
                auto *sp = trySplitPanel(panel);
                if (!sp) return;
                auto point = args.GetCurrentPoint(panel);
                if (args.Pointer().PointerDeviceType() == winrt::Microsoft::UI::Input::PointerDeviceType::Mouse
                    && !point.Properties().IsLeftButtonPressed()) {
                    return;
                }
                auto target = sender.as<xaml::UIElement>();
                if (!target.CapturePointer(args.Pointer())) return;
                auto *state = winrt::get_self<SplitGrip>(overlay.as<xaml::IFrameworkElementOverrides>());
                state->dragging = true;
                state->collapsedByDrag = false;
                state->dragPointerId = args.Pointer().PointerId();
                state->startPointerX = point.Position().X;
                state->startLength = sp->openPaneLength;
                state->savedWidth = state->startLength;
                args.Handled(true);
            }));
        grip.PointerMoved(guarded("resizing a split column",
            [weak, weakOverlay, trailing, view](IInspectable const &, xaml::Input::PointerRoutedEventArgs const &args) {
                auto panel = weak.get();
                auto overlay = weakOverlay.get();
                if (!panel || !overlay) return;
                auto *sp = trySplitPanel(panel);
                auto *state = winrt::get_self<SplitGrip>(overlay.as<xaml::IFrameworkElementOverrides>());
                if (!sp || !state->dragging || args.Pointer().PointerId() != state->dragPointerId) return;
                double currentX = args.GetCurrentPoint(panel).Position().X;
                double totalDelta = currentX - state->startPointerX;
                double rawLength = state->startLength + (trailing ? -totalDelta : totalDelta);
                double available = std::max(0.0, panel.ActualWidth());
                double least = std::max(sp->minPane, available - sp->maxContent);
                double most = std::max(least, std::min(sp->maxPane, available - sp->minContent));
                bool canCollapse = !trailing && sp->beside;
                if (canCollapse) {
                    double collapseThreshold = std::max(least * 0.5, least - 60.0);
                    if (!state->collapsedByDrag && rawLength <= collapseThreshold) {
                        state->collapsedByDrag = true;
                        sp->userWidth = std::clamp(state->savedWidth, least, most);
                        sp->isPaneOpen = false;
                        sp->applyRoom(available, swiftomniui_winui_animations_enabled());
                        callbacks.presented(view, false);
                        args.Handled(true);
                        return;
                    }
                    if (state->collapsedByDrag) {
                        if (rawLength >= collapseThreshold + 8.0) {
                            state->collapsedByDrag = false;
                            double clamped = std::clamp(rawLength, least, most);
                            sp->userWidth = clamped;
                            sp->isPaneOpen = true;
                            sp->applyRoom(available, swiftomniui_winui_animations_enabled());
                            callbacks.presented(view, true);
                        }
                        args.Handled(true);
                        return;
                    }
                }
                double clamped = std::clamp(rawLength, least, most);
                if (sp->userWidth != clamped || sp->openPaneLength != clamped) {
                    sp->userWidth = clamped;
                    sp->applyRoom(available, false);
                }
                args.Handled(true);
            }));
        grip.PointerReleased(guarded("finishing a split column resize",
            [endDrag](IInspectable const &sender, xaml::Input::PointerRoutedEventArgs const &args) {
                endDrag(sender.as<xaml::UIElement>(), args.Pointer());
                args.Handled(true);
            }));
        grip.PointerCaptureLost(guarded("losing split column resize capture",
            [endDrag](IInspectable const &sender, xaml::Input::PointerRoutedEventArgs const &args) {
                endDrag(sender.as<xaml::UIElement>(), args.Pointer());
            }));
        grip.PointerCanceled(guarded("canceling split column resize",
            [endDrag](IInspectable const &sender, xaml::Input::PointerRoutedEventArgs const &args) {
                endDrag(sender.as<xaml::UIElement>(), args.Pointer());
            }));
        return detach(held);
    } catch (...) {
        report("making a split view");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_split_prepare_room(SwiftOmniUIObjectRef handle, double width) {
    try {
        if (std::isfinite(width) && width > 0) {
            auto *sp = requireSplitPanel(handle);
            sp->hasPreparedWidth = true;
            sp->applyRoom(width, false);
        }
    } catch (...) { report("preparing a split view's initial room"); }
}

extern "C" void swiftomniui_winui_split_resize(SwiftOmniUIObjectRef handle, double change) {
    try {
        if (!std::isfinite(change)) return;
        auto panel = borrow<controls::Panel>(handle);
        auto *sp = requireSplitPanel(handle);
        double available = std::max(0.0, panel.ActualWidth());
        double least = std::max(sp->minPane, available - sp->maxContent);
        double most = std::max(least, std::min(sp->maxPane, available - sp->minContent));
        double length = sp->openPaneLength + (sp->trailing ? -change : change);
        sp->userWidth = std::clamp(length, least, most);
        sp->applyRoom(available, false);
    } catch (...) { report("resizing a split column"); }
}

extern "C" void swiftomniui_winui_split_clear(SwiftOmniUIObjectRef handle) {
    try {
        auto panel = borrow<controls::Panel>(handle);
        auto *sp = requireSplitPanel(handle);
        bool changed = sp->paneSlotImpl->setSlot(nullptr, nullptr);
        changed = sp->detailSlotImpl->setSlot(nullptr, nullptr) || changed;
        if (changed) acrylicStructureChanged(panel);
    } catch (...) { report("releasing split columns"); }
}

extern "C" bool swiftomniui_winui_split_column_rects(
    SwiftOmniUIObjectRef handle, double width, double height, double *outRects
) {
    try {
        if (!outRects || width <= 0.0 || height <= 0.0) return false;
        auto *sp = trySplitPanel(as<xaml::DependencyObject>(handle));
        if (!sp) return false;
        auto [nextBeside, length] = sp->computeRoom(width);
        bool alone = !sp->contentShown;
        double paneLen = alone ? width : length;
        double visTrack = (nextBeside && !alone)
            ? std::clamp(sp->animating ? sp->trackWidth : (sp->isPaneOpen ? length : 0.0), 0.0, paneLen)
            : 0.0;
        double detailW = sp->contentShown ? std::max(0.0, width - visTrack) : 0.0;
        if (sp->contentShown && std::isfinite(sp->maxContent) && detailW > sp->maxContent) {
            detailW = sp->maxContent;
        }
        double paneX = 0.0;
        double detailX = 0.0;
        if (nextBeside) {
            if (!sp->trailing) {
                double visPaneW = alone ? (sp->isPaneOpen ? width : 0.0) : visTrack;
                paneX = -std::max(0.0, paneLen - visPaneW);
                detailX = visTrack;
            } else {
                detailX = 0.0;
                paneX = detailW;
            }
        } else {
            detailX = 0.0;
            detailW = sp->contentShown ? width : 0.0;
            paneX = sp->isPaneOpen ? (sp->trailing ? std::max(0.0, width - paneLen) : 0.0) : -paneLen;
        }
        outRects[0] = paneX;
        outRects[1] = paneLen;
        outRects[2] = detailX;
        outRects[3] = detailW;
        outRects[4] = nextBeside ? 1.0 : 0.0;
        outRects[5] = visTrack;
        return true;
    } catch (...) {
        report("reading split panel column rects");
        return false;
    }
}

extern "C" double swiftomniui_winui_split_minimum_width(SwiftOmniUIObjectRef handle) {
    try {
        auto *sp = requireSplitPanel(handle);
        double minimum = sp->contentShown ? sp->minContent : 0.0;
        if (sp->isPaneOpen) minimum += sp->minPane;
        return minimum;
    } catch (...) { report("reading split column bounds"); return 0; }
}

extern "C" void swiftomniui_winui_split_remove(SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef child) {
    try {
        auto panel = borrow<controls::Panel>(handle);
        auto *sp = requireSplitPanel(handle);
        auto element = as<xaml::UIElement>(child);
        bool changed = sp->paneSlotImpl->removeChild(element);
        changed = sp->detailSlotImpl->removeChild(element) || changed;
        if (changed) acrylicStructureChanged(panel);
    } catch (...) { report("releasing a split slot"); }
}

extern "C" void swiftomniui_winui_split_set(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef pane, SwiftOmniUIObjectRef content, SwiftOmniUIObjectRef row, bool open,
    double minimum, double ideal, double maximum, bool contentShown, double contentMinimum, double contentMaximum, bool animated
) {
    try {
        auto panel = borrow<controls::Panel>(handle);
        auto *sp = requireSplitPanel(handle);
        if (sp->minPane != minimum || sp->idealPane != ideal || sp->maxPane != maximum) {
            sp->minPane = minimum;
            sp->idealPane = ideal;
            sp->maxPane = maximum;
            sp->userWidth = std::clamp(ideal, minimum, maximum);
        }
        sp->minContent = contentMinimum;
        sp->maxContent = contentMaximum;
        auto paneEl = pane ? as<xaml::UIElement>(pane) : xaml::UIElement{nullptr};
        auto rowEl = row ? as<xaml::UIElement>(row) : xaml::UIElement{nullptr};
        auto contentEl = content ? as<xaml::UIElement>(content) : xaml::UIElement{nullptr};
        bool paneChanged = sp->paneSlotImpl->setSlot(nullptr, paneEl);
        bool detailChanged = sp->detailSlotImpl->setSlot(rowEl, contentEl);
        bool visChanged = sp->contentShown != contentShown;
        sp->contentShown = contentShown;
        if (visChanged) {
            sp->detailSlot.Visibility(contentShown ? xaml::Visibility::Visible : xaml::Visibility::Collapsed);
        }
        if (paneChanged || detailChanged || visChanged) acrylicStructureChanged(panel);
        bool toggled = sp->isPaneOpen != open;
        sp->isPaneOpen = open;
        sp->applyRoom(panel.ActualWidth(), toggled && animated && swiftomniui_winui_animations_enabled());
    } catch (...) {
        report("setting a split view");
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_tabs_make(int64_t view) {
    try {
        controls::SelectorBar tabs;
        tabs.Background(media::SolidColorBrush(winrt::Windows::UI::Colors::Transparent()));
        tabs.SelectionChanged(guarded("handling SelectionChanged",
            [view](controls::SelectorBar const &sender, controls::SelectorBarSelectionChangedEventArgs const &) {
            if (settingTabs) return;
            uint32_t index = 0;
            if (sender.SelectedItem() && sender.Items().IndexOf(sender.SelectedItem(), index)) {
                callbacks.chosen(view, static_cast<int32_t>(index));
            }
        }));
        return detach(tabs);
    } catch (...) {
        report("making a row of tabs");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_tabs_choose_as_user(SwiftOmniUIObjectRef handle, int32_t index) {
    try {
        // The row's own selection, which the user's click makes and SelectionChanged tells.
        auto tabs = borrow<controls::SelectorBar>(handle);
        if (index >= 0 && index < static_cast<int32_t>(tabs.Items().Size())) tabs.SelectedItem(tabs.Items().GetAt(index));
    } catch (...) {
        report("choosing a tab as the user");
    }
}

extern "C" void swiftomniui_winui_tabs_set(SwiftOmniUIObjectRef handle, char const *const *titles, int32_t count, int32_t selected) {
    struct Setting {
        Setting() { settingTabs = true; }
        ~Setting() { settingTabs = false; }
    } setting;
    try {
        auto tabs = borrow<controls::SelectorBar>(handle);
        auto items = tabs.Items();
        while (static_cast<int32_t>(items.Size()) > count) items.RemoveAtEnd();
        for (int32_t index = 0; index < count; ++index) {
            if (index >= static_cast<int32_t>(items.Size())) items.Append(controls::SelectorBarItem());
            auto item = items.GetAt(index);
            if (item.Text() != text(titles[index])) item.Text(text(titles[index]));
        }
        if (selected >= 0 && selected < count && tabs.SelectedItem() != items.GetAt(selected)) {
            tabs.SelectedItem(items.GetAt(selected));
        }
    } catch (...) {
        report("setting a row of tabs");
    }
}
