//
//  ColorView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/3.
//

// `Color` as a view: a colour that stands on its own in the tree.
// Design: docs/design/views/composition.md

extension Color: View {
    /// The colour, filling whatever room it is given - a `Rectangle` painted
    /// with it, stretching to its room.
    public var body: some View {
        Rectangle().fill(self).flex(0)
    }
}
