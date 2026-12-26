// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DieselHeater",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "HeaterProtocol", targets: ["HeaterProtocol"])
    ],
    targets: [
        .target(name: "HeaterProtocol"),
        .testTarget(name: "HeaterProtocolTests", dependencies: ["HeaterProtocol"]),
    ]
)
