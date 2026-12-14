//
//  ArtifactoryError.swift
//  Tophat
//

import Foundation

/// Errors produced while talking to Artifactory.
///
/// Cases and messages never include the access token.
enum ArtifactoryError: Error, Equatable {
	/// The token is missing, invalid, or expired (HTTP 401).
	case unauthorized

	/// The token is valid but cannot read the repository (HTTP 403).
	case forbidden

	/// The requested artifact no longer exists (HTTP 404).
	case notFound

	/// Artifactory answered with an unexpected status code.
	case server(status: Int)

	/// The request could not be completed, for example because the network is offline.
	case network(String)

	/// The response could not be understood.
	case malformedResponse
}

extension ArtifactoryError: LocalizedError {
	var errorDescription: String? {
		switch self {
			case .unauthorized:
				"Your Artifactory token was rejected."
			case .forbidden:
				"This token cannot read mobile_artifacts."
			case .notFound:
				"This build is no longer available."
			case .server(let status):
				"Artifactory returned an unexpected response (\(status))."
			case .network(let description):
				"Unable to reach Artifactory. \(description)"
			case .malformedResponse:
				"Artifactory returned a response Tophat could not read."
		}
	}
}
