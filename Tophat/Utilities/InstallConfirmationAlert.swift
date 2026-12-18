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
	static let informativeText = "Only allow builds you trust."

	private static var isPresenting = false

	static func confirm(
		recipes: [InstallRecipe],
		present: @MainActor (String, String, [String]) -> Bool = presentModalAlert
	) -> Bool {
		guard !recipes.isEmpty, !isPresenting else {
			return false
		}

		isPresenting = true
		defer { isPresenting = false }

		return present(title, informativeText, downloadURLs(for: recipes))
	}

	nonisolated static func downloadURLs(for recipes: [InstallRecipe]) -> [String] {
		uniquePreservingOrder(recipes.map { downloadURL(for: $0.source) })
	}

	static func formattedURLs(_ urls: [String]) -> NSAttributedString {
		let result = NSMutableAttributedString()

		for (index, urlString) in urls.enumerated() {
			if index > 0 {
				result.append(NSAttributedString(string: "\n"))
			}

			result.append(formattedURL(urlString))
		}

		return result
	}

	static func formattedURL(_ urlString: String) -> NSAttributedString {
		let paragraphStyle = NSMutableParagraphStyle()
		paragraphStyle.lineBreakMode = .byCharWrapping
		paragraphStyle.lineSpacing = 2
		paragraphStyle.paragraphSpacing = 6

		let regularFont = NSFont.systemFont(ofSize: 12, weight: .regular)
		let boldFont = NSFont.systemFont(ofSize: 12, weight: .bold)

		if let hostRange = highlightedHostRange(in: urlString) {
			let attributed = NSMutableAttributedString(
				string: urlString,
				attributes: [
					.font: regularFont,
					.foregroundColor: NSColor.secondaryLabelColor,
					.paragraphStyle: paragraphStyle
				]
			)
			attributed.addAttributes(
				[
					.font: boldFont,
					.foregroundColor: NSColor.labelColor
				],
				range: hostRange
			)
			return attributed
		}

		return NSAttributedString(
			string: urlString,
			attributes: [
				.font: regularFont,
				.foregroundColor: NSColor.labelColor,
				.paragraphStyle: paragraphStyle
			]
		)
	}

	private static func highlightedHostRange(in urlString: String) -> NSRange? {
		guard
			let components = URLComponents(string: urlString),
			components.string == urlString,
			let scheme = components.scheme?.lowercased(),
			scheme == "http" || scheme == "https" || scheme == "shell",
			let hostRange = components.rangeOfHost
		else {
			return nil
		}

		return NSRange(hostRange, in: urlString)
	}

	static func makeURLAccessoryView(urls: [String]) -> NSView {
		let boxWidth: CGFloat = 260
		let horizontalPadding: CGFloat = 10
		let verticalPadding: CGFloat = 8
		let textWidth = boxWidth - (horizontalPadding * 2)

		let textField = NSTextField(wrappingLabelWithString: "")
		textField.attributedStringValue = formattedURLs(urls)
		textField.isEditable = false
		textField.isSelectable = true
		textField.drawsBackground = false
		textField.isBezeled = false
		textField.lineBreakMode = .byCharWrapping
		textField.preferredMaxLayoutWidth = textWidth

		let measuredHeight = ceil(
			textField.sizeThatFits(NSSize(width: textWidth, height: .greatestFiniteMagnitude)).height
		)
		let boxHeight = max(measuredHeight, 16) + (verticalPadding * 2)

		textField.frame = NSRect(
			x: horizontalPadding,
			y: verticalPadding,
			width: textWidth,
			height: measuredHeight
		)

		let box = NSBox(frame: NSRect(x: 0, y: 0, width: boxWidth, height: boxHeight))
		box.boxType = .custom
		box.cornerRadius = 6
		box.borderWidth = 0.5
		box.borderColor = .separatorColor
		box.fillColor = .controlBackgroundColor.withAlphaComponent(0.5)
		box.contentViewMargins = .zero
		box.contentView?.addSubview(textField)

		return box
	}

	private static func presentModalAlert(
		title: String,
		informativeText: String,
		urls: [String]
	) -> Bool {
		NSApp.activate(ignoringOtherApps: true)

		let alert = NSAlert()
		alert.alertStyle = .warning
		alert.messageText = title
		alert.informativeText = informativeText
		alert.accessoryView = makeURLAccessoryView(urls: urls)

		let installButton = alert.addButton(withTitle: "Install")
		installButton.keyEquivalent = ""

		let cancelButton = alert.addButton(withTitle: "Cancel")
		cancelButton.keyEquivalent = "\r"

		return alert.runModal() == .alertFirstButtonReturn
	}

	private nonisolated static func downloadURL(for source: ArtifactSource) -> String {
		switch source {
			case .file(let url):
				return sanitizedForDisplay(url.absoluteString)
			case .artifactProvider(let metadata):
				return downloadURL(for: metadata)
		}
	}

	private nonisolated static func downloadURL(for metadata: ArtifactProviderMetadata) -> String {
		switch metadata.id {
			case "http":
				if let rawURL = parameter("url", in: metadata) {
					return rawURL
				}
				return "http"

			case "gha":
				if let owner = parameter("owner", in: metadata), let repo = parameter("repo", in: metadata) {
					if let artifactID = parameter("artifact_id", in: metadata) {
						return "https://api.github.com/repos/\(owner)/\(repo)/actions/artifacts/\(artifactID)/zip"
					}
					return "https://github.com/\(owner)/\(repo)"
				}
				return fallbackURL(for: metadata)

			case "bitrise":
				if let appSlug = parameter("app_slug", in: metadata) {
					if let buildSlug = parameter("build_slug", in: metadata), let artifactSlug = parameter("artifact_slug", in: metadata) {
						return "https://api.bitrise.io/v0.1/apps/\(appSlug)/builds/\(buildSlug)/artifacts/\(artifactSlug)"
					}
					return "https://api.bitrise.io/v0.1/apps/\(appSlug)"
				}
				return fallbackURL(for: metadata)

			case "bitrise-branch":
				if let appSlug = parameter("app_slug", in: metadata) {
					var components = URLComponents()
					components.scheme = "https"
					components.host = "api.bitrise.io"
					components.path = "/v0.1/apps/\(appSlug)/builds"

					let queryItems = [
						parameter("branch", in: metadata).map { URLQueryItem(name: "branch", value: $0) },
						parameter("workflow", in: metadata).map { URLQueryItem(name: "workflow", value: $0) }
					].compactMap { $0 }

					if !queryItems.isEmpty {
						components.queryItems = queryItems
					}

					if let urlString = components.url?.absoluteString {
						return urlString
					}
					return "https://api.bitrise.io/v0.1/apps/\(appSlug)/builds"
				}
				return fallbackURL(for: metadata)

			case "shell":
				if let script = parameter("script", in: metadata) {
					return "shell://\(script)"
				}
				return "shell://"

			default:
				if let rawURL = parameter("url", in: metadata) {
					return rawURL
				}
				return fallbackURL(for: metadata)
		}
	}

	private nonisolated static func fallbackURL(for metadata: ArtifactProviderMetadata) -> String {
		var components = URLComponents()
		components.scheme = "tophat"
		components.host = "install"
		components.path = "/\(sanitizedForDisplay(metadata.id))"

		let queryItems = metadata.parameters
			.sorted { $0.key < $1.key }
			.map { URLQueryItem(name: sanitizedForDisplay($0.key), value: sanitizedForDisplay($0.value)) }

		if !queryItems.isEmpty {
			components.queryItems = queryItems
		}

		return components.url?.absoluteString ?? sanitizedForDisplay(metadata.id)
	}

	private nonisolated static func parameter(_ key: String, in metadata: ArtifactProviderMetadata) -> String? {
		guard let value = metadata.parameters[key] else {
			return nil
		}

		let sanitized = sanitizedForDisplay(value)
		return sanitized.isEmpty ? nil : sanitized
	}

	private nonisolated static func sanitizedForDisplay(_ value: String) -> String {
		let cleaned = value.unicodeScalars.map { scalar in
			CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) ? " " : String(scalar)
		}.joined()

		return cleaned.trimmingCharacters(in: .whitespaces)
	}

	private nonisolated static func uniquePreservingOrder(_ values: [String]) -> [String] {
		var seen: Set<String> = []
		return values.filter { seen.insert($0).inserted }
	}
}
