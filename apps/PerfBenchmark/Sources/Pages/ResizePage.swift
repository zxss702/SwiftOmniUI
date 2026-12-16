//
//  ResizePage.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The resize scenario.
///
/// A draggable divider changes the sidebar's width; the main pane reflows to the
/// leftover room. Every drag event re-runs the `HStack` arrangement and the layout
/// of 100+ children on both sides - the "re sidebar width / resize" hot path. A
/// slider sets the same width through a discrete-value route, and a corner handle
/// resizes a nested box so a fixed frame is recomputed while its children reflow.
struct ResizePage: View {
    @State private var sidebarWidth = 260.0
    @State private var boxWidth = 300.0
    @State private var boxHeight = 200.0

    var body: some View {
        VStack {
            HStack {
                Text("Sidebar: \(Int(sidebarWidth))")
                Slider($sidebarWidth).minimum(160).maximum(460)
                Spacer()
            }
            .spacing(10)

            HStack {
                sidebar
                divider
                mainPane
            }
            .spacing(0)

            resizableBox
        }
        .spacing(10)
    }

    private var sidebar: some View {
        VStack {
            Text("Sidebar").bold()
            ScrollView {
                LazyVStack {
                    ForEach(0..<70, id: \.self) { i in
                        HStack {
                            Ellipse().fill(Palette.color(i)).frame(width: 14, height: 14)
                            Text("Entry \(i)")
                            Spacer()
                        }
                        .contentPadding(8, 6)
                    }
                }
            }
        }
        .frame(width: sidebarWidth)
        .background(Color(light: Color("#F4F4F8"), dark: Color("#1E1E23")))
    }

    /// The grab strip between panes: dragging it horizontally drives the sidebar
    /// width, so the arrangement below recomputes on every report.
    private var divider: some View {
        Rectangle()
            .fill(Color(light: Color("#C9C9D4"), dark: Color("#3A3A42")))
            .frame(width: 8)
            .onPanUpdated { update in
                if update.phase == .started {
                    dragBase = sidebarWidth
                } else if update.phase == .running {
                    sidebarWidth = min(460, max(160, dragBase + update.totalX))
                }
            }
    }

    @State private var dragBase = 0.0

    private var mainPane: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                ForEach(0..<90, id: \.self) { i in
                    Rectangle()
                        .fill(Palette.color(i))
                        .cornerRadius(8)
                        .frame(height: 48)
                        .overlay(Text("\(i)").foregroundStyle(.white))
                }
            }
            .padding(8)
        }
    }

    /// A nested box the user resizes from its corner handle; its children reflow to
    /// the new frame each event.
    private var resizableBox: some View {
        ZStack {
            Rectangle()
                .fill(Color(light: Color("#EEF1FF"), dark: Color("#20222C")))
                .cornerRadius(6)

            HStack {
                ForEach(0..<20, id: \.self) { i in
                    Rectangle().fill(Palette.color(i + 2)).frame(width: 10)
                }
            }

            Rectangle()
                .fill(.cornflowerBlue)
                .frame(width: 18, height: 18)
                .horizontalAlignment(.end)
                .verticalAlignment(.end)
                .onPanUpdated { update in
                    if update.phase == .started { boxBase = (boxWidth, boxHeight) }
                    if update.phase == .running {
                        boxWidth = max(160, min(720, boxBase.0 + update.totalX))
                        boxHeight = max(120, min(360, boxBase.1 + update.totalY))
                    }
                }
        }
        .frame(width: boxWidth, height: boxHeight)
        .horizontalAlignment(.end)
        .verticalAlignment(.end)
    }

    @State private var boxBase = (0.0, 0.0)
}
