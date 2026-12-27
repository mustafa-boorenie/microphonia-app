// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FlowCore", platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "FlowCore", targets: ["FlowCore"])],
    targets: [.target(name: "FlowCore", path: "Core"),
              .testTarget(name: "FlowTests", dependencies: ["FlowCore"], path: "Tests")])
