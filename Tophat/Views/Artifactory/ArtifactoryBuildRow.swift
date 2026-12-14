//
//  ArtifactoryBuildRow.swift
//  Tophat
//

import SwiftUI

/// One build in the Artifactory builds section: its branch, when it was built, and a button to run it.
struct ArtifactoryBuildRow: View {
	let build: ArtifactoryBuild
	let installState: ArtifactoryBuildsModel.InstallState?
	let run: () -> Void

	var body: some View {
		HStack(spacing: 8) {
			VStack(alignment: .leading, spacing: 2) {
				Text(build.branch)
					.font(.system(size: 14))
					.foregroundColor(.primary)
					.lineLimit(1)
					.truncationMode(.tail)
					.help(build.branch)

				Text(builtAtDescription)
					.font(.system(size: 12))
					.opacity(0.8)
					.foregroundColor(.secondary)
					.help(build.builtAt.formatted(date: .abbreviated, time: .shortened))
			}
			.accessibilityElement(children: .combine)
			.accessibilityLabel("\(build.branch), built \(builtAtDescription)")

			Spacer(minLength: 0)

			action
		}
		.padding(.vertical, Theme.Size.menuPaddingVertical + 2)
		.padding(.horizontal, Theme.Size.menuPaddingHorizontal)
	}

	private var builtAtDescription: String {
		build.builtAt.formatted(.relative(presentation: .named))
	}

	@ViewBuilder
	private var action: some View {
		switch installState {
			case nil:
				runButton("Run", accessibilityTitle: "Run")

			case .downloading:
				progress("Downloading…")

			case .installing:
				progress("Installing…")

			case .succeeded:
				Image(systemName: "checkmark.circle.fill")
					.foregroundColor(.secondary)
					.accessibilityLabel("Launched")

			case .failed(let message):
				runButton("Retry", accessibilityTitle: "Retry")
					.help(message)
		}
	}

	private func runButton(_ title: LocalizedStringKey, accessibilityTitle: String) -> some View {
		Button(title, action: run)
			.buttonStyle(InlineButtonStyle(font: .system(size: 12)))
			.accessibilityLabel("\(accessibilityTitle) \(build.branch) on simulator")
	}

	private func progress(_ title: LocalizedStringKey) -> some View {
		HStack(spacing: 6) {
			ProgressView()
				.progressViewStyle(.circular)
				.controlSize(.small)
				.labelsHidden()

			Text(title)
				.font(.system(size: 12))
				.foregroundColor(.secondary)
		}
	}
}
