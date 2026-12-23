// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ReelLuckEngine",
    platforms: [.macOS(.v12), .iOS(.v15)],
    products: [.library(name: "ReelLuckEngine", targets: ["ReelLuckEngine"])],
    targets: [
        .target(name: "ReelLuckEngine", resources: [.copy("Rules.json"), .copy("Rules_v3.json"), .copy("Rules_v4.json")]),
        .testTarget(name: "ReelLuckEngineTests", dependencies: ["ReelLuckEngine"],
                    resources: [.copy("Trace.json"), .copy("Trace_v3.json"), .copy("Trace_v4.json")])
    ]
)
