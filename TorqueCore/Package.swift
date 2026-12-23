// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "TorqueCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "TorqueCore", targets: ["TorqueCore"])],
    targets: [
        .target(name: "TorqueCore"),
        .testTarget(name: "TorqueCoreTests", dependencies: ["TorqueCore"]),
    ],
    swiftLanguageModes: [.v5]
)
