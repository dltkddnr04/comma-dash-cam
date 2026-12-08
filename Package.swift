// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "CommaDashCam",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "CommaDashCamCore", targets: ["CommaDashCamCore"]),
    .executable(name: "CommaDashCamApp", targets: ["CommaDashCamApp"]),
  ],
  targets: [
    .target(name: "CommaDashCamCore"),
    .executableTarget(name: "CommaDashCamApp", dependencies: ["CommaDashCamCore"]),
  ]
)
