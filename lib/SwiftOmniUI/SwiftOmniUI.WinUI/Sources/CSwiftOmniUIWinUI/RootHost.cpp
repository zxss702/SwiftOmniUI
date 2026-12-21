// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// Single-canvas RootHost + Platform View batch overlay layer + DirectComposition
// native visual animation engine (KeyFrame / Spring / Expression).

#include "RootHost.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <unordered_map>

#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Numerics.h>

using namespace swiftomniui;
namespace composition = winrt::Microsoft::UI::Composition;
namespace hosting = winrt::Microsoft::UI::Xaml::Hosting;
namespace media = winrt::Microsoft::UI::Xaml::Media;

namespace {

struct PlatformOverlayEntry {
    xaml::FrameworkElement element{nullptr};
    float x = -1e9f, y = -1e9f, w = -1.0f, h = -1.0f;
    float clipL = 0, clipT = 0, clipR = 0, clipB = 0;
    float opacity = -1.0f;
    int32_t zIndex = 0;
    bool visible = true;
    bool hasClip = false;
    bool translationEnabled = false;
    uint64_t lastBatchGen = 0;
    composition::InsetClip clip{nullptr};
};

struct SwiftOmniUIRootHost;

std::unordered_map<void *, SwiftOmniUIRootHost *> &liveRootHosts() {
    static std::unordered_map<void *, SwiftOmniUIRootHost *> map;
    return map;
}

struct SwiftOmniUIRootHost : controls::PanelT<SwiftOmniUIRootHost> {
    int64_t view;
    void *registeredKey = nullptr;
    float lastWidth = 0.0f;
    float lastHeight = 0.0f;
    uint64_t batchGeneration = 0;
    xaml::UIElement primaryContent{nullptr};
    std::unordered_map<void *, PlatformOverlayEntry> overlayCache;

    explicit SwiftOmniUIRootHost(int64_t view) : view(view) {
        UseLayoutRounding(false);
        Background(media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
    }

    ~SwiftOmniUIRootHost() {
        if (registeredKey) {
            liveRootHosts().erase(registeredKey);
            registeredKey = nullptr;
        }
    }

    void setPrimaryContent(xaml::UIElement const &next) {
        if (primaryContent == next) return;
        IInspectable selfProj = *this;
        auto selfPanel = selfProj.as<controls::Panel>();
        auto items = selfPanel.Children();
        if (primaryContent) {
            uint32_t oldIdx = 0;
            if (items.IndexOf(primaryContent, oldIdx)) items.RemoveAt(oldIdx);
        }
        primaryContent = next;
        if (primaryContent) {
            if (auto oldParent = media::VisualTreeHelper::GetParent(primaryContent).try_as<controls::Panel>();
                oldParent && oldParent != selfPanel) {
                uint32_t pi = 0;
                if (oldParent.Children().IndexOf(primaryContent, pi)) oldParent.Children().RemoveAt(pi);
            }
            uint32_t existingIdx = 0;
            if (items.IndexOf(primaryContent, existingIdx)) items.RemoveAt(existingIdx);
            items.InsertAt(0, primaryContent);
        }
        InvalidateMeasure();
        InvalidateArrange();
    }

    winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size available) {
        float w = std::isfinite(available.Width) ? std::max(0.0f, available.Width) : lastWidth;
        float h = std::isfinite(available.Height) ? std::max(0.0f, available.Height) : lastHeight;
        if (primaryContent) {
            primaryContent.Measure(available);
            auto ds = primaryContent.DesiredSize();
            if (!std::isfinite(available.Width)) w = ds.Width;
            if (!std::isfinite(available.Height)) h = ds.Height;
        }
        return {w, h};
    }

    winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size final) {
        lastWidth = std::max(0.0f, final.Width);
        lastHeight = std::max(0.0f, final.Height);
        if (view != 0 && callbacks.arrange) {
            callbacks.arrange(view, lastWidth, lastHeight);
        }
        if (primaryContent) {
            primaryContent.Arrange({0.0f, 0.0f, lastWidth, lastHeight});
        }
        return final;
    }

