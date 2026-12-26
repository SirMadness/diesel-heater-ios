// swift-tools-version: 6.0
import PackageDescription

// HeaterProtocol and HeaterKit are pure Swift and build on Linux (CI).
// HeaterBLE, HeaterRelay and HeaterUI need Apple frameworks and are left out there.

var products: [Product] = [
    .library(name: "HeaterProtocol", targets: ["HeaterProtocol"]),
    .library(name: "HeaterKit", targets: ["HeaterKit"]),
]

var targets: [Target] = [
    .target(name: "HeaterProtocol"),
    .target(name: "HeaterKit", dependencies: ["HeaterProtocol"]),
    .testTarget(name: "HeaterProtocolTests", dependencies: ["HeaterProtocol"]),
    .testTarget(name: "HeaterKitTests", dependencies: ["HeaterKit"]),
]

#if !os(Linux)
products += [
    .library(name: "HeaterUI", targets: ["HeaterUI"]),
]
targets += [
    .target(name: "HeaterBLE", dependencies: ["HeaterKit"]),
    .target(name: "HeaterRelay", dependencies: ["HeaterKit"]),
    .target(name: "HeaterUI", dependencies: ["HeaterKit", "HeaterBLE", "HeaterRelay"]),
    .testTarget(name: "HeaterRelayTests", dependencies: ["HeaterRelay"]),
]
#endif

let package = Package(
    name: "DieselHeater",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: products,
    targets: targets
)
