import Foundation

struct AzureDevOpsArtifact: Sendable {
	let organization: String
	private let project: String
	private let pipelineID: Int32
	private let runID: Int32
	private let name: String

	init(organization: String, project: String, pipelineID: String, runID: String, name: String) throws {
		self.organization = try Self.validatedOrganization(organization)
		guard Self.isNonblank(project), project != ".", project != "..", !project.contains("/"), !project.contains("\\") else {
			throw AzureDevOpsError.invalidProject
		}
		guard let pipelineID = Self.positiveID(pipelineID) else {
			throw AzureDevOpsError.invalidPipelineID
		}
		guard let runID = Self.positiveID(runID) else {
			throw AzureDevOpsError.invalidRunID
		}
		guard Self.isNonblank(name) else {
			throw AzureDevOpsError.invalidArtifactName
		}

		self.project = project
		self.pipelineID = pipelineID
		self.runID = runID
		self.name = name
	}

	static func validatedOrganization(_ value: String) throws -> String {
		let bytes = value.utf8
		guard let first = bytes.first, let last = bytes.last,
			isASCIIAlphanumeric(first), isASCIIAlphanumeric(last),
			bytes.allSatisfy({ isASCIIAlphanumeric($0) || $0 == 45 }) else {
			throw AzureDevOpsError.invalidOrganization
		}
		return value.lowercased()
	}

	func metadataRequest(token: String) throws -> URLRequest {
		// Encode user values as individual path segments or query values, including literal plus signs.
		let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
		guard let encodedProject = project.addingPercentEncoding(withAllowedCharacters: allowed),
			let encodedName = name.addingPercentEncoding(withAllowedCharacters: allowed) else {
			throw AzureDevOpsError.requestFailed
		}

		var components = URLComponents()
		components.scheme = "https"
		components.host = "dev.azure.com"
		components.percentEncodedPath = "/\(organization)/\(encodedProject)/_apis/pipelines/\(pipelineID)/runs/\(runID)/artifacts"
		components.percentEncodedQueryItems = [
			URLQueryItem(name: "artifactName", value: encodedName),
			URLQueryItem(name: "$expand", value: "signedContent"),
			URLQueryItem(name: "api-version", value: "7.1")
		]

		guard let url = components.url else {
			throw AzureDevOpsError.requestFailed
		}

		var request = URLRequest(url: url)
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		request.setValue("Basic \(Data(":\(token)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
		return request
	}

	private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
		(48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
	}

	private static func positiveID(_ value: String) -> Int32? {
		guard value.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int32(value), id > 0 else {
			return nil
		}
		return id
	}

	private static func isNonblank(_ value: String) -> Bool {
		!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.rangeOfCharacter(from: .controlCharacters) == nil
	}
}

struct AzureDevOpsCredential: Codable, Sendable {
	let organization: String
	let token: String

	init(organization: String, token: String) throws {
		self.organization = try AzureDevOpsArtifact.validatedOrganization(organization)
		let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !token.isEmpty, token.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
			throw AzureDevOpsError.invalidToken
		}
		self.token = token
	}
}
