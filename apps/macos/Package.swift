// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Seseragi",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Seseragi", targets: ["Seseragi"]),
    ],
    targets: [
        .target(name: "SeseragiKit"),
        .executableTarget(name: "Seseragi", dependencies: ["SeseragiKit"]),
        .testTarget(name: "SeseragiKitTests", dependencies: ["SeseragiKit"]),
    ]
)
