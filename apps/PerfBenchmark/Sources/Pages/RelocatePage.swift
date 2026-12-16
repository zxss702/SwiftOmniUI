//
//  RelocatePage.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The relocation scenario.
///
/// Two hot-update shapes, both across 100+ elements:
/// - dragging anywhere pans the whole grid through a per-element visual `offset`,
///   the continuous path a custom drag-resize or drag-to-move runs every event;
/// - **Reflow** permutes the order the grid arranges its children in, so the
///   layout engine re-arranges every child's frame in one change - the heavy
///   "relocation / reflow" the report flags.
struct RelocatePage: View {
    @State private var offset = Point.zero
    @State private var order = Array(0..<120)
    @State private var count = 120

    var body: some View {
        VStack {
            HStack {
                Button("Reflow").onClicked {
                    order.shuffle()
                }
                Button("Center").onClicked { offset = .zero }
                Button("+60").onClicked {
                    count = min(600, count + 60)
                    order = Array(0..<count)
                }
                Spacer()
                Text("drag to pan · \(Int(offset.x)), \(Int(offset.y))")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .spacing(8)

            ZStack {
                Rectangle()
                    .fill(Color(light: Color("#F0F0F4"), dark: Color("#1B1B1F")))
                    .cornerRadius(8)

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(90), spacing: 6), count: 9), spacing: 6) {
                    ForEach(order, id: \.self) { i in
                        Rectangle()
                            .fill(Palette.color(i))
                            .cornerRadius(8)
                            .frame(width: 64, height: 64)
                            .offset(x: offset.x * Double(i % 7 - 3) * 0.15,
                                    y: offset.y * Double(i % 5 - 2) * 0.15)
                            .overlay(
                                Text("\(i)").foregroundStyle(.white).font(.system(size: 12)).bold()
                            )
                    }
                }
                .padding(10)
            }
            .onPanUpdated { update in
                if update.phase == .running {
                    offset = Point(update.totalX, update.totalY)
                } else if update.phase == .completed || update.phase == .canceled {
                    offset = .zero
                }
            }
        }
        .spacing(10)
    }
}
