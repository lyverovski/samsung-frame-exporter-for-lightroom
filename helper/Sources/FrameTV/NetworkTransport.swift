import Foundation
import Network

/// Reaches real TVs over the local network.
public struct NetworkTransport: ArtTransport {
	private let appName: String

	/// - Parameter appName: The name a TV shows for this connection.
	public init(appName: String = "Frame Exporter") {
		self.appName = appName
	}

	public func openChannel(host: String) async throws -> any ArtChannel {
		var components = URLComponents()
		components.scheme = "wss"
		components.host = host
		components.port = 8002
		components.path = "/api/v2/channels/com.samsung.art-app"
		// URLComponents leaves "+" alone, but a TV would read it as a space.
		let name = Data(appName.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "%2B")
		components.percentEncodedQuery = "name=" + name.replacingOccurrences(of: "=", with: "%3D")
		guard let url = components.url else { throw URLError(.badURL) }
		return WebSocketChannel(url: url, host: host)
	}

	public func sendFile(host: String, port: UInt16, secured: Bool, data: Data) async throws {
		guard let port = NWEndpoint.Port(rawValue: port) else { throw URLError(.badURL) }
		let parameters = NWParameters.tcp
		if secured {
			let tls = NWProtocolTLS.Options()
			// TVs use a self-signed certificate. This socket only goes to the TV's own address.
			sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, done in done(true) }, .global())
			parameters.defaultProtocolStack.applicationProtocols.insert(tls, at: 0)
		}
		let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
		defer { connection.cancel() }
		try await withTaskCancellationHandler {
			try await connection.waitUntilReady()
			try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
				connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
					if let error { continuation.resume(throwing: error) } else { continuation.resume() }
				})
			}
		} onCancel: {
			connection.cancel()
		}
	}
}

extension NWConnection {
	/// Starts the connection and returns once it can carry data.
	func waitUntilReady() async throws {
		let states = AsyncStream<NWConnection.State> { continuation in
			stateUpdateHandler = { continuation.yield($0) }
		}
		start(queue: .global())
		for await state in states {
			switch state {
			case .ready: return
			case .failed(let error), .waiting(let error): throw error
			case .cancelled: throw CancellationError()
			default: continue
			}
		}
	}
}

/// A WebSocket to a TV that accepts the TV's self-signed certificate.
private final class WebSocketChannel: ArtChannel {
	private let task: URLSessionWebSocketTask
	private let session: URLSession

	init(url: URL, host: String) {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 60
		configuration.connectionProxyDictionary = [:]
		session = URLSession(configuration: configuration, delegate: TrustOnly(host: host), delegateQueue: nil)
		task = session.webSocketTask(with: url)
		task.maximumMessageSize = 32 * 1024 * 1024
		task.resume()
	}

	func send(_ text: String) async throws { try await task.send(.string(text)) }
	func send(_ data: Data) async throws { try await task.send(.data(data)) }

	func receive() async throws -> ArtChannelMessage {
		switch try await task.receive() {
		case .string(let text): .text(text)
		case .data(let data): .data(data)
		@unknown default: .data(Data())
		}
	}

	func close() {
		task.cancel(with: .normalClosure, reason: nil)
		session.finishTasksAndInvalidate()
	}
}

/// Accepts any certificate from one host and leaves every other check in place.
final class TrustOnly: NSObject, URLSessionDelegate {
	private let host: String

	init(host: String) { self.host = host }

	/// Whether a server is the one to trust. macOS reports host names in lower case.
	func covers(_ other: String) -> Bool { other.lowercased() == host.lowercased() }

	func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
		let space = challenge.protectionSpace
		guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, covers(space.host), let trust = space.serverTrust else {
			return (.performDefaultHandling, nil)
		}
		return (.useCredential, URLCredential(trust: trust))
	}
}
