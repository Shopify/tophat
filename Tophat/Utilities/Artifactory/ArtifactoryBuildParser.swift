//
//  ArtifactoryBuildParser.swift
//  Tophat
//

import Foundation

/// Turns an Artifactory AQL search response into a list of builds.
enum ArtifactoryBuildParser {
	/// The most builds ever returned.
	static let maximumBuildCount = 20

	private static let folderPrefix = "client/ios/"
	private static let branchPropertyKeys = ["branch", "vcs.branch", "git.branch", "build.branch"]

	/// Parses a response, keeping only zip archives, newest first, without duplicates.
	static func parse(_ data: Data) throws -> [ArtifactoryBuild] {
		let response: Response

		do {
			response = try JSONDecoder().decode(Response.self, from: data)
		} catch {
			throw ArtifactoryError.malformedResponse
		}

		var seenIDs: Set<String> = []

		let builds = response.results
			.compactMap(build(from:))
			.filter { seenIDs.insert($0.id).inserted }
			.sorted { $0.builtAt > $1.builtAt }

		return Array(builds.prefix(maximumBuildCount))
	}

	private static func build(from item: Item) -> ArtifactoryBuild? {
		guard item.name.lowercased().hasSuffix(".zip") else {
			return nil
		}

		let properties = item.properties ?? []

		let builtAt = property("built_at", in: properties).flatMap(date(from:)) ?? date(from: item.created)

		guard let builtAt else {
			return nil
		}

		return ArtifactoryBuild(
			branch: branch(for: item, properties: properties),
			builtAt: builtAt,
			fileName: item.name,
			downloadPath: "\(item.path)/\(item.name)"
		)
	}

	/// Resolves the branch from, in order: a branch property, the folder the archive is in, and the file name.
	private static func branch(for item: Item, properties: [Property]) -> String {
		for key in branchPropertyKeys {
			if let value = property(key, in: properties) {
				return value
			}
		}

		let path = item.path.hasSuffix("/") ? item.path : item.path + "/"

		if path.hasPrefix(folderPrefix) {
			let folder = path.dropFirst(folderPrefix.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))

			if !folder.isEmpty {
				return folder
			}
		}

		return item.name
	}

	private static func property(_ key: String, in properties: [Property]) -> String? {
		let value = properties
			.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?
			.value
			.trimmingCharacters(in: .whitespacesAndNewlines)

		guard let value, !value.isEmpty else {
			return nil
		}

		return value
	}

	private static func date(from string: String) -> Date? {
		if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
			return date
		}

		return try? Date(string, strategy: Date.ISO8601FormatStyle())
	}
}

// MARK: - Response

private extension ArtifactoryBuildParser {
	struct Response: Decodable {
		let results: [Item]
	}

	struct Item: Decodable {
		let path: String
		let name: String
		let created: String
		let properties: [Property]?
	}

	struct Property: Decodable {
		let key: String
		let value: String
	}
}