    void detachPlatformView(xaml::UIElement const &el) {
        if (!el) return;
        void *key = winrt::get_abi(el);
        overlayCache.erase(key);
        IInspectable selfProj = *this;
        auto selfPanel = selfProj.as<controls::Panel>();
        uint32_t idx = 0;
        if (selfPanel.Children().IndexOf(el, idx)) {
            selfPanel.Children().RemoveAt(idx);
        }
    }

    void commitPlatformBatch(SwiftOmniUIPlatformViewRect const *rects, int32_t count) {
        ++batchGeneration;
        IInspectable selfProj = *this;
        auto selfPanel = selfProj.as<controls::Panel>();
        if (rects && count > 0) {
            for (int32_t i = 0; i < count; ++i) {
                auto const &r = rects[i];
                if (!r.handle) continue;
                auto el = as<xaml::FrameworkElement>(r.handle);
                void *key = winrt::get_abi(el);
                auto &entry = overlayCache[key];

                // Attach once to RootHost overlay if not already parented here.
                if (media::VisualTreeHelper::GetParent(el) != selfPanel) {
                    if (auto oldParent = media::VisualTreeHelper::GetParent(el).try_as<controls::Panel>()) {
                        uint32_t idx = 0;
                        if (oldParent.Children().IndexOf(el, idx)) oldParent.Children().RemoveAt(idx);
                    }
                    selfPanel.Children().Append(el);
                    entry = {};
                }
                entry.element = el;
                entry.lastBatchGen = batchGeneration;

                if (entry.visible != r.visible) {
                    el.Visibility(r.visible ? xaml::Visibility::Visible : xaml::Visibility::Collapsed);
                    entry.visible = r.visible;
                }
                if (!r.visible) continue;

                if (std::abs(entry.w - r.width) > 0.01f || std::abs(entry.h - r.height) > 0.01f) {
                    el.Measure({std::max(0.0f, r.width), std::max(0.0f, r.height)});
                    el.Arrange({0.0f, 0.0f, std::max(0.0f, r.width), std::max(0.0f, r.height)});
                    entry.w = r.width;
                    entry.h = r.height;
                }
                if (std::abs(entry.x - r.x) > 0.01f || std::abs(entry.y - r.y) > 0.01f) {
                    if (!entry.translationEnabled) {
                        hosting::ElementCompositionPreview::SetIsTranslationEnabled(el, true);
                        entry.translationEnabled = true;
                    }
                    el.Translation({r.x, r.y, 0.0f});
                    entry.x = r.x;
                    entry.y = r.y;
                }
                if (std::abs(entry.opacity - r.opacity) > 0.001f) {
                    el.Opacity(std::clamp(r.opacity, 0.0f, 1.0f));
                    entry.opacity = r.opacity;
                }
                if (entry.zIndex != r.zIndex) {
                    controls::Canvas::SetZIndex(el, r.zIndex);
                    entry.zIndex = r.zIndex;
                }
                if (entry.hasClip != r.hasClip
                    || (r.hasClip && (std::abs(entry.clipL - r.clipL) > 0.01f
                        || std::abs(entry.clipT - r.clipT) > 0.01f
                        || std::abs(entry.clipR - r.clipR) > 0.01f
                        || std::abs(entry.clipB - r.clipB) > 0.01f))) {
                    auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
                    if (r.hasClip) {
                        if (!entry.clip) entry.clip = visual.Compositor().CreateInsetClip();
                        entry.clip.LeftInset(std::max(0.0f, r.clipL));
                        entry.clip.TopInset(std::max(0.0f, r.clipT));
                        entry.clip.RightInset(std::max(0.0f, r.clipR));
                        entry.clip.BottomInset(std::max(0.0f, r.clipB));
                        if (visual.Clip() != entry.clip) visual.Clip(entry.clip);
                    } else {
                        if (visual.Clip()) visual.Clip(nullptr);
                    }
                    entry.hasClip = r.hasClip;
                    entry.clipL = r.clipL;
                    entry.clipT = r.clipT;
                    entry.clipR = r.clipR;
                    entry.clipB = r.clipB;
                }
            }
        }
        // Collapse any previously hosted Platform View that is no longer present in this pass.
        for (auto &[key, entry] : overlayCache) {
            if (entry.lastBatchGen != batchGeneration && entry.visible && entry.element) {
                entry.element.Visibility(xaml::Visibility::Collapsed);
                entry.visible = false;
            }
        }
    }
};

