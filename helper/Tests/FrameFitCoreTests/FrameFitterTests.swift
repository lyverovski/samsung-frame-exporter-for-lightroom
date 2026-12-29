import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import FrameFitCore

private func solid(_ width: Int, _ height: Int, _ gray: CGFloat, space: CFString = CGColorSpace.sRGB) -> CGImage {
	split(width, height, gray, gray, darkShare: 0, space: space)
}

/// An image whose left `darkShare` is `dark` and whose remainder is `light`.
private func split(_ width: Int, _ height: Int, _ light: CGFloat, _ dark: CGFloat, darkShare: Double, space: CFString = CGColorSpace.sRGB) -> CGImage {
	let colorSpace = CGColorSpace(name: space)!
	let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
	context.setFillColor(CGColor(colorSpace: colorSpace, components: [light, light, light, 1])!)
	context.fill(CGRect(x: 0, y: 0, width: width, height: height))
	context.setFillColor(CGColor(colorSpace: colorSpace, components: [dark, dark, dark, 1])!)
	context.fill(CGRect(x: 0, y: 0, width: Int(Double(width) * darkShare), height: height))
	return context.makeImage()!
}

private func red(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
	var pixel = [UInt8](repeating: 0, count: 4)
	pixel.withUnsafeMutableBytes { buffer in
		let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
		context.draw(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
	}
	return Int(pixel[0])
}

private func temporaryFolder() throws -> URL {
	let url = FileManager.default.temporaryDirectory.appendingPathComponent("frame-fit-\(UUID().uuidString)")
	try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
	return url
}

private func writeTIFF(_ image: CGImage, to url: URL, orientation: Int = 1) {
	let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil)!
	CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
	#expect(CGImageDestinationFinalize(destination))
}

@Suite struct BorderColorTests {
	@Test("should choose white for a near-white photo and black for a dark one")
	func solidTones() throws {
		#expect(try FrameFitter.borderColor(for: solid(600, 400, 0.9)) == .white)
		#expect(try FrameFitter.borderColor(for: solid(600, 400, 0.1)) == .black)
	}

	@Test("should choose black for mid-tones and moderately light photos")
	func midTones() throws {
		// The cutoff, L* 80, is about 0.776 in sRGB.
		#expect(try FrameFitter.borderColor(for: solid(600, 400, 0.5)) == .black)
		#expect(try FrameFitter.borderColor(for: solid(600, 400, 0.75)) == .black)
		#expect(try FrameFitter.borderColor(for: solid(600, 400, 0.80)) == .white)
	}

	@Test("should follow the tone covering most of the photo")
	func majority() throws {
		#expect(try FrameFitter.borderColor(for: split(600, 400, 1, 0.3, darkShare: 0.65)) == .black)
		#expect(try FrameFitter.borderColor(for: split(600, 400, 0.95, 0, darkShare: 0.35)) == .white)
	}
}

@Suite struct ComposeTests {
	@Test("should produce exactly 3840 x 2160 for any shape", arguments: [(3840, 2160), (6000, 4000), (401, 603), (77, 77), (9001, 1003), (3840, 2159), (1, 500)])
	func size(width: Int, height: Int) throws {
		let result = try FrameFitter.compose(solid(width, height, 0.5), border: .white)
		#expect(result.width == 3840 && result.height == 2160)
	}

	@Test("should meet the photo's edge cleanly with no blended pixels")
	func cleanEdges() throws {
		let result = try FrameFitter.compose(solid(600, 400, 0), border: .white)
		#expect(red(result, 299, 1000) == 255 && red(result, 300, 1000) == 0)
		#expect(red(result, 3539, 1000) == 0 && red(result, 3540, 1000) == 255)
		#expect(red(result, 1000, 0) == 0 && red(result, 1000, 2159) == 0)
	}

	@Test("should leave no border sliver on a nearly 16:9 photo", arguments: [(3840, 2157), (3837, 2160)])
	func noSliver(width: Int, height: Int) throws {
		let result = try FrameFitter.compose(solid(width, height, 0), border: .white)
		for (x, y) in [(0, 0), (3839, 0), (0, 2159), (3839, 2159)] {
			#expect(red(result, x, y) == 0)
		}
	}

	@Test("should keep the photo upright and unmirrored")
	func upright() throws {
		let source = split(3840, 2160, 1, 0, darkShare: 0.5)
		let result = try FrameFitter.compose(source, border: .white)
		#expect(red(result, 10, 1000) == 0 && red(result, 3800, 1000) == 255)

		// A dark strip along the bottom of the source must stay at the bottom.
		let context = CGContext(data: nil, width: 384, height: 216, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
		context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
		context.fill(CGRect(x: 0, y: 108, width: 384, height: 108))
		let stacked = try FrameFitter.compose(context.makeImage()!, border: .white)
		#expect(red(stacked, 1000, 10) == 255 && red(stacked, 1000, 2150) == 0)
	}
}

@Suite struct ProcessTests {
	@Test("should write a verified sRGB JPEG and report what it did")
	func endToEnd() throws {
		let folder = try temporaryFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let input = folder.appendingPathComponent("in put's.tif")
		let output = folder.appendingPathComponent("out.jpg")
		writeTIFF(solid(3000, 2000, 0.9, space: CGColorSpace.adobeRGB1998), to: input)

		let result = try FrameFitter.process(input: input, output: output, border: .auto)

		#expect(result == FrameFitResult(border: .white, mode: .pad))
		let source = CGImageSourceCreateWithURL(output as CFURL, nil)!
		#expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
		let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
		#expect(image.width == 3840 && image.height == 2160)
		#expect(image.colorSpace?.name == CGColorSpace.sRGB)
		#expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
	}

	@Test("should honour a manual border over the photo's tone")
	func manualBorder() throws {
		let folder = try temporaryFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let input = folder.appendingPathComponent("in.tif")
		writeTIFF(solid(300, 200, 0.9), to: input)
		let result = try FrameFitter.process(input: input, output: folder.appendingPathComponent("out.jpg"), border: .black)
		#expect(result.border == .black)
	}

	@Test("should refuse to overwrite an existing file")
	func noOverwrite() throws {
		let folder = try temporaryFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let input = folder.appendingPathComponent("in.tif")
		let output = folder.appendingPathComponent("out.jpg")
		writeTIFF(solid(300, 200, 0.9), to: input)
		try Data("keep".utf8).write(to: output)
		#expect(throws: FrameFitError.destinationExists("out.jpg")) {
			try FrameFitter.process(input: input, output: output, border: .auto)
		}
		#expect(try Data(contentsOf: output) == Data("keep".utf8))
	}

	@Test("should reject unreadable and rotated files")
	func badInput() throws {
		let folder = try temporaryFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let output = folder.appendingPathComponent("out.jpg")
		let junk = folder.appendingPathComponent("junk.tif")
		try Data("nope".utf8).write(to: junk)
		#expect(throws: FrameFitError.unreadable("junk.tif")) {
			try FrameFitter.process(input: junk, output: output, border: .auto)
		}
		let rotated = folder.appendingPathComponent("rotated.tif")
		writeTIFF(solid(300, 200, 0.9), to: rotated, orientation: 6)
		#expect(throws: FrameFitError.rotated) {
			try FrameFitter.process(input: rotated, output: output, border: .auto)
		}
		#expect(!FileManager.default.fileExists(atPath: output.path))
	}
}
