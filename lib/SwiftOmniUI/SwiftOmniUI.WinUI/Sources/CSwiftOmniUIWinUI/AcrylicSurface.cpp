// SPDX-License-Identifier: Apache-2.0
#include "AcrylicSurface.h"
#include "DirectScroll.h"
#include <chrono>

namespace swiftomniui {
    using Element = xaml::FrameworkElement;
    namespace {
        using Preview = xaml::Hosting::ElementCompositionPreview;
        void appendRect(std::vector<double> &path, MaterialRect const &r) {
            path.insert(path.end(), {0, r.X, r.Y, 1, r.X + r.Width, r.Y, 1, r.X + r.Width, r.Y + r.Height,
                1, r.X, r.Y + r.Height, 4});
        }
        composition::CompositionGeometricClip materialClip(composition::Compositor const &compositor,
            std::vector<double> const &path, bool evenOdd = false) {
            auto geometry = pathGeometry(path.data(), static_cast<int32_t>(path.size()), evenOdd);
            return compositor.CreateGeometricClip(compositor.CreatePathGeometry(
                compositionPath(geometry.as<ID2D1Geometry>(), evenOdd)));
        }
        composition::SpriteVisual overlay(composition::ContainerVisual const &parent, winrt::Windows::UI::Color color) {
            auto compositor = parent.Compositor();
            auto sprite = compositor.CreateSpriteVisual();
            sprite.RelativeSizeAdjustment({1, 1});
            sprite.Brush(compositor.CreateColorBrush(color));
            sprite.IsHitTestVisible(false);
            parent.Children().InsertAtTop(sprite);
            return sprite;
        }

        template<class T> std::pair<bool, bool> underBar(T const &scroller) {
            const double offset = scroller.VerticalOffset();
            return {offset > 0.5, scroller.ScrollableHeight() - offset > 0.5};
        }
    }

    void AcrylicEdgeOverlay::update(composition::ContainerVisual const &tints, composition::ContainerVisual const &lines,
        std::vector<MaterialRect> next, bool upper, bool show, float lineHeight, bool scaleChanged) {
        if (next.empty()) {
            if (tint) { tints.Children().Remove(tint); lines.Children().Remove(line); }
            *this = {};
            return;
        }
        auto compositor = tints.Compositor();
        if (!tint) {
            tint = overlay(tints, {255, 255, 255, 255});
            line = overlay(lines, {255, 255, 255, 255});
            tint.Opacity(0);
            // Both layers share the same compositor progress, even if a scroll reverses mid-fade.
            auto progress = compositor.CreateExpressionAnimation(L"edge.Opacity");
            progress.SetReferenceParameter(L"edge", tint);
            line.StartAnimation(L"Opacity", progress);
        }
        if (regions != next || scaleChanged) {
            std::vector<double> fillPath, linePath;
            for (auto rect : next) {
                appendRect(fillPath, rect);
                const float height = std::min(rect.Height, lineHeight);
                if (upper) rect.Y += rect.Height - height;
                rect.Height = height;
                if (next.size() == 1) {
                    // Draw a single hairline directly, inside the rounded bar boundary.
                    rect.Y = std::round(rect.Y / lineHeight) * lineHeight;
                    line.Clip(nullptr);
                    line.RelativeSizeAdjustment({0, 0});
                    line.Offset({rect.X, rect.Y, 0});
                    line.Size({rect.Width, height});
                } else {
                    appendRect(linePath, rect);
                }
            }
            tint.Clip(materialClip(compositor, fillPath));
            if (!linePath.empty()) {
                line.Offset({0, 0, 0});
                line.Size({0, 0});
                line.RelativeSizeAdjustment({1, 1});
                line.Clip(materialClip(compositor, linePath));
            }
            regions = std::move(next);
        }
        if (visible == show) return;
        if (swiftomniui_winui_animations_enabled()) {
            if (!tint.ImplicitAnimations()) {
                auto fade = compositor.CreateScalarKeyFrameAnimation();
                fade.Target(L"Opacity");
                fade.Duration(std::chrono::milliseconds(220));
                fade.InsertExpressionKeyFrame(1, L"this.FinalValue",
                    compositor.CreateCubicBezierEasingFunction({0.25f, 0.1f}, {0.25f, 1}));
                auto animations = compositor.CreateImplicitAnimationCollection();
                animations.Insert(L"Opacity", fade);
                tint.ImplicitAnimations(animations);
            }
        } else {
            tint.ImplicitAnimations(nullptr);
            tint.StopAnimation(L"Opacity");
        }
        tint.Opacity(show ? 1.0f : 0.0f);
        visible = show;
    }