SwiftOmniUIRootHost *tryRootHost(xaml::DependencyObject const &obj) {
    if (!obj) return nullptr;
    auto overrides = obj.try_as<xaml::IFrameworkElementOverrides>();
    if (!overrides) return nullptr;
    auto &map = liveRootHosts();
    auto it = map.find(winrt::get_abi(overrides));
    return it == map.end() ? nullptr : it->second;
}

composition::CompositionEasingFunction makeEasing(composition::Compositor const &c, int32_t curve) {
    switch (curve) {
    case 0: return c.CreateLinearEasingFunction();
    case 1: return c.CreateCubicBezierEasingFunction({0.42f, 0.0f}, {1.0f, 1.0f});     // easeIn
    case 2: return c.CreateCubicBezierEasingFunction({0.0f, 0.0f}, {0.58f, 1.0f});     // easeOut
    default: return c.CreateCubicBezierEasingFunction({0.42f, 0.0f}, {0.58f, 1.0f});   // easeInOut
    }
}

} // namespace

void swiftomniui::rootHostAttach(xaml::FrameworkElement const &rootHost, xaml::UIElement const &child) {
    if (auto panel = rootHost.try_as<controls::Panel>(); panel && child) {
        uint32_t idx = 0;
        if (!panel.Children().IndexOf(child, idx)) panel.Children().Append(child);
    }
}

void swiftomniui::rootHostDetach(xaml::FrameworkElement const &rootHost, xaml::UIElement const &child) {
    if (auto panel = rootHost.try_as<controls::Panel>(); panel && child) {
        uint32_t idx = 0;
        if (panel.Children().IndexOf(child, idx)) panel.Children().RemoveAt(idx);
    }
}

// MARK: - RootHost & DirectComposition Compositor Animation C ABI

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_root_host_make(int64_t view) {
    try {
        auto impl = winrt::make_self<SwiftOmniUIRootHost>(view);
        auto panel = impl.as<controls::Panel>();
        auto overrides = panel.as<xaml::IFrameworkElementOverrides>();
        void *key = winrt::get_abi(overrides);
        impl->registeredKey = key;
        liveRootHosts()[key] = impl.get();
        return detach(panel);
    } catch (...) {
        report("making a single-canvas root host");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_root_host_set_content(
    SwiftOmniUIObjectRef rootHost,
    SwiftOmniUIObjectRef content
) {
    try {
        if (auto *rh = tryRootHost(borrow<controls::Panel>(rootHost))) {
            rh->setPrimaryContent(content ? as<xaml::UIElement>(content) : xaml::UIElement{nullptr});
        }
    } catch (...) {
        report("setting single-canvas root host content");
    }
}

extern "C" void swiftomniui_winui_root_commit_platform_views(
    SwiftOmniUIObjectRef rootHost,
    SwiftOmniUIPlatformViewRect const *rects, int32_t count
) {
    try {
        if (auto *rh = tryRootHost(borrow<controls::Panel>(rootHost))) {
            rh->commitPlatformBatch(rects, count);
        }
    } catch (...) {
        report("committing platform view batch");
    }
}

extern "C" void swiftomniui_winui_root_detach_platform_view(
    SwiftOmniUIObjectRef rootHost, SwiftOmniUIObjectRef handle
) {
    try {
        if (auto *rh = tryRootHost(borrow<controls::Panel>(rootHost)); rh && handle) {
            rh->detachPlatformView(as<xaml::UIElement>(handle));
        }
    } catch (...) {
        report("detaching platform view from root host");
    }
}

extern "C" void swiftomniui_winui_compositor_animate_opacity(
    SwiftOmniUIObjectRef handle, double fromValue, double toValue, double durationMs, int32_t curve
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        auto anim = c.CreateScalarKeyFrameAnimation();
        anim.Duration(std::chrono::milliseconds(std::max<int64_t>(1, static_cast<int64_t>(std::llround(durationMs)))));
        auto ease = makeEasing(c, curve);
        anim.InsertKeyFrame(0.0f, static_cast<float>(std::clamp(fromValue, 0.0, 1.0)));
        anim.InsertKeyFrame(1.0f, static_cast<float>(std::clamp(toValue, 0.0, 1.0)), ease);
        visual.StartAnimation(L"Opacity", anim);
    } catch (...) {
        report("animating opacity on DirectComposition");
    }
}

extern "C" void swiftomniui_winui_compositor_animate_translation(
    SwiftOmniUIObjectRef handle, double fromX, double fromY, double toX, double toY, double durationMs, int32_t curve
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        hosting::ElementCompositionPreview::SetIsTranslationEnabled(el, true);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        auto anim = c.CreateVector3KeyFrameAnimation();
        anim.Duration(std::chrono::milliseconds(std::max<int64_t>(1, static_cast<int64_t>(std::llround(durationMs)))));
        auto ease = makeEasing(c, curve);
        anim.InsertKeyFrame(0.0f, {static_cast<float>(fromX), static_cast<float>(fromY), 0.0f});
        anim.InsertKeyFrame(1.0f, {static_cast<float>(toX), static_cast<float>(toY), 0.0f}, ease);
        visual.Properties().StartAnimation(L"Translation", anim);
    } catch (...) {
        report("animating translation on DirectComposition");
    }
}

