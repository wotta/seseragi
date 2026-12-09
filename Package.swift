// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SoundFocus",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SoundFocus", targets: ["SoundFocus"]),
    ],
    targets: [
        .target(name: "SoundFocusKit"),
        .executableTarget(name: "SoundFocus", dependencies: ["SoundFocusKit"]),
        .testTarget(name: "SoundFocusKitTests", dependencies: ["SoundFocusKit"]),
    ]
)
