// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// What a test reads of the screen: an element rendered to pixels, sampled
// where the test asks, the thread's messages run while WinUI renders it.

#include "Relay.h"
#include "DisplayLayer.h"
#include "DirectScroll.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <unordered_map>

#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>

using namespace swiftomniui;
using winrt::Windows::Foundation::AsyncStatus;

namespace {
    uint32_t blendPremulOver(uint32_t fg, uint32_t bg) {
        uint32_t fgA = (fg >> 24) & 0xFFu;
        if (fgA == 0) return bg;
        uint32_t bgA = (bg >> 24) & 0xFFu;
        if (fgA == 255 || bgA == 0) return fg;
        uint32_t invA = 255u - fgA;
        uint32_t fgR = (fg >> 16) & 0xFFu, fgG = (fg >> 8) & 0xFFu, fgB = fg & 0xFFu;
        uint32_t bgR = (bg >> 16) & 0xFFu, bgG = (bg >> 8) & 0xFFu, bgB = bg & 0xFFu;
        uint32_t outA = std::min<uint32_t>(255u, fgA + (bgA * invA + 127u) / 255u);
        uint32_t outR = std::min<uint32_t>(255u, fgR + (bgR * invA + 127u) / 255u);
        uint32_t outG = std::min<uint32_t>(255u, fgG + (bgG * invA + 127u) / 255u);
        uint32_t outB = std::min<uint32_t>(255u, fgB + (bgB * invA + 127u) / 255u);
        return (outA << 24) | (outR << 16) | (outG << 8) | outB;
    }

    bool isDisplayVisualHost(xaml::DependencyObject const &obj) {
        if (auto fe = obj.try_as<xaml::FrameworkElement>()) {
            if (auto tag = fe.Tag().try_as<winrt::hstring>(); tag && *tag == L"displayVisualHost") {
                return true;
            }
        }
        return false;
    }

    bool subtreeHasDisplayLayer(xaml::DependencyObject const &node) {
        if (!node) return false;
        if (auto ue = node.try_as<xaml::UIElement>()) {
            if (ue.Visibility() != xaml::Visibility::Visible || ue.Opacity() <= 0.0) return false;
        }
        if (auto fe = node.try_as<xaml::FrameworkElement>()) {
            if (panelHasDisplayLayer(fe)) return true;
        }
        int32_t n = xaml::Media::VisualTreeHelper::GetChildrenCount(node);
        for (int32_t i = 0; i < n; ++i) {
            if (subtreeHasDisplayLayer(xaml::Media::VisualTreeHelper::GetChild(node, i))) return true;
        }
        return false;
    }

    bool isPureDisplayLayerPanel(xaml::FrameworkElement const &element) {
        if (!panelHasDisplayLayer(element)) return false;
        auto p = element.try_as<controls::Panel>();
        if (!p) return false;
        if (auto bg = p.Background()) {
            if (auto solid = bg.try_as<xaml::Media::SolidColorBrush>()) {
                if (solid.Color().A > 0) return false;
            } else {
                return false;
            }
        }
        int32_t n = xaml::Media::VisualTreeHelper::GetChildrenCount(element);
        for (int32_t i = 0; i < n; ++i) {
            auto child = xaml::Media::VisualTreeHelper::GetChild(element, i);
            if (isDisplayVisualHost(child)) continue;
            if (auto ue = child.try_as<xaml::UIElement>()) {
                if (ue.Visibility() != xaml::Visibility::Visible || ue.Opacity() <= 0.0) continue;
            }
            if (auto shape = child.try_as<xaml::Shapes::Shape>(); shape && !shape.Fill() && !shape.Stroke()) continue;
            return false;
        }
        return true;
    }

    struct ClipBox {
        double left = -1e9, top = -1e9, right = 1e9, bottom = 1e9;
        bool contains(double x, double y) const {
            return x >= left && y >= top && x < right && y < bottom;
        }
        ClipBox intersect(ClipBox const &other) const {
            return ClipBox{
                std::max(left, other.left),
                std::max(top, other.top),
                std::min(right, other.right),
                std::min(bottom, other.bottom)
            };
        }
    };

