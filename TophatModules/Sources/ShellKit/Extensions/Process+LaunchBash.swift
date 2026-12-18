//
//  Process+LaunchBash.swift
//  ShellKit
//
//  Created by Lukas Romsicki on 2022-11-22.
//  Copyright © 2022 Shopify. All rights reserved.
//
//  Based on the implementation of ShellOut:
//  https://github.com/JohnSundell/ShellOut/blob/d3db50b62a86b18f88f5de38cae5f3d80617d555/Sources/ShellOut.swift
//

import Foundation

public typealias StandardOutputHandler = @Sendable (String) -> Void
public typealias StandardErrorHandler = @Sendable (String) -> Void

extension Process {
	@discardableResult func launchBash(
		command: String,
		timeout: TimeInterval? = nil,
		standardOutputHandler: StandardOutputHandler? = nil,
		standardErrorHandler: StandardErrorHandler? = nil
	) throws -> String {
		launchPath = "/bin/bash"
		arguments = ["-c", command]

		let outputReader = PipeReader(handler: standardOutputHandler)
		standardOutput = outputReader.pipe

		let errorReader = PipeReader(handler: standardErrorHandler)
		standardError = errorReader.pipe

		launch()

		if let timeout {
			let process = self
			DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
				if process.isRunning {
					process.terminate()
				}
			}
		}

		waitUntilExit()

		let outputData = outputReader.finishReading()
		let errorData = errorReader.finishReading()

		if terminationStatus != 0 {
			throw ShellError(
				terminationStatus: terminationStatus,
				errorData: errorData,
				outputData: outputData
			)
		}

		return outputData.utf8String
	}
}

private final class PipeReader: @unchecked Sendable {
	let pipe = Pipe()

	private let lock = NSLock()
	private var data = Data()
	private var isClosed = false
	private let handler: (@Sendable (String) -> Void)?

	init(handler: (@Sendable (String) -> Void)?) {
		self.handler = handler
		pipe.fileHandleForReading.readabilityHandler = { [weak self] fileHandle in
			self?.readAvailable(from: fileHandle)
		}
	}

	func finishReading() -> Data {
		pipe.fileHandleForReading.readabilityHandler = nil

		return lock.withLock {
			if !isClosed {
				isClosed = true
				if let remaining = try? pipe.fileHandleForReading.readToEnd(), !remaining.isEmpty {
					data.append(remaining)
					handler?(remaining.utf8String)
				}
			}

			return data
		}
	}

	private func readAvailable(from fileHandle: FileHandle) {
		let shouldClearHandler = lock.withLock { () -> Bool in
			guard !isClosed else {
				return true
			}

			let chunk = fileHandle.availableData
			if chunk.isEmpty {
				isClosed = true
				return true
			}

			data.append(chunk)
			handler?(chunk.utf8String)
			return false
		}

		if shouldClearHandler {
			fileHandle.readabilityHandler = nil
		}
	}
}
