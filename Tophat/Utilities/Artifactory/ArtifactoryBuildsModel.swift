//
//  ArtifactoryBuildsModel.swift
//  Tophat
//

import Foundation
import Observation
import TophatFoundation

/// Drives the Artifactory builds section of the menu: loading the list and installing builds from it.
@MainActor @Observable
final class ArtifactoryBuildsModel {
	/// Why the list cannot be shown until the user provides a token.
	enum TokenIssue: Equatable {
		/// No token is stored.
		case missing

		/// Artifactory rejected the stored token.
		case rejected

		/// The stored token is valid but cannot read the repository.
		case noAccess
	}

	/// What the section is currently showing.
	enum ListState: Equatable {
		/// Nothing has been requested yet.
		case idle
		case needsToken(TokenIssue)
		case loading
		case empty
		case failed(String)
		case loaded
	}

	/// The progress of installing one build. A build with no state is idle.
	enum InstallState: Equatable {
		case downloading
		case installing
		case succeeded
		case failed(String)
	}

	/// The outcome of offering a token to the model.
	enum TokenSubmissionResult: Equatable {
		case saved
		case rejected
		case noAccess
		case failed(String)
	}

	typealias Installer = @Sendable (InstallRecipe, OperationContext) async throws -> Void

	private(set) var listState: ListState = .idle
	private(set) var builds: [ArtifactoryBuild] = []
	private(set) var installStates: [String: InstallState] = [:]

	private let api: ArtifactoryAPI
	private let tokenStore: TokenStoring
	private let installer: Installer
	private let reportError: @MainActor (Error) -> Void
	private let now: () -> Date

	private var lastLoadedAt: Date?

	/// How long a loaded list is considered fresh when the menu is reopened.
	private let freshnessInterval: TimeInterval = 60

	/// - Parameters:
	///   - api: Where builds are listed and downloaded from.
	///   - tokenStore: Where the access token is kept.
	///   - install: Installs and launches a downloaded build.
	///   - reportError: Tells the user about a failed install.
	///   - now: The current time, replaceable in tests.
	init(
		api: ArtifactoryAPI,
		tokenStore: TokenStoring,
		install: @escaping Installer,
		reportError: @escaping @MainActor (Error) -> Void,
		now: @escaping () -> Date = Date.init
	) {
		self.api = api
		self.tokenStore = tokenStore
		self.installer = install
		self.reportError = reportError
		self.now = now

		api.removeStaleDownloads()
	}

	/// Loads the list of builds, keeping the previous list visible while it loads or if loading fails.
	func load() async {
		guard let token = tokenStore.read() else {
			builds = []
			listState = .needsToken(.missing)
			return
		}

		listState = .loading

		do {
			builds = try await api.recentBuilds(token: token)
			listState = builds.isEmpty ? .empty : .loaded
			lastLoadedAt = now()
			pruneInstallStates()
		} catch {
			if let issue = tokenIssue(for: error) {
				builds = []
				listState = .needsToken(issue)
			} else {
				listState = .failed(error.localizedDescription)
			}
		}
	}

	/// Reloads the list, unless a load is already running.
	func refresh() async {
		guard listState != .loading else {
			return
		}

		await load()
	}

	/// Reloads the list unless it was loaded recently, so reopening the menu does not repeat requests.
	func refreshIfStale() async {
		guard listState != .loading else {
			return
		}

		if listState == .loaded || listState == .empty, let lastLoadedAt, now().timeIntervalSince(lastLoadedAt) < freshnessInterval {
			return
		}

		await load()
	}

	/// Checks a token with Artifactory and, if it is accepted, stores it in the Keychain and loads builds.
	///
	/// A token that is rejected or cannot be checked is never stored.
	func submit(token: String) async -> TokenSubmissionResult {
		let token = token.trimmingCharacters(in: .whitespacesAndNewlines)

		guard !token.isEmpty else {
			return .failed("Enter a token.")
		}

		do {
			try await api.validateToken(token)
		} catch ArtifactoryError.unauthorized {
			return .rejected
		} catch ArtifactoryError.forbidden {
			return .noAccess
		} catch {
			return .failed(error.localizedDescription)
		}

		do {
			try tokenStore.save(token)
		} catch {
			return .failed("Tophat could not save the token to the Keychain.")
		}

		await load()
		return .saved
	}

	/// Downloads a build, installs it on the simulator, and launches it.
	func install(_ build: ArtifactoryBuild) async {
		switch installStates[build.id] {
			case .downloading, .installing:
				return
			case .succeeded, .failed, nil:
				break
		}

		guard let token = tokenStore.read() else {
			listState = .needsToken(.missing)
			return
		}

		installStates[build.id] = .downloading

		var downloadedURL: URL?

		defer {
			if let downloadedURL {
				api.removeDownload(at: downloadedURL)
			}
		}

		do {
			let url = try await api.download(build, token: token)
			downloadedURL = url

			installStates[build.id] = .installing

			let recipe = InstallRecipe(
				source: .file(url: url),
				deviceInfo: .hinted(InstallRecipe.DeviceHints(platformHint: .iOS, destinationHint: .simulator))
			)

			try await installer(recipe, OperationContext(applicationDisplayName: build.branch))

			installStates[build.id] = .succeeded
			clearSucceededState(of: build.id)
		} catch {
			installStates[build.id] = .failed(error.localizedDescription)

			// A token problem is explained by the section, which asks for a new token.
			if let issue = tokenIssue(for: error) {
				listState = .needsToken(issue)
			} else {
				reportError(error)
			}
		}
	}

	// MARK: - Private

	private func tokenIssue(for error: Error) -> TokenIssue? {
		switch error as? ArtifactoryError {
			case .unauthorized:
				.rejected
			case .forbidden:
				.noAccess
			default:
				nil
		}
	}

	private func clearSucceededState(of id: String) {
		Task { [weak self] in
			try? await Task.sleep(for: .seconds(2))

			if self?.installStates[id] == .succeeded {
				self?.installStates[id] = nil
			}
		}
	}

	/// Forgets finished installs for builds that are no longer listed.
	private func pruneInstallStates() {
		let listedIDs = Set(builds.map(\.id))

		installStates = installStates.filter { id, state in
			switch state {
				case .downloading, .installing:
					true
				case .succeeded, .failed:
					listedIDs.contains(id)
			}
		}
	}
}
