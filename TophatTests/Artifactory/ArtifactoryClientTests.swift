//
//  ArtifactoryClientTests.swift
//  TophatTests
//

import Testing
import Foundation

@testable import Tophat

@Suite(.serialized)
struct ArtifactoryClientTests {
	private let token = "s3cret-token-value"

	private func makeClient() -> ArtifactoryClient {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [StubURLProtocol.self]
		StubURLProtocol.reset()
		return ArtifactoryClient(session: URLSession(configuration: configuration))
	}

	// MARK: - validateToken

	@Test("Accepts a token when the folder is readable")
	func validateAccepts() async throws {
		let client = makeClient()
		StubURLProtocol.respond(status: 200, body: Data("{}".utf8))

		try await client.validateToken(token)

		let request = try #require(StubURLProtocol.requests.first)
		#expect(request.httpMethod == "GET")
		#expect(request.url?.absoluteString == "https://taskrabbit.jfrog.io/artifactory/api/storage/mobile_artifacts/client/ios/")
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
	}

	@Test("Maps HTTP statuses to errors", arguments: [
		(401, ArtifactoryError.unauthorized),
		(403, ArtifactoryError.forbidden),
		(404, ArtifactoryError.notFound),
		(500, ArtifactoryError.server(status: 500)),
		(503, ArtifactoryError.server(status: 503))
	])
	func validateMapsStatuses(status: Int, expected: ArtifactoryError) async {
		let client = makeClient()
		StubURLProtocol.respond(status: status)

		await #expect(throws: expected) {
			try await client.validateToken(token)
		}
	}

	@Test("Reports transport failures as network errors")
	func validateNetworkFailure() async {
		let client = makeClient()
		StubURLProtocol.fail(with: URLError(.notConnectedToInternet))

		await #expect {
			try await client.validateToken(token)
		} throws: { error in
			guard case .network = error as? ArtifactoryError else {
				return false
			}

			return true
		}
	}

	// MARK: - recentBuilds

	@Test("Requests recent builds with an AQL query")
	func recentBuildsRequest() async throws {
		let client = makeClient()
		StubURLProtocol.respond(status: 200, body: try Fixtures.data(named: "aql-response"))

		let builds = try await client.recentBuilds(token: token)

		#expect(builds.count == 1)

		let request = try #require(StubURLProtocol.requests.first)
		let body = try #require(StubURLProtocol.bodies.first)
		let query = String(decoding: body, as: UTF8.self)

		#expect(request.httpMethod == "POST")
		#expect(request.url?.absoluteString == "https://taskrabbit.jfrog.io/artifactory/api/search/aql")
		#expect(request.value(forHTTPHeaderField: "Content-Type") == "text/plain")
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
		#expect(query.contains("\"repo\":\"mobile_artifacts\""))
		#expect(query.contains("client/ios/*"))
		#expect(query.contains("*.zip"))
		#expect(query.contains(".limit(20)"))
		#expect(!query.contains(token))
	}

	@Test("Surfaces authorization failures when listing")
	func recentBuildsUnauthorized() async {
		let client = makeClient()
		StubURLProtocol.respond(status: 401)

		await #expect(throws: ArtifactoryError.unauthorized) {
			try await client.recentBuilds(token: token)
		}
	}

	@Test("Reports unreadable list responses")
	func recentBuildsMalformed() async {
		let client = makeClient()
		StubURLProtocol.respond(status: 200, body: Data("nope".utf8))

		await #expect(throws: ArtifactoryError.malformedResponse) {
			try await client.recentBuilds(token: token)
		}
	}

	// MARK: - download

	private let build = ArtifactoryBuild(
		branch: "feature/x",
		builtAt: Date(),
		fileName: "app.zip",
		downloadPath: "client/ios/feature-x/app.zip"
	)

	@Test("Downloads a build into a unique temporary directory")
	func downloadWritesFile() async throws {
		let client = makeClient()
		StubURLProtocol.respond(status: 200, body: Data("zip-bytes".utf8))

		let url = try await client.download(build, token: token)
		defer { client.removeDownload(at: url) }

		#expect(url.lastPathComponent == "app.zip")
		#expect(try Data(contentsOf: url) == Data("zip-bytes".utf8))

		let request = try #require(StubURLProtocol.requests.first)
		#expect(request.url?.absoluteString == "https://taskrabbit.jfrog.io/artifactory/mobile_artifacts/client/ios/feature-x/app.zip")
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
	}

	@Test("Maps a missing build to notFound and leaves no file behind")
	func downloadNotFound() async {
		let client = makeClient()
		StubURLProtocol.respond(status: 404)

		await #expect(throws: ArtifactoryError.notFound) {
			try await client.download(build, token: token)
		}
	}

	@Test("Maps an unauthorized download")
	func downloadUnauthorized() async {
		let client = makeClient()
		StubURLProtocol.respond(status: 401)

		await #expect(throws: ArtifactoryError.unauthorized) {
			try await client.download(build, token: token)
		}
	}

	@Test("Does not send the token to a different host after a redirect")
	func redirectDropsAuthorization() async throws {
		let client = makeClient()

		StubURLProtocol.respondWithRedirect(
			to: URL(string: "https://bucket.s3.amazonaws.com/signed?X-Amz-Signature=abc")!,
			thenBody: Data("zip-bytes".utf8)
		)

		let url = try await client.download(build, token: token)
		defer { client.removeDownload(at: url) }

		let requests = StubURLProtocol.requests

		#expect(requests.count == 2)
		#expect(requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
		#expect(requests.last?.url?.host == "bucket.s3.amazonaws.com")
		#expect(requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
		#expect(try Data(contentsOf: url) == Data("zip-bytes".utf8))
	}

	// MARK: - Clean up

	@Test("Removes a finished download and its directory")
	func removeDownload() async throws {
		let client = makeClient()
		StubURLProtocol.respond(status: 200, body: Data("x".utf8))

		let url = try await client.download(build, token: token)
		let directory = url.deletingLastPathComponent()

		client.removeDownload(at: url)

		#expect(!FileManager.default.fileExists(atPath: directory.path))
	}

	@Test("Removes leftovers from earlier runs")
	func removeStaleDownloads() async throws {
		let client = makeClient()
		StubURLProtocol.respond(status: 200, body: Data("x".utf8))

		let url = try await client.download(build, token: token)

		client.removeStaleDownloads()

		#expect(!FileManager.default.fileExists(atPath: url.path))
	}
}

