// SPDX-License-Identifier: Apache-2.0
#pragma once

#include "AcrylicScene.h"
#include "PathGeometry.h"
#include <algorithm>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <memory>
#include <map>
#include <utility>

namespace swiftomniui {
    struct AcrylicSourceState;
    struct AcrylicSource {
        std::shared_ptr<AcrylicSourceState> state;
        AcrylicSource();
        bool source(xaml::FrameworkElement const &element);
        void reset();
        std::shared_ptr<AcrylicScene> scene() const;
        winrt::Windows::Foundation::Rect samplingBounds() const;
        void resolve(xaml::FrameworkElement const &target);
    };

    using MaterialRect = winrt::Windows::Foundation::Rect;
    namespace composition = winrt::Microsoft::UI::Composition;

    struct ToolbarNeighbor {
        composition::Visual source{nullptr};
        MaterialRect bounds;
        bool operator==(ToolbarNeighbor const &) const = default;
    };
    struct MaterialSection {
        MaterialRect rect;
        AcrylicEdge edge;
        bool delegated = false;
        std::vector<ToolbarNeighbor> neighbors;
        composition::ContainerVisual column{nullptr};
        winrt::Windows::Foundation::Point origin{};
        bool operator==(MaterialSection const &) const = default;
    };
    struct AcrylicEdgeOverlay {
        composition::SpriteVisual tint{nullptr}, line{nullptr};
        std::vector<MaterialRect> regions;
        bool visible = false;
        void update(composition::ContainerVisual const &tints, composition::ContainerVisual const &lines,
            std::vector<MaterialRect> next, bool upper, bool show, float lineHeight, bool scaleChanged);
    };
    struct ViewportAcrylic {
        std::map<void const *, std::vector<MaterialSection>> requests;
        std::vector<MaterialRect> displayed;
        float delegatedHeight = 0;
        winrt::Windows::Foundation::Numerics::float2 size{};
        struct Strip {
            composition::LayerVisual layer;
            composition::RedirectVisual content;
            std::vector<composition::RedirectVisual> rails;
        };
        std::vector<Strip> strips;
        std::vector<ToolbarNeighbor> neighbors;
        composition::ContainerVisual output{nullptr};
        composition::LayerVisual tints{nullptr};
        composition::ContainerVisual lines{nullptr};
        composition::ContainerVisual joined{nullptr};
        AcrylicEdgeOverlay upper, lower, joinedEdge;
        void detachJoined();
        bool dark = false, requestsChanged = true;
        std::pair<bool, bool> lastScrollEdges{};
        double lastScale = 0;
        winrt::weak_ref<xaml::FrameworkElement> scrollSource;
        void paint(xaml::FrameworkElement const &scroller, controls::Grid const &sharp, controls::Border const &surface);
        void clear(controls::Grid const &sharp, controls::Border const &surface);
    };
    inline constexpr float materialSigma = 4.0f;
    composition::CompositionEffectBrush materialBlur(composition::Compositor const &compositor);
    // The native compositor's tint targets, distinct from its maintained blur coverage.
    std::optional<std::pair<float, float>> viewportMaterialTint(xaml::FrameworkElement const &viewport);

    bool setViewportMaterial(xaml::FrameworkElement const &viewport, void const *key,
        std::vector<MaterialSection> rects);

    struct AcrylicLayer {
        using Rect = winrt::Windows::Foundation::Rect;
        std::vector<Rect> regions;
        composition::ContainerVisual column{nullptr};
        std::vector<winrt::weak_ref<xaml::FrameworkElement>> viewports;

