// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "Codemon", platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "Codemon"),
    .testTarget(name: "CodemonTests", dependencies: ["Codemon"]),
  ])
