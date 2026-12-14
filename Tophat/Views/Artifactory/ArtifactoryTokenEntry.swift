//
//  ArtifactoryTokenEntry.swift
//  Tophat
//

import SwiftUI

/// An inline form for entering an Artifactory access token. The token is checked before it is saved.
struct ArtifactoryTokenEntry: View {
	@Environment(ArtifactoryBuildsModel.self) private var model

	/// Called when the form is finished, because the token was saved or the user cancelled.
	let onFinish: () -> Void

	@State private var token = ""
	@State private var isValidating = false
	@State private var errorMessage: String?

	@FocusState private var isFocused: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			SecureField("Paste your Artifactory token", text: $token)
				.textFieldStyle(.roundedBorder)
				.font(.system(size: 13))
				.focused($isFocused)
				.disabled(isValidating)
				.onSubmit { Task { await save() } }

			if let errorMessage {
				Text(errorMessage)
					.font(.system(size: 12))
					.foregroundColor(.red)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				if isValidating {
					ProgressView()
						.progressViewStyle(.circular)
						.controlSize(.small)
						.labelsHidden()
				}

				Button("Cancel", action: cancel)
					.keyboardShortcut(.cancelAction)

				Button("Save") {
					Task { await save() }
				}
				.keyboardShortcut(.defaultAction)
				.disabled(token.isEmpty || isValidating)
			}
			.controlSize(.regular)
		}
		.task {
			isFocused = true
		}
	}

	private func save() async {
		guard !token.isEmpty, !isValidating else {
			return
		}

		isValidating = true
		errorMessage = nil

		let result = await model.submit(token: token)

		isValidating = false

		switch result {
			case .saved:
				token = ""
				onFinish()
			case .rejected:
				errorMessage = "Artifactory rejected this token."
			case .noAccess:
				errorMessage = "This token cannot read mobile_artifacts."
			case .failed(let message):
				errorMessage = message
		}
	}

	private func cancel() {
		token = ""
		errorMessage = nil
		onFinish()
	}
}
