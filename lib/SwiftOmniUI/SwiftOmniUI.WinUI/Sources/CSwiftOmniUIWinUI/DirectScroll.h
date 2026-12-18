// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0
#pragma once

#include "Relay.h"
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include <winrt/Microsoft.UI.Composition.h>

namespace swiftomniui {

bool isDirectScrollPanel(xaml::DependencyObject const &obj);
std::pair<double, double> directScrollOffset(xaml::DependencyObject const &obj);
std::pair<double, double> directScrollScrollable(xaml::DependencyObject const &obj);
std::pair<double, double> directScrollViewportSize(xaml::DependencyObject const &obj);
xaml::UIElement directScrollContent(xaml::DependencyObject const &obj);
void directScrollSetContent(xaml::DependencyObject const &obj, xaml::UIElement const &content);
void directScrollMoveBy(xaml::DependencyObject const &obj, double dx, double dy);
void directScrollSetInsets(xaml::DependencyObject const &obj, xaml::Thickness const &insets);
xaml::Thickness directScrollInsets(xaml::DependencyObject const &obj);
winrt::Microsoft::UI::Composition::CompositionPropertySet directScrollExpressionSource(xaml::DependencyObject const &obj);
void directScrollObserveChanged(xaml::DependencyObject const &obj, std::function<void()> onChange);
std::optional<std::string> readDirectScrollPanel(xaml::DependencyObject const &obj, std::string_view what);

} // namespace swiftomniui
