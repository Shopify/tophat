//
//  ArtifactoryBuild.swift
//  Tophat
//

import Foundation

/// An installable iOS simulator build published to Artifactory.
struct ArtifactoryBuild: Identifiable, Equatable, Sendable {
	/// The name of the branch the build was made from.
	let branch: String

	/// When the build was made.
	let builtAt: Date

	/// The name of the archive.
	let fileName: String

	/// The location of the archive relative to the root of the repository.
	let downloadPath: String

	var id: String {
		downloadPath
	}
}
