import Foundation
import Network

/// What a TV says about itself.
public struct FrameTVInfo: Equatable, Sendable {
	public let host: String
	public let name: String
	public let model: String
	public let isFrame: Bool

	/// Decodes a TV's information page, or returns nil if it is something else.
	init?(host: String, json: Data) {
		guard let page = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
			let device = page["device"] as? [String: Any], let model = device["modelName"] as? String
		else { return nil }
		self.host = host
		self.model = model
		// TVs send names HTML-escaped, and some prefix them with "[TV] ".
		var name = device["name"] as? String ?? model
		for (escaped, plain) in [("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
			name = name.replacingOccurrences(of: escaped, with: plain)
		}
		if name.hasPrefix("[TV] ") { name.removeFirst(5) }
		self.name = name.components(separatedBy: .controlCharacters).joined(separator: " ")
		isFrame = String(describing: device["FrameTVSupport"] ?? "") == "true"
	}
}

/// Finds Frame TVs on the local network.
public enum FrameTVFinder {
	/// Reads the information page of the TV at an address.
	/// - Throws: `FrameTVError.unreachable` if nothing there answers like a Samsung TV.
	public static func info(host: String) async throws -> FrameTVInfo {
		try await info(host: host, port: 8001, limit: 8)
	}

	/// - Parameter limit: Seconds allowed for the whole reply, so a device that trickles data cannot stall a search.
	static func info(host: String, port: Int, limit: TimeInterval) async throws -> FrameTVInfo {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 4
		configuration.timeoutIntervalForResource = limit
		configuration.connectionProxyDictionary = [:]
		let session = URLSession(configuration: configuration)
		defer { session.finishTasksAndInvalidate() }
		guard let url = URL(string: "http://\(host):\(port)/api/v2/"), let (data, _) = try? await session.data(from: url),
			let info = FrameTVInfo(host: host, json: data)
		else { throw FrameTVError.unreachable }
		return info
	}

	/// Looks for TVs that advertise AirPlay, which avoids needing Apple's multicast entitlement on iOS.
	/// - Parameter duration: How long to listen.
	/// - Returns: The Frame TVs that answered, sorted by name.
	public static func find(for duration: Duration = .seconds(4)) async -> [FrameTVInfo] {
		let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_airplay._tcp", domain: nil), using: .tcp)
		browser.start(queue: .global())
		try? await Task.sleep(for: duration)
		let endpoints = browser.browseResults.filter { result in
			guard case .bonjour(let record) = result.metadata, let maker = record["manufacturer"] else { return true }
			return maker.localizedCaseInsensitiveContains("samsung")
		}.map(\.endpoint)
		browser.cancel()

		return await withTaskGroup(of: FrameTVInfo?.self) { group in
			for endpoint in endpoints {
				group.addTask {
					guard let host = await address(of: endpoint), let info = try? await info(host: host), info.isFrame else { return nil }
					return info
				}
			}
			var found: [String: FrameTVInfo] = [:]
			for await case let info? in group { found[info.host] = info }
			return found.values.sorted { ($0.name, $0.host) < ($1.name, $1.host) }
		}
	}

	/// Connects briefly to a Bonjour service to learn its IPv4 address.
	private static func address(of endpoint: NWEndpoint) async -> String? {
		let parameters = NWParameters.tcp
		(parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
		let connection = NWConnection(to: endpoint, using: parameters)
		defer { connection.cancel() }
		let limit = Task {
			try await Task.sleep(for: .seconds(4))
			connection.cancel()
		}
		defer { limit.cancel() }
		guard (try? await connection.waitUntilReady()) != nil,
			case .hostPort(.ipv4(let address), _) = connection.currentPath?.remoteEndpoint
		else { return nil }
		// The description can end in an interface name, such as "192.0.2.1%en0".
		return address.debugDescription.split(separator: "%").first.map(String.init)
	}
}
