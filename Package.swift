// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "AutoFrameStudio",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "FrameCore", targets: ["FrameCore"]),
    .library(name: "FrameEngine", targets: ["FrameEngine"]),
    .executable(name: "AutoFrameStudio", targets: ["AutoFrameStudioApp"]),
    .executable(name: "frame-check", targets: ["FrameCheck"]),
  ],
  targets: [
    .target(name: "FrameCore"),
    .target(
      name: "FrameEngine",
      dependencies: ["FrameCore"],
      linkerSettings: [
        .linkedFramework("AVFoundation"),
        .linkedFramework("CoreGraphics"),
        .linkedFramework("CoreImage"),
        .linkedFramework("CoreMedia"),
        .linkedFramework("CoreVideo"),
        .linkedFramework("Metal"),
        .linkedFramework("ScreenCaptureKit"),
        .linkedFramework("Speech"),
        .linkedFramework("VideoToolbox"),
      ]
    ),
    .executableTarget(
      name: "AutoFrameStudioApp",
      dependencies: ["FrameCore", "FrameEngine"]
    ),
    .executableTarget(name: "FrameCheck", dependencies: ["FrameCore"]),
    .testTarget(name: "FrameCoreTests", dependencies: ["FrameCore"]),
    .testTarget(name: "FrameEngineTests", dependencies: ["FrameCore", "FrameEngine"]),
  ]
)
