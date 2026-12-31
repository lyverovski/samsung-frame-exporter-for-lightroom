import Foundation

/// Adds, replaces and removes photos in one Frame TV's Art Mode.
public actor FrameTVClient {
	/// How long to wait for the TV.
	public struct Timeouts: Sendable {
		let reply: Duration
		let upload: Duration
		let poll: Duration

		public init(reply: Duration = .seconds(10), upload: Duration = .seconds(45), poll: Duration = .seconds(1)) {
			self.reply = reply
			self.upload = upload
			self.poll = poll
		}
	}

	/// What happened to an image that was to be deleted.
	public enum DeleteOutcome: String, Sendable {
		case deleted
		case alreadyGone = "gone"
		/// The TV's image is not the one that was uploaded, so it was left alone.
		case differentImage = "different"
		/// The upload date was never learned, so the image could not be identified and was left alone.
		case unverified
	}

	private struct TimedOut: Error {}

	private let host: String
	private let transport: any ArtTransport
	private let timeouts: Timeouts
	private var channel: (any ArtChannel)?
	private var version: String?

	/// - Parameters:
	///   - host: The TV's IP address or host name, without a scheme, port or path.
	///   - transport: How to reach the TV.
	///   - timeouts: How long to wait for replies.
	/// - Throws: `FrameTVError.invalidAddress` if the host is not a plain address.
	public init(host: String, transport: any ArtTransport = NetworkTransport(), timeouts: Timeouts = Timeouts()) throws {
		guard host.wholeMatch(of: /[A-Za-z0-9]([A-Za-z0-9.\-]*[A-Za-z0-9])?/) != nil else { throw FrameTVError.invalidAddress }
		self.host = host
		self.transport = transport
		self.timeouts = timeouts
	}

	/// Ends the connection. The next request opens a new one.
	public func close() {
		channel?.close()
		channel = nil
	}

	/// Reads the TV's art software version.
	public func artVersion() async throws -> String {
		if let version { return version }
		let reply: ArtReply
		do {
			reply = try await request("api_version")
		} catch FrameTVError.refused {
			// Older TVs refuse the newer request at once.
			reply = try await request("get_api_version")
		}
		guard let found = reply.fields["version"] else { throw FrameTVError.unexpectedReply }
		version = found
		return found
	}

	/// Lists the images on the TV, each once.
	public func images() async throws -> [ArtImage] {
		guard let images = try await request("get_content_list", ["category": NSNull()]).images else { throw FrameTVError.unexpectedReply }
		return images
	}

	/// Uploads a photo without showing it.
	/// - Parameter jpeg: A finished 3840 x 2160 JPEG.
	/// - Returns: The stored image, to keep for replacing or deleting it later. Its date is empty if the TV never gave one.
	/// - Throws: `FrameTVError`, but never once the TV has confirmed the photo.
	public func upload(_ jpeg: Data) async throws -> ArtImage {
		let isLegacy = (Int(try await artVersion().prefix { $0 != "." }) ?? 2) < 2
		let before = Set(try await images().map(\.id))
		let id: String
		do {
			id = isLegacy ? try await uploadBinary(jpeg) : try await uploadOverSocket(jpeg)
		} catch let error as FrameTVError where error != .notInArtMode && error != .unreachable {
			throw error
		} catch {
			// The TV may have stored the photo without confirming it, so look before giving up.
			close()
			let added = try await find { images in
				let new = images.filter { !before.contains($0.id) }
				return new.count == 1 ? new[0] : nil
			}
			guard let added else { throw FrameTVError.uploadNotConfirmed }
			return added
		}
		return await confirmed(id)
	}

	/// Uploads a new version of a photo, then deletes the old one.
	/// If the old version is on screen, the new one is shown in its place.
	/// - Returns: The new image, and what happened to the old one, or nil if deleting it failed.
	/// - Throws: `FrameTVError` if the upload failed, in which case the old version is untouched.
	public func replace(_ old: ArtImage, with jpeg: Data) async throws -> (image: ArtImage, old: DeleteOutcome?) {
		let image = try await upload(jpeg)
		// From here on the new image exists and must be returned, whatever happens to the old one.
		do {
			if try await images().contains(old), try await request("get_current_artwork").fields["content_id"] == old.id {
				try await send("select_image", ["content_id": image.id, "category_id": NSNull(), "show": true])
			}
			return (image, try await delete(old))
		} catch {
			return (image, nil)
		}
	}

	/// Deletes an image, only if it is certainly the one that was uploaded.
	/// - Throws: `FrameTVError.deleteNotConfirmed` if the TV still lists it afterwards.
	public func delete(_ image: ArtImage) async throws -> DeleteOutcome {
		guard let stored = try await images().first(where: { $0.id == image.id }) else { return .alreadyGone }
		guard !image.date.isEmpty else { return .unverified }
		// "MY" marks the owner's own photos; anything else came from the Art Store.
		guard image.id.hasPrefix("MY"), stored == image else { return .differentImage }
		try await send("delete_image_list", ["content_id_list": [["content_id": image.id]]])
		// Some TVs send no reply to a delete, so check the list instead.
		guard try await find({ $0.contains(image) ? nil : true }) != nil else { throw FrameTVError.deleteNotConfirmed }
		return .deleted
	}

	// MARK: - Uploading

	private func uploadBinary(_ jpeg: Data) async throws -> String {
		let id = UUID().uuidString.lowercased()
		let message = try ArtRequest.binaryUpload(id: id, jpeg: jpeg)
		let channel = try await openChannel()
		let reply = try await withTimeout(timeouts.upload, on: channel) {
			try await channel.send(message)
			return try await Self.reply(to: id, event: "image_added", on: channel)
		}
		return try contentID(reply)
	}

	private func uploadOverSocket(_ jpeg: Data) async throws -> String {
		let id = UUID().uuidString.lowercased()
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
		let offer = try await request("send_image", [
			"file_type": "jpg", "file_size": jpeg.count, "image_date": formatter.string(from: Date()),
			"matte_id": "none", "portrait_matte_id": "none",
			"conn_info": ["d2d_mode": "socket", "connection_id": Int(UInt32.random(in: 0...UInt32.max)), "id": id] as [String: Any],
		], id: id, event: "ready_to_use")
		guard let connection = offer.fields["conn_info"].flatMap(ArtReply.init(json:))?.fields,
			let port = connection["port"].flatMap(UInt16.init), let key = connection["key"]
		else { throw FrameTVError.unexpectedReply }

		let secured = ["true", "1"].contains(connection["secured"]?.lowercased())
		let data = try ArtRequest.socketUpload(key: key, jpeg: jpeg)
		let (channel, transport, host) = (try await openChannel(), transport, host)
		let reply = try await withTimeout(timeouts.upload, on: channel) {
			try await transport.sendFile(host: host, port: port, secured: secured, data: data)
			return try await Self.reply(to: id, event: "image_added", on: channel)
		}
		return try contentID(reply)
	}

	/// Looks up the date of a photo the TV has confirmed, reconnecting once if that fails.
	/// Never throws, because losing the ID would leave an image on the TV that nothing can remove.
	private func confirmed(_ id: String) async -> ArtImage {
		for _ in 0..<2 {
			do {
				return try await find { $0.first { $0.id == id && !$0.date.isEmpty } } ?? ArtImage(id: id, date: "")
			} catch {
				close()
			}
		}
		return ArtImage(id: id, date: "")
	}

	private func contentID(_ reply: ArtReply) throws -> String {
		guard let id = reply.fields["content_id"] else { throw FrameTVError.unexpectedReply }
		return id
	}

	/// Reads the image list up to five times, until `match` returns something.
	private func find<T: Sendable>(_ match: ([ArtImage]) -> T?) async throws -> T? {
		for attempt in 0..<5 {
			if attempt > 0 { try await Task.sleep(for: timeouts.poll) }
			if let found = match(try await images()) { return found }
		}
		return nil
	}

	// MARK: - Requests

	private func send(_ name: String, _ fields: [String: Any] = [:], id: String = UUID().uuidString.lowercased()) async throws {
		// Older TVs read `id` and newer ones `request_id`.
		let request = fields.merging(["request": name, "id": id, "request_id": id]) { $1 }
		let text = String(decoding: try ArtRequest.envelope(request), as: UTF8.self)
		let channel = try await openChannel()
		do {
			try await channel.send(text)
		} catch {
			close()
			throw FrameTVError.unreachable
		}
	}

	private func request(_ name: String, _ fields: [String: Any] = [:], id: String = UUID().uuidString.lowercased(), event: String? = nil) async throws -> ArtReply {
		try await send(name, fields, id: id)
		let channel = try await openChannel()
		do {
			return try await withTimeout(timeouts.reply, on: channel) { try await Self.reply(to: id, event: event, on: channel) }
		} catch let error as FrameTVError {
			throw error
		} catch is TimedOut {
			throw FrameTVError.notInArtMode
		} catch {
			close()
			throw FrameTVError.unreachable
		}
	}

	private func openChannel() async throws -> any ArtChannel {
		if let channel { return channel }
		let opened: any ArtChannel
		do {
			opened = try await transport.openChannel(host: host)
		} catch {
			throw FrameTVError.unreachable
		}
		channel = opened
		do {
			try await withTimeout(timeouts.reply, on: opened) {
				while true {
					switch try await Self.next(on: opened)?.event {
					case "ms.channel.ready": return
					case "ms.channel.unauthorized", "ms.channel.timeOut": throw FrameTVError.notAllowed
					default: continue
					}
				}
			}
		} catch {
			close()
			throw switch error {
			case let error as FrameTVError: error
			case is TimedOut: FrameTVError.notInArtMode
			default: FrameTVError.unreachable
			}
		}
		return opened
	}

	/// Waits for the reply to one request, ignoring everything else the TV sends.
	private static func reply(to id: String, event: String?, on channel: any ArtChannel) async throws -> ArtReply {
		while true {
			guard let message = try await next(on: channel), message.event == "d2d_service_message",
				let reply = message.fields["data"].flatMap(ArtReply.init(json:))
			else { continue }
			// Some TVs leave the id out of `image_added`.
			let isMatch = reply.requestID == id || (reply.requestID == nil && event != nil && reply.event == event)
			guard isMatch else { continue }
			if reply.event == "error" { throw FrameTVError.refused(code: reply.fields["error_code"] ?? "unknown") }
			if event == nil || reply.event == event { return reply }
		}
	}

	private static func next(on channel: any ArtChannel) async throws -> ArtReply? {
		guard case .text(let text) = try await channel.receive() else { return nil }
		return ArtReply(json: text)
	}

	/// Runs an operation, closing the channel if it takes too long. Closing is what
	/// makes a stuck `receive` return, so the connection cannot be reused after a timeout.
	private func withTimeout<T: Sendable>(_ limit: Duration, on channel: any ArtChannel, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
		do {
			return try await withThrowingTaskGroup(of: T.self) { group in
				group.addTask(operation: operation)
				group.addTask {
					try await Task.sleep(for: limit)
					throw TimedOut()
				}
				defer { group.cancelAll() }
				do {
					guard let result = try await group.next() else { throw TimedOut() }
					return result
				} catch {
					if error is TimedOut { channel.close() }
					throw error
				}
			}
		} catch {
			if error is TimedOut { close() }
			throw error
		}
	}
}
