// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

#pragma once

#include "Relay.h"

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace swiftomniui {

struct EncodedDisplayCommands {
    std::vector<int32_t> ints;
    std::vector<double> doubles;
    std::vector<std::wstring> strings;
};

/// GPU-accelerated Direct2D + DirectWrite whole-layer renderer attached to a
/// `SwiftOmniUIPanel`'s `Background` via `SurfaceImageSource`.
struct DisplayLayer {
    DisplayLayer();
    ~DisplayLayer();

    void prepareVisualHost(controls::Panel const &owner);
    void enableViewportTiling(controls::Panel const &owner);
    bool hasPersistentTileContainer() const;
    void setCommands(EncodedDisplayCommands commands, controls::Panel const &owner, bool insideArrange);
    void setViewportCommands(EncodedDisplayCommands commands,
                             float originX, float originY, float tileW, float tileH,
                             controls::Panel const &owner, bool insideArrange,
                             winrt::Windows::Foundation::Rect visible = {});
    void updateViewportWindow(float originX, float originY, float tileW, float tileH,
                              controls::Panel const &owner, bool insideArrange,
                             winrt::Windows::Foundation::Rect visible);
    void arrange(controls::Panel const &owner, float width, float height);
    void flushPendingPaint(controls::Panel const &owner);
    void setVisualOffset(float x, float y);
    void setVisualClip(bool enabled, float left, float top, float right, float bottom);
    void setVisualOpacity(float opacity);
    void setVisualTransform2D(float centerX, float centerY, float scaleX, float scaleY, float rotationDeg);
    bool samplePixels(controls::Panel const &owner, double const *points, int32_t count, uint32_t *argb);
    xaml::FrameworkElement tileElementAt(float x, float y, float &outOriginX, float &outOriginY) const;
    void clear(controls::Panel const &owner, bool insideArrange = false);
    xaml::UIElement tileElement() const;
    bool isEmpty() const;

private:
    struct Impl;
    std::shared_ptr<Impl> impl;
};

void flushPanelDisplayLayer(xaml::FrameworkElement const &element);
bool panelHasDisplayLayer(xaml::FrameworkElement const &element);
bool panelSampleDisplayLayerPixels(
    xaml::FrameworkElement const &element, double const *points, int32_t count, uint32_t *argb);
xaml::FrameworkElement panelTileElementAt(
    xaml::FrameworkElement const &element, double x, double y, double &outOriginX, double &outOriginY);

} // namespace swiftomniui
