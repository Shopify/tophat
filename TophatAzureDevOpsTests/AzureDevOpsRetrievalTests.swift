import Foundation
import Testing

struct AzureDevOpsRetrievalTests {
	@Test func downloadsAndStagesUsingSeparateRequests() async throws {
		let workspace = try makeWorkspace()
		defer { try? FileManager.default.removeItem(at: workspace) }
		let api = AzureDevOpsAPIClient(transport: .init(
			data: { request in
				#expect(request.url?.host() == "dev.azure.com")
				#expect(request.value(forHTTPHeaderField: "Authorization") == "Basic OmV4YW1wbGUtdG9rZW4=")
				return (Self.metadata(), Self.response(request))
			},
			download: { request in
				#expect(request.url?.absoluteString == Self.signedURL)
				#expect(request.value(forHTTPHeaderField: "Authorization") == nil)
				#expect(request.value(forHTTPHeaderField: "Cookie") == nil)
				let file = try Self.makeDownload(in: workspace)
				return (file, Self.response(request, headers: ["Content-Disposition": "attachment; filename=not-the-local-name"]))
			}
		))
		let staging = AzureDevOpsArtifactStaging(temporaryDirectory: workspace)
		let retriever = AzureDevOpsArtifactRetriever(loadCredential: { try Self.credential() }, client: api, staging: staging)
		let artifact = try makeArtifact()

		async let first = retriever.retrieve(artifact)
		async let second = retriever.retrieve(artifact)
		let files = try await [first, second]
		#expect(files[0] != files[1])
		for file in files {
			#expect(file.lastPathComponent == "tophat-azure.zip")
			#expect(try Data(contentsOf: file) == Self.fixtureZIP)
			try staging.cleanUp(localURL: file)
			try staging.cleanUp(localURL: file)
		}
		try expectEmpty(workspace)
	}

	@Test func rejectsMissingAndWrongOrganizationCredentialsWithoutRequests() async throws {
		let api = AzureDevOpsAPIClient(transport: .init(data: { _ in
			Issue.record("Must not contact Azure without a matching credential")
			throw URLError(.badServerResponse)
		}, download: Self.unexpectedDownload))
		let artifact = try makeArtifact()
		let missing = AzureDevOpsArtifactRetriever(loadCredential: { nil }, client: api)
		let wrongOrganization = AzureDevOpsArtifactRetriever(loadCredential: { try Self.credential("other") }, client: api)
		await #expect(throws: AzureDevOpsError.credentialsNotSet) { try await missing.retrieve(artifact) }
		await #expect(throws: AzureDevOpsError.organizationMismatch) { try await wrongOrganization.retrieve(artifact) }
	}

	@Test(arguments: [
		(203, AzureDevOpsError.unauthorized), (302, .unauthorized), (401, .unauthorized), (403, .forbidden),
		(404, .artifactNotFound), (410, .artifactNotFound), (429, .rateLimited), (500, .requestFailed)
	])
	func mapsMetadataStatus(status: Int, expected: AzureDevOpsError) async throws {
		let api = AzureDevOpsAPIClient(transport: .init(data: { request in
			(Self.metadata(), Self.response(request, status: status))
		}, download: Self.unexpectedDownload))
		let artifact = try makeArtifact()
		let credential = try Self.credential()
		await #expect(throws: expected) { try await api.download(artifact: artifact, credential: credential) }
	}

