//
//  ArtifactoryStub.swift
//  Tophat
//

#if DEBUG
import Foundation
import TophatFoundation

/// Stand-ins for Artifactory used to review the menu without a real token or a real install.
///
/// Enabled in debug builds by launching with `-ArtifactoryStub <mode>`, where mode is one of
/// `missing`, `rejected`, `noaccess`, `loaded`, `empty`, `failed` or `many`.
enum ArtifactoryStub {
	struct Dependencies {
		let api: ArtifactoryAPI
		let tokenStore: TokenStoring
		let install: ArtifactoryBuildsModel.Installer
	}

	static func dependencies() -> Dependencies? {
		guard let mode = UserDefaults.standard.string(forKey: "ArtifactoryStub") else {
			return nil
		}

		let api = StubAPI(mode: mode)
		let tokenStore = StubTokenStore(token: mode == "missing" ? nil : "stub-token")

		return Dependencies(api: api, tokenStore: tokenStore) { _, _ in
			try await Task.sleep(for: .seconds(1.5))
		}
	}
}

private struct StubAPI: ArtifactoryAPI {
	let mode: String

	func validateToken(_ token: String) async throws {
		try await Task.sleep(for: .seconds(0.5))
	}

	func recentBuilds(token: String) async throws -> [ArtifactoryBuild] {
		try await Task.sleep(for: .seconds(0.5))

		switch mode {
			case "rejected":
				throw ArtifactoryError.unauthorized
			case "noaccess":
				throw ArtifactoryError.forbidden
			case "empty":
				return []
			case "failed":
				throw ArtifactoryError.network("The Internet connection appears to be offline.")
			case "many":
				return (0..<20).map { index in
					build(branch: index == 3 ? Self.longBranch : "feature/branch-\(index)", hoursAgo: index * 7)
				}
			default:
				return [
					build(branch: "main", hoursAgo: 1),
					build(branch: "feature/checkout-redesign", hoursAgo: 5),
					build(branch: Self.longBranch, hoursAgo: 30),
					build(branch: "fix/crash", hoursAgo: 100)
				]
		}
	}

	func download(_ build: ArtifactoryBuild, token: String) async throws -> URL {
		try await Task.sleep(for: .seconds(1.5))

		let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

		let url = directory.appending(path: build.fileName)
		try Data().write(to: url)

		return url
	}

	func removeDownload(at url: URL) {
		try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
	}

	func removeStaleDownloads() {}

	private static let longBranch = "feature/a-very-long-branch-name-that-should-be-truncated-in-the-menu"

	private func build(branch: String, hoursAgo: Int) -> ArtifactoryBuild {
		let slug = branch.replacingOccurrences(of: "/", with: "-")

		return ArtifactoryBuild(
			branch: branch,
			builtAt: Date(timeIntervalSinceNow: -Double(hoursAgo) * 3600),
			fileName: "tr-client.\(hoursAgo).zip",
			downloadPath: "client/ios/\(slug)/tr-client.\(hoursAgo).zip"
		)
	}
}

private final class StubTokenStore: TokenStoring, @unchecked Sendable {
	private var token: String?

	init(token: String?) {
		self.token = token
	}

	func read() -> String? {
		token
	}

	func save(_ token: String) throws {
		self.token = token
	}

	func delete() throws {
		token = nil
	}
}
#endif
