import Testing
@testable import FrameFitCore

private func layout(_ width: Int, _ height: Int) -> Layout {
	Layout.fitting(PixelSize(width: width, height: height))
}

private func expected(_ mode: Layout.Mode, _ width: Int, _ height: Int, _ x: Int, _ y: Int) -> Layout {
	Layout(mode: mode, size: PixelSize(width: width, height: height), x: x, y: y)
}

@Suite struct LayoutTests {
	@Test("should leave a photo that is already the TV's size untouched")
	func exact() {
		#expect(layout(3840, 2160) == expected(.fill, 3840, 2160, 0, 0))
	}

	@Test("should scale any true 16:9 photo to fill", arguments: [(7680, 4320), (1920, 1080), (16, 9)])
	func sixteenByNine(width: Int, height: Int) {
		#expect(layout(width, height) == expected(.fill, 3840, 2160, 0, 0))
	}

	@Test("should put equal bars left and right of a 3:2 photo")
	func threeByTwo() {
		#expect(layout(6000, 4000) == expected(.pad, 3240, 2160, 300, 0))
	}

	@Test("should fit a portrait photo to the full height")
	func portrait() {
		#expect(layout(4000, 6000) == expected(.pad, 1440, 2160, 1200, 0))
	}

	@Test("should centre a square photo")
	func square() {
		#expect(layout(5000, 5000) == expected(.pad, 2160, 2160, 840, 0))
	}

	@Test("should put equal bars above and below a panorama")
	func panorama() {
		#expect(layout(9000, 3000) == expected(.pad, 3840, 1280, 0, 440))
	}

	@Test("should enlarge a small photo to fit")
	func tiny() {
		#expect(layout(300, 200) == expected(.pad, 3240, 2160, 300, 0))
	}

	@Test("should not rescale a photo that already touches one edge")
	func alreadyFitted() {
		#expect(layout(1621, 2160) == expected(.pad, 1621, 2160, 1109, 0))
	}

	@Test("should fill when the bars would total 4 px or fewer", arguments: [(3840, 2159), (3840, 2156), (3839, 2160), (3836, 2160), (6000, 3376)])
	func nearMiss(width: Int, height: Int) {
		let result = layout(width, height)
		#expect(result.mode == .fill)
		#expect(result.size.width >= 3840 && result.size.width <= 3848)
		#expect(result.size.height >= 2160 && result.size.height <= 2165)
	}

	@Test("should pad when the bars would total 5 px", arguments: [(3840, 2155), (3835, 2160)])
	func justOutsideTolerance(width: Int, height: Int) {
		#expect(layout(width, height).mode == .pad)
	}

	@Test("should never crop a padded photo, leave a gap in a filled one, or misplace the centre")
	func invariants() {
		for width in stride(from: 1, through: 9000, by: 97) {
			for height in stride(from: 1, through: 9000, by: 89) {
				let r = layout(width, height)
				let right = 3840 - r.x - r.size.width
				let bottom = 2160 - r.y - r.size.height
				#expect(abs(right - r.x) <= 1 && abs(bottom - r.y) <= 1)
				#expect(r.size.width >= 1 && r.size.height >= 1)
				switch r.mode {
				case .pad:
					#expect(r.x >= 0 && r.y >= 0 && right >= 0 && bottom >= 0)
					#expect(r.size.width == 3840 || r.size.height == 2160)
				case .fill:
					#expect(r.x <= 0 && r.y <= 0 && right <= 0 && bottom <= 0)
				}
			}
		}
	}
}
