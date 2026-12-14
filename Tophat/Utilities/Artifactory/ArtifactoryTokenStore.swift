//
//  ArtifactoryTokenStore.swift
//  Tophat
//

import Foundation
import SimpleKeychain

/// Storage for the Artifactory access token.
protocol TokenStoring: Sendable {
	/// The stored token, or `nil` if there is none.
	func read() -> String?

	func save(_ token: String) throws

	func delete() throws
}

/// Stores the Artifactory access token in the macOS Keychain.
///
/// The token is a generic password item with account `ArtifactoryAccessToken` under the service
/// named after the app's bundle identifier (`com.shopify.Tophat`).
struct KeychainTokenStore: TokenStoring {
	static let key = "ArtifactoryAccessToken"

	private let keychain = SimpleKeychain()

	func read() -> String? {
		try? keychain.string(forKey: Self.key)
	}

	func save(_ token: String) throws {
		try keychain.set(token, forKey: Self.key)
	}

	func delete() throws {
		try keychain.deleteItem(forKey: Self.key)
	}
}
