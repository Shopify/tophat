import Foundation
import Testing

struct AzureDevOpsArtifactTests {
	@Test func encodesPathAndQueryValuesIndependently() throws {
		let artifact = try AzureDevOpsArtifact(
			organization: "Contoso-42",
			project: "App Mobile – #1?",
			pipelineID: "0042",
			runID: "1042",
			name: "app + &x=%2F#name"
		)
		let request = try artifact.metadataRequest(token: "example-token")
		let url = try #require(request.url)
		#expect(url.host() == "dev.azure.com")
		#expect(url.scheme == "https")
		#expect(url.path() == "/contoso-42/App%20Mobile%20%E2%80%93%20%231%3F/_apis/pipelines/42/runs/1042/artifacts")
		#expect(url.path(percentEncoded: false) == "/contoso-42/App Mobile – #1?/_apis/pipelines/42/runs/1042/artifacts")
		#expect(url.absoluteString.contains("artifactName=app%20%2B%20%26x%3D%252F%23name"))
		let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
		#expect(query == [
			URLQueryItem(name: "artifactName", value: "app + &x=%2F#name"),
			URLQueryItem(name: "$expand", value: "signedContent"),
			URLQueryItem(name: "api-version", value: "7.1")
		])
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Basic OmV4YW1wbGUtdG9rZW4=")
		#expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
	}

	@Test(arguments: ["", "https://dev.azure.com/contoso", "contoso/path", "contoso@other", "-contoso", "contoso-", "contoso\n"])
	func rejectsInvalidOrganizations(value: String) {
		#expect(throws: AzureDevOpsError.invalidOrganization) {
			try AzureDevOpsArtifact(organization: value, project: "Project", pipelineID: "1", runID: "2", name: "app")
		}
	}

	@Test(arguments: ["", ".", "..", "project/other", "project\\other", "\n", "  "])
	func rejectsInvalidProjects(value: String) {
		#expect(throws: AzureDevOpsError.invalidProject) {
			try AzureDevOpsArtifact(organization: "contoso", project: value, pipelineID: "1", runID: "2", name: "app")
		}
	}

	@Test(arguments: ["", "0", "-1", "+2", " 3", "2147483648", "١٢"])
	func rejectsInvalidIDs(value: String) {
		#expect(throws: AzureDevOpsError.invalidPipelineID) {
			try AzureDevOpsArtifact(organization: "contoso", project: "Project", pipelineID: value, runID: "2", name: "app")
		}
		#expect(throws: AzureDevOpsError.invalidRunID) {
			try AzureDevOpsArtifact(organization: "contoso", project: "Project", pipelineID: "1", runID: value, name: "app")
		}
	}

	@Test func validatesArtifactNameAndCredential() throws {
		#expect(throws: AzureDevOpsError.invalidArtifactName) {
			try AzureDevOpsArtifact(organization: "contoso", project: "Project", pipelineID: "1", runID: "2", name: " ")
		}
		#expect(throws: AzureDevOpsError.invalidToken) {
			try AzureDevOpsCredential(organization: "contoso", token: "bad token")
		}
		let credential = try AzureDevOpsCredential(organization: "Contoso", token: "  example-token\n")
		#expect(credential.organization == "contoso")
		#expect(credential.token == "example-token")
	}
}
