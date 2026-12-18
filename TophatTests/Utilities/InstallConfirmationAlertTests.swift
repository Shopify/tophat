//
//  InstallConfirmationAlertTests.swift
//  TophatTests
//
//  Created by Michael Hughes on 2026-12-15.
//  Copyright © 2026 Shopify. All rights reserved.
//

import AppKit
import Foundation
import Testing
import TophatFoundation
@testable import Tophat

struct InstallConfirmationAlertTests {
	@Test("Extracts GitHub Actions download URL from server and custom scheme URLs", arguments: [
		"http://localhost:29070/install/gha?owner=Shopify&repo=tophat&artifact_id=12345&platform=ios",
		"tophat://install/gha?owner=Shopify&repo=tophat&artifact_id=12345&platform=ios"
	])
	func extractsGitHubActionsDownloadURL(urlString: String) throws {
		let recipes = try installRecipes(from: urlString)
		#expect(
			InstallConfirmationAlert.downloadURLs(for: recipes)
				== ["https://api.github.com/repos/Shopify/tophat/actions/artifacts/12345/zip"]
		)
	}

	@Test("Extracts Bitrise download URLs for single and multi-recipe links")
	func extractsBitriseDownloadURLs() throws {
		let single = try installRecipes(from: "http://localhost:29070/install/bitrise?app_slug=app-123&build_slug=build-456&artifact_slug=art-1&platform=ios")
		#expect(
			InstallConfirmationAlert.downloadURLs(for: single)
				== ["https://api.bitrise.io/v0.1/apps/app-123/builds/build-456/artifacts/art-1"]
		)

		let multi = try installRecipes(
			from: "http://localhost:29070/install/bitrise?app_slug=app-123&build_slug=build-456&artifact_slug=art-1&platform=ios&destination=simulator&app_slug=app-123&build_slug=build-456&artifact_slug=art-2&platform=ios&destination=device"
		)
		#expect(InstallConfirmationAlert.downloadURLs(for: multi) == [
			"https://api.bitrise.io/v0.1/apps/app-123/builds/build-456/artifacts/art-1",
			"https://api.bitrise.io/v0.1/apps/app-123/builds/build-456/artifacts/art-2"
		])
	}

	@Test("Extracts Bitrise branch download URL")
	func extractsBitriseBranchDownloadURL() throws {
		let urlString = "http://localhost:29070/install/bitrise-branch?app_slug=app-123&branch=main&workflow=debug&artifact_name=App.apk&platform=android&arguments=webmanifest,pr-42"
		let recipes = try installRecipes(from: urlString)

		#expect(
			InstallConfirmationAlert.downloadURLs(for: recipes)
				== ["https://api.bitrise.io/v0.1/apps/app-123/builds?branch=main&workflow=debug"]
		)
	}

	@Test("Extracts HTTP, shell, and custom provider URLs")
	func extractsHTTPAndOtherProviderURLs() throws {
		let httpRecipes = try installRecipes(from: "tophat://install/http?url=https%3A%2F%2Fbuilds.example.com%2Fapp.zip&platform=ios")
		#expect(InstallConfirmationAlert.downloadURLs(for: httpRecipes) == ["https://builds.example.com/app.zip"])

		let shellRecipes = try installRecipes(from: "http://localhost:29070/install/shell?script=download.sh")
		#expect(InstallConfirmationAlert.downloadURLs(for: shellRecipes) == ["shell://download.sh"])

		let customRecipes = try installRecipes(from: "tophat://install/gcs?object=app.ipa&bucket=my-builds")
		#expect(InstallConfirmationAlert.downloadURLs(for: customRecipes) == ["tophat://install/gcs?bucket=my-builds&object=app.ipa"])
	}

	@Test("Sanitizes newlines in parameters")
	func sanitizesNewlines() {
		let recipe = InstallRecipe(
			source: .artifactProvider(metadata: .init(
				id: "http",
				parameters: ["url": "https://evil.example/a\nfake line"]
			))
		)

		#expect(InstallConfirmationAlert.downloadURLs(for: [recipe]) == ["https://evil.example/a fake line"])
	}

	@Test("Formats URL with bold host and dimmed scheme and path")
	@MainActor
	func formatsURLWithBoldHost() throws {
		let urlString = "https://api.github.com/repos/Shopify/tophat/actions/artifacts/12345/zip"
		let attributed = InstallConfirmationAlert.formattedURL(urlString)

		let schemeFont = try #require(attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
		let hostStart = ("https://" as NSString).length
		let hostFont = try #require(attributed.attribute(.font, at: hostStart, effectiveRange: nil) as? NSFont)
		let pathStart = ("https://api.github.com" as NSString).length
		let pathFont = try #require(attributed.attribute(.font, at: pathStart, effectiveRange: nil) as? NSFont)

		#expect(!schemeFont.fontDescriptor.symbolicTraits.contains(.bold))
		#expect(hostFont.fontDescriptor.symbolicTraits.contains(.bold))
		#expect(!pathFont.fontDescriptor.symbolicTraits.contains(.bold))

		let accessory = InstallConfirmationAlert.makeURLAccessoryView(urls: [urlString])
		#expect(accessory.frame.width == 260)
		#expect(accessory.frame.height > 20)
	}

	@Test("Confirmation proceeds only on Install and blocks empty or re-entrant requests")
	@MainActor
	func confirmDecisionAndReentryGuard() throws {
		let recipes = try installRecipes(from: "http://localhost:29070/install/gha?owner=Shopify&repo=tophat&artifact_id=99&platform=ios")

		#expect(!InstallConfirmationAlert.confirm(recipes: []) { _, _, _ in true })
		#expect(!InstallConfirmationAlert.confirm(recipes: recipes) { _, _, _ in false })

		var nestedAllowed = true
		var capturedTitle = ""
		var capturedInfo = ""
		var capturedURLs: [String] = []

		let allowed = InstallConfirmationAlert.confirm(recipes: recipes) { title, info, urls in
			capturedTitle = title
			capturedInfo = info
			capturedURLs = urls
			nestedAllowed = InstallConfirmationAlert.confirm(recipes: recipes) { _, _, _ in true }
			return true
		}

		#expect(allowed)
		#expect(!nestedAllowed)
		#expect(capturedTitle == InstallConfirmationAlert.title)
		#expect(capturedInfo == "Only allow builds you trust.")
		#expect(capturedURLs == ["https://api.github.com/repos/Shopify/tophat/actions/artifacts/99/zip"])
	}

	private func installRecipes(from urlString: String) throws -> [InstallRecipe] {
		let url = try #require(URL(string: urlString))
		let result = try URLReader().read(url: url)

		guard case .install(let recipes) = result else {
			Issue.record("Expected install recipes for \(urlString)")
			return []
		}

		return recipes
	}
}
