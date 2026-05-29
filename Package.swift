// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Vani",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Vani", targets: ["Vani"]),
        .library(name: "VaniCore", targets: ["VaniCore"])
    ],
    targets: [
        // All of the actual logic lives here so it can be imported both
        // by the thin executable wrapper and by the test target.
        .target(
            name: "VaniCore",
            path: "Sources/VaniCore"
        ),
        // Thin entry point. Just wires up NSApplication and hands off
        // to `AppDelegate` from VaniCore.
        .executableTarget(
            name: "Vani",
            dependencies: ["VaniCore"],
            path: "Sources/Vani",
            exclude: ["Resources"],
            linkerSettings: [
                // Embed Info.plist into the executable's __TEXT,__info_plist section
                // so NSMicrophoneUsageDescription, LSUIElement, etc. are honored
                // when running via `swift run`.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/Vani/Resources/Info.plist"
                ])
            ]
        ),
        .testTarget(
            name: "VaniTests",
            dependencies: ["VaniCore"],
            path: "Tests/VaniTests"
        )
    ]
)
