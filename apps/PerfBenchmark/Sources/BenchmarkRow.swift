//
//  BenchmarkRow.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// One dense, mixed-style row: the reusable unit every scenario lays out 100+ of.
///
/// A row bundles the common control kinds and a drawn tile under one tint and one
/// scale, so a page can retint or rescale the whole set from its own state (the
/// hot-update and animation paths) while each row keeps its private input state
/// stable across those rebuilds (identity survives, `@State` stays). This is what
/// makes a "100 elements" count honest: one row is a dozen nodes, of several
/// styles, not one flat text.
struct BenchmarkRow: View {
    /// The row's index, shown in its badge.
    let number: Int
    /// The tint the caller drives; a constant for a static page.
    let tint: Color
    /// A scale applied to the drawn tile; 1 for a static page.
    let scale: Double

    // Private, per-row input state. It lives while the platform holds the row and
    // does not change when the caller's tint or scale does.
    @State private var volume = 0.5
    @State private var isOn = false
    @State private var isChecked = false
    @State private var label = ""

    var body: some View {
        HStack {
            ZStack {
                Rectangle()
                    .fill(.linearGradient(
                        [GradientStop(tint, 0), GradientStop(tint.mix(with: .black, by: 0.35), 1)],
                        startPoint: Point(0, 0),
                        endPoint: Point(1, 1)))
                    .cornerRadius(6)
                    .frame(width: 30, height: 30)

                Text("\(number)")
                    .font(.system(size: 12))
                    .bold()
                    .foregroundStyle(.white)
            }

            Text("Row \(number)")
                .frame(width: 64, alignment: .leading)

            Slider($volume)
                .minimum(0)
                .maximum(1)

            Switch($isOn)
            CheckBox($isChecked)

            Divider()

            TextField("note \(number)", text: $label)
                .frame(width: 120)

            Rectangle()
                .fill(tint)
                .cornerRadius(8)
                .frame(width: 70, height: 26)
                .transformEffect(.scale(scale).rotate(scale * 8))
                .shadow(radius: 3 * scale)
        }
        .spacing(10)
        .frame(height: 44)
        .contentPadding(6, 2)
        .background(Color(light: .white, dark: Color("#26262B")))
    }
}

/// A compact variant for the scrolling list, where a cell should stay light so the
/// platform's own cell reuse is the thing under test.
struct CompactRow: View {
    let number: Int

    var body: some View {
        HStack {
            Ellipse()
                .fill(Color(light: Color("#512BD4"), dark: Color("#7B5CE0")))
                .frame(width: 18, height: 18)
            Text("Item \(number)")
            Spacer()
            Text("detail \(number)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .spacing(8)
        .contentPadding(12, 8)
    }
}