    void ViewportAcrylic::detachJoined() {
        if (!joined) return;
        if (auto parent = joined.Parent()) parent.Children().Remove(joined);
        joined.Children().RemoveAll();
        joinedEdge = {};
        joined = nullptr;
    }

    void ViewportAcrylic::clear(controls::Grid const &sharp, controls::Border const &surface) {
        if (output) {
            Preview::GetElementVisual(sharp).Clip(nullptr);
            Preview::SetElementChildVisual(surface, nullptr);
            output = nullptr;
        }
        detachJoined();
        strips.clear();
        neighbors.clear();
        upper = {}; lower = {};
        tints = nullptr; lines = nullptr;
        scrollSource = {};
        requestsChanged = true;
        displayed.clear();
        delegatedHeight = 0;
        size = {};
    }

    void ViewportAcrylic::paint(Element const &scroller, controls::Grid const &sharp, controls::Border const &surface) {
        const auto extent = scroller.ActualSize();
        auto root = scroller.XamlRoot();
        if (requests.empty()) { clear(sharp, surface); return; }
        // A replacement viewport can receive its bar rectangles before XAML
        // has given it a size. Keep the last blur and let Arrange paint again
        // instead of presenting a sharp frame.
        if (!root || extent.x <= 0 || extent.y <= 0) return;
        std::pair<bool, bool> under{};
        if (isDirectScrollPanel(scroller)) {
            double offY = directScrollOffset(scroller).second;
            double maxY = directScrollScrollable(scroller).second;
            under = {offY > 0.5, maxY - offY > 0.5};
        } else if (auto scroll = scroller.try_as<controls::ScrollView>()) under = underBar(scroll);
        else if (auto viewer = scroller.try_as<controls::ScrollViewer>()) under = underBar(viewer);
        else {
            auto native = scrollSource.get();
            if (!native || !native.IsLoaded()) {
                if (auto list = scroller.try_as<controls::ItemsView>()) native = list.ScrollView();
                else native = first<controls::ScrollView>(scroller);
                if (!native) native = first<controls::ScrollViewer>(scroller);
                if (native) {
                    scrollSource = winrt::make_weak(native);
                    registerAcrylicScroller(native);
                }
            }
            if (auto scroll = native.try_as<controls::ScrollView>()) under = underBar(scroll);
            else if (auto viewer = native.try_as<controls::ScrollViewer>()) under = underBar(viewer);
        }
        const bool isDark = scroller.ActualTheme() == xaml::ElementTheme::Dark;
        const double scale = root.RasterizationScale();
        if (!requestsChanged && size == extent && lastScrollEdges == under && dark == isDark && lastScale == scale) return;
        std::vector<AcrylicBand> bands, top, bottomBands;
        MaterialSection const *toolbar = nullptr;
        float delegatedBottom = 0;
        for (auto const &[key, sections] : requests) {
            for (auto const &section : sections) {
                if (section.delegated) delegatedBottom = std::max(delegatedBottom, section.rect.Y + section.rect.Height);
                if (section.column) toolbar = &section;
            }
        }
        delegatedBottom = std::clamp(delegatedBottom, 0.f, extent.y);
        for (auto const &[key, rects] : requests) {
            for (auto const &section : rects) {
                const auto &rect = section.rect;
                const float x = std::max(0.f, rect.X), y = std::max(delegatedBottom, rect.Y);
                const float right = std::min(extent.x, rect.X + rect.Width);
                const float bottom = std::min(extent.y, rect.Y + rect.Height);
                if (section.delegated) continue;
                if (right <= x || bottom <= y) continue;
                bands.push_back({{x, y, right - x, bottom - y}});
                if (section.edge == AcrylicEdge::top) top.push_back(bands.back());
                if (section.edge == AcrylicEdge::bottom) bottomBands.push_back(bands.back());
            }
        }
        auto next = acrylicMaterialRegions(bands);
        if (next.empty() && delegatedBottom == 0) { clear(sharp, surface); return; }
        static const std::vector<ToolbarNeighbor> noPeers;
        auto const &peers = toolbar ? toolbar->neighbors : noPeers;
        const bool remount = toolbar && (!joined || joined.Parent() != toolbar->column);
        const bool geometryChanged = delegatedBottom != delegatedHeight || next != displayed
            || extent != size || peers != neighbors || remount;
        float sharedLeft = 0, sharedRight = extent.x;
        for (auto const &peer : peers) {
            sharedLeft = std::min(sharedLeft, peer.bounds.X);
            sharedRight = std::max(sharedRight, peer.bounds.X + peer.bounds.Width);
        }
        auto sharesToolbar = [&](MaterialRect const &r) {
            return toolbar && r.Y <= std::max(0.f, toolbar->rect.Y)
                && r.Y + r.Height > toolbar->rect.Y && r.X == 0 && r.Width == extent.x;
        };
        if (toolbar) {
            if (remount) {
                detachJoined();
                joined = toolbar->column.Compositor().CreateContainerVisual();
                toolbar->column.Children().InsertAtTop(joined);
            }
            joined.Offset({toolbar->origin.X + sharedLeft, toolbar->origin.Y, 0});
            joined.Size({sharedRight - sharedLeft, extent.y});
        } else {
            detachJoined();
        }
        const bool scaleChanged = lastScale != scale;
        auto compositor = Preview::GetElementVisual(surface).Compositor();
        if (geometryChanged) {
            if (!output) {
                output = compositor.CreateContainerVisual();
                output.IsHitTestVisible(false);
                // Apply tint only once even when the two edges overlap.
                tints = compositor.CreateLayerVisual();
                lines = compositor.CreateContainerVisual();
                for (auto const &layer : {tints.as<composition::ContainerVisual>(), lines}) {
                    layer.RelativeSizeAdjustment({1, 1});
                    output.Children().InsertAtTop(layer);
                }
                Preview::SetElementChildVisual(surface, output);
            }
            output.Size(extent);
            while (strips.size() > next.size()) {
                auto layer = strips.back().layer;
                if (auto parent = layer.Parent()) parent.Children().Remove(layer);
                strips.pop_back();
            }
            // Filter only each disjoint strip plus its kernel, cropping after the blur.
            constexpr float pad = 3 * materialSigma;
            auto source = Preview::GetElementVisual(scroller);
            for (size_t i = 0; i < next.size(); ++i) {
                if (i == strips.size()) {
                    // Mirror the live visual tree, never a previous frame's backdrop.
                    auto layer = compositor.CreateLayerVisual();
                    auto content = compositor.CreateRedirectVisual(source);
                    layer.Children().InsertAtTop(content);
                    layer.Effect(materialBlur(compositor));
                    strips.push_back({layer, content, {}});
                }
                const auto &rect = next[i];
                auto &strip = strips[i];
                // Only the owner reads its rails. All inputs are sharp and
                // composited before a single blur, even during rail replacement.
                const bool shared = sharesToolbar(rect);
                auto target = shared ? joined : output;
                if (auto parent = strip.layer.Parent(); parent != target) {
                    if (parent) parent.Children().Remove(strip.layer);
                    target.Children().InsertAtBottom(strip.layer);
                }
                const float start = shared ? sharedLeft : rect.X;
                const float end = shared ? sharedRight : rect.X + rect.Width;
                const float x = shared ? start : std::max(0.f, start - pad);
                const float y = std::max(0.f, rect.Y - pad);
                const float right = shared ? end : std::min(extent.x, end + pad);
                const float bottom = std::min(extent.y, rect.Y + rect.Height + pad);
                strip.content.Size(extent);
                strip.content.Offset({-x, -y, 0});
                // A width change moves the existing inputs. Keep them attached
                // for the entire drag, including when only the body resizes.
                const size_t count = shared ? peers.size() : 0;
                while (strip.rails.size() > count) {
                    strip.layer.Children().Remove(strip.rails.back());
                    strip.rails.pop_back();
                }
                for (size_t j = 0; j < count; ++j) {
                    auto const &peer = peers[j];
                    if (j == strip.rails.size()) {
                        auto input = compositor.CreateRedirectVisual(peer.source);
                        strip.layer.Children().InsertAtBottom(input);
                        strip.rails.push_back(input);
                    }
                    auto &input = strip.rails[j];
                    if (input.Source() != peer.source) input.Source(peer.source);
                    auto const &r = peer.bounds;
                    input.Size({r.Width, r.Height});
                    input.Offset({r.X - x, r.Y - y, 0});
                }
                strip.layer.Offset({shared ? 0.f : x, y, 0});
                strip.layer.Size({right - x, bottom - y});
                strip.layer.Clip(compositor.CreateInsetClip(start - x, rect.Y - y,
                    right - end, bottom - rect.Y - rect.Height));
            }
            // The ordinary body is one rectangle. Keep its native scrolling
            // surface intact instead of punching a path through it.
            float upperInset = delegatedBottom, lowerInset = 0;
            bool rectangular = true;
            for (auto const &r : next) {
                if (r.X != 0 || r.Width != extent.x) { rectangular = false; break; }
                if (r.Y == upperInset) upperInset += r.Height;
                else if (r.Y + r.Height == extent.y) lowerInset = r.Height;
                else { rectangular = false; break; }
            }
            auto body = Preview::GetElementVisual(sharp);
            if (rectangular) {
                body.Clip(compositor.CreateInsetClip(0, upperInset, 0, lowerInset));
            } else {
                std::vector<double> path;
                appendRect(path, {0, 0, extent.x, extent.y});
                if (delegatedBottom > 0) appendRect(path, {0, 0, extent.x, delegatedBottom});
                for (auto const &rect : next) appendRect(path, rect);
                body.Clip(materialClip(compositor, path, true));
            }
            delegatedHeight = delegatedBottom;
            neighbors = peers;
            displayed = std::move(next);
            size = extent;
        }
        tints.Opacity((isDark ? 16 : 64) / 255.0f);
        auto lineHeight = static_cast<float>(1.0 / scale);
        auto upperRegions = acrylicMaterialRegions(top);
        if (joined) {
            std::vector<MaterialRect> shared;
            std::erase_if(upperRegions, [&](auto const &r) {
                if (!sharesToolbar(r)) return false;
                shared.push_back({0, r.Y, sharedRight - sharedLeft, r.Height});
                return true;
            });
            joinedEdge.update(joined, joined, std::move(shared), true, under.first, lineHeight, scaleChanged);
            if (joinedEdge.tint) {
                const uint8_t alpha = isDark ? 16 : 64;
                auto brush = joinedEdge.tint.Brush().as<composition::CompositionColorBrush>();
                winrt::Windows::UI::Color color{alpha, 255, 255, 255};
                if (brush.Color() != color) brush.Color(color);
            }
        }
        upper.update(tints, lines, std::move(upperRegions), true, under.first, lineHeight, scaleChanged);
        lower.update(tints, lines, acrylicMaterialRegions(bottomBands), false, under.second, lineHeight, scaleChanged);
        const uint8_t ink = isDark ? 255 : 0;
        for (auto *edge : {&upper, &lower, &joinedEdge}) {
            if (edge->line) {
                auto brush = edge->line.Brush().as<composition::CompositionColorBrush>();
                winrt::Windows::UI::Color color{15, ink, ink, ink};
                if (brush.Color() != color) brush.Color(color);
            }
        }
        lastScrollEdges = under;
        lastScale = scale;
        requestsChanged = false;
        dark = isDark;
    }

