import Foundation
import FrameFitCore

/// Prints a message to standard error and exits.
func fail(_ message: String, code: Int32) -> Never {
	FileHandle.standardError.write(Data((message + "\n").utf8))
	exit(code)
}

let arguments = CommandLine.arguments
guard arguments.count == 4, let border = BorderChoice(rawValue: arguments[1]) else {
	let choices = BorderChoice.allCases.map(\.rawValue).joined(separator: "|")
	fail("Usage: frame-fit <\(choices)> <input image> <output.jpg>", code: 2)
}

do {
	let result = try FrameFitter.process(
		input: URL(fileURLWithPath: arguments[2]),
		output: URL(fileURLWithPath: arguments[3]),
		border: border
	)
	print("ok border=\(result.border.rawValue) mode=\(result.mode.rawValue)")
} catch {
	fail(error.localizedDescription, code: 1)
}
