import Foundation

struct AzureDevOpsAPIClient: Sendable {
	struct Transport: Sendable {
		let data: @Sendable (URLRequest) async throws -> (Data, URLResponse)
		let download: @Sendable (URLRequest) async throws -> (URL, URLResponse)

		static let live = Self(
			data: { try await metadataSession.data(for: $0) },
			download: { try await downloadSession.download(for: $0) }
		)

		private static let metadataSession = makeSession(redirectPolicy: .metadata)
		private static let downloadSession = makeSession(redirectPolicy: .download)

		private static func makeSession(redirectPolicy: AzureDevOpsRedirectPolicy) -> URLSession {
			let configuration = URLSessionConfiguration.ephemeral
			configuration.httpShouldSetCookies = false
			configuration.httpCookieStorage = nil
			configuration.urlCredentialStorage = nil
			configuration.urlCache = nil
			return URLSession(configuration: configuration, delegate: redirectPolicy, delegateQueue: nil)
		}
	}

	var transport: Transport = .live

	func download(artifact: AzureDevOpsArtifact, credential: AzureDevOpsCredential) async throws -> URL {
		guard credential.organization == artifact.organization else {
			throw AzureDevOpsError.organizationMismatch
		}

		let request = try artifact.metadataRequest(token: credential.token)
		try Task.checkCancellation()
		let (data, response) = try await perform { try await transport.data(request) }
		try Self.validateMetadata(response)
		let metadata = try? JSONDecoder().decode(Metadata.self, from: data)
		guard let signedURL = metadata?.signedContent.url else {
			throw AzureDevOpsError.invalidMetadata
		}
		guard let url = URL(string: signedURL, encodingInvalidCharacters: false), AzureDevOpsRedirectPolicy.isSecure(url) else {
			throw AzureDevOpsError.invalidDownloadURL
		}

		let downloadRequest = URLRequest(url: url)
		try Task.checkCancellation()
		let (file, downloadResponse) = try await perform { try await transport.download(downloadRequest) }
		do {
			try Task.checkCancellation()
			try Self.validateDownload(downloadResponse)
			return file
		} catch {
			try? FileManager.default.removeItem(at: file)
			throw error
		}
	}

	private struct Metadata: Decodable {
		struct SignedContent: Decodable {
			let url: String
		}

		let signedContent: SignedContent
	}

	private func perform<T>(_ operation: () async throws -> T) async throws -> T {
		do {
			return try await operation()
		} catch {
			try Task.checkCancellation()
			if error is CancellationError || (error as? URLError)?.code == .cancelled {
				throw CancellationError()
			}
			// Network errors can embed the full signed URL. Do not pass them across XPC.
			throw AzureDevOpsError.requestFailed
		}
	}

	private static func validateMetadata(_ response: URLResponse) throws {
		guard let response = response as? HTTPURLResponse else {
			throw AzureDevOpsError.requestFailed
		}
		switch response.statusCode {
			case 200 where response.mimeType != "text/html" && response.mimeType != "application/xhtml+xml": return
			case 200, 203, 300...399, 401: throw AzureDevOpsError.unauthorized
			case 403: throw AzureDevOpsError.forbidden
			case 404, 410: throw AzureDevOpsError.artifactNotFound
			case 429: throw AzureDevOpsError.rateLimited
			default: throw AzureDevOpsError.requestFailed
		}
	}

	private static func validateDownload(_ response: URLResponse) throws {
		guard let response = response as? HTTPURLResponse else {
			throw AzureDevOpsError.requestFailed
		}
		switch response.statusCode {
			case 200: return
			case 300...399: throw AzureDevOpsError.invalidDownloadURL
			case 401, 403, 404, 410: throw AzureDevOpsError.signedDownloadUnavailable
			case 429: throw AzureDevOpsError.rateLimited
			default: throw AzureDevOpsError.requestFailed
		}
	}
}

final class AzureDevOpsRedirectPolicy: NSObject, URLSessionTaskDelegate {
	static let metadata = AzureDevOpsRedirectPolicy(allowsSecureRedirects: false)
	static let download = AzureDevOpsRedirectPolicy(allowsSecureRedirects: true)

	private let allowsSecureRedirects: Bool

	private init(allowsSecureRedirects: Bool) {
		self.allowsSecureRedirects = allowsSecureRedirects
	}

	static func isSecure(_ url: URL) -> Bool {
		url.scheme?.lowercased() == "https" && url.host()?.isEmpty == false && url.user() == nil && url.password() == nil
	}

	func redirectRequest(_ request: URLRequest) -> URLRequest? {
		guard allowsSecureRedirects, let url = request.url, Self.isSecure(url) else {
			return nil
		}
		var request = request
		for field in ["Authorization", "Proxy-Authorization", "Cookie"] {
			request.setValue(nil, forHTTPHeaderField: field)
		}
		return request
	}

	func urlSession(
		_ session: URLSession,
		task: URLSessionTask,
		willPerformHTTPRedirection response: HTTPURLResponse,
		newRequest request: URLRequest
	) async -> URLRequest? {
		redirectRequest(request)
	}
}
