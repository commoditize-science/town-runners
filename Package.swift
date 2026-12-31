// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "TownRunners", platforms: [.macOS(.v26)], targets: [
    .executableTarget(name: "TownRunners", path: "Sources"),
    .testTarget(name: "TownRunnersTests", dependencies: ["TownRunners"], path: "Tests")
])
