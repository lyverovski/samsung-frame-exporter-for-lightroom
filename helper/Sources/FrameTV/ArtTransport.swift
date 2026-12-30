import Foundation

/// A message received from a TV.
public enum ArtChannelMessage: Sendable {
	case text(String)
	case data(Data)
}

/// An open art channel. `close` must make a pending `receive` fail.
public protocol ArtChannel: Sendable {
	func send(_ text: String) async throws
	func send(_ data: Data) async throws
	func receive() async throws -> ArtChannelMessage
	func close()
}

/// Opens connections to a TV. Tests replace it with a simulated one.
public protocol ArtTransport: Sendable {
	/// Opens the art channel, without waiting for the TV to say it is ready.
	func openChannel(host: String) async throws -> any ArtChannel
	/// Sends a file to the one-off socket a newer TV offers for an upload.
	func sendFile(host: String, port: UInt16, secured: Bool, data: Data) async throws
}
