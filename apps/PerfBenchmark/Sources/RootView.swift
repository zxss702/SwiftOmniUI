//
//  RootView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The main window's root: a header (title, open-window, live frame-rate readout),
/// a row of scenario tabs, and the selected scenario below it.
///
/// Switching a tab is itself a cold start of the chosen branch, and the frame-rate
/// meter reads whether the UI thread keeps up while any scenario runs. The built-in
/// Inspector is the precise ruler for per-frame cost, so it is opened from here.
struct RootView: View {
    @Environment private var page: PageSession
    @Environment private var scene: SceneSession

    @State private var tab = 0
    @State private var nextChild = 1

    var body: some View {
        VStack {
            header

            tabBar

            Divider()

            if tab == 0 {
                ColdStartPage()
            } else if tab == 1 {
                AnimationPage()
            } else if tab == 2 {
                RelocatePage()
            } else if tab == 3 {
                ResizePage()
            } else if tab == 4 {
                ScrollPage()
            } else {
                WindowPage()
            }
        }
        .spacing(10)
        .contentPadding(14)
        .frame(height: 760)
        .onAppear {
            page.title = "SOUI Perf Benchmark"
            // Register the built-in per-frame diagnostics into the toolbar.
            page.toolbarItems = [.inspector(scene)]
        }
    }

    private var header: some View {
        HStack {
            Text("SwiftOmniUI — Performance Benchmark")
                .font(.system(size: 20))
                .bold()
            Spacer()
            FrameRateMeter()
            Button("Open Window").onClicked {
                try await scene.openWindow(.child, value: nextChild)
                nextChild += 1
            }
        }
        .spacing(12)
    }

    private var tabBar: some View {
        HStack {
            tabButton("Cold Start", 0)
            tabButton("Animation", 1)
            tabButton("Relocate", 2)
            tabButton("Resize", 3)
            tabButton("Scroll", 4)
            tabButton("Windows", 5)
            Spacer()
            Button("Inspect").onClicked { Inspector.toggle(in: scene) }
        }
        .spacing(8)
    }

    private func tabButton(_ title: String, _ index: Int) -> some View {
        Button(title).onClicked { tab = index }
            .opacity(tab == index ? 1 : 0.6)
    }
}

/// A window opened from the group: the same dense content, so many windows show
/// the mounting cost per window and the per-frame cost summed over scenes.
struct ChildPage: View {
    @Environment private var page: PageSession
    @Environment private var scene: SceneSession

    let number: Int

    var body: some View {
        VStack {
            Text("Benchmark window #\(number)")
                .font(.system(size: 18))
                .bold()
            AnimationPage()
        }
        .spacing(12)
        .contentPadding(14)
        .frame(width: 720, height: 720)
        .onAppear {
            page.title = "Perf Benchmark #\(number)"
            page.toolbarItems = [.inspector(scene)]
        }
    }
}