    /// Runs the thread's messages until `operation` ends, or five seconds pass; whether it completed.
    template <typename Operation>
    bool wait(Operation const &operation) {
        auto until = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        MSG message;
        while (operation.Status() == AsyncStatus::Started && std::chrono::steady_clock::now() < until) {
            while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
                TranslateMessage(&message);
                DispatchMessageW(&message);
            }
            MsgWaitForMultipleObjects(0, nullptr, FALSE, 5, QS_ALLINPUT);
        }
        return operation.Status() == AsyncStatus::Completed;
    }

    /// A panel with no background painted clear while it is rendered: the bitmap then holds its whole bounds from
    /// its corner, where it holds only what is drawn from the first thing drawn otherwise.
    struct WholeBounds {
        controls::Panel panel{nullptr};

        explicit WholeBounds(xaml::FrameworkElement const &element) {
            auto candidate = element.try_as<controls::Panel>();
            if (!candidate || candidate.Background()) return;
            panel = candidate;
            panel.Background(xaml::Media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        }

        ~WholeBounds() {
            if (panel) panel.Background(nullptr);
        }
    };
}

/// Test-only sampling of the presented desktop image. RenderTargetBitmap omits
/// Composition child visuals, so it cannot verify an opacity-mask result.
/// The test window must be visible and unobscured at every requested point.
extern "C" bool swiftomniui_winui_presented_pixels(
    SwiftOmniUIObjectRef windowHandle, SwiftOmniUIObjectRef elementHandle,
    double const *points, int32_t count, uint32_t *argb
) {
    try {
        if (count < 0 || (count > 0 && (!points || !argb))) return false;
        auto window = as<xaml::Window>(windowHandle);
        auto element = as<xaml::FrameworkElement>(elementHandle);
        auto hwnd = reinterpret_cast<HWND>(window.AppWindow().Id().Value);
        POINT origin{};
        if (!IsWindowVisible(hwnd) || !ClientToScreen(hwnd, &origin)) return false;
        auto transform = element.TransformToVisual(window.Content());
        auto scale = element.XamlRoot().RasterizationScale();
        struct DesktopDC {
            HDC handle = GetDC(nullptr);
            ~DesktopDC() { if (handle) ReleaseDC(nullptr, handle); }
        } desktop;
        if (!desktop.handle) return false;
        for (int32_t index = 0; index < count; ++index) {
            auto at = transform.TransformPoint({static_cast<float>(points[2 * index]),
                                                static_cast<float>(points[2 * index + 1])});
            POINT pixel{origin.x + static_cast<LONG>(std::floor(at.X * scale)),
                        origin.y + static_cast<LONG>(std::floor(at.Y * scale))};
            if (GetAncestor(WindowFromPoint(pixel), GA_ROOT) != hwnd) return false;
            auto colour = GetPixel(desktop.handle, pixel.x, pixel.y);
            if (colour == CLR_INVALID) return false;
            argb[index] = 0xFF000000u | static_cast<uint32_t>(GetRValue(colour)) << 16
                | static_cast<uint32_t>(GetGValue(colour)) << 8 | GetBValue(colour);
        }
        return true;
    } catch (...) {
        report("reading presented pixels");
        return false;
    }
}

