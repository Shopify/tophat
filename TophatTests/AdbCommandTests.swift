import Foundation
import Testing
import ShellKit
@testable import AndroidDeviceKit

struct AdbCommandTests {
	@Test(arguments: [
		"com.example/.Main",
		"com.example/.Outer$Inner",
		"com.example/.Main;echo injected",
		"com.example/.Main$(echo injected)",
		"com.example/.Main`echo injected`",
		"com.example/.Main|echo injected",
		"com.example/.Main&echo injected",
		"com.example/.Main>/dev/null",
		"com.example/.Main\necho injected",
		"com.example/.Main';echo injected;'",
		"com.example/.Main --user 0"
	])
	func deviceShellReadsValueAsOneWord(value: String) throws {
		let serial = "emulator-5554"
		let commands: [(AdbCommand, [String])] = [
			(.launch(serial: serial, componentName: value, arguments: []), ["am", "start", "-n", value]),
			(.launch(serial: serial, componentName: value, arguments: [value]), ["am", "start", "-n", value, "--esa", "TOPHAT_ARGUMENTS", value]),
			(.getProp(serial: serial, property: value), ["getprop", value]),
			(.resolveActivity(serial: serial, packageName: value), ["pm", "resolve-activity", "--brief", value]),
			(.packagePath(serial: serial, packageName: value), ["pm", "path", value])
		]

		for (command, expectedWords) in commands {
			#expect(try wordsReadByDeviceShell(from: command) == expectedWords)
		}
	}

	/// The words that the shell of the device reads from a command.
	private func wordsReadByDeviceShell(from command: AdbCommand) throws -> [String] {
		let output = try run(command: FakeAdb(arguments: command.arguments))

		return output.split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
	}
}

/// Stands in for `adb -s <serial> shell`, which joins the arguments that follow with spaces and has the device parse the result with `sh -c`.
private struct FakeAdb: ShellCommand {
	let arguments: [ShellArgument]

	var executable: Executable {
		.url(URL(filePath: "/bin/sh"))
	}

	init(arguments: [ShellArgument]) {
		self.arguments = ["-c", #"shift 3; sh -c "printf '%s\0' $*""#, "adb"] + arguments
	}
}
