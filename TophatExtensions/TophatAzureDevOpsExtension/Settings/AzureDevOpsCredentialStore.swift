import Foundation
import SimpleKeychain

enum AzureDevOpsCredentialStore {
	private static let key = "AzureDevOpsCredential"

	static func load() throws -> AzureDevOpsCredential? {
		do {
			let data = try SimpleKeychain().data(forKey: key)
			let credential = try JSONDecoder().decode(AzureDevOpsCredential.self, from: data)
			return try AzureDevOpsCredential(organization: credential.organization, token: credential.token)
		} catch SimpleKeychainError.itemNotFound {
			return nil
		} catch {
			throw AzureDevOpsError.keychainUnavailable
		}
	}

	static func save(_ credential: AzureDevOpsCredential) throws {
		do {
			// Replace both fields in one Keychain item; do not remove the old item before writing.
			let data = try JSONEncoder().encode(credential)
			try SimpleKeychain().set(data, forKey: key)
		} catch {
			throw AzureDevOpsError.keychainUnavailable
		}
	}

	static func remove() throws {
		do {
			try SimpleKeychain().deleteItem(forKey: key)
		} catch SimpleKeychainError.itemNotFound {
			return
		} catch {
			throw AzureDevOpsError.keychainUnavailable
		}
	}
}
