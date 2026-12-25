// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Pulse",
    platforms: [.iOS(.v26)],
    products: [.library(name: "Pulse", targets: ["Pulse"])],
    targets: [
        .target(name: "PulseCore"),
        .target(name: "Pulse", dependencies: ["PulseCore"]),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore"])
    ]
)
