// swift-tools-version: 5.9
import PackageDescription

// Run python3 ../../scripts/prepare-onnxruntime.py before generating the Xcode project.
// Uses Microsoft's 1.32.0 NuGet binary and matching official Objective-C sources.
let package = Package(
    name: "onnxruntime",
    platforms: [.iOS(.v17)],
    products: [.library(name: "onnxruntime", type: .static, targets: ["OnnxRuntimeBindings"])],
    targets: [
        .binaryTarget(name: "onnxruntime", path: "Artifacts/onnxruntime.xcframework"),
        .target(
            name: "OnnxRuntimeBindings",
            dependencies: ["onnxruntime"],
            path: "objectivec",
            exclude: [
                "ort_checkpoint.mm", "ort_checkpoint_internal.h",
                "ort_training_session_internal.h", "ort_training_session.mm",
                "include/ort_checkpoint.h", "include/ort_training_session.h",
                "include/onnxruntime_training.h"
            ],
            cxxSettings: [.define("SPM_BUILD")]
        )
    ],
    cxxLanguageStandard: .cxx17
)
