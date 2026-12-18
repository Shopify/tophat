import SwiftUI
import TophatKit

@main
struct TophatAzureDevOpsExtension: TophatExtension, ArtifactProviding, SettingsProviding {
	static let title: LocalizedStringResource = "Azure DevOps"

	static var artifactProviders: some ArtifactProviders {
		AzureDevOpsArtifactProvider()
	}

	static var settings: some View {
		AzureDevOpsSettingsView()
	}
}