extern "C" void swiftomniui_winui_compositor_animate_scale(
    SwiftOmniUIObjectRef handle, double fromX, double fromY, double toX, double toY,
    double centerX, double centerY, double durationMs, int32_t curve
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        visual.CenterPoint({static_cast<float>(centerX), static_cast<float>(centerY), 0.0f});
        auto anim = c.CreateVector3KeyFrameAnimation();
        anim.Duration(std::chrono::milliseconds(std::max<int64_t>(1, static_cast<int64_t>(std::llround(durationMs)))));
        auto ease = makeEasing(c, curve);
        anim.InsertKeyFrame(0.0f, {static_cast<float>(fromX), static_cast<float>(fromY), 1.0f});
        anim.InsertKeyFrame(1.0f, {static_cast<float>(toX), static_cast<float>(toY), 1.0f}, ease);
        visual.StartAnimation(L"Scale", anim);
    } catch (...) {
        report("animating scale on DirectComposition");
    }
}

extern "C" void swiftomniui_winui_compositor_animate_rotation(
    SwiftOmniUIObjectRef handle, double fromDeg, double toDeg,
    double centerX, double centerY, double durationMs, int32_t curve
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        visual.CenterPoint({static_cast<float>(centerX), static_cast<float>(centerY), 0.0f});
        auto anim = c.CreateScalarKeyFrameAnimation();
        anim.Duration(std::chrono::milliseconds(std::max<int64_t>(1, static_cast<int64_t>(std::llround(durationMs)))));
        auto ease = makeEasing(c, curve);
        anim.InsertKeyFrame(0.0f, static_cast<float>(fromDeg));
        anim.InsertKeyFrame(1.0f, static_cast<float>(toDeg), ease);
        visual.StartAnimation(L"RotationAngleInDegrees", anim);
    } catch (...) {
        report("animating rotation on DirectComposition");
    }
}

// Exact SwiftUI HostMotionKernel damped harmonic oscillator evaluator:
// returns remaining fraction r(t) where r(0) = 1 and r(inf) = 0, so value(t) = to + (from - to) * r(t).
static double sampleSwiftUISpringRemaining(double tMs, double responseMs, double damping) {
    double resp = std::max(1.0, responseMs);
    double zeta = std::max(0.05, damping);
    double omega = (2.0 * 3.14159265358979323846) / resp;
    if (std::abs(zeta - 1.0) < 1e-5) {
        return (1.0 + omega * tMs) * std::exp(-omega * tMs);
    } else if (zeta < 1.0) {
        double wd = omega * std::sqrt(1.0 - zeta * zeta);
        double decay = std::exp(-zeta * omega * tMs);
        return decay * (std::cos(wd * tMs) + (zeta * omega / wd) * std::sin(wd * tMs));
    } else {
        double s = std::sqrt(zeta * zeta - 1.0);
        double r1 = -omega * (zeta - s);
        double r2 = -omega * (zeta + s);
        return (r2 * std::exp(r1 * tMs) - r1 * std::exp(r2 * tMs)) / (r2 - r1);
    }
}

