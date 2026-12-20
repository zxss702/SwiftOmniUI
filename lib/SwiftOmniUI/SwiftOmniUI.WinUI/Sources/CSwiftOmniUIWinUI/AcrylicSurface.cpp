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
            std::vector<double> const &path, bool evenOdd) {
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
            if (next.size() == 1) {
                auto rect = next[0];
                tint.RelativeSizeAdjustment({0, 0});
                tint.Offset({rect.X, rect.Y, 0});
                tint.Size({rect.Width, rect.Height});
                if (tint.Clip()) tint.Clip(nullptr);
                // Keep a 1-physical-pixel hairline so both top and bottom edges
                // reliably span a pixel center under DirectComposition's top-left rule.
                line.BorderMode(composition::CompositionBorderMode::Inherit);
                line.RelativeSizeAdjustment({1, 1});
                line.Offset({0, 0, 0});
                line.Size({0, 0});
                std::vector<double> linePath;
                const float height = std::min(rect.Height, lineHeight);
                if (upper) rect.Y += rect.Height - height;
                rect.Height = height;
                appendRect(linePath, rect);
                line.Clip(materialClip(compositor, linePath, false));
            } else {
                tint.RelativeSizeAdjustment({1, 1});
                tint.Offset({0, 0, 0});
                tint.Size({0, 0});
                line.BorderMode(composition::CompositionBorderMode::Inherit);
                line.RelativeSizeAdjustment({1, 1});
                line.Offset({0, 0, 0});
                line.Size({0, 0});
                std::vector<double> fillPath, linePath;
                for (auto rect : next) {
                    appendRect(fillPath, rect);
                    const float height = std::min(rect.Height, lineHeight);
                    if (upper) rect.Y += rect.Height - height;
                    rect.Height = height;
                    appendRect(linePath, rect);
                }
                tint.Clip(materialClip(compositor, fillPath, false));
                line.Clip(materialClip(compositor, linePath, false));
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

    void ViewportAcrylic::clear(controls::Grid const &sharp, controls::Border const &surface) {
        if (output) {
            Preview::GetElementVisual(sharp).Clip(nullptr);
            Preview::SetElementChildVisual(surface, nullptr);
            output = nullptr;
        }
        for (auto &band : bandSurfaces) {
            if (band.source) band.source.SourceVisual(nullptr);
        }
        bandSurfaces.clear();
        upper = {}; lower = {};
        tints = nullptr; lines = nullptr;
        scrollSource = {};
        requestsChanged = true;
        displayed.clear();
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
        for (auto const &[key, rects] : requests) {
            for (auto const &section : rects) {
                const auto &rect = section.rect;
                const float x = std::max(0.f, rect.X), y = std::max(0.f, rect.Y);
                const float right = std::min(extent.x, rect.X + rect.Width);
                const float bottom = std::min(extent.y, rect.Y + rect.Height);
                if (right <= x || bottom <= y) continue;
                bands.push_back({{x, y, right - x, bottom - y}});
                if (section.edge == AcrylicEdge::top) top.push_back(bands.back());
                if (section.edge == AcrylicEdge::bottom) bottomBands.push_back(bands.back());
            }
        }
        auto next = acrylicMaterialRegions(bands);
        if (next.empty()) { clear(sharp, surface); return; }
        const bool geometryChanged = next != displayed || extent != size;
        const bool scaleChanged = lastScale != scale;
        auto raw = Preview::GetElementVisual(scroller);
        auto compositor = raw.Compositor();
        if (geometryChanged) {
            if (!output) {
                output = compositor.CreateContainerVisual();
                output.IsHitTestVisible(false);
                output.Clip(compositor.CreateInsetClip(0.0f, 0.0f, 0.0f, 0.0f));
                Preview::SetElementChildVisual(surface, output);
            }
            if (size != extent) {
                output.Size(extent);
            }
            // Capture and blur only the covered bar bands (plus a 3-sigma halo
            // pad of 12 DIPs so GaussianBlur(4.0) samples the exact same edge
            // neighborhood) instead of offscreen-rendering the entire viewport
            // on every 120Hz scroll frame.
            constexpr float blurPad = 12.0f;
            auto children = output.Children();
            while (bandSurfaces.size() > next.size()) {
                auto &extra = bandSurfaces.back();
                if (extra.sprite) children.Remove(extra.sprite);
                if (extra.source) extra.source.SourceVisual(nullptr);
                bandSurfaces.pop_back();
            }
            for (size_t i = 0; i < next.size(); ++i) {
                auto const &rect = next[i];
                const float srcX = std::max(0.0f, rect.X - blurPad);
                const float srcY = std::max(0.0f, rect.Y - blurPad);
                const float srcR = std::min(extent.x, rect.X + rect.Width + blurPad);
                const float srcB = std::min(extent.y, rect.Y + rect.Height + blurPad);
                const float srcW = std::max(1.0f, srcR - srcX);
                const float srcH = std::max(1.0f, srcB - srcY);
                if (i == bandSurfaces.size()) {
                    BandSurface band;
                    band.source = compositor.CreateVisualSurface();
                    band.source.SourceVisual(raw);
                    band.input = compositor.CreateSurfaceBrush(band.source);
                    band.input.Stretch(composition::CompositionStretch::None);
                    band.input.HorizontalAlignmentRatio(0);
                    band.input.VerticalAlignmentRatio(0);
                    band.sprite = compositor.CreateSpriteVisual();
                    band.sprite.IsHitTestVisible(false);
                    band.sprite.Brush(viewportBlur(compositor, band.input));
                    if (tints) children.InsertBelow(band.sprite, tints);
                    else children.InsertAtTop(band.sprite);
                    bandSurfaces.push_back(std::move(band));
                }
                auto &band = bandSurfaces[i];
                band.source.SourceOffset({srcX, srcY});
                band.source.SourceSize({srcW, srcH});
                band.input.Offset({srcX - rect.X, srcY - rect.Y});
                band.sprite.Offset({rect.X, rect.Y, 0.0f});
                band.sprite.Size({rect.Width, rect.Height});
            }
            // Prefer a hardware CompositionInsetClip whenever the covered bars
            // leave a single rectangular sharp viewport (full-width top/bottom
            // or full-height left/right bars). Fall back to an even-odd
            // GeometricClip only for partial-width / non-rectangular cutouts.
            float clipL = 0.0f, clipT = 0.0f, clipR = extent.x, clipB = extent.y;
            bool insetOk = true;
            for (auto const &rect : next) {
                if (rect.X <= 0.5f && rect.X + rect.Width >= extent.x - 0.5f) {
                    if (rect.Y <= clipT + 0.5f) clipT = std::max(clipT, rect.Y + rect.Height);
                    else if (rect.Y + rect.Height >= clipB - 0.5f) clipB = std::min(clipB, rect.Y);
                    else { insetOk = false; break; }
                } else if (rect.Y <= 0.5f && rect.Y + rect.Height >= extent.y - 0.5f) {
                    if (rect.X <= clipL + 0.5f) clipL = std::max(clipL, rect.X + rect.Width);
                    else if (rect.X + rect.Width >= clipR - 0.5f) clipR = std::min(clipR, rect.X);
                    else { insetOk = false; break; }
                } else {
                    insetOk = false;
                    break;
                }
            }
            if (insetOk && clipR >= clipL && clipB >= clipT) {
                auto sharpVisual = Preview::GetElementVisual(sharp);
                auto clip = sharpVisual.Clip().try_as<composition::InsetClip>();
                if (!clip) {
                    clip = compositor.CreateInsetClip();
                    sharpVisual.Clip(clip);
                }
                clip.LeftInset(clipL);
                clip.TopInset(clipT);
                clip.RightInset(std::max(0.0f, extent.x - clipR));
                clip.BottomInset(std::max(0.0f, extent.y - clipB));
            } else {
                std::vector<double> path;
                for (auto const &rect : next) appendRect(path, rect);
                // Regions are disjoint after union. Even-odd fill makes their exact
                // complement inside the viewport, including holes between separate bars.
                appendRect(path, {0, 0, extent.x, extent.y});
                // Clip the parent of the source, so the live source retains the glyphs
                // while the normal sharp pass stops exactly at the material boundary.
                Preview::GetElementVisual(sharp).Clip(materialClip(compositor, path, true));
            }
            displayed = std::move(next);
            size = extent;
        }
        const bool createLayers = !tints;
        if (createLayers) {
            // Apply the tint strength once, including where upper and lower bars overlap.
            tints = compositor.CreateLayerVisual();
            tints.RelativeSizeAdjustment({1, 1});
            lines = compositor.CreateContainerVisual();
            lines.RelativeSizeAdjustment({1, 1});
            output.Children().InsertAtTop(tints);
            output.Children().InsertAtTop(lines);
        }
        if (createLayers || dark != isDark) tints.Opacity((isDark ? 16 : 64) / 255.0f);
        auto lineHeight = static_cast<float>(1.0 / scale);
        upper.update(tints, lines, acrylicMaterialRegions(top), true, under.first, lineHeight, scaleChanged);
        lower.update(tints, lines, acrylicMaterialRegions(bottomBands), false, under.second, lineHeight, scaleChanged);
        const uint8_t ink = isDark ? 255 : 0;
        for (auto *edge : {&upper, &lower}) {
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
