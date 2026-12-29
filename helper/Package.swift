// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "frame-fit",
	platforms: [.macOS(.v13)],
	targets: [
		.target(name: "FrameFitCore"),
		.executableTarget(name: "frame-fit", dependencies: ["FrameFitCore"]),
		.testTarget(name: "FrameFitCoreTests", dependencies: ["FrameFitCore"]),
	]
)
