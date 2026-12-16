//
//  AppInfo.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

/// The application, as the host describes it - the manifest facts, and the
/// one value here that CHANGES: the color scheme. Resolve it with
/// `@Environment var app: AppInfo`.
public final class AppInfo {
    /// The application's display name.
    @State public var name = ""

    /// The bundle or package identifier, such as "com.example.gallery".
    @State public var packageName = ""

    /// The version people read, such as "1.0".
    @State public var versionString = ""

    /// The build number behind it.
    @State public var buildString = ""

    /// Light or dark, as the system asks, updated live when the user switches.
    /// A `Color(light:dark:)` follows the color scheme by itself; read this for logic
    /// that branches on the color scheme.
    @State public var colorScheme: ColorScheme = .system

    /// A fresh instance, for providing a fake to one branch with
    /// `.environment(...)`. The values start as a headless host's do.
    public init() {}
}
