//
//  ArtifactoryClient.swift
//  Tophat
//

import Foundation

/// The operations Tophat needs from Artifactory.
protocol ArtifactoryAPI: Sendable {
	/// Checks that a token can read the iOS builds folder. Throws if it cannot.
	func validateToken(_ token: String) async throws

	/// The most recent iOS simulator builds, newest first.
	func recentBuilds(token: String) async throws -> [ArtifactoryBuild]

	/// Downloads a build and returns the location of the downloaded archive.
	func download(_ build: ArtifactoryBuild, token: String) async throws -> URL

	/// Removes a download, and the directory created for it.
	func removeDownload(at url: URL)

	/// Removes downloads left behind by earlier runs.
	func removeStaleDownloads()
}

/// Talks to the Taskrabbit Artifactory server with a bearer token.
///
/// The token is only ever placed in the `Authorization` header of requests to the Artifactory host.
struct ArtifactoryClient: ArtifactoryAPI {
	private static let baseURL = URL(string: "https://taskrabbit.jfrog.io/artifactory")!
	private static let repository = "mobile_artifacts"
	private static let folder = "client/ios"

	private static let query = """
	items.find({"repo":"\(repository)","path":{"$match":"\(folder)/*"},"name":{"$match":"*.zip"},"type":"file"})\
	.include("repo","path","name","created","modified","property.*")\
	.sort({"$desc":["created"]})\
	.limit(\(ArtifactoryBuildParser.maximumBuildCount))
	"""

	private let session: URLSession

	init(session: URLSession = .shared) {
		self.session = session
	}

	func validateToken(_ token: String) async throws {
		let url = Self.baseURL.appending(path: "api/storage/\(Self.repository)/\(Self.folder)/")
		_ = try await data(for: authorized(URLRequest(url: url), token: token))
	}

	func recentBuilds(token: String) async throws -> [ArtifactoryBuild] {
		var request = URLRequest(url: Self.baseURL.appending(path: "api/search/aql"))
		request.httpMethod = "POST"
		request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
		request.httpBody = Data(Self.query.utf8)

		let data = try await data(for: authorized(request, token: token))
		return try ArtifactoryBuildParser.parse(data)
	}

	func download(_ build: ArtifactoryBuild, token: String) async throws -> URL {
		let url = Self.baseURL.appending(path: "\(Self.repository)/\(build.downloadPath)")
		let request = authorized(URLRequest(url: url), token: token)

		let temporaryURL: URL
		let response: URLResponse

		do {
			(temporaryURL, response) = try await session.download(for: request, delegate: RedirectDelegate())
		} catch let error as URLError {
			throw ArtifactoryError.network(error.localizedDescription)
		}

		do {
			try check(response)
		} catch {
			try? FileManager.default.removeItem(at: temporaryURL)
			throw error
		}

		let directory = Self.downloadsDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
		let destination = directory.appending(path: (build.fileName as NSString).lastPathComponent)

		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try FileManager.default.moveItem(at: temporaryURL, to: destination)

		return destination
	}

	func removeDownload(at url: URL) {
		try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
	}

	func removeStaleDownloads() {
		try? FileManager.default.removeItem(at: Self.downloadsDirectory)
	}

	// MARK: - Private

	private static var downloadsDirectory: URL {
		FileManager.default.temporaryDirectory.appending(path: "TophatArtifactory", directoryHint: .isDirectory)
	}

	/// The one place the token is turned into a header, so the scheme is easy to change.
	private func authorized(_ request: URLRequest, token: String) -> URLRequest {
		var request = request
		request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
		return request
	}

	private func data(for request: URLRequest) async throws -> Data {
		let data: Data
		let response: URLResponse

		do {
			(data, response) = try await session.data(for: request)
		} catch let error as URLError {
			throw ArtifactoryError.network(error.localizedDescription)
		}

		try check(response)
		return data
	}

	private func check(_ response: URLResponse) throws {
		guard let response = response as? HTTPURLResponse else {
			throw ArtifactoryError.malformedResponse
		}

		switch response.statusCode {
			case 200..<300:
				return
			case 401:
				throw ArtifactoryError.unauthorized
			case 403:
				throw ArtifactoryError.forbidden
			case 404:
				throw ArtifactoryError.notFound
			default:
				throw ArtifactoryError.server(status: response.statusCode)
		}
	}
}

/// Artifactory answers downloads with a redirect to a pre-signed storage URL on another host. The token
/// must not follow the request there.
private final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
	func urlSession(
		_ session: URLSession,
		task: URLSessionTask,
		willPerformHTTPRedirection response: HTTPURLResponse,
		newRequest request: URLRequest
	) async -> URLRequest? {
		var request = request

		if request.url?.host() != task.originalRequest?.url?.host() {
			request.setValue(nil, forHTTPHeaderField: "Authorization")
		}

		return request
	}
}
