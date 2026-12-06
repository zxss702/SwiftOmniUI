// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// The bar over a stack or a set of tabs. It belongs to the arrangement and
/// looks the same whichever page shows; what one page asks of the bar - to be
/// hidden, or to carry a view instead of its title - is written on its
/// `PageSession`.
@preconcurrency @MainActor public protocol BarElement: PropertyContainer {}

