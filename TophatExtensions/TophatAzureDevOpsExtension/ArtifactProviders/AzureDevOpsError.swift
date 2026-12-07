import Foundation

// Do not attach underlying errors, URLs, or request data to errors sent over XPC.
enum AzureDevOpsError: LocalizedError {
	case invalidOrganization
	case invalidProject
	case invalidPipelineID
	case invalidRunID
	case invalidArtifactName
	case invalidToken
	case credentialsNotSet
	case organizationMismatch
	case keychainUnavailable
	case unauthorized
	case forbidden
	case artifactNotFound
	case rateLimited
	case requestFailed
	case invalidMetadata
	case invalidDownloadURL
	case signedDownloadUnavailable
	case invalidArchive
	case stagingFailed
	case invalidStagingLocation

	var errorDescription: String? {
		String(localized: "Azure DevOps Artifact Error")
	}

	var failureReason: String? {
		switch self {
			case .invalidOrganization: String(localized: "Enter an Azure DevOps organization name, not a URL.")
			case .invalidProject: String(localized: "Enter a valid Azure DevOps project name or ID.")
			case .invalidPipelineID: String(localized: "The pipeline ID must be a positive number.")
			case .invalidRunID: String(localized: "The run ID must be a positive number.")
			case .invalidArtifactName: String(localized: "Enter the exact name of the published Pipeline Artifact.")
			case .invalidToken: String(localized: "Enter a personal access token without spaces.")
			case .credentialsNotSet: String(localized: "An Azure DevOps personal access token is required.")
			case .organizationMismatch: String(localized: "The link points to an organization other than the one configured in Tophat.")
			case .keychainUnavailable: String(localized: "Tophat couldn’t access the Azure DevOps credential in Keychain.")
			case .unauthorized: String(localized: "Azure DevOps didn’t accept the personal access token.")
			case .forbidden: String(localized: "The token doesn’t have access to the requested artifact.")
			case .artifactNotFound: String(localized: "The artifact wasn’t found, may have expired, or isn’t visible to your account.")
			case .rateLimited: String(localized: "Azure DevOps is limiting requests.")
			case .requestFailed: String(localized: "Tophat couldn’t complete the Azure DevOps request.")
			case .invalidMetadata: String(localized: "Azure DevOps didn’t return a download link for this artifact.")
			case .invalidDownloadURL: String(localized: "Azure DevOps didn’t provide a secure download URL.")
			case .signedDownloadUnavailable: String(localized: "The temporary artifact download link was denied or expired.")
			case .invalidArchive: String(localized: "The artifact download isn’t a ZIP archive.")
			case .stagingFailed: String(localized: "Tophat couldn’t prepare or remove the temporary artifact file.")
			case .invalidStagingLocation: String(localized: "The artifact isn’t in the Azure DevOps staging directory.")
		}
	}

	var recoverySuggestion: String? {
		switch self {
			case .credentialsNotSet, .organizationMismatch:
				String(localized: "In Tophat Settings → Extensions → Azure DevOps, add a token for the organization in the link.")
			case .unauthorized:
				String(localized: "Check whether the token has expired, become inactive, or been revoked. Replace it in the Azure DevOps extension settings.")
			case .forbidden:
				String(localized: "Check Build (Read) scope, project permissions, and organization policy.")
			case .artifactNotFound:
				String(localized: "Check the project, pipeline ID, run ID, and artifact name in the link.")
			case .rateLimited, .requestFailed:
				String(localized: "Try again later.")
			case .signedDownloadUnavailable:
				String(localized: "Try the install again to request a fresh download link.")
			case .invalidMetadata, .invalidArchive:
				String(localized: "Verify that the run published the named artifact as a Pipeline Artifact.")
			default: nil
		}
	}
}
