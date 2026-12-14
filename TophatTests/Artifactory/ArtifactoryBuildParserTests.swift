//
//  ArtifactoryBuildParserTests.swift
//  TophatTests
//

import Testing
import Foundation

@testable import Tophat

struct ArtifactoryBuildParserTests {
	@Test("Parses the real repository response")
	func parsesRealFixture() throws {
		let data = try Fixtures.data(named: "aql-response")
		let builds = try ArtifactoryBuildParser.parse(data)

		let build = try #require(builds.first)

		#expect(builds.count == 1)
		#expect(build.branch == "claude/ios-simulator-preview-build")
		#expect(build.fileName == "tr-client.staging.7.107.0-902779.40ab786.zip")
		#expect(build.downloadPath == "client/ios/claude-ios-simulator-preview-build/tr-client.staging.7.107.0-902779.40ab786.zip")
		#expect(build.id == build.downloadPath)

		// built_at is 2026-12-14T18:58:12Z
		#expect(build.builtAt == Date(timeIntervalSince1970: 1_797_274_692))
	}

	@Test("Orders builds newest first")
	func ordersNewestFirst() throws {
		let data = Fixtures.json(items: [
			Fixtures.item(name: "a.zip", builtAt: "2026-01-01T00:00:00Z"),
			Fixtures.item(name: "b.zip", builtAt: "2026-03-01T00:00:00Z"),
			Fixtures.item(name: "c.zip", builtAt: "2026-02-01T00:00:00Z")
		])

		let builds = try ArtifactoryBuildParser.parse(data)

		#expect(builds.map(\.fileName) == ["b.zip", "c.zip", "a.zip"])
	}

	@Test("Keeps only the 20 newest builds")
	func limitsToTwenty() throws {
		let items = (1...30).map { index in
			Fixtures.item(name: "build-\(index).zip", builtAt: String(format: "2026-01-%02dT00:00:00Z", index))
		}

		let builds = try ArtifactoryBuildParser.parse(Fixtures.json(items: items))

		#expect(builds.count == 20)
		#expect(builds.first?.fileName == "build-30.zip")
		#expect(builds.last?.fileName == "build-11.zip")
	}

	@Test("Drops anything that is not a zip archive")
	func dropsNonZipFiles() throws {
		let data = Fixtures.json(items: [
			Fixtures.item(name: "app.ipa", builtAt: "2026-01-01T00:00:00Z"),
			Fixtures.item(name: "app.manifest.json", builtAt: "2026-01-01T00:00:00Z"),
			Fixtures.item(name: "app.ZIP", builtAt: "2026-01-02T00:00:00Z")
		])

		let builds = try ArtifactoryBuildParser.parse(data)

		#expect(builds.map(\.fileName) == ["app.ZIP"])
	}

	@Test("Drops duplicate builds")
	func dropsDuplicates() throws {
		let item = Fixtures.item(name: "a.zip", builtAt: "2026-01-01T00:00:00Z")

		let builds = try ArtifactoryBuildParser.parse(Fixtures.json(items: [item, item]))

		#expect(builds.count == 1)
	}

	@Test("Branch falls back from property to folder to file name")
	func resolvesBranch() throws {
		let data = Fixtures.json(items: [
			Fixtures.item(name: "p.zip", path: "client/ios/folder-a", properties: ["Branch": "feature/x"], builtAt: "2026-01-03T00:00:00Z"),
			Fixtures.item(name: "f.zip", path: "client/ios/folder-b", properties: [:], builtAt: "2026-01-02T00:00:00Z"),
			Fixtures.item(name: "n.zip", path: "client/ios", properties: [:], builtAt: "2026-01-01T00:00:00Z")
		])

		let builds = try ArtifactoryBuildParser.parse(data)

		#expect(builds.map(\.branch) == ["feature/x", "folder-b", "n.zip"])
	}

	@Test("Ignores blank branch properties")
	func ignoresBlankBranch() throws {
		let data = Fixtures.json(items: [
			Fixtures.item(name: "a.zip", path: "client/ios/folder", properties: ["branch": "   "], builtAt: "2026-01-01T00:00:00Z")
		])

		let builds = try ArtifactoryBuildParser.parse(data)

		#expect(builds.first?.branch == "folder")
	}

	@Test("Build time falls back to the creation date")
	func buildTimeFallsBackToCreated() throws {
		let data = Fixtures.json(items: [
			Fixtures.item(name: "a.zip", builtAt: nil, created: "2026-01-01T10:20:30.500Z")
		])

		let builds = try ArtifactoryBuildParser.parse(data)

		let expected = try #require(
			try? Date("2026-01-01T10:20:30.500Z", strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
		)

		#expect(builds.first?.builtAt == expected)
	}

	@Test("Tolerates items without properties")
	func toleratesMissingProperties() throws {
		let json = """
		{"results":[{"repo":"mobile_artifacts","path":"client/ios/x","name":"a.zip","created":"2026-01-01T00:00:00.000Z","modified":"2026-01-01T00:00:00.000Z"}]}
		"""

		let builds = try ArtifactoryBuildParser.parse(Data(json.utf8))

		#expect(builds.count == 1)
		#expect(builds.first?.branch == "x")
	}

	@Test("Skips items with no usable date")
	func skipsItemsWithoutDate() throws {
		let json = """
		{"results":[{"repo":"mobile_artifacts","path":"client/ios/x","name":"a.zip","created":"not a date"}]}
		"""

		let builds = try ArtifactoryBuildParser.parse(Data(json.utf8))

		#expect(builds.isEmpty)
	}

	@Test("Empty results produce no builds")
	func emptyResults() throws {
		let builds = try ArtifactoryBuildParser.parse(Fixtures.json(items: []))

		#expect(builds.isEmpty)
	}

	@Test("Malformed JSON is reported")
	func malformedJSON() {
		#expect(throws: ArtifactoryError.malformedResponse) {
			try ArtifactoryBuildParser.parse(Data("not json".utf8))
		}
	}
}

// MARK: - Fixtures

private final class BundleToken {}

enum Fixtures {
	static func data(named name: String) throws -> Data {
		let bundle = Bundle(for: BundleToken.self)

		guard let url = bundle.url(forResource: name, withExtension: "json") else {
			throw FixtureError.notFound(name)
		}

		return try Data(contentsOf: url)
	}

	static func item(
		name: String,
		path: String = "client/ios/some-branch",
		properties: [String: String] = [:],
		builtAt: String?,
		created: String = "2026-06-01T00:00:00.000Z"
	) -> [String: Any] {
		var properties = properties

		if let builtAt {
			properties["built_at"] = builtAt
		}

		return [
			"repo": "mobile_artifacts",
			"path": path,
			"name": name,
			"created": created,
			"modified": created,
			"properties": properties.map { ["key": $0.key, "value": $0.value] }
		]
	}

	static func json(items: [[String: Any]]) -> Data {
		// Force try is acceptable here: the input is built from literals in tests.
		try! JSONSerialization.data(withJSONObject: ["results": items])
	}

	enum FixtureError: Error {
		case notFound(String)
	}
}
