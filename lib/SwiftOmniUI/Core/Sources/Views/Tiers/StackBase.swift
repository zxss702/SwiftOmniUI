// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// The properties every stack has, shared by the control and its `Style`.
public protocol StackBaseProperties: LayoutViewProperties {}

/// A layout that stacks its children in one direction.
public protocol StackBase: LayoutView, StackBaseProperties {}
