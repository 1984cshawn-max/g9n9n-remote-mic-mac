// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RemoteMicMac",
    platforms: [.macOS(.v12)],
    products: [.executable(name: "XiaomiRemoteBridgeMac", targets: ["XiaomiRemoteBridgeMac"])],
    targets: [
        .executableTarget(name: "XiaomiRemoteBridgeMac", path: "Sources/XiaomiRemoteBridgeMac"),
        .testTarget(name: "XiaomiRemoteBridgeMacTests", dependencies: ["XiaomiRemoteBridgeMac"],
                    path: "Tests/XiaomiRemoteBridgeMacTests"),
    ],
    swiftLanguageModes: [.v5]
)
