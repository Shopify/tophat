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
		url: URL,
		recipes: [InstallRecipe],
		resolveSourceURL: @Sendable (ArtifactProviderMetadata) async -> URL?,
		present: @MainActor (String, String, [String]) -> Bool = presentModalAlert
	) async -> Bool {
		guard !recipes.isEmpty, !isPresenting else {
			return false
		}

		isPresenting = true
		defer { isPresenting = false }

		let urls = await resolvedURLs(
			for: recipes,
			fallbackURL: url,
			resolveSourceURL: resolveSourceURL
		)

		return present(title, informativeText, urls)
	}

	nonisolated static func resolvedURLs(
		for recipes: [InstallRecipe],
		fallbackURL: URL,
		resolveSourceURL: @Sendable (ArtifactProviderMetadata) async -> URL?
	) async -> [String] {
		var urls: [String] = []

		for recipe in recipes {
			switch recipe.source {
				case .file(let fileURL):
					urls.append(sanitizedForDisplay(fileURL.standardized.absoluteString))
				case .artifactProvider(let metadata):
					let resolvedURL = await resolveSourceURL(metadata) ?? fallbackURL
					urls.append(sanitizedForDisplay(resolvedURL.standardized.absoluteString))
			}
		}

		return uniquePreservingOrder(urls)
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
			scheme == "http" || scheme == "https",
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