        void clear() {
            for (auto const &entry : viewports)
                if (auto viewport = entry.get()) setViewportMaterial(viewport, this, {});
            viewports.clear();
            if (column) column.Children().RemoveAll();
            regions.clear();
        }
        void paint(xaml::FrameworkElement const &owner, std::vector<AcrylicBand> const &bands) {
            struct Request { xaml::FrameworkElement viewport; std::vector<AcrylicBand const *> bands; };
            std::vector<Request> requests;
            std::vector<AcrylicBand> accepted;
            for (auto const &band : bands) {
                if (!band.active || !band.viewport) continue;
                auto it = std::find_if(requests.begin(), requests.end(),
                    [&](auto const &r) { return r.viewport == band.viewport; });
                if (it == requests.end()) requests.push_back({band.viewport, {&band}});
                else it->bands.push_back(&band);
            }
            std::vector<winrt::weak_ref<xaml::FrameworkElement>> nextViewports;
            for (auto const &request : requests) {
                auto mapping = owner.TransformToVisual(request.viewport);
                std::vector<MaterialSection> local;
                for (auto const *band : request.bands) {
                    auto rect = mapping.TransformBounds(band->rect);
                    // A full-width toolbar covers the incoming viewport throughout a horizontal
                    // slide. Its native parent clips the moving edge on each compositor frame.
                    if (band->spansViewport) { rect.X = 0; rect.Width = request.viewport.ActualSize().x; }
                    const bool delegated = band->toolbarOwner && band->toolbarOwner != request.viewport;
                    MaterialSection section{rect, band->edge, delegated, {}, nullptr, {}};
                    if (band->toolbarOwner == request.viewport) {
                        for (auto const &peer : bands) {
                            if (!peer.active || peer.toolbarOwner != band->toolbarOwner
                                || !peer.viewport || peer.viewport == request.viewport) continue;
                            auto source = xaml::Hosting::ElementCompositionPreview::GetElementVisual(peer.viewport);
                            if (std::any_of(section.neighbors.begin(), section.neighbors.end(),
                                [&](auto const &item) { return item.source == source; })) continue;
                            auto size = peer.viewport.ActualSize();
                            auto transform = peer.viewport.TransformToVisual(request.viewport);
                            auto bounds = transform.TransformBounds({0, 0, size.x, size.y});
                            section.neighbors.push_back({source, bounds});
                        }
                    }
                    if (!section.neighbors.empty()) {
                        // Joined output must be a sibling of both viewports. Neither
                        // viewport can present pixels beyond its own layout clip.
                        using Preview = xaml::Hosting::ElementCompositionPreview;
                        if (!column) {
                            column = Preview::GetElementVisual(owner).Compositor().CreateContainerVisual();
                            column.RelativeSizeAdjustment({1, 1});
                            column.IsHitTestVisible(false);
                            Preview::SetElementChildVisual(owner, column);
                        }
                        section.column = column;
                        section.origin = request.viewport.TransformToVisual(owner).TransformPoint({0, 0});
                    }
                    local.push_back(std::move(section));
                }
                // Track pending requests too, so removing a bar before layout cancels them.
                nextViewports.push_back(winrt::make_weak(request.viewport));
                if (setViewportMaterial(request.viewport, this, std::move(local))) {
                    for (auto const *band : request.bands) accepted.push_back({band->rect});
                }
            }
            for (auto const &entry : viewports) if (auto viewport = entry.get()) {
                if (std::none_of(nextViewports.begin(), nextViewports.end(),
                    [&](auto const &v) { return v.get() == viewport; })) setViewportMaterial(viewport, this, {});
            }
            viewports = std::move(nextViewports);
            regions = acrylicMaterialRegions(accepted);
        }
    };

    struct LocalAcrylic : controls::PanelT<LocalAcrylic> {
        AcrylicLayer drawing;
        AcrylicSource material;
        winrt::Windows::Foundation::Size extent{};
        std::weak_ptr<AcrylicScene> observed;
        LocalAcrylic() {
            IsHitTestVisible(false);
            UseLayoutRounding(false);
            Loaded([this](auto const &, auto const &) { refresh(); });
            Unloaded([this](auto const &, auto const &) {
                IInspectable projected = *this;
                auto self = projected.as<xaml::FrameworkElement>();
                // Restacking a safe bar can deliver Unloaded after Loaded.
                // Clearing here would drop the blur until the next scroll.
                if (self.IsLoaded()) {
                    refresh();
                    return;
                }
                material.reset();
                drawing.clear();
                observed.reset();
            });
        }
        void refresh() {
            try {
                IInspectable projected = *this;
                auto self = projected.as<xaml::FrameworkElement>();
                material.resolve(self);
                auto scene = material.scene();
                if (scene && observed.lock() != scene) {
                    observed = scene;
                    auto weak = get_weak();
                    std::weak_ptr<AcrylicScene> scope = scene;
                    observeAcrylicScene(scene, [weak, scope] {
                        auto self = weak.get();
                        if (!self || !self->IsLoaded() || self->observed.lock() != scope.lock()) return false;
                        self->refresh();
                        return true;
                    });
                }
                std::vector<AcrylicBand> bands;
                if (scene && extent.Width > 0 && extent.Height > 0) {
                    bands = acrylicLocalRegions(self, {0, 0, extent.Width, extent.Height});
                }
                drawing.paint(self, bands);
            } catch (...) { report("updating a safe bar material"); }
        }
        winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size) {
            return {0, 0};
        }
        winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size final) {
            extent = final;
            if (IsLoaded()) refresh();
            return final;
        }
    };
}
