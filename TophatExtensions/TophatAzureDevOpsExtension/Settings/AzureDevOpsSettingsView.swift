import SwiftUI

struct AzureDevOpsSettingsView: View {
	@State private var organization = ""
	@State private var enteredToken = ""
	@State private var savedOrganization: String?
	@State private var failure: String?

	var body: some View {
		Form {
			Section("Authentication") {
				TextField("Organization", text: $organization, prompt: Text("contoso"))
				SecureField("Personal Access Token", text: $enteredToken, prompt: Text("Token"))

				Text("Create an [organization-scoped personal access token](https://learn.microsoft.com/azure/devops/organizations/accounts/use-personal-access-tokens-to-authenticate) with Build (Read) access.")
					.font(.subheadline)
					.foregroundStyle(.secondary)

				if let savedOrganization {
					Text("A token is saved for \(savedOrganization).")
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}

				if let failure {
					Text(failure)
						.font(.subheadline)
						.foregroundStyle(.red)
				}

				HStack {
					Button(action: save) {
						if savedOrganization == nil {
							Text("Save Token")
						} else {
							Text("Replace Token")
						}
					}
					.disabled(organization.isEmpty || enteredToken.isEmpty)

					if savedOrganization != nil {
						Button("Remove Token", role: .destructive, action: remove)
					}
				}
			}
		}
		.formStyle(.grouped)
		.onAppear(perform: load)
	}

	private func load() {
		update {
			savedOrganization = try AzureDevOpsCredentialStore.load()?.organization
			organization = savedOrganization ?? ""
		}
	}

	private func save() {
		update {
			let credential = try AzureDevOpsCredential(
				organization: organization.trimmingCharacters(in: .whitespacesAndNewlines),
				token: enteredToken
			)
			try AzureDevOpsCredentialStore.save(credential)
			savedOrganization = credential.organization
			organization = credential.organization
			enteredToken = ""
		}
	}

	private func remove() {
		update {
			try AzureDevOpsCredentialStore.remove()
			savedOrganization = nil
			organization = ""
			enteredToken = ""
		}
	}

	private func update(_ action: () throws -> Void) {
		do {
			try action()
			failure = nil
		} catch {
			failure = ((error as? AzureDevOpsError) ?? .keychainUnavailable).failureReason
		}
	}
}