static double springSettlingMs(double responseMs, double damping) {
    double resp = std::max(1.0, responseMs);
    double zeta = std::max(0.05, damping);
    double omega = (2.0 * 3.14159265358979323846) / resp;
    double decayRate = (zeta <= 1.0) ? (zeta * omega) : (omega * (zeta - std::sqrt(zeta * zeta - 1.0)));
    // Settle to ~0.3% (ln(333) ~= 5.81) capped reasonably so DWM KeyFrameAnimation stays crisp.
    return std::clamp(5.81 / std::max(1e-5, decayRate), 60.0, 1400.0);
}

extern "C" void swiftomniui_winui_compositor_spring_opacity(
    SwiftOmniUIObjectRef handle, double fromValue, double toValue, double dampingRatio, double periodMs
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        auto anim = c.CreateScalarKeyFrameAnimation();
        double settleMs = springSettlingMs(periodMs, dampingRatio);
        anim.Duration(std::chrono::milliseconds(static_cast<int64_t>(std::llround(settleMs))));
        auto lin = c.CreateLinearEasingFunction();
        constexpr int N = 16;
        anim.InsertKeyFrame(0.0f, static_cast<float>(std::clamp(fromValue, 0.0, 1.0)));
        for (int k = 1; k < N; ++k) {
            float p = static_cast<float>(k) / static_cast<float>(N);
            double r = sampleSwiftUISpringRemaining(settleMs * p, periodMs, dampingRatio);
            double v = toValue + (fromValue - toValue) * r;
            anim.InsertKeyFrame(p, static_cast<float>(std::clamp(v, 0.0, 1.0)), lin);
        }
        anim.InsertKeyFrame(1.0f, static_cast<float>(std::clamp(toValue, 0.0, 1.0)), lin);
        visual.StartAnimation(L"Opacity", anim);
    } catch (...) {
        report("spring-animating opacity on DirectComposition");
    }
}

extern "C" void swiftomniui_winui_compositor_spring_translation(
    SwiftOmniUIObjectRef handle, double fromX, double fromY, double toX, double toY, double dampingRatio, double periodMs
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        hosting::ElementCompositionPreview::SetIsTranslationEnabled(el, true);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        auto anim = c.CreateVector3KeyFrameAnimation();
        double settleMs = springSettlingMs(periodMs, dampingRatio);
        anim.Duration(std::chrono::milliseconds(static_cast<int64_t>(std::llround(settleMs))));
        auto lin = c.CreateLinearEasingFunction();
        constexpr int N = 16;
        anim.InsertKeyFrame(0.0f, {static_cast<float>(fromX), static_cast<float>(fromY), 0.0f});
        for (int k = 1; k < N; ++k) {
            float p = static_cast<float>(k) / static_cast<float>(N);
            double r = sampleSwiftUISpringRemaining(settleMs * p, periodMs, dampingRatio);
            float vx = static_cast<float>(toX + (fromX - toX) * r);
            float vy = static_cast<float>(toY + (fromY - toY) * r);
            anim.InsertKeyFrame(p, {vx, vy, 0.0f}, lin);
        }
        anim.InsertKeyFrame(1.0f, {static_cast<float>(toX), static_cast<float>(toY), 0.0f}, lin);
        visual.Properties().StartAnimation(L"Translation", anim);
    } catch (...) {
        report("spring-animating translation on DirectComposition");
    }
}

