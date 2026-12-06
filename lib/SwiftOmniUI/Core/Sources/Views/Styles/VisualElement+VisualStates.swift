// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

extension VisualElement where Self: StyleTarget {

    /// Writes one state into the control's own list.
    /// Design: docs/design/views/styles.md#arranging-states
    private func declare(_ state: DeclaredState) -> Modified {
        modified { $0.visualStates = written($0.visualStates, adding: state) }
    }
}
