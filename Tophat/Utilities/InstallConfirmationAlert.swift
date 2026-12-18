//
//  InstallConfirmationAlert.swift
//  Tophat
//
//  Created by Michael Hughes on 2026-12-15.
//  Copyright © 2026 Shopify. All rights reserved.
//

import AppKit
import Foundation
import TophatFoundation

@MainActor enum InstallConfirmationAlert {
	static let title = "Install and launch this app?"

	private static var isPresenting = false

	static func confirm(
		recipes: [InstallRecipe],
		present: @MainActor (String, String) -> Bool = presentModalAlert
	) -> Bool {
		guard !recipes.isEmpty, !isPresenting else {
			return false
		}

		isPresenting = true
		defer { isPresenting = false }

		return present(title, message(for: recipes))
	}

	nonisolated static func message(for recipes: [InstallRecipe]) -> String {
		var seen: Set<String> = []
		let sources = recipes
			.map { describe($0.source) }
			.filter { seen.insert($0).inserted }

		return "Only allow builds you trust.\n\n\(sources.joined(separator: "\n"))"
	}

	private static func presentModalAlert(title: String, message: String) -> Bool {
		NSApp.activate(ignoringOtherApps: true)

		let alert = NSAlert()
		alert.alertStyle = .warning
		alert.messageText = title
		alert.informativeText = message

		let installButton = alert.addButton(withTitle: "Install")
		installButton.keyEquivalent = ""

		let cancelButton = alert.addButton(withTitle: "Cancel")
		cancelButton.keyEquivalent = "\r"

		return alert.runModal() == .alertFirstButtonReturn
	}

	private nonisolated static func describe(_ source: ArtifactSource) -> String {
		switch source {
			case .file(let url):
				return sanitized(url.path(percentEncoded: false))
			case .artifactProvider(let metadata):
				if metadata.id == "http", metadata.parameters.count == 1, let url = metadata.parameters["url"], !url.isEmpty {
					return sanitized(url)
				}

				let params = metadata.parameters
					.sorted { $0.key < $1.key }
					.map { "\(sanitized($0.key))=\(sanitized($0.value))" }
					.joined(separator: ", ")

				let id = sanitized(metadata.id)
				return params.isEmpty ? id : "\(id): \(params)"
		}
	}

	private nonisolated static func sanitized(_ value: String) -> String {
		value
			.components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
			.joined(separator: " ")
			.trimmingCharacters(in: .whitespaces)
	}
}
