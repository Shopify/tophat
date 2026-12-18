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
	@Test("Uses provider-resolved URLs, standardizes traversal, and deduplicates")
	func usesProviderResolvedURLs() async throws {
		let fallback = try #require(URL(string: "http://localhost:29070/install/gha?owner=Shopify&repo=tophat&artifact_id=1"))
		let recipes = try installRecipes(
			from: "http://localhost:29070/install/bitrise?app_slug=app-1&build_slug=b1&artifact_slug=a1&app_slug=app-1&build_slug=b1&artifact_slug=a1&app_slug=app-1&build_slug=b2&artifact_slug=a2"
		)

		let urls = await InstallConfirmationAlert.resolvedURLs(for: recipes, fallbackURL: fallback) { metadata in
			let slug = metadata.parameters["artifact_slug"] ?? ""
			return URL(string: "https://api.bitrise.io/v0.1/apps/app-1/builds/../builds/artifacts/\(slug)")
		}

		#expect(urls == [
			"https://api.bitrise.io/v0.1/apps/app-1/builds/artifacts/a1",
			"https://api.bitrise.io/v0.1/apps/app-1/builds/artifacts/a2"
		])
	}

	@Test("Falls back to incoming install URL when provider does not supply a source URL")
	func fallsBackToIncomingURL() async throws {
		let incoming = try #require(URL(string: "tophat://install/custom?bucket=builds&object=app.zip"))
		let recipes = try installRecipes(from: incoming.absoluteString)

		let urls = await InstallConfirmationAlert.resolvedURLs(for: recipes, fallbackURL: incoming) { _ in
			nil
		}

		#expect(urls == ["tophat://install/custom?bucket=builds&object=app.zip"])
	}

	@Test("Formats HTTP and HTTPS URLs with bold host and dimmed scheme and path")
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

		let fileAttributed = InstallConfirmationAlert.formattedURL("file:///Users/test/script.sh")
		let fileFont = try #require(fileAttributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
		#expect(!fileFont.fontDescriptor.symbolicTraits.contains(.bold))

		let accessory = InstallConfirmationAlert.makeURLAccessoryView(urls: [urlString])
		#expect(accessory.frame.width == 260)
		#expect(accessory.frame.height > 20)
	}

	@Test("Confirmation proceeds only on Install and blocks empty or re-entrant requests")
	@MainActor
	func confirmDecisionAndReentryGuard() async throws {
		let url = try #require(URL(string: "http://localhost:29070/install/gha?owner=Shopify&repo=tophat&artifact_id=99&platform=ios"))
		let recipes = try installRecipes(from: url.absoluteString)
		let resolved = URL(string: "https://api.github.com/repos/Shopify/tophat/actions/artifacts/99/zip")!

		let emptyAllowed = await InstallConfirmationAlert.confirm(
			url: url,
			recipes: [],
			resolveSourceURL: { _ in resolved },
			present: { _, _, _ in true }
		)
		#expect(!emptyAllowed)

		let cancelled = await InstallConfirmationAlert.confirm(
			url: url,
			recipes: recipes,
			resolveSourceURL: { _ in resolved },
			present: { _, _, _ in false }
		)
		#expect(!cancelled)

		var capturedTitle = ""
		var capturedInfo = ""
		var capturedURLs: [String] = []
		let nestedTracker = BoolBox(true)

		let allowed = await InstallConfirmationAlert.confirm(
			url: url,
			recipes: recipes,
			resolveSourceURL: { _ in
				let result = await InstallConfirmationAlert.confirm(
					url: url,
					recipes: recipes,
					resolveSourceURL: { _ in resolved },
					present: { _, _, _ in true }
				)
				await nestedTracker.set(result)
				return resolved
			},
			present: { title, info, urls in
				capturedTitle = title
				capturedInfo = info
				capturedURLs = urls
				return true
			}
		)

		#expect(allowed)
		#expect(!(await nestedTracker.value))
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

private actor BoolBox {
	private(set) var value: Bool

	init(_ value: Bool) {
		self.value = value
	}

	func set(_ newValue: Bool) {
		value = newValue
	}
}
