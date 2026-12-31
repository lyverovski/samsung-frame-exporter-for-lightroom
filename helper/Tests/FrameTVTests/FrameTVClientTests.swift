import Foundation
import Testing
@testable import FrameTV

private let photo = Data([0xFF, 0xD8] + (0..<5000).map { UInt8($0 % 251) })
private let existing = ArtImage(id: "MY_F0001", date: "2020:01:01 00:00:00")

private func client(_ tv: FakeTV) throws -> FrameTVClient {
	try FrameTVClient(host: "192.0.2.1", transport: tv, timeouts: .init(reply: .milliseconds(150), upload: .milliseconds(150), poll: .milliseconds(5)))
}

@Suite struct FrameTVClientTests {
	@Test("should upload with the method each generation needs", arguments: [("0.97", true), ("1.07", true), ("2.03", false), ("5.0.1.0", false), ("6.0.0.0", false)])
	func upload(version: String, binary: Bool) async throws {
		let tv = FakeTV(.init(version: version))
		let image = try await client(tv).upload(photo)
		#expect(image == ArtImage(id: "MY_F0101", date: "2026:12:30 11:00:00"))
		#expect(await tv.uploadedBytes == [photo])
		#expect(await tv.received.contains("send_image binary") == binary)
		#expect(await tv.current == existing.id)
	}

	@Test("should accept a confirmation that has no request id")
	func confirmationWithoutID() async throws {
		let image = try await client(FakeTV(.init(omitsUploadID: true))).upload(photo)
		#expect(image.id == "MY_F0101")
	}

	@Test("should find an upload the TV stored but never confirmed", arguments: ["0.97", "5.0.1.0"])
	func unconfirmed(version: String) async throws {
		let tv = FakeTV(.init(version: version, confirmsUploads: false))
		#expect(try await client(tv).upload(photo).id == "MY_F0101")
		#expect(await tv.uploadedBytes.count == 1)
	}

	@Test("should look up a confirmed photo again when the first list fails")
	func listFailsOnce() async throws {
		let image = try await client(FakeTV(.init(listsRefusedAfterUpload: 1))).upload(photo)
		#expect(image == ArtImage(id: "MY_F0101", date: "2026:12:30 11:00:00"))
	}

	@Test("should keep the id of a confirmed photo even if the TV never lists it")
	func listKeepsFailing() async throws {
		let image = try await client(FakeTV(.init(listsRefusedAfterUpload: .max))).upload(photo)
		#expect(image == ArtImage(id: "MY_F0101", date: ""))
	}

	@Test("should say that the old version was left when its date is unknown")
	func replaceWithoutDate() async throws {
		let tv = FakeTV(.init(omitsDates: true))
		let client = try client(tv)
		let first = try await client.upload(photo)
		#expect(try await client.replace(first, with: photo).old == .unverified)
		#expect(await tv.images.count == 3)
	}

	@Test("should report an upload that never arrived")
	func lost() async throws {
		let tv = FakeTV(.init(confirmsUploads: false, storesUploads: false))
		await #expect(throws: FrameTVError.uploadNotConfirmed) { try await client(tv).upload(photo) }
	}

	@Test("should report an upload the TV refuses")
	func refused() async throws {
		await #expect(throws: FrameTVError.refused(code: "-9")) { try await client(FakeTV(.init(refusesUploads: true))).upload(photo) }
	}

	@Test("should explain that a silent TV is probably not in Art Mode")
	func silent() async throws {
		await #expect(throws: FrameTVError.notInArtMode) { try await client(FakeTV(.init(answersArtRequests: false))).upload(photo) }
	}

	@Test("should report a TV that denies the connection", arguments: ["ms.channel.unauthorized", "ms.channel.timeOut"])
	func denied(event: String) async throws {
		await #expect(throws: FrameTVError.notAllowed) { try await client(FakeTV(.init(channelEvent: event))).images() }
	}

	@Test("should list each image once")
	func uniqueImages() async throws {
		#expect(try await client(FakeTV()).images() == [existing])
	}

	@Test("should delete an image whose id and date both match")
	func delete() async throws {
		let tv = FakeTV(images: [existing, ArtImage(id: "MY_F0002", date: "2026:01:01 00:00:00")])
		#expect(try await client(tv).delete(ArtImage(id: "MY_F0002", date: "2026:01:01 00:00:00")) == .deleted)
		#expect(await tv.images == [existing])
	}

	@Test("should never delete an image it cannot identify", arguments: [
		(ArtImage(id: "MY_F0001", date: "2026:12:30 11:00:00"), FrameTVClient.DeleteOutcome.differentImage),
		(ArtImage(id: "MY_F0001", date: ""), .unverified),
	])
	func keepsOthers(image: ArtImage, outcome: FrameTVClient.DeleteOutcome) async throws {
		let tv = FakeTV()
		#expect(try await client(tv).delete(image) == outcome)
		#expect(await tv.images == [existing])
		#expect(await !tv.received.contains("delete_image_list"))
	}

	@Test("should never delete Art Store images")
	func keepsArtStore() async throws {
		let store = ArtImage(id: "SAM-S1", date: "2026:01:01 00:00:00")
		let tv = FakeTV(images: [store])
		#expect(try await client(tv).delete(store) == .differentImage)
		#expect(await tv.images == [store])
	}

	@Test("should treat an image that is already gone as done")
	func alreadyGone() async throws {
		#expect(try await client(FakeTV()).delete(ArtImage(id: "MY_F0999", date: "x")) == .alreadyGone)
	}

	@Test("should report a delete that did not happen")
	func deleteIgnored() async throws {
		await #expect(throws: FrameTVError.deleteNotConfirmed) { try await client(FakeTV(.init(ignoresDeletes: true))).delete(existing) }
	}

	@Test("should keep a replaced photo on screen by showing its new version")
	func replaceOnScreen() async throws {
		let tv = FakeTV()
		let (image, old) = try await client(tv).replace(existing, with: photo)
		#expect(old == .deleted)
		#expect(await tv.current == image.id)
		#expect(await tv.images == [image])
	}

	@Test("should leave the screen alone when the replaced photo is not showing")
	func replaceOffScreen() async throws {
		let old = ArtImage(id: "MY_F0002", date: "2026:01:01 00:00:00")
		let tv = FakeTV(images: [existing, old])
		_ = try await client(tv).replace(old, with: photo)
		#expect(await tv.current == existing.id)
		#expect(await tv.images.count == 2)
	}

	@Test("should keep the old version when its replacement fails")
	func replaceFails() async throws {
		let tv = FakeTV(.init(refusesUploads: true))
		await #expect(throws: FrameTVError.refused(code: "-9")) { try await client(tv).replace(existing, with: photo) }
		#expect(await tv.images == [existing])
	}

	@Test("should still return the new image when the old one cannot be deleted")
	func replaceKeepsNewImage() async throws {
		let tv = FakeTV(.init(ignoresDeletes: true))
		let (image, old) = try await client(tv).replace(existing, with: photo)
		#expect(image.id == "MY_F0101" && old == nil)
	}

	@Test("should reject addresses that are not a plain host", arguments: ["", "a b", "1.2.3.4/x", "tv?x=1", "user@host", "http://1.2.3.4", "1.2.3.4:80"])
	func badHost(host: String) {
		#expect(throws: FrameTVError.invalidAddress) { try FrameTVClient(host: host, transport: FakeTV()) }
	}
}
