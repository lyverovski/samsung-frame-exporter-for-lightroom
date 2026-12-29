/// A size in whole pixels.
public struct PixelSize: Equatable, Sendable {
	public let width: Int
	public let height: Int

	public init(width: Int, height: Int) {
		self.width = width
		self.height = height
	}

	/// The only resolution the Frame TV accepts without complaint.
	public static let frameTV = PixelSize(width: 3840, height: 2160)
}

/// Where a photo is drawn on the TV canvas, measured from the top-left corner.
public struct Layout: Equatable, Sendable {
	/// How the photo ends up covering the canvas.
	public enum Mode: String, Sendable {
		/// The photo covers the whole canvas; a few overflowing pixels may be trimmed.
		case fill
		/// The whole photo is visible, with bars on two opposite sides.
		case pad
	}

	public let mode: Mode
	public let size: PixelSize
	/// Left offset. Negative when the photo overflows and is trimmed.
	public let x: Int
	/// Top offset. Negative when the photo overflows and is trimmed.
	public let y: Int

	/// Photos whose bars would total this many pixels or fewer are scaled to fill instead.
	public static let fillTolerance = 4

	/// Calculates the placement of a photo on the canvas.
	/// - Parameters:
	///   - photo: Pixel size of the source photo; both sides must be positive.
	///   - canvas: Pixel size of the finished image.
	/// - Returns: A centred layout that preserves the photo's proportions.
	public static func fitting(_ photo: PixelSize, in canvas: PixelSize = .frameTV) -> Layout {
		let scaleX = Double(canvas.width) / Double(photo.width)
		let scaleY = Double(canvas.height) / Double(photo.height)

		let fitted = scaled(photo, by: min(scaleX, scaleY))
		let width = min(canvas.width, max(1, fitted.width))
		let height = min(canvas.height, max(1, fitted.height))
		let bars = (canvas.width - width) + (canvas.height - height)

		guard bars <= fillTolerance else {
			// Integer division puts the odd pixel, if any, on the right or bottom.
			return Layout(
				mode: .pad,
				size: PixelSize(width: width, height: height),
				x: (canvas.width - width) / 2,
				y: (canvas.height - height) / 2
			)
		}

		let filled = scaled(photo, by: max(scaleX, scaleY))
		let size = PixelSize(width: max(canvas.width, filled.width), height: max(canvas.height, filled.height))
		return Layout(mode: .fill, size: size, x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2)
	}

	private static func scaled(_ size: PixelSize, by scale: Double) -> PixelSize {
		PixelSize(
			width: Int((Double(size.width) * scale).rounded()),
			height: Int((Double(size.height) * scale).rounded())
		)
	}
}