	@Test func rejectsUnexpectedMetadataAndLoginHTML() async throws {
		let artifact = try makeArtifact()
		let credential = try Self.credential()
		let missing = AzureDevOpsAPIClient(transport: .init(data: { request in
			(Data(#"{"url":"https://not-the-download.example/"}"#.utf8), Self.response(request))
		}, download: Self.unexpectedDownload))
		await #expect(throws: AzureDevOpsError.invalidMetadata) { try await missing.download(artifact: artifact, credential: credential) }
		let login = AzureDevOpsAPIClient(transport: .init(data: { request in
			(Data("<html>Sign in</html>".utf8), Self.response(request, headers: ["Content-Type": "text/html"]))
		}, download: Self.unexpectedDownload))
		await #expect(throws: AzureDevOpsError.unauthorized) { try await login.download(artifact: artifact, credential: credential) }
	}

	@Test(arguments: ["http://storage.example/app.zip", "//storage.example/app.zip", "https://user:pass@storage.example/app.zip"])
	func rejectsInsecureInitialDownloadURL(url: String) async throws {
		let api = AzureDevOpsAPIClient(transport: .init(data: { request in
			(Self.metadata(url: url), Self.response(request))
		}, download: Self.unexpectedDownload))
		let artifact = try makeArtifact()
		let credential = try Self.credential()
		await #expect(throws: AzureDevOpsError.invalidDownloadURL) { try await api.download(artifact: artifact, credential: credential) }
	}

	@Test func redirectsOnlyUnauthenticatedHTTPSDownloads() throws {
		var proposed = try URLRequest(url: #require(URL(string: "https://another-host.example/app.zip?sig=a%2Bb")))
		proposed.setValue("Basic secret", forHTTPHeaderField: "Authorization")
		proposed.setValue("session=secret", forHTTPHeaderField: "Cookie")
		proposed.setValue("Basic secret", forHTTPHeaderField: "Proxy-Authorization")
		#expect(AzureDevOpsRedirectPolicy.metadata.redirectRequest(proposed) == nil)
		let redirect = try #require(AzureDevOpsRedirectPolicy.download.redirectRequest(proposed))
		#expect(redirect.url?.absoluteString == proposed.url?.absoluteString)
		#expect(redirect.value(forHTTPHeaderField: "Authorization") == nil)
		#expect(redirect.value(forHTTPHeaderField: "Cookie") == nil)
		#expect(redirect.value(forHTTPHeaderField: "Proxy-Authorization") == nil)
		proposed.url = try #require(URL(string: "http://another-host.example/app.zip"))
		#expect(AzureDevOpsRedirectPolicy.download.redirectRequest(proposed) == nil)
	}

	@Test(arguments: [
		(200, AzureDevOpsError.invalidArchive), (302, .invalidDownloadURL), (403, .signedDownloadUnavailable),
		(429, .rateLimited), (503, .requestFailed)
	])
	func removesRejectedDownloads(status: Int, expected: AzureDevOpsError) async throws {
		let workspace = try makeWorkspace()
		defer { try? FileManager.default.removeItem(at: workspace) }
		let retriever = makeRetriever(in: workspace) { request in
			let file = try Self.makeDownload(in: workspace, data: Data("Not a ZIP".utf8))
			return (file, Self.response(request, status: status))
		}
		let artifact = try makeArtifact()
		await #expect(throws: expected) { try await retriever.retrieve(artifact) }
		try expectEmpty(workspace)
	}

	@Test func removesDownloadWhenStagingFails() async throws {
		let workspace = try makeWorkspace()
		defer { try? FileManager.default.removeItem(at: workspace) }
		let retriever = makeRetriever(in: workspace.appending(component: "missing")) { request in
			(try Self.makeDownload(in: workspace), Self.response(request))
		}
		let artifact = try makeArtifact()
		await #expect(throws: AzureDevOpsError.stagingFailed) { try await retriever.retrieve(artifact) }
		try expectEmpty(workspace)
	}

	@Test func removesDownloadOnCancellationBeforeHandoff() async throws {
		let workspace = try makeWorkspace()
		defer { try? FileManager.default.removeItem(at: workspace) }
		let retriever = makeRetriever(in: workspace) { request in
			let file = try Self.makeDownload(in: workspace)
			withUnsafeCurrentTask { $0?.cancel() }
			return (file, Self.response(request))
		}
		let artifact = try makeArtifact()
		let task = Task { try await retriever.retrieve(artifact) }
		await #expect(throws: CancellationError.self) { try await task.value }
		try expectEmpty(workspace)
	}

	@Test func refusesToRemoveFilesOutsideStaging() throws {
		let workspace = try makeWorkspace()
		defer { try? FileManager.default.removeItem(at: workspace) }
		let file = workspace.appending(component: "tophat-azure.zip")
		try Self.fixtureZIP.write(to: file)
		let staging = AzureDevOpsArtifactStaging(temporaryDirectory: workspace)
		#expect(throws: AzureDevOpsError.invalidStagingLocation) { try staging.cleanUp(localURL: file) }
		#expect(FileManager.default.fileExists(atPath: file.path()))
	}

	@Test func doesNotExposeSignedURLInNetworkError() async throws {
		let workspace = try makeWorkspace()
		defer { try? FileManager.default.removeItem(at: workspace) }
		let retriever = makeRetriever(in: workspace) { request in
			throw URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLStringErrorKey: request.url?.absoluteString ?? ""])
		}
		let artifact = try makeArtifact()
		await #expect(throws: AzureDevOpsError.requestFailed) { try await retriever.retrieve(artifact) }
	}

	private static let signedURL = "https://storage.example/app.zip?sig=a%2Bb&expires=123"
	private static let fixtureZIP = Data(base64Encoded: "UEsDBBQAAAAAAAAAIQBqOW9BEQAAABEAAAALAAAARml4dHVyZS5hcGtub3QgYW4gYWN0dWFsIEFQS1BLAQIUAxQAAAAAAAAAIQBqOW9BEQAAABEAAAALAAAAAAAAAAAAAACAAQAAAABGaXh0dXJlLmFwa1BLBQYAAAAAAQABADkAAAA6AAAAAAA=")!

	private static func metadata(url: String = signedURL) -> Data {
		Data("""
		{"signedContent":{"url":"\(url)"}}
		""".utf8)
	}

	private static func response(_ request: URLRequest, status: Int = 200, headers: [String: String]? = nil) -> HTTPURLResponse {
		HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
	}

	private static func credential(_ organization: String = "contoso") throws -> AzureDevOpsCredential {
		try .init(organization: organization, token: "example-token")
	}

	private static func unexpectedDownload(_ request: URLRequest) async throws -> (URL, URLResponse) {
		Issue.record("Must not request the artifact download")
		throw URLError(.badServerResponse)
	}

	private static func makeDownload(in workspace: URL, data: Data = fixtureZIP) throws -> URL {
		let file = workspace.appending(component: UUID().uuidString + ".tmp")
		try data.write(to: file)
		return file
	}

	private func makeWorkspace() throws -> URL {
		let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
		return directory
	}

	private func makeArtifact() throws -> AzureDevOpsArtifact {
		try .init(organization: "contoso", project: "Project", pipelineID: "1", runID: "2", name: "app")
	}

	private func makeRetriever(
		in workspace: URL,
		download: @escaping @Sendable (URLRequest) async throws -> (URL, URLResponse)
	) -> AzureDevOpsArtifactRetriever {
		let transport = AzureDevOpsAPIClient.Transport(data: { request in
			(Self.metadata(), Self.response(request))
		}, download: download)
		return AzureDevOpsArtifactRetriever(
			loadCredential: { try Self.credential() },
			client: AzureDevOpsAPIClient(transport: transport),
			staging: AzureDevOpsArtifactStaging(temporaryDirectory: workspace)
		)
	}

	private func expectEmpty(_ workspace: URL) throws {
		let contents = try FileManager.default.contentsOfDirectory(at: workspace, includingPropertiesForKeys: nil)
		#expect(contents.isEmpty)
	}
}
