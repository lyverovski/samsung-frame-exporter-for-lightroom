import Foundation

/// An image stored on a TV. The date guards against a TV reusing an ID for another image.
public struct ArtImage: Equatable, Hashable, Sendable {
	public let id: String
	public let date: String

	public init(id: String, date: String) {
		self.id = id
		self.date = date
	}
}

/// Reasons a TV operation failed, worded for the person using it.
public enum FrameTVError: Error, Equatable, LocalizedError {
	case invalidAddress
	case unreachable
	case notAllowed
	case notInArtMode
	case refused(code: String)
	case unexpectedReply
	case uploadNotConfirmed
	case deleteNotConfirmed

	public var errorDescription: String? {
		switch self {
		case .invalidAddress: "That is not a valid TV address."
		case .unreachable: "Could not reach the TV. Check that it is on, that its address is right, and that local network access is allowed in System Settings > Privacy & Security > Local Network."
		case .notAllowed: "The TV did not allow the connection. Check its screen for a prompt, or its settings for blocked devices."
		case .notInArtMode: "The TV did not answer. Put it in Art Mode and try again."
		case .refused(let code): "The TV refused the request (error \(code))."
		case .unexpectedReply: "The TV sent a reply this version does not understand."
		case .uploadNotConfirmed: "The TV did not confirm the photo, and it is not in the TV's list."
		case .deleteNotConfirmed: "The TV did not delete the old photo."
		}
	}
}

/// A decoded message from the art channel. Values that are not strings are kept as JSON text.
struct ArtReply: Sendable {
	let fields: [String: String]

	var event: String { fields["event"] ?? "" }
	var requestID: String? { fields["request_id"] ?? fields["id"] }

	/// Decodes a JSON object, or returns nil if the text is not one.
	init?(json: String) {
		guard let object = Self.object(json) else { return nil }
		fields = object.compactMapValues { value in
			if let text = value as? String { return text }
			if let number = value as? NSNumber { return number.stringValue }
			guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
			return String(decoding: data, as: UTF8.self)
		}
	}

	/// The images in a `get_content_list` reply, without the repeats TVs add for each category.
	var images: [ArtImage]? {
		guard let text = fields["content_list"], let list = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] else { return nil }
		var seen = Set<String>()
		return list.compactMap { item in
			guard let id = item["content_id"] as? String, seen.insert(id).inserted else { return nil }
			return ArtImage(id: id, date: item["image_date"] as? String ?? "")
		}
	}

	private static func object(_ json: String) -> [String: Any]? {
		try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
	}
}

/// Builds the messages the art channel expects.
enum ArtRequest {
	/// Wraps a request in the TV's channel envelope.
	static func envelope(_ request: [String: Any]) throws -> Data {
		let inner = try JSONSerialization.data(withJSONObject: request)
		return try JSONSerialization.data(withJSONObject: [
			"method": "ms.channel.emit",
			"params": ["event": "art_app_request", "to": "host", "data": String(decoding: inner, as: UTF8.self)],
		] as [String: Any])
	}

	/// The single binary message 2017 and 2018 TVs take: 2-byte length, header, JPEG.
	static func binaryUpload(id: String, jpeg: Data) throws -> Data {
		let header = try envelope(["request": "send_image", "file_type": "JPEG", "matte_id": "none", "id": id])
		return bigEndian(UInt16(header.count)) + header + jpeg
	}

	/// What newer TVs read from their file socket: 4-byte length, header, JPEG.
	static func socketUpload(key: String, jpeg: Data) throws -> Data {
		let header = try JSONSerialization.data(withJSONObject: [
			"num": 0, "total": 1, "fileLength": jpeg.count, "fileName": "dummy", "fileType": "jpg", "secKey": key, "version": "0.0.1",
		] as [String: Any])
		return bigEndian(UInt32(header.count)) + header + jpeg
	}

	private static func bigEndian<T: FixedWidthInteger>(_ value: T) -> Data {
		withUnsafeBytes(of: value.bigEndian) { Data($0) }
	}
}
