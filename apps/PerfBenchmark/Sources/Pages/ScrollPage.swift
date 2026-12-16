//
//  ScrollPage.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The scroll scenario.
///
/// - **Native `List`**: 300+ items handed to the platform's own collection, so what
///   is measured is cell realization and carry as the user scrolls - the reused path.
/// - **Auto-scroll**: a `Ticker` advances a `.scrollOffset` binding every frame,
///   which forces the lazy stack to lay out, mount and carry fresh rows continuously
///   without any input, stressing the same path at frame rate.
struct ScrollPage: View {
    @State private var useList = true
    @State private var rows = 300
    @State private var offset = Point.zero
    @State private var driver = Ticker(every: .milliseconds(16))
    @State private var stepping = false

    var body: some View {
        VStack {
            HStack {
                Button(useList ? "Use Lazy Stack" : "Use List").onClicked { useList.toggle() }
                Button("-100").onClicked { rows = max(100, rows - 100) }
                Button("+100").onClicked { rows += 100 }
                Button(stepping ? "Stop Scroll" : "Auto Scroll").onClicked {
                    stepping.toggle()
                    stepping ? driver.start() : driver.stop()
                }
                Spacer()
                Text("\(rows) items")
            }
            .spacing(8)

            if useList {
                List(Array(0..<rows), id: \.self) { i in
                    CompactRow(number: i)
                }
            } else {
                ScrollView {
                    LazyVStack {
                        ForEach(0..<rows, id: \.self) { i in
                            CompactRow(number: i)
                            Divider()
                        }
                    }
                }
                .scrollOffset($offset)
            }
        }
        .spacing(10)
        .onAppear {
            driver.onTick = {
                // Travel down, then wrap; never reads body, just drives the binding.
                let next = offset.y + 14
                offset = Point(0, next > Double(rows * 40) ? 0 : next)
            }
        }
        .onDisappear { driver.stop() }
    }
}
