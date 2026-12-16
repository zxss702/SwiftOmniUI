//
//  WindowPage.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The multi-window scenario.
///
/// Each opened window is an independent scene mounting 100+ animated elements. The
/// report's "opening more windows gets worse" is measured here: the reactive
/// `scene.windows` count reads how many are live, and opening more drives both the
/// per-window cold start and the summed per-frame work across all mounted trees.
struct WindowPage: View {
    @Environment private var scene: SceneSession

    @State private var next = 1

    var body: some View {
        VStack {
            Text("Live windows: \(scene.windows.count)")
                .font(.system(size: 18))
                .bold()

            HStack {
                Button("Open One").onClicked {
                    try await scene.openWindow(.child, value: next)
                    next += 1
                }
                Button("Open Ten").onClicked {
                    for _ in 0..<10 {
                        try await scene.openWindow(.child, value: next)
                        next += 1
                    }
                }
                Button("Close All").onClicked {
                    for v in 1..<next { try? await scene.closeWindow(.child, value: v) }
                }
            }
            .spacing(8)

            Text("Each window mounts a full animation page. Watch the header frame-rate drop as scenes stack up.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            // A local dense field so this tab itself is a real tree, not empty.
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 6) {
                    ForEach(0..<120, id: \.self) { i in
                        CompactRow(number: i)
                    }
                }
                .padding(6)
            }
        }
        .spacing(12)
    }
}
