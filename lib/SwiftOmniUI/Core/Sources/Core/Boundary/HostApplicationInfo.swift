//
//  HostApplicationInfo.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

/// Manifest facts supplied before a native host asks for its first render.
@_spi(Host) public struct HostApplicationInfo: Equatable, Sendable {
    /// The application name shown to the user.
    public let name: String

    /// The bundle or package identifier.
    public let packageName: String

    /// The user-visible release version.
    public let versionString: String

    /// The build identifier behind the release version.
    public let buildString: String

    /// A complete application report.
    public init(
        name: String,
        packageName: String,
        versionString: String,
        buildString: String
    ) {
        self.name = name
        self.packageName = packageName
        self.versionString = versionString
        self.buildString = buildString
    }
}
