import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Border colour requested by the user.
public enum BorderChoice: String, Sendable {
	case auto, white, black
}

/// Border colour actually painted.
public enum BorderColor: String, Sendable {
	case white, black
}

/// Reasons a photo could not be prepared.
public enum FrameFitError: Error, Equatable, LocalizedError {
	case unreadable(String)
	case rotated
	case destinationExists(String)
	case renderFailed
	case writeFailed(String)
	case wrongSize(PixelSize)

	public var errorDescription: String? {
		switch self {
		case .unreadable(let name): "Could not read the image \(name)."
		case .rotated: "The image relies on a rotation tag, which is not supported."
		case .destinationExists(let name): "\(name) already exists."
		case .renderFailed: "macOS could not draw the image."
		case .writeFailed(let name): "Could not write \(name). Check the folder's permissions and free space."
		case .wrongSize(let size): "The finished file measured \(size.width) x \(size.height), so it was discarded."
		}
	}
}

/// What was done to a photo.
public struct FrameFitResult: Equatable, Sendable {
	public let border: BorderColor
	public let mode: Layout.Mode
}

/// Turns a rendered photo into a JPEG of exactly the TV's resolution.
public enum FrameFitter {
	/// CIE L* (0-100) at or above which a photo gets a white border.
	/// Set high on purpose: most photos look better on black.
	static let lightThreshold = 80.0

	/// Picks black unless the photo is heavily skewed towards white, judged by its median perceived brightness.
	/// - Parameter image: The photo, without any border.
	/// - Returns: White for a mostly near-white photo, otherwise black.
	/// - Throws: `FrameFitError.renderFailed` if the photo cannot be sampled.
	public static func borderColor(for image: CGImage) throws -> BorderColor {
		// The median barely changes with resolution, so a small sample is enough.
		let side = 256
		let context = try makeContext(width: side, height: side)
		context.interpolationQuality = .medium
		context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
		guard let data = context.data else { throw FrameFitError.renderFailed }

		let bytesPerRow = context.bytesPerRow
		let pixels = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * side)
		var luminances: [Double] = []
		luminances.reserveCapacity(side * side)
		for row in 0..<side {
			for column in 0..<side {
				let pixel = pixels + row * bytesPerRow + column * 4
				luminances.append(0.2126 * linear(pixel[0]) + 0.7152 * linear(pixel[1]) + 0.0722 * linear(pixel[2]))
			}
		}
		luminances.sort()
		let median = luminances[luminances.count / 2]
		let lightness = median > 0.008856 ? 116 * cbrt(median) - 16 : 903.3 * median
		return lightness >= lightThreshold ? .white : .black
	}

	/// Draws a photo onto a TV-sized canvas.
	/// - Parameters:
	///   - image: The photo to place.
	///   - border: Colour for any area the photo does not cover.
	/// - Returns: An sRGB image of exactly 3840 x 2160 pixels.
	/// - Throws: `FrameFitError.renderFailed` if drawing is not possible.
	public static func compose(_ image: CGImage, border: BorderColor) throws -> CGImage {
		let canvas = PixelSize.frameTV
		let layout = Layout.fitting(PixelSize(width: image.width, height: image.height), in: canvas)
		let context = try makeContext(width: canvas.width, height: canvas.height)

		let level: CGFloat = border == .white ? 1 : 0
		context.setFillColor(red: level, green: level, blue: level, alpha: 1)
		context.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))

		context.interpolationQuality = .high
		// Core Graphics measures from the bottom-left, Layout from the top-left.
		let bottom = canvas.height - layout.y - layout.size.height
		context.draw(image, in: CGRect(x: layout.x, y: bottom, width: layout.size.width, height: layout.size.height))

		guard let result = context.makeImage() else { throw FrameFitError.renderFailed }
		return result
	}

	/// Converts one file and verifies the result before it appears at its destination.
	/// - Parameters:
	///   - input: The rendered photo.
	///   - output: Where to put the JPEG. An existing file is never replaced.
	///   - border: The requested border colour.
	///   - quality: JPEG quality from 0 to 1.
	/// - Returns: The border and layout used.
	/// - Throws: `FrameFitError` describing the first problem found.
	public static func process(input: URL, output: URL, border: BorderChoice, quality: Double = 0.95) throws -> FrameFitResult {
		let files = FileManager.default
		guard !files.fileExists(atPath: output.path) else {
			throw FrameFitError.destinationExists(output.lastPathComponent)
		}
		guard
			let source = CGImageSourceCreateWithURL(input as CFURL, nil),
			let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
		else {
			throw FrameFitError.unreadable(input.lastPathComponent)
		}
		// Lightroom bakes rotation into its renders; a tag here would mean a sideways export.
		let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
		guard (properties?[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else { throw FrameFitError.rotated }

		let color: BorderColor = switch border {
		case .auto: try borderColor(for: image)
		case .white: .white
		case .black: .black
		}
		let composed = try compose(image, border: color)

		// Write beside the destination, then rename, so a failure never leaves a bad file behind.
		let partial = output.deletingLastPathComponent().appendingPathComponent(".frame-fit-\(UUID().uuidString).jpg")
		defer { try? files.removeItem(at: partial) }
		try writeJPEG(composed, to: partial, quality: quality, name: output.lastPathComponent)
		try verify(partial)
		do {
			try files.moveItem(at: partial, to: output)
		} catch CocoaError.fileWriteFileExists {
			throw FrameFitError.destinationExists(output.lastPathComponent)
		} catch {
			throw FrameFitError.writeFailed(output.lastPathComponent)
		}

		let mode = Layout.fitting(PixelSize(width: image.width, height: image.height)).mode
		return FrameFitResult(border: color, mode: mode)
	}

	private static func makeContext(width: Int, height: Int) throws -> CGContext {
		guard
			let space = CGColorSpace(name: CGColorSpace.sRGB),
			let context = CGContext(
				data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
				space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
			)
		else {
			throw FrameFitError.renderFailed
		}
		return context
	}

	/// Decodes an sRGB byte to linear light.
	private static func linear(_ byte: UInt8) -> Double {
		let value = Double(byte) / 255
		return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
	}

	private static func writeJPEG(_ image: CGImage, to url: URL, quality: Double, name: String) throws {
		guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
			throw FrameFitError.writeFailed(name)
		}
		CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
		guard CGImageDestinationFinalize(destination) else { throw FrameFitError.writeFailed(name) }
	}

	/// Reopens and decodes a finished file to prove it is intact and exactly the TV's size.
	private static func verify(_ url: URL) throws {
		guard
			let source = CGImageSourceCreateWithURL(url as CFURL, nil),
			let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
		else {
			throw FrameFitError.unreadable(url.lastPathComponent)
		}
		let size = PixelSize(width: image.width, height: image.height)
		guard size == .frameTV else { throw FrameFitError.wrongSize(size) }
	}
}
