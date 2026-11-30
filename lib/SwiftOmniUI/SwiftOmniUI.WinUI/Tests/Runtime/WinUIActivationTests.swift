// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import WinSDK
import XCTest

final class WinUIActivationTests: XCTestCase {
    func testReactivationReopensWelcomeAndRetainsTheEditor() throws {
        try onUIThread {
            let host = WinUIRenderer.running(application: { WinUIActivationApplication() })
            let welcome = try XCTUnwrap(host.windows.first?.window)
            try XCTUnwrap(host.views(WinUIButtonView.self).first { $0.text == "Open editor" }).invoke()
            host.settle { host.windows.count == 2 }
            let editor = try XCTUnwrap(host.windows.last?.window)
            XCTAssertFalse(editor === welcome)
            let label = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "Editor: 0" })
            try XCTUnwrap(host.views(WinUIButtonView.self).first { $0.text == "Change" }).invoke()
            XCTAssertEqual(label.text, "Editor: 1")

            let verifiesDesktopForeground = Self.canVerifyDesktopForeground
            let welcomeHandle = try Self.nativeHandle(welcome)
            _ = SendMessageW(welcomeHandle, UINT(WM_CLOSE), 0, 0)
            host.settle { host.windows.count == 1 && host.runtime.tree.root?.windows.count == 1 }
            XCTAssertTrue(host.windows.first?.window === editor)
            WinUICallbacks.table.activated?()
            host.settle { host.windows.count == 2 }
            let reopened = try XCTUnwrap(host.windows.first { $0.window !== editor }?.window)
            let reopenedHandle = try Self.nativeHandle(reopened)
            let editorHandle = try Self.nativeHandle(editor)
            host.settle { Self.isActive(reopenedHandle, desktop: verifiesDesktopForeground) && Self.isAbove(reopenedHandle, editorHandle) }
            Self.assertActive(reopenedHandle, desktop: verifiesDesktopForeground)
            XCTAssertTrue(Self.isAbove(reopenedHandle, editorHandle))
            XCTAssertFalse(reopened === welcome)
            XCTAssertTrue(host.windows.contains { $0.window === editor })
            XCTAssertTrue(host.views(WinUILabelView.self).contains { $0 === label })
            XCTAssertEqual(label.text, "Editor: 1")

            swiftomniui_winui_window_activate(editor.handle)
            host.settle { Self.isActive(editorHandle, desktop: verifiesDesktopForeground) }
            Self.assertActive(editorHandle, desktop: verifiesDesktopForeground)
            for _ in 0..<5 { WinUICallbacks.table.activated?(); host.step() }
            host.settle { Self.isActive(reopenedHandle, desktop: verifiesDesktopForeground) && Self.isAbove(reopenedHandle, editorHandle) }
            Self.assertActive(reopenedHandle, desktop: verifiesDesktopForeground)
            XCTAssertTrue(Self.isAbove(reopenedHandle, editorHandle))
            XCTAssertEqual(GetWindowLongPtrW(reopenedHandle, Int32(GWL_EXSTYLE)) & LONG_PTR(WS_EX_TOPMOST), 0,
                           "foreground activation must not make the window permanently topmost")
            XCTAssertEqual(host.windows.count, 2)
            XCTAssertTrue(host.windows.contains { $0.window === reopened })
            XCTAssertTrue(host.windows.contains { $0.window === editor })

