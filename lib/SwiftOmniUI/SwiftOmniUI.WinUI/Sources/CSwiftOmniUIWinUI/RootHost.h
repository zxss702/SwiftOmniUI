// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0
#pragma once

#include "Relay.h"

namespace swiftomniui {

// Direct single-canvas RootHost & Platform View batch overlay commit.
void rootHostAttach(xaml::FrameworkElement const &rootHost, xaml::UIElement const &child);
void rootHostDetach(xaml::FrameworkElement const &rootHost, xaml::UIElement const &child);

} // namespace swiftomniui
