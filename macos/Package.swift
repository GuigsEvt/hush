// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Hush",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Hush", targets: ["Hush"]),
    ],
    targets: [
        .target(name: "HushCore"),
        .executableTarget(name: "Hush", dependencies: ["HushCore"]),
        .testTarget(name: "HushCoreTests", dependencies: ["HushCore"], resources: [.copy("Fixtures")]),
    ]
)
