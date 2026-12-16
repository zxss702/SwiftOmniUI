//
//  ColdStartPage.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The cold-start scenario.
///
/// It materializes 100+ brand-new, richly styled views, then swaps them for a
/// different 100+ (a tile grid for a row list) on demand. Every swap is the
/// `if`-branch path from the report: `reconcile` -> `element` -> `prepareElement`
/// -> host `makeView` for a subtree that never existed, then teardown of the old
/// one. The row-count stepper scales how many native views that builds, so the
/// per-element first-open cost is measurable directly.
struct ColdStartPage: View {
    @State private var count = 100
    @State private var branch = false

    var body: some View {
        VStack {
            controls

            ScrollView {
                if branch {
                    LazyVStack {
                        ForEach(0..<count, id: \.self) { i in
                            BenchmarkRow(number: i, tint: Palette.color(i), scale: 1)
                        }
                    }
                } else {
                    tileGrid
                }
            }
            .scrollIndicators(.visible)
        }
        .spacing(10)
    }

    private var controls: some View {
        HStack {
            Text("Elements: \(count)").font(.system(size: 14)).bold()
            Button("-20").onClicked { count = max(20, count - 20) }
            Button("+20").onClicked { count = min(1000, count + 20) }
            Spacer()
            Button(branch ? "Show Rows" : "Show Tiles").onClicked { branch.toggle() }
                .background(.cornflowerBlue)
        }
        .spacing(8)
    }

    /// A grid of styled tiles: shape + gradient + corner + shadow + text + badge,
    /// a spread of style properties per element for the cold build to resolve.
    private var tileGrid: some View {
        let columns = 10
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(0..<count, id: \.self) { i in
                ZStack {
                    Rectangle()
                        .fill(.linearGradient(
                            [GradientStop(Palette.color(i), 0), GradientStop(.indigo, 1)],
                            startPoint: Point(0, 0),
                            endPoint: Point(1, 1)))
                        .cornerRadius(10)
                        .shadow(radius: 2)

                    Text("\(i)")
                        .font(.system(size: 13))
                        .bold()
                        .foregroundStyle(.white)
                }
                .frame(width: 60, height: 60)
            }
        }
    }
}

/// A stable palette so elements carry varied but repeatable colors (style spread
/// without randomness across rebuilds).
enum Palette {
    static let stops: [Color] = [
        Color("#512BD4"), Color("#7B5CE0"), Color("#00A3C4"), Color("#FF9F43"),
        Color("#2ECC71"), Color("#E74C3C"), Color("#F368E0"), Color("#54A0FF"),
    ]

    static func color(_ index: Int) -> Color {
        stops[index % stops.count]
    }
}