    struct AcrylicSourceState {
        winrt::weak_ref<Element> source;
        std::shared_ptr<AcrylicScene> scene;
    };
    AcrylicSource::AcrylicSource() : state(std::make_shared<AcrylicSourceState>()) {}
    bool AcrylicSource::source(Element const &element) {
        if (state->source.get() == element) return false;
        state->source = element ? winrt::make_weak(element) : winrt::weak_ref<Element>{};
        reset();
        return true;
    }
    void AcrylicSource::reset() {
        state->scene.reset();
    }
    std::shared_ptr<AcrylicScene> AcrylicSource::scene() const {
        return state->scene;
    }
    winrt::Windows::Foundation::Rect AcrylicSource::samplingBounds() const {
        auto bounds = acrylicSceneBounds(state->scene);
        if (bounds.Width <= 0 || bounds.Height <= 0) return {};
        if (acrylicSceneIsWindow(state->scene)) {
            const auto root = acrylicSceneRoot(state->scene);
            const auto slot = acrylicLayoutBounds(root, root.XamlRoot().Content().as<Element>());
            bounds.X += slot.X; bounds.Y += slot.Y;
        }
        return bounds;
    }
    void AcrylicSource::resolve(Element const &target) {
        state->scene = acrylicScene(state->source.get(), target);
    }
}

extern "C" void swiftomniui_winui_safe_area_background_source(
    SwiftOmniUIObjectRef background, SwiftOmniUIObjectRef source
) {
    using namespace swiftomniui;
    try {
        auto local = winrt::get_self<LocalAcrylic>(as<xaml::IFrameworkElementOverrides>(background));
        local->material.source(source ? as<xaml::FrameworkElement>(source) : xaml::FrameworkElement{nullptr});
    } catch (...) { report("setting a safe bar's scroll-edge source"); }
}
