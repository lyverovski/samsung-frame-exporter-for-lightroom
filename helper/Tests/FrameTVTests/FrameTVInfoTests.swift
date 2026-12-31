import Foundation
import Network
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

	@Test("should give up on a device that answers too slowly", .timeLimit(.minutes(1)))
	func slowDevice() async throws {
		let device = try DrippingServer()
		defer { device.stop() }
		let port = try await device.start()
		let started = ContinuousClock.now
		await #expect(throws: FrameTVError.unreachable) { try await FrameTVFinder.info(host: "127.0.0.1", port: port, limit: 1) }
		#expect(ContinuousClock.now - started < .seconds(5))
	}

	@Test("should trust only the TV's own host, however it is capitalised")
	func trustedHost() {
		let trust = TrustOnly(host: "Frame.local")
		#expect(trust.covers("frame.local") && trust.covers("Frame.local"))
		#expect(!trust.covers("other.local") && !trust.covers("frame.local.example"))
	}
}

/// A server on this Mac that sends one byte at a time for about ten seconds.
private final class DrippingServer: Sendable {
	private let listener: NWListener

	init() throws {
		let parameters = NWParameters.tcp
		parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
		listener = try NWListener(using: parameters)
	}

	func start() async throws -> Int {
		listener.newConnectionHandler = { connection in
			connection.start(queue: .global())
			connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: 9999\r\n\r\n".utf8), completion: .idempotent)
			Task {
				for _ in 0..<50 {
					try await Task.sleep(for: .milliseconds(200))
					connection.send(content: Data(" ".utf8), completion: .idempotent)
				}
				connection.cancel()
			}
		}
		let states = AsyncStream<NWListener.State> { continuation in
			listener.stateUpdateHandler = { continuation.yield($0) }
		}
		listener.start(queue: .global())
		for await state in states {
			if case .ready = state { break }
			if case .failed(let error) = state { throw error }
		}
		return Int(listener.port?.rawValue ?? 0)
	}

	func stop() { listener.cancel() }
}
