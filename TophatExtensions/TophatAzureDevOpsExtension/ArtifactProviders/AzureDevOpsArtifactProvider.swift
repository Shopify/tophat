import Foundation
import TophatKit

struct AzureDevOpsArtifactProvider: ArtifactProvider {
	static let id = "azure-devops"
	static let title: LocalizedStringResource = "Azure DevOps"

	@Parameter(key: "organization", title: "Organization", prompt: "contoso")
	var organization: String

	@Parameter(key: "project", title: "Project")
	var project: String

	@Parameter(key: "pipeline_id", title: "Pipeline ID", help: "Use the pipeline definition ID, not its name.")
	var pipelineID: String

	@Parameter(key: "run_id", title: "Run ID", help: "Use the numeric run ID, not the build number.")
	var runID: String

	@Parameter(key: "artifact_name", title: "Artifact Name")
	var artifactName: String

	func retrieve() async throws -> some ArtifactProviderResult {
		let artifact = try AzureDevOpsArtifact(
			organization: organization,
			project: project,
			pipelineID: pipelineID,
			runID: runID,
			name: artifactName
		)
		let retriever = AzureDevOpsArtifactRetriever(loadCredential: AzureDevOpsCredentialStore.load)
		return .result(localURL: try await retriever.retrieve(artifact))
	}

	func cleanUp(localURL: URL) async throws {
		try AzureDevOpsArtifactStaging().cleanUp(localURL: localURL)
	}
}