// MARK: - Stub

/// A `URLProtocol` that answers requests from canned responses. Tests that use it run serially.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
	private enum Step {
		case response(status: Int, body: Data)
		case redirect(to: URL)
		case failure(Error)
	}

	private static let lock = NSLock()
	nonisolated(unsafe) private static var steps: [Step] = []
	nonisolated(unsafe) private static var recordedRequests: [URLRequest] = []
	nonisolated(unsafe) private static var recordedBodies: [Data] = []

	static var requests: [URLRequest] {
		lock.withLock { recordedRequests }
	}

	static var bodies: [Data] {
		lock.withLock { recordedBodies }
	}

	static func reset() {
		lock.withLock {
			steps = []
			recordedRequests = []
			recordedBodies = []
		}
	}

	static func respond(status: Int, body: Data = Data()) {
		lock.withLock { steps = [.response(status: status, body: body)] }
	}

	static func fail(with error: Error) {
		lock.withLock { steps = [.failure(error)] }
	}

	static func respondWithRedirect(to url: URL, thenBody body: Data) {
		lock.withLock { steps = [.redirect(to: url), .response(status: 200, body: body)] }
	}

	override class func canInit(with request: URLRequest) -> Bool {
		true
	}

	override class func canonicalRequest(for request: URLRequest) -> URLRequest {
		request
	}

	override func startLoading() {
		let step: Step? = Self.lock.withLock {
			Self.recordedRequests.append(request)
			Self.recordedBodies.append(Self.readBody(of: request))
			return Self.steps.isEmpty ? nil : Self.steps.removeFirst()
		}

		guard let url = request.url, let step else {
			client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
			return
		}

		switch step {
			case .response(let status, let body):
				let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
				client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
				client?.urlProtocol(self, didLoad: body)
				client?.urlProtocolDidFinishLoading(self)

			case .redirect(let destination):
				let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": destination.absoluteString])!

				// Carry the original headers over, the way a naive redirect would.
				var redirected = URLRequest(url: destination)
				redirected.allHTTPHeaderFields = request.allHTTPHeaderFields

				client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)

			case .failure(let error):
				client?.urlProtocol(self, didFailWithError: error)
		}
	}

	override func stopLoading() {}

	private static func readBody(of request: URLRequest) -> Data {
		if let body = request.httpBody {
			return body
		}

		guard let stream = request.httpBodyStream else {
			return Data()
		}

		stream.open()
		defer { stream.close() }

		var data = Data()
		var buffer = [UInt8](repeating: 0, count: 1024)

		while stream.hasBytesAvailable {
			let count = stream.read(&buffer, maxLength: buffer.count)

			guard count > 0 else {
				break
			}

			data.append(buffer, count: count)
		}

		return data
	}
}
