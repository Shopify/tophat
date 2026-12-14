import Foundation
import Testing
import ShellKit
@testable import AndroidDeviceKit

struct AdbCommandTests {
	private static let hostileComponentNames = [
		"com.example/.Main;touch marker",
		"com.example/.Main$(touch marker)",
		"com.example/.Main`touch marker`",
		"com.example/.Main|touch marker",
		"com.example/.Main&touch marker",
		"com.example/.Main>marker",
		"com.example/.Main\ntouch marker",
		"com.example/.Main';touch marker;'",
		"com.example/.Main --user 0"
	]

	@Test(arguments: hostileComponentNames)
	func deviceShellReadsComponentNameAsOneWord(componentName: String) throws {
		let directory = try makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }

		let command = AdbCommand.launch(serial: "emulator-5554", componentName: componentName, arguments: ["one", "two"])
		let words = try wordsReadByDeviceShell(from: command, in: directory)

		#expect(words == ["am", "start", "-n", componentName, "--esa", "TOPHAT_ARGUMENTS", "one,two"])
		#expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
	}

	@Test func deviceShellReadsOtherCommandsUnchanged() throws {
		let directory = try makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }

		let serial = "emulator-5554"
		let commands: [(AdbCommand, [String])] = [
			(.launch(serial: serial, componentName: "com.example/.Main", arguments: []), ["am", "start", "-n", "com.example/.Main"]),
			(.getProp(serial: serial, property: "sys.boot_completed"), ["getprop", "sys.boot_completed"]),
			(.resolveActivity(serial: serial, packageName: "com.example"), ["pm", "resolve-activity", "--brief", "com.example"]),
			(.packagePath(serial: serial, packageName: "com.example"), ["pm", "path", "com.example"])
		]

		for (command, expectedWords) in commands {
			#expect(try wordsReadByDeviceShell(from: command, in: directory) == expectedWords)
		}
	}

	@Test(arguments: hostileComponentNames + ["", "No activity found", "com.example", "com.example/", "/.Main", "com.example/.Main/extra"])
	func rejectsInvalidComponentNames(componentName: String) {
		#expect(!componentName.isComponentName)
		#expect(throws: AdbError.invalidComponentName) {
			try Adb.launch(serial: "emulator-5554", componentName: componentName, arguments: [])
		}
	}

	@Test(arguments: [
		"com.example/.MainActivity",
		"com.example/com.example.ui.MainActivity",
		"com.example_app.debug/.Main_Activity2",
		"com.example/.Outer$Inner"
	])
	func acceptsValidComponentNames(componentName: String) {
		#expect(componentName.isComponentName)
	}

	/// The words that the shell of the device reads from a command.
	///
	/// `adb` joins the arguments that follow `shell` with spaces, and the device parses the result with `sh -c`.
	private func wordsReadByDeviceShell(from command: AdbCommand, in directory: URL) throws -> [String] {
		let arguments = command.arguments.map { argument in
			switch argument {
				case .safe(let value), .unsafe(let value):
					return value
			}
		}

		let shellIndex = try #require(arguments.firstIndex(of: "shell"))
		let deviceCommand = arguments[(shellIndex + 1)...].joined(separator: " ")

		let process = Process()
		let output = Pipe()
		process.executableURL = URL(filePath: "/bin/sh")
		process.arguments = ["-c", "printf '%s\\0' \(deviceCommand)"]
		process.currentDirectoryURL = directory
		process.standardOutput = output
		process.standardError = Pipe()

		try process.run()
		let data = output.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()

		return data.split(separator: 0, omittingEmptySubsequences: false).dropLast().map { String(decoding: $0, as: UTF8.self) }
	}

	private func makeDirectory() throws -> URL {
		let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		return directory
	}
}
