// swift-tools-version: 6.4

import Foundation
import PackageDescription

// With only the command line tools, SwiftPM does not always pass the
// swift-testing macro plugin to test targets (`plugin for module
// 'TestingMacros' not found`). Without Xcode the plugin is named here; with
// Xcode, as on CI, SwiftPM finds it and this is empty.
let testingMacros = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let testSettings: [SwiftSetting] =
    FileManager.default.fileExists(atPath: "/Applications/Xcode.app") || !FileManager.default.fileExists(atPath: testingMacros)
    ? [] : [.unsafeFlags(["-load-plugin-library", testingMacros])]

let package = Package(
    name: "Elabrava",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "Elabrava", targets: ["Elabrava"])
    ],
    targets: [
        // libghostty-vt, built by `just vt` from the Ghostty commit in
        // Support/ghostty.commit. It parses every byte a program writes, so
        // it is pinned to one commit, and an update is something to read first.
        .binaryTarget(
            name: "GhosttyVt",
            path: "build/vt/GhosttyVt.xcframework"
        ),
        // The fork and exec of a program on a new pseudo terminal, in C.
        .target(name: "CPty"),
        // Everything that can be tested without a window: the config, the
        // terminal model over libghostty-vt, the pseudo terminal. No AppKit here.
        .target(
            name: "ElabravaCore",
            dependencies: ["GhosttyVt", "CPty"],
            linkerSettings: [.linkedLibrary("c++")]
        ),
        // The app's windows and views: a library, so the tests can drive them.
        // Fonts/ holds the fonts the app carries, with their licenses.
        .target(
            name: "ElabravaUI",
            dependencies: ["ElabravaCore"],
            resources: [.copy("Fonts")]
        ),
        .executableTarget(
            name: "Elabrava",
            dependencies: ["ElabravaUI"]
        ),
        .testTarget(
            name: "ElabravaCoreTests",
            dependencies: ["ElabravaCore"],
            swiftSettings: testSettings
        ),
        .testTarget(
            name: "ElabravaUITests",
            dependencies: ["ElabravaUI"],
            swiftSettings: testSettings
        ),
    ]
)
