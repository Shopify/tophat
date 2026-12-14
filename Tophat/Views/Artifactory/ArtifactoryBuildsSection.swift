//
//  ArtifactoryBuildsSection.swift
//  Tophat
//

import SwiftUI

/// A collapsible section of the menu listing recent iOS simulator builds from Artifactory.
struct ArtifactoryBuildsSection: View {
	@Environment(\.scenePhase) private var scenePhase
	@Environment(ArtifactoryBuildsModel.self) private var model

	@AppStorage("ShowArtifactoryBuilds") private var expanded = true

	@State private var isEnteringToken = false

	var body: some View {
		CollapsibleSection("Artifactory Builds", expanded: $expanded) {
			content
		}
		.overlay(alignment: .topTrailing) {
			if expanded {
				refreshControl
			}
		}
		.task(id: expanded) {
			if expanded, model.listState == .idle {
				await model.load()
			}
		}
		.onChange(of: scenePhase) { _, newValue in
			if newValue == .active, expanded {
				Task { await model.refreshIfStale() }
			}
		}
	}

	@ViewBuilder
	private var refreshControl: some View {
		Group {
			if model.listState == .loading {
				ProgressView()
					.progressViewStyle(.circular)
					.controlSize(.mini)
					.labelsHidden()
			} else {
				Button {
					Task { await model.refresh() }
				} label: {
					Image(systemName: "arrow.clockwise")
						.font(.callout)
				}
				.buttonStyle(.plain)
				.foregroundColor(.secondary)
				.help("Refresh builds")
				.accessibilityLabel("Refresh builds")
			}
		}
		.frame(width: 16, height: 16)
		.padding(.top, Theme.Size.menuPaddingVertical + 1)
		// Sits to the left of the section's disclosure chevron.
		.padding(.trailing, Theme.Size.menuPaddingHorizontal + 24)
	}

	@ViewBuilder
	private var content: some View {
		switch model.listState {
			case .idle, .loading where model.builds.isEmpty:
				message("Loading builds…", showsProgress: true)

			case .needsToken(.missing):
				tokenNeeded("Add an Artifactory token to see builds.", actionTitle: "Enter Token…")

			case .needsToken(.rejected):
				tokenNeeded("Your Artifactory token was rejected.", actionTitle: "Enter New Token…")

			case .needsToken(.noAccess):
				tokenNeeded("This token cannot read mobile_artifacts.", actionTitle: "Enter New Token…")

			case .empty:
				message("No iOS builds found.")

			case .failed(let description) where model.builds.isEmpty:
				message(description, actionTitle: "Retry") {
					Task { await model.refresh() }
				}

			case .loading, .failed, .loaded:
				builds
		}
	}

	private var builds: some View {
		ScrollView(.vertical, showsIndicators: false) {
			VStack(alignment: .leading, spacing: 0) {
				ForEach(model.builds) { build in
					ArtifactoryBuildRow(build: build, installState: model.installStates[build.id]) {
						Task { await model.install(build) }
					}
				}
			}
		}
		.frame(maxHeight: 240)
	}

	/// A message explaining that a token is needed, with a button that reveals the entry form right here.
	private func tokenNeeded(_ text: String, actionTitle: LocalizedStringKey) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			messageText(text)

			if isEnteringToken {
				ArtifactoryTokenEntry {
					isEnteringToken = false
				}
			} else {
				actionButton(actionTitle) {
					isEnteringToken = true
				}
			}
		}
		.padding(.vertical, Theme.Size.menuPaddingVertical + 2)
		.padding(.horizontal, Theme.Size.menuPaddingHorizontal)
	}

	private func message(
		_ text: String,
		showsProgress: Bool = false,
		actionTitle: LocalizedStringKey? = nil,
		action: @escaping () -> Void = {}
	) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack(spacing: 6) {
				if showsProgress {
					ProgressView()
						.progressViewStyle(.circular)
						.controlSize(.small)
						.labelsHidden()
				}

				messageText(text)
			}

			if let actionTitle {
				actionButton(actionTitle, action: action)
			}
		}
		.padding(.vertical, Theme.Size.menuPaddingVertical + 2)
		.padding(.horizontal, Theme.Size.menuPaddingHorizontal)
	}

	private func messageText(_ text: String) -> some View {
		HStack(spacing: 0) {
			Text(text)
				.font(.system(size: 13))
				.foregroundColor(.secondary)
				.fixedSize(horizontal: false, vertical: true)

			Spacer(minLength: 0)
		}
	}

	private func actionButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
		Button(title, action: action)
			.buttonStyle(InlineButtonStyle(font: .system(size: 12)))
	}
}