extern "C" bool swiftomniui_winui_pixels(SwiftOmniUIObjectRef handle, double const *points, int32_t count, uint32_t *argb) {
    try {
        if (count < 0 || (count > 0 && (!points || !argb))) return false;
        if (count == 0) return true;
        auto element = as<xaml::FrameworkElement>(handle);
        flushPanelDisplayLayer(element);

        auto renderAndSample = [&](xaml::FrameworkElement const &target,
                                   std::vector<double> const &localPoints,
                                   std::vector<int32_t> const &indices,
                                   bool blend) -> bool {
            if (indices.empty()) return true;
            if (target.ActualWidth() <= 0 || target.ActualHeight() <= 0) return true;
            if (target.ActualWidth() > 2048.0 || target.ActualHeight() > 2048.0) return true;
            WholeBounds whole(target);
            xaml::Media::Imaging::RenderTargetBitmap bitmap;
            auto rendering = bitmap.RenderAsync(target);
            if (!wait(rendering)) return false;
            auto reading = bitmap.GetPixelsAsync();
            if (!wait(reading)) return false;

            auto buffer = reading.GetResults();
            auto const *bytes = buffer.data();
            auto width = bitmap.PixelWidth(), height = bitmap.PixelHeight();
            if (width <= 0 || height <= 0) return true;
            auto rasterized = target.XamlRoot() ? target.XamlRoot().RasterizationScale() : 1.0;
            auto across = target.ActualWidth() > 0 ? width / target.ActualWidth() : rasterized;
            auto down = target.ActualHeight() > 0 ? height / target.ActualHeight() : rasterized;
            for (size_t k = 0; k < indices.size(); ++k) {
                int32_t index = indices[k];
                auto x = static_cast<int32_t>(localPoints[2 * k] * across);
                auto y = static_cast<int32_t>(localPoints[2 * k + 1] * down);
                uint32_t px = 0;
                if (x >= 0 && y >= 0 && x < width && y < height) {
                    auto const *pixel = bytes + 4 * (static_cast<size_t>(y) * width + x);
                    px = static_cast<uint32_t>(pixel[3]) << 24 | static_cast<uint32_t>(pixel[2]) << 16
                        | static_cast<uint32_t>(pixel[1]) << 8 | pixel[0];
                }
                argb[index] = blend ? blendPremulOver(px, argb[index]) : px;
            }
            return true;
        };

        if (!subtreeHasDisplayLayer(element)) {
            std::vector<double> allPts(points, points + static_cast<size_t>(count) * 2);
            std::vector<int32_t> allIdx(static_cast<size_t>(count));
            for (int32_t i = 0; i < count; ++i) allIdx[static_cast<size_t>(i)] = i;
            return renderAndSample(element, allPts, allIdx, false);
        }

        if (isPureDisplayLayerPanel(element)) {
            return panelSampleDisplayLayerPixels(element, points, count, argb);
        }

        for (int32_t i = 0; i < count; ++i) argb[i] = 0;
        if (element.ActualWidth() <= 2048.0 && element.ActualHeight() <= 2048.0) {
            std::vector<double> allPts(points, points + static_cast<size_t>(count) * 2);
            std::vector<int32_t> allIdx(static_cast<size_t>(count));
            for (int32_t i = 0; i < count; ++i) allIdx[static_cast<size_t>(i)] = i;
            if (!renderAndSample(element, allPts, allIdx, false)) return false;
        }

        ClipBox rootClip;
        if (element.ActualWidth() > 0 && element.ActualHeight() > 0) {
            rootClip = ClipBox{0.0, 0.0, element.ActualWidth(), element.ActualHeight()};
        }
        bool seenDisplayLayer = false;

        auto walk = [&](auto &&self, xaml::DependencyObject const &node, ClipBox clip) -> bool {
            if (!node || isDisplayVisualHost(node)) return true;
            if (auto ue = node.try_as<xaml::UIElement>()) {
                if (ue.Visibility() != xaml::Visibility::Visible || ue.Opacity() <= 0.0) return true;
            }
            auto fe = node.try_as<xaml::FrameworkElement>();
            ClipBox childClip = clip;
            if (fe && fe != element) {
                try {
                    auto toRoot = fe.TransformToVisual(element);
                    if (auto rectGeo = fe.Clip().try_as<xaml::Media::RectangleGeometry>()) {
                        auto r = rectGeo.Rect();
                        auto p0 = toRoot.TransformPoint({r.X, r.Y});
                        auto p1 = toRoot.TransformPoint({r.X + r.Width, r.Y + r.Height});
                        childClip = childClip.intersect(ClipBox{
                            std::min<double>(p0.X, p1.X), std::min<double>(p0.Y, p1.Y),
                            std::max<double>(p0.X, p1.X), std::max<double>(p0.Y, p1.Y)
                        });
                    }
                    if (isDirectScrollPanel(fe) || fe.try_as<controls::ScrollView>() || fe.try_as<controls::ScrollViewer>()) {
                        auto p0 = toRoot.TransformPoint({0.0f, 0.0f});
                        auto p1 = toRoot.TransformPoint({static_cast<float>(fe.ActualWidth()),
                                                         static_cast<float>(fe.ActualHeight())});
                        childClip = childClip.intersect(ClipBox{
                            std::min<double>(p0.X, p1.X), std::min<double>(p0.Y, p1.Y),
                            std::max<double>(p0.X, p1.X), std::max<double>(p0.Y, p1.Y)
                        });
                    }
                } catch (...) {}
            }

            if (fe && panelHasDisplayLayer(fe)) {
                seenDisplayLayer = true;
                if (fe != element) flushPanelDisplayLayer(fe);
                std::vector<double> localPts;
                std::vector<int32_t> hitIdx;
                double w = fe.ActualWidth(), h = fe.ActualHeight();
                xaml::Media::GeneralTransform toLocal{nullptr};
                if (fe != element) {
                    try {
                        auto toRoot = fe.TransformToVisual(element);
                        if (toRoot) toLocal = toRoot.Inverse();
                    } catch (...) {}
                    if (!toLocal) {
                        try { toLocal = element.TransformToVisual(fe); } catch (...) {}
                    }
                }
                for (int32_t i = 0; i < count; ++i) {
                    double px = points[2 * i], py = points[2 * i + 1];
                    if (!childClip.contains(px, py)) continue;
                    double lx = px, ly = py;
                    if (fe != element) {
                        if (!toLocal) continue;
                        auto pt = toLocal.TransformPoint({static_cast<float>(px), static_cast<float>(py)});
                        lx = pt.X;
                        ly = pt.Y;
                    }
                    if (w > 0 && h > 0 && (lx < 0 || ly < 0 || lx >= w || ly >= h)) continue;
                    localPts.push_back(lx);
                    localPts.push_back(ly);
                    hitIdx.push_back(i);
                }
                if (!hitIdx.empty()) {
                    std::vector<uint32_t> sampled(hitIdx.size(), 0);
                    if (panelSampleDisplayLayerPixels(fe, localPts.data(), static_cast<int32_t>(hitIdx.size()), sampled.data())) {
                        for (size_t k = 0; k < hitIdx.size(); ++k) {
                            argb[hitIdx[k]] = blendPremulOver(sampled[k], argb[hitIdx[k]]);
                        }
                    }
                }
                int32_t n = xaml::Media::VisualTreeHelper::GetChildrenCount(node);
                for (int32_t i = 0; i < n; ++i) {
                    if (!self(self, xaml::Media::VisualTreeHelper::GetChild(node, i), childClip)) return false;
                }
                return true;
            }

            if (fe && fe != element && seenDisplayLayer && !subtreeHasDisplayLayer(node)) {
                if (auto shape = fe.try_as<xaml::Shapes::Shape>(); shape && !shape.Fill() && !shape.Stroke()) {
                    return true;
                }
                double w = fe.ActualWidth(), h = fe.ActualHeight();
                if (w > 0 && h > 0) {
                    xaml::Media::GeneralTransform toLocal{nullptr};
                    try { toLocal = element.TransformToVisual(fe); } catch (...) {}
                    if (toLocal) {
                        std::vector<double> localPts;
                        std::vector<int32_t> hitIdx;
                        for (int32_t i = 0; i < count; ++i) {
                            double px = points[2 * i], py = points[2 * i + 1];
                            if (!childClip.contains(px, py)) continue;
                            auto pt = toLocal.TransformPoint({static_cast<float>(px), static_cast<float>(py)});
                            if (pt.X < 0 || pt.Y < 0 || pt.X >= w || pt.Y >= h) continue;
                            localPts.push_back(pt.X);
                            localPts.push_back(pt.Y);
                            hitIdx.push_back(i);
                        }
                        if (!hitIdx.empty()) {
                            if (!renderAndSample(fe, localPts, hitIdx, true)) return false;
                        }
                    }
                }
                return true;
            }

            int32_t n = xaml::Media::VisualTreeHelper::GetChildrenCount(node);
            for (int32_t i = 0; i < n; ++i) {
                if (!self(self, xaml::Media::VisualTreeHelper::GetChild(node, i), childClip)) return false;
            }
            return true;
        };

        return walk(walk, element, rootClip);
    } catch (...) {
        report("reading pixels");
        return false;
    }
}
