import Foundation
import FrameFitCore
import FrameTV

// Results are single tab-separated lines on standard output, for the plugin to read.
// Failures are plain sentences on standard error, for people to read.

let usage = """
	Usage:
	  frame-tv find                                    name, model and address of each Frame
	  frame-tv check <host>                            name, model and art version of one Frame
	  frame-tv send <host> <photo.jpg>                 new image's id and date
	  frame-tv replace <host> <photo.jpg> <id> <date>  new image's id and date, and the old one's fate
	  frame-tv delete <host> <id> <date>               deleted, gone, different or unverified
	"""

func fail(_ message: String, code: Int32) -> Never {
	FileHandle.standardError.write(Data((message + "\n").utf8))
	exit(code)
}

func report(_ fields: String...) {
	print(fields.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t"))
}

/// Reads a photo, refusing anything that is not exactly the TV's size.
func photo(at path: String) throws -> Data {
	let url = URL(fileURLWithPath: path)
	try FrameFitter.verify(url)
	return try Data(contentsOf: url)
}

let arguments = Array(CommandLine.arguments.dropFirst())
do {
	switch (arguments.first, arguments.count) {
	case ("find", 1):
		for tv in await FrameTVFinder.find() { report(tv.name, tv.model, tv.host) }
	case ("check", 2):
		let client = try FrameTVClient(host: arguments[1])
		let info = try await FrameTVFinder.info(host: arguments[1])
		let version = try await client.artVersion()
		await client.close()
		report(info.name, info.model, version)
	case ("send", 3):
		let client = try FrameTVClient(host: arguments[1])
		let image = try await client.upload(photo(at: arguments[2]))
		await client.close()
		report(image.id, image.date)
	case ("replace", 5):
		let client = try FrameTVClient(host: arguments[1])
		let result = try await client.replace(ArtImage(id: arguments[3], date: arguments[4]), with: photo(at: arguments[2]))
		await client.close()
		report(result.image.id, result.image.date, result.old?.rawValue ?? "failed")
	case ("delete", 4):
		let client = try FrameTVClient(host: arguments[1])
		let outcome = try await client.delete(ArtImage(id: arguments[2], date: arguments[3]))
		await client.close()
		report(outcome.rawValue)
	default:
		fail(usage, code: 2)
	}
} catch {
	fail(error.localizedDescription, code: 1)
}
