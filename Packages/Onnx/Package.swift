// swift-tools-version: 5.9
import PackageDescription

// ONNX Runtime 1.24.2 von Microsoft (MIT). Das Swift-Paket von Microsoft ist seit November 2026 nicht mehr erreichbar.
// Die Objective-C-Quellen liegen deshalb hier. Die Bibliothek selbst holt tools/onnx.sh aus Microsofts NuGet-Paket.
let package = Package(
    name: "Onnx",
    platforms: [.iOS(.v15)],
    products: [.library(name: "OnnxRuntimeBindings", type: .static, targets: ["OnnxRuntimeBindings"])],
    targets: [
        .target(name: "OnnxRuntimeBindings", dependencies: ["onnxruntime"], path: "objectivec", cxxSettings: [.define("SPM_BUILD")],
                linkerSettings: [.linkedFramework("CoreML"), .linkedLibrary("c++")]),
        .binaryTarget(name: "onnxruntime", path: "onnxruntime.xcframework"),
    ],
    cxxLanguageStandard: .cxx17
)