            _ = SendMessageW(reopenedHandle, UINT(WM_CLOSE), 0, 0)
            _ = SendMessageW(editorHandle, UINT(WM_CLOSE), 0, 0)
            host.settle { host.windows.isEmpty && host.runtime.tree.root?.windows.isEmpty == true }
            XCTAssertTrue(host.windows.isEmpty)
            XCTAssertTrue(host.runtime.tree.root?.windows.isEmpty == true)
        }
    }

    func testReactivationRestoresTheMinimizedWelcomeWithoutDuplicatingIt() throws {
        try onUIThread {
            let host = WinUIRenderer.running(application: { WinUIActivationApplication() })
            let welcome = try XCTUnwrap(host.windows.first?.window)
            let handle = try Self.nativeHandle(welcome)
            let verifiesDesktopForeground = Self.canVerifyDesktopForeground
            swiftomniui_winui_window_show_as_user(welcome.handle, 6)
            host.settle { IsIconic(handle) }
            XCTAssertTrue(IsIconic(handle))

            for _ in 0..<5 { WinUICallbacks.table.activated?(); host.step() }
            host.settle { !IsIconic(handle) && Self.isActive(handle, desktop: verifiesDesktopForeground) }
            XCTAssertFalse(IsIconic(handle))
            Self.assertActive(handle, desktop: verifiesDesktopForeground)
            XCTAssertEqual(host.windows.count, 1)
            XCTAssertTrue(host.windows.first?.window === welcome)
        }
    }

    func testReactivationShowsAHiddenWelcomeInFrontWithoutDuplicatingIt() throws {
        try onUIThread {
            let host = WinUIRenderer.running(application: { WinUIActivationApplication() })
            let welcome = try XCTUnwrap(host.windows.first?.window)
            try XCTUnwrap(host.views(WinUIButtonView.self).first { $0.text == "Open editor" }).invoke()
            host.settle { host.windows.count == 2 }
            let editor = try XCTUnwrap(host.windows.last?.window)
            let welcomeHandle = try Self.nativeHandle(welcome), editorHandle = try Self.nativeHandle(editor)
            let verifiesDesktopForeground = Self.canVerifyDesktopForeground
            swiftomniui_winui_window_set_shown(welcome.handle, false)
            swiftomniui_winui_window_activate(editor.handle)
            host.settle { !IsWindowVisible(welcomeHandle) && Self.isActive(editorHandle, desktop: verifiesDesktopForeground) }
            XCTAssertFalse(IsWindowVisible(welcomeHandle))
            Self.assertActive(editorHandle, desktop: verifiesDesktopForeground)

            WinUICallbacks.table.activated?()
            host.settle { IsWindowVisible(welcomeHandle) && Self.isActive(welcomeHandle, desktop: verifiesDesktopForeground) }
            XCTAssertTrue(IsWindowVisible(welcomeHandle))
            Self.assertActive(welcomeHandle, desktop: verifiesDesktopForeground)
            XCTAssertTrue(Self.isAbove(welcomeHandle, editorHandle))
            XCTAssertEqual(host.windows.count, 2)
            XCTAssertTrue(host.windows.first?.window === welcome)
            host.step()
            Self.assertActive(welcomeHandle, desktop: verifiesDesktopForeground)
        }
    }

    /// Windows may deny applications in the background the global foreground.
    /// A foreground or debugged runner also checks the real desktop contract;
    /// a background runner still checks the active HWND of its own XAML thread.
    private static var canVerifyDesktopForeground: Bool {
        guard !IsDebuggerPresent() else { return true }
        guard let foreground = GetForegroundWindow() else { return false }
        var owner: DWORD = 0
        _ = GetWindowThreadProcessId(foreground, &owner)
        return owner == GetCurrentProcessId()
    }

    private static func isActive(_ window: HWND, desktop: Bool) -> Bool {
        GetActiveWindow() == window && (!desktop || GetForegroundWindow() == window)
    }

    private static func assertActive(_ window: HWND, desktop: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(GetActiveWindow(), window, "activate the requested window on the XAML thread", file: file, line: line)
        if desktop {
            XCTAssertEqual(GetForegroundWindow(), window, "activate the requested window on the desktop", file: file, line: line)
        }
    }

    private static func isAbove(_ front: HWND, _ back: HWND) -> Bool {
        var next = GetTopWindow(nil)
        while let window = next {
            if window == front { return true }
            if window == back { return false }
            next = GetWindow(window, UINT(GW_HWNDNEXT))
        }
        return false
    }

    @MainActor private static func nativeHandle(_ window: WinUIWindow) throws -> HWND {
        let title = "SOUITest-activation-\(window.number)"
        window.setTitle(title)
        let name = Array(title.utf16) + [0]
        return try XCTUnwrap(name.withUnsafeBufferPointer { FindWindowW(nil, $0.baseAddress) })
    }
}

private struct WinUIActivationApplication: App {
    var body: some Scene {
        Window("Welcome", id: "winui.activation.welcome") { WinUIActivationWelcome() }
        WindowGroup(WindowType("winui.activation.editor")) { Window { WinUIActivationEditor() } }
    }
}

private struct WinUIActivationWelcome: View {
    @Environment private var scene: SceneSession

    var body: some View {
        let scene = self.scene
        return Button("Open editor").onClicked { try await scene.openWindow(WindowType("winui.activation.editor")) }
    }
}

private struct WinUIActivationEditor: View {
    @State private var count = 0

    var body: some View {
        VStack {
            Text("Editor: \(count)")
            Button("Change").onClicked { count += 1 }
        }
    }
}
