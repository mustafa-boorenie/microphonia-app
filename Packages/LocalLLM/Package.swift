// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "LocalLLM",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [.library(name: "LocalLLM", targets: ["LocalLLM"])],
  targets: [
    .target(name: "LocalLLM", dependencies: ["llama"]),
    .binaryTarget(
      name: "llama",
      url: "https://github.com/ggml-org/llama.cpp/releases/download/b13714/llama-b13714-xcframework.zip",
      checksum: "daf383be486aca805910e745bec7c982be61c9499828476ccdc6c585cf9e0b73"
    )
  ])
