// swift-tools-version: 6.0

import PackageDescription

// BacktraceCore and the `backtrace` terminal tool build on macOS and Linux.
// The SwiftUI app and its tests need AppKit, so they only exist on macOS.

var products: [Product] = [
    .executable(name: "backtrace-cli", targets: ["BacktraceCLI"])
]

var targets: [Target] = [
    .target(
        name: "BacktraceCore",
        path: "Sources/BacktraceCore"
    ),
    .executableTarget(
        name: "BacktraceCLI",
        dependencies: ["BacktraceCore"],
        path: "Sources/BacktraceCLI"
    ),
    .testTarget(
        name: "BacktraceCoreTests",
        dependencies: ["BacktraceCore"],
        path: "Tests/BacktraceCoreTests"
    )
]

#if os(macOS)
products.append(.executable(name: "Backtrace", targets: ["Backtrace"]))
targets += [
    .executableTarget(
        name: "Backtrace",
        dependencies: ["BacktraceCore"],
        path: "Sources/Backtrace"
    ),
    .testTarget(
        name: "BacktraceTests",
        dependencies: ["Backtrace", "BacktraceCore"],
        path: "Tests/BacktraceTests"
    )
]
#endif

let package = Package(
    name: "Backtrace",
    platforms: [
        .macOS(.v14)
    ],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v6]
)
