import Foundation
@testable import FrameTV

/// A simulated Frame that speaks both generations of the art protocol.
actor FakeTV: ArtTransport {
	struct Options: Sendable {
		var version = "5.0.1.0"
		var answersArtRequests = true
		var confirmsUploads = true
		var storesUploads = true
		var refusesUploads = false
		var ignoresDeletes = false
		var channelEvent = "ms.channel.ready"
		var omitsUploadID = false
		/// How many image lists to refuse once a photo has been stored.
		var listsRefusedAfterUpload = 0
		var omitsDates = false
	}

	private let options: Options
	private(set) var images: [ArtImage]
	private(set) var current: String
	private(set) var received: [String] = []
	private(set) var uploadedBytes: [Data] = []
	private(set) var connections = 0
	private var pendingUpload: (id: String, channel: FakeChannel)?
	private var nextNumber = 100
	private var listsRefused = 0

	init(_ options: Options = Options(), images: [ArtImage] = [ArtImage(id: "MY_F0001", date: "2020:01:01 00:00:00")]) {
		self.options = options
		self.images = images
		current = images.first?.id ?? ""
	}

	var isLegacy: Bool { options.version.hasPrefix("0.") || options.version.hasPrefix("1.") }

	func openChannel(host: String) async throws -> any ArtChannel {
		connections += 1
		let channel = FakeChannel(tv: self)
		channel.push(#"{"event":"ms.channel.connect","data":{"id":"x"}}"#)
		channel.push(#"{"event":"ms.channel.clientConnect","data":{}}"#)
		channel.push(#"{"event":"\#(options.channelEvent)"}"#)
		return channel
	}

	func sendFile(host: String, port: UInt16, secured: Bool, data: Data) async throws {
		guard port == 5555, secured, let (id, channel) = pendingUpload else { throw URLError(.badURL) }
		let length = data.prefix(4).reduce(0) { $0 << 8 | Int($1) }
		let header = try JSONSerialization.jsonObject(with: data.dropFirst(4).prefix(length)) as? [String: Any]
		let file = Data(data.dropFirst(4 + length))
		guard header?["secKey"] as? String == "KEY", header?["fileLength"] as? Int == file.count else { throw URLError(.cannotParseResponse) }
		finishUpload(file, id: id, on: channel)
	}

	func handle(_ text: String, on channel: FakeChannel) {
		guard let request = Self.payload(of: Data(text.utf8)), let name = request["request"] as? String, let id = request["id"] as? String else { return }
		received.append(name)
		guard options.answersArtRequests else { return }
		switch name {
		case "api_version":
			isLegacy ? fail(id, on: channel) : reply(["event": "api_version", "version": options.version], id, channel)
		case "get_api_version":
			reply(["event": "api_version", "version": options.version], id, channel)
		case "get_artmode_status":
			reply(["event": "artmode_status", "value": "on"], id, channel)
		case "get_current_artwork":
			reply(["event": "current_artwork", "content_id": current], id, channel)
		case "get_content_list":
			if !uploadedBytes.isEmpty, listsRefused < options.listsRefusedAfterUpload {
				listsRefused += 1
				return fail(id, on: channel)
			}
			// Real TVs repeat images that are in several categories.
			let list = (images + images.prefix(1)).map { ["content_id": $0.id, "image_date": options.omitsDates ? "" : $0.date, "category_id": "MY-C0002"] }
			let text = String(decoding: try! JSONSerialization.data(withJSONObject: list), as: UTF8.self)
			reply(["event": "content_list", "content_list": text], id, channel)
		case "send_image":
			if options.refusesUploads { return fail(id, on: channel) }
			pendingUpload = (id, channel)
			reply(["event": "ready_to_use", "conn_info": #"{"ip":"1.2.3.4","port":"5555","key":"KEY","secured":true}"#], id, channel)
		case "select_image":
			current = request["content_id"] as? String ?? ""
		case "delete_image_list":
			let ids = (request["content_id_list"] as? [[String: String]] ?? []).compactMap { $0["content_id"] }
			if !options.ignoresDeletes { images.removeAll { ids.contains($0.id) } }
		default: break
		}
	}

	func handle(_ data: Data, on channel: FakeChannel) {
		let length = Int(data[data.startIndex]) << 8 | Int(data[data.startIndex + 1])
		guard isLegacy, let request = Self.payload(of: data.dropFirst(2).prefix(length)), request["request"] as? String == "send_image",
			request["file_type"] as? String == "JPEG", request["matte_id"] as? String == "none", let id = request["id"] as? String else { return }
		received.append("send_image binary")
		finishUpload(Data(data.dropFirst(2 + length)), id: id, on: channel)
	}

	private func finishUpload(_ file: Data, id: String, on channel: FakeChannel) {
		nextNumber += 1
		let image = ArtImage(id: "MY_F0\(nextNumber)", date: "2026:12:30 11:00:00")
		uploadedBytes.append(file)
		if options.storesUploads { images.append(image) }
		if options.confirmsUploads { reply(["event": "image_added", "content_id": image.id], options.omitsUploadID ? nil : id, channel) }
	}

	private func reply(_ fields: [String: String], _ id: String?, _ channel: FakeChannel) {
		var fields = fields
		if let id { fields[isLegacy ? "id" : "request_id"] = id }
		let data = String(decoding: try! JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
		let message = try! JSONSerialization.data(withJSONObject: ["event": "d2d_service_message", "data": data])
		channel.push(#"{"event":"d2d_service_message","data":"{\"event\":\"unrelated\",\"id\":\"other\"}"}"#)
		channel.push(String(decoding: message, as: UTF8.self))
	}

	private func fail(_ id: String, on channel: FakeChannel) {
		reply(["event": "error", "error_code": "-9"], id, channel)
	}

	private static func payload(of data: Data) -> [String: Any]? {
		guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any], message["method"] as? String == "ms.channel.emit",
			let params = message["params"] as? [String: Any], params["event"] as? String == "art_app_request", params["to"] as? String == "host",
			let inner = params["data"] as? String else { return nil }
		return try? JSONSerialization.jsonObject(with: Data(inner.utf8)) as? [String: Any]
	}
}

final class FakeChannel: ArtChannel {
	private let tv: FakeTV
	private let stream: AsyncThrowingStream<ArtChannelMessage, any Error>
	private let continuation: AsyncThrowingStream<ArtChannelMessage, any Error>.Continuation

	init(tv: FakeTV) {
		self.tv = tv
		(stream, continuation) = AsyncThrowingStream.makeStream()
	}

	func push(_ text: String) { continuation.yield(.text(text)) }
	func send(_ text: String) async throws { await tv.handle(text, on: self) }
	func send(_ data: Data) async throws { await tv.handle(data, on: self) }
	func close() { continuation.finish(throwing: URLError(.cancelled)) }
	func receive() async throws -> ArtChannelMessage {
		for try await message in stream { return message }
		throw URLError(.networkConnectionLost)
	}
}
