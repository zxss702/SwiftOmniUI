// swift-tools-version:6.4
import PackageDescription

// PerfBenchmark: a standalone SwiftPM app that exercises SwiftOmniUI under load -
// cold start (new branches), hot update (resize, relocation, dragging), animation
// frame rate, scrolling, and multi-window cost. It is the ruler the performance
// work measures against. The module and its per-host head mirror HelloWorld.

#if os(Windows)
let host: String? = "WinUI"
#elseif os(Linux)
let host: String? = "GTK"
#else
let host: String? = nil
#endif

// NonisolatedNonsendingByDefault is the one setting an application must not
// leave out; see the note in ../../Package.swift.
let settings: [SwiftSetting] = [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]

var products: [Product] = [
    .library(name: "PerfBenchmarkUI", type: .dynamic, targets: ["PerfBenchmarkUI"]),
]

var targets: [Target] = [
    .target(name: "PerfBenchmarkUI",
        dependencies: [.product(name: "SwiftOmniUI", package: "SwiftOmniUIRoot")], path: "Sources", swiftSettings: settings),
]

// The head in Platforms/<Host>: an executable its host runs. SwiftOmniUIHead
// brings the host.
let head: [Target.Dependency] = ["PerfBenchmarkUI", .product(name: "SwiftOmniUIHead", package: "SwiftOmniUIRoot")]
switch host {
case "WinUI"?:
    targets.append(.executableTarget(
        name: "PerfBenchmarkWinUI",
        dependencies: head + [.product(name: "SwiftOmniUIWinUI", package: "SwiftOmniUIRoot")],
        path: "Platforms/WinUI", swiftSettings: settings))
case "GTK"?:
    targets.append(.executableTarget(
        name: "PerfBenchmarkGTK",
        dependencies: head + [.product(name: "SwiftOmniUIGTK", package: "SwiftOmniUIRoot")],
        path: "Platforms/GTK", swiftSettings: settings))
case let host?:
    targets.append(.executableTarget(
        name: "PerfBenchmark\(host)", dependencies: head, path: "Platforms/\(host)", swiftSettings: settings))
case nil:
    break
}

let package = Package(
    name: "PerfBenchmarkUI",
    platforms: [
        .iOS(.v26),
        .macCatalyst(.v26),
        .macOS(.v15),
    ],
    products: products,
    // The SwiftOmniUI checkout: the library at its root, and a head's host.
    dependencies: [.package(name: "SwiftOmniUIRoot", path: "../..")],
    targets: targets
)
