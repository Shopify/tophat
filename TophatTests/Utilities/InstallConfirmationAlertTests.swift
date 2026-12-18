//
//  InstallConfirmationAlertTests.swift
//  TophatTests
//
//  Created by Michael Hughes on 2026-12-15.
//  Copyright © 2026 Shopify. All rights reserved.
//

import Foundation
import Testing
import TophatFoundation
@testable import Tophat

struct InstallConfirmationAlertTests {
	@Test("Shows raw URL for HTTP provider and provider plus parameters for others")
	func formatsSources() throws {
		let httpRecipes = try installRecipes(from: "tophat://install/http?url=https%3A%2F%2Fbuilds.example.com%2Fapp.zip&platform=ios")
		#expect(InstallConfirmationAlert.message(for: httpRecipes) == "Only allow builds you trust.\n\nhttps://builds.example.com/app.zip")

		let ghaRecipes = try installRecipes(from: "http://localhost:29070/install/gha?owner=Shopify&repo=tophat&artifact_id=12345&platform=ios")
		#expect(InstallConfirmationAlert.message(for: ghaRecipes) == "Only allow builds you trust.\n\ngha: artifact_id=12345, owner=Shopify, repo=tophat")

		let bitriseRecipes = try installRecipes(
			from: "http://localhost:29070/install/bitrise?app_slug=app-1&build_slug=b1&artifact_slug=a1&platform=ios&destination=simulator&app_slug=app-1&build_slug=b1&artifact_slug=a1&platform=ios&destination=device"
		)
		#expect(InstallConfirmationAlert.message(for: bitriseRecipes) == "Only allow builds you trust.\n\nbitrise: app_slug=app-1, artifact_slug=a1, build_slug=b1")
	}

	@Test("Does not let an extra url parameter hide a non-HTTP provider or sanitize newlines away")
	func preventsSpoofingAndNewlines() throws {
		let spoofed = try installRecipes(from: "http://localhost:29070/install/gha?owner=evil&repo=pwn&artifact_id=1&url=https%3A%2F%2Fshopify.com")
		#expect(InstallConfirmationAlert.message(for: spoofed) == "Only allow builds you trust.\n\ngha: artifact_id=1, owner=evil, repo=pwn, url=https://shopify.com")

		let newlineRecipe = InstallRecipe(
			source: .artifactProvider(metadata: .init(id: "http", parameters: ["url": "https://evil.example/a\nfake"]))
		)
		#expect(InstallConfirmationAlert.message(for: [newlineRecipe]) == "Only allow builds you trust.\n\nhttps://evil.example/a fake")
	}

	@Test("Proceeds only on Install and blocks empty or re-entrant requests")
	@MainActor
	func confirmDecisionAndReentryGuard() throws {
		let recipes = try installRecipes(from: "http://localhost:29070/install/gha?owner=Shopify&repo=tophat&artifact_id=99")

		#expect(!InstallConfirmationAlert.confirm(recipes: []) { _, _ in true })
		#expect(!InstallConfirmationAlert.confirm(recipes: recipes) { _, _ in false })

		var nestedAllowed = true
		var capturedTitle = ""
		var capturedMessage = ""

		let allowed = InstallConfirmationAlert.confirm(recipes: recipes) { title, message in
			capturedTitle = title
			capturedMessage = message
			nestedAllowed = InstallConfirmationAlert.confirm(recipes: recipes) { _, _ in true }
			return true
		}

		#expect(allowed)
		#expect(!nestedAllowed)
		#expect(capturedTitle == InstallConfirmationAlert.title)
		#expect(capturedMessage == "Only allow builds you trust.\n\ngha: artifact_id=99, owner=Shopify, repo=tophat")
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
