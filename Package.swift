// swift-tools-version:6.0
import PackageDescription
import Foundation

// Absolute path, so the linker finds the plist regardless of its working directory.
let infoPlist = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Support/Info.plist").path

let package = Package(
    name: "wifinap",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "WifinapCore"),
        .target(name: "WifinapSystem", dependencies: ["WifinapCore"]),
        .executableTarget(
            name: "wifinap",
            dependencies: ["WifinapCore", "WifinapSystem"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlist,
                ])
            ]
        ),
        // Acceptance and debugging aid; not installed.
        .executableTarget(name: "wifinap-probe", dependencies: ["WifinapCore", "WifinapSystem"]),
        .testTarget(name: "WifinapCoreTests", dependencies: ["WifinapCore"]),
        .testTarget(name: "WifinapSystemTests", dependencies: ["WifinapSystem", "WifinapCore"]),
    ],
    swiftLanguageModes: [.v6]
)
