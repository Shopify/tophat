import Foundation

struct AzureDevOpsArtifactStaging: Sendable {
	var temporaryDirectory = FileManager.default.temporaryDirectory

	private static let directoryPrefix = "TophatAzureDevOps-"
	private static let artifactFilename = "tophat-azure.zip"
	private static let zipSignature = Data([0x50, 0x4b, 0x03, 0x04])

	func stage(downloadedFile: URL) throws -> URL {
		try Task.checkCancellation()

		let directory = temporaryDirectory.appending(component: Self.directoryPrefix + UUID().uuidString, directoryHint: .isDirectory)
		let destination = directory.appending(component: Self.artifactFilename)
		let fileManager = FileManager.default
		var createdDirectory = false
		var staged = false
		defer {
			if createdDirectory && !staged {
				try? fileManager.removeItem(at: directory)
			}
		}

		do {
			let file = try FileHandle(forReadingFrom: downloadedFile)
			defer { try? file.close() }
			// Reject obvious non-archives; the shared unpacker validates the complete ZIP.
			guard try file.read(upToCount: Self.zipSignature.count) == Self.zipSignature else {
				throw AzureDevOpsError.invalidArchive
			}

			try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
			createdDirectory = true
			try fileManager.moveItem(at: downloadedFile, to: destination)
			try Task.checkCancellation()
			staged = true
			return destination
		} catch let error as AzureDevOpsError {
			throw error
		} catch {
			try Task.checkCancellation()
			throw AzureDevOpsError.stagingFailed
		}
	}

	func cleanUp(localURL: URL) throws {
		let expectedRoot = temporaryDirectory.standardizedFileURL.path(percentEncoded: false)
		let directory = localURL.deletingLastPathComponent()
		let name = directory.lastPathComponent
		guard localURL.isFileURL,
			localURL.lastPathComponent == Self.artifactFilename,
			directory.deletingLastPathComponent().standardizedFileURL.path(percentEncoded: false) == expectedRoot,
			name.hasPrefix(Self.directoryPrefix),
			UUID(uuidString: String(name.dropFirst(Self.directoryPrefix.count))) != nil else {
			throw AzureDevOpsError.invalidStagingLocation
		}

		let ownedDirectory = temporaryDirectory.appending(component: name, directoryHint: .isDirectory)
		do {
			try FileManager.default.removeItem(at: ownedDirectory)
		} catch CocoaError.fileNoSuchFile {
			// Cleanup may already have finished.
		} catch {
			throw AzureDevOpsError.stagingFailed
		}
	}
}

struct AzureDevOpsArtifactRetriever: Sendable {
	let loadCredential: @Sendable () throws -> AzureDevOpsCredential?
	var client = AzureDevOpsAPIClient()
	var staging = AzureDevOpsArtifactStaging()

	func retrieve(_ artifact: AzureDevOpsArtifact) async throws -> URL {
		try Task.checkCancellation()
		guard let credential = try loadCredential() else {
			throw AzureDevOpsError.credentialsNotSet
		}

		let downloadedFile = try await client.download(artifact: artifact, credential: credential)
		defer { try? FileManager.default.removeItem(at: downloadedFile) }
		return try staging.stage(downloadedFile: downloadedFile)
	}
}
