// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "frame-fit",
	platforms: [.macOS(.v13), .iOS(.v16)],
	products: [
		.library(name: "FrameFitCore", targets: ["FrameFitCore"]),
		.library(name: "FrameTV", targets: ["FrameTV"]),
	],
	targets: [
		.target(name: "FrameFitCore"),
		.target(name: "FrameTV"),
		.executableTarget(name: "frame-fit", dependencies: ["FrameFitCore"]),
		.executableTarget(name: "frame-tv", dependencies: ["FrameFitCore", "FrameTV"]),
		.testTarget(name: "FrameFitCoreTests", dependencies: ["FrameFitCore"]),
		.testTarget(name: "FrameTVTests", dependencies: ["FrameTV"]),
	]
)
