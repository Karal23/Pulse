// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Pulse",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "Pulse", targets: ["Pulse"]),
        .library(name: "PulseAndroid", type: .dynamic, targets: ["Pulse"])
    ],
    targets: [
        .target(name: "PulseCore"),
        .target(name: "Pulse", dependencies: [
            "PulseCore", .target(name: "PulseJNI", condition: .when(platforms: [.android]))
        ]),
        .target(name: "PulseJNI"),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore"])
    ]
)