extern "C" void swiftomniui_winui_compositor_spring_scale(
    SwiftOmniUIObjectRef handle, double fromX, double fromY, double toX, double toY,
    double centerX, double centerY, double dampingRatio, double periodMs
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        visual.CenterPoint({static_cast<float>(centerX), static_cast<float>(centerY), 0.0f});
        auto anim = c.CreateVector3KeyFrameAnimation();
        double settleMs = springSettlingMs(periodMs, dampingRatio);
        anim.Duration(std::chrono::milliseconds(static_cast<int64_t>(std::llround(settleMs))));
        auto lin = c.CreateLinearEasingFunction();
        constexpr int N = 16;
        anim.InsertKeyFrame(0.0f, {static_cast<float>(fromX), static_cast<float>(fromY), 1.0f});
        for (int k = 1; k < N; ++k) {
            float p = static_cast<float>(k) / static_cast<float>(N);
            double r = sampleSwiftUISpringRemaining(settleMs * p, periodMs, dampingRatio);
            float vx = static_cast<float>(toX + (fromX - toX) * r);
            float vy = static_cast<float>(toY + (fromY - toY) * r);
            anim.InsertKeyFrame(p, {vx, vy, 1.0f}, lin);
        }
        anim.InsertKeyFrame(1.0f, {static_cast<float>(toX), static_cast<float>(toY), 1.0f}, lin);
        visual.StartAnimation(L"Scale", anim);
    } catch (...) {
        report("spring-animating scale on DirectComposition");
    }
}

extern "C" void swiftomniui_winui_compositor_spring_rotation(
    SwiftOmniUIObjectRef handle, double fromDeg, double toDeg,
    double centerX, double centerY, double dampingRatio, double periodMs
) {
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto c = visual.Compositor();
        visual.CenterPoint({static_cast<float>(centerX), static_cast<float>(centerY), 0.0f});
        auto anim = c.CreateScalarKeyFrameAnimation();
        double settleMs = springSettlingMs(periodMs, dampingRatio);
        anim.Duration(std::chrono::milliseconds(static_cast<int64_t>(std::llround(settleMs))));
        auto lin = c.CreateLinearEasingFunction();
        constexpr int N = 16;
        anim.InsertKeyFrame(0.0f, static_cast<float>(fromDeg));
        for (int k = 1; k < N; ++k) {
            float p = static_cast<float>(k) / static_cast<float>(N);
            double r = sampleSwiftUISpringRemaining(settleMs * p, periodMs, dampingRatio);
            float vd = static_cast<float>(toDeg + (fromDeg - toDeg) * r);
            anim.InsertKeyFrame(p, vd, lin);
        }
        anim.InsertKeyFrame(1.0f, static_cast<float>(toDeg), lin);
        visual.StartAnimation(L"RotationAngleInDegrees", anim);
    } catch (...) {
        report("spring-animating rotation on DirectComposition");
    }
}

extern "C" void swiftomniui_winui_compositor_stop_animations(SwiftOmniUIObjectRef handle) {
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        visual.StopAnimation(L"Opacity");
        visual.StopAnimation(L"Scale");
        visual.StopAnimation(L"RotationAngleInDegrees");
        visual.Properties().StopAnimation(L"Translation");
        visual.Scale({1.0f, 1.0f, 1.0f});
        visual.RotationAngleInDegrees(0.0f);
        visual.Properties().InsertVector3(L"Translation", {0.0f, 0.0f, 0.0f});
    } catch (...) {
        report("stopping DirectComposition animations");
    }
}

extern "C" void swiftomniui_winui_compositor_read_translation(SwiftOmniUIObjectRef handle, double *xy) {
    xy[0] = xy[1] = 0;
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        winrt::Windows::Foundation::Numerics::float3 value{};
        visual.Properties().TryGetVector3(L"Translation", value);
        xy[0] = value.x;
        xy[1] = value.y;
    } catch (...) {
        report("reading DirectComposition translation");
    }
}

extern "C" void swiftomniui_winui_compositor_read_scale(SwiftOmniUIObjectRef handle, double *xy) {
    xy[0] = xy[1] = 1;
    try {
        auto el = as<xaml::UIElement>(handle);
        auto visual = hosting::ElementCompositionPreview::GetElementVisual(el);
        auto value = visual.Scale();
        xy[0] = value.x;
        xy[1] = value.y;
    } catch (...) {
        report("reading DirectComposition scale");
    }
}
