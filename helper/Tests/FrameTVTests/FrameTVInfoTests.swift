import Foundation
import Testing
@testable import FrameTV

@Suite struct FrameTVInfoTests {
	private func info(_ json: String) -> FrameTVInfo? { FrameTVInfo(host: "192.0.2.1", json: Data(json.utf8)) }

	@Test("should read and tidy a TV's name")
	func names() {
		#expect(info(#"{"device":{"name":"50&quot; The Frame","modelName":"M1","FrameTVSupport":"true"}}"#)?.name == "50\" The Frame")
		#expect(info(#"{"device":{"name":"[TV] Den\tA &amp; B","modelName":"M1"}}"#)?.name == "Den A & B")
	}

	@Test("should tell a Frame from other TVs and other devices")
	func kinds() {
		#expect(info(#"{"device":{"modelName":"M1","FrameTVSupport":"true"}}"#)?.isFrame == true)
		#expect(info(#"{"device":{"modelName":"M1","FrameTVSupport":"false"}}"#)?.isFrame == false)
		#expect(info(#"{"hello":1}"#) == nil && info("<html>") == nil)
	}
}
