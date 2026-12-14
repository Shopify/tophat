//
//  ArtifactoryBuildsModelTests.swift
//  TophatTests
//

import Testing
import Foundation
import TophatFoundation

@testable import Tophat

@MainActor
struct ArtifactoryBuildsModelTests {
	private let sampleBuilds = [
		ArtifactoryBuild(
			branch: "main",
			builtAt: Date(timeIntervalSince1970: 2_000),
			fileName: "main.zip",
			downloadPath: "client/ios/main/main.zip"
		),
		ArtifactoryBuild(
			branch: "feature/x",
			builtAt: Date(timeIntervalSince1970: 1_000),
			fileName: "x.zip",
			downloadPath: "client/ios/feature-x/x.zip"
		)
	]

	private func makeModel(
		api: FakeArtifactoryAPI = FakeArtifactoryAPI(),
		token: String? = "token",
		installer: FakeInstaller = FakeInstaller(),
		clock: FakeClock = FakeClock()
	) -> (ArtifactoryBuildsModel, FakeArtifactoryAPI, FakeTokenStore, FakeInstaller) {
		let store = FakeTokenStore(token: token)

		let model = ArtifactoryBuildsModel(
			api: api,
			tokenStore: store,
			install: { recipe, context in try await installer.install(recipe, context) },
			reportError: { installer.reported.append($0) },
			now: { clock.now }
		)

		return (model, api, store, installer)
	}

	// MARK: - Loading

	@Test("Cleans up leftover downloads when created")
	func cleansUpAtInit() {
		let (_, api, _, _) = makeModel()

		#expect(api.staleCleanups == 1)
	}

	@Test("Loads builds when a token is stored")
	func loadsBuilds() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let (model, _, _, _) = makeModel(api: api)

		await model.load()

		#expect(model.listState == .loaded)
		#expect(model.builds == sampleBuilds)
		#expect(api.recentBuildsTokens == ["token"])
	}

	@Test("Shows an empty state when there are no builds")
	func showsEmptyState() async {
		let (model, _, _, _) = makeModel()

		await model.load()

		#expect(model.listState == .empty)
		#expect(model.builds.isEmpty)
	}

	@Test("Asks for a token without touching the network when none is stored")
	func missingToken() async {
		let (model, api, _, _) = makeModel(token: nil)

		await model.load()

		#expect(model.listState == .needsToken(.missing))
		#expect(api.recentBuildsTokens.isEmpty)
	}

	@Test("Keeps previous builds when a reload fails")
	func keepsBuildsOnFailure() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let (model, _, _, _) = makeModel(api: api)
		await model.load()

		api.listError = ArtifactoryError.network("offline")
		await model.load()

		#expect(model.listState == .failed(ArtifactoryError.network("offline").localizedDescription))
		#expect(model.builds == sampleBuilds)
	}

	// MARK: - Installing

	@Test("Downloads, installs and finishes a build")
	func installsBuild() async throws {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let (model, _, _, installer) = makeModel(api: api)
		await model.load()

		let build = sampleBuilds[0]
		await model.install(build)

		#expect(model.installStates[build.id] == .succeeded)
		#expect(api.downloads == [build.id])
		#expect(api.removedDownloads == [api.downloadURL])

		let (recipe, context) = try #require(installer.calls.first)

		#expect(recipe.source == .file(url: api.downloadURL))
		#expect(recipe.deviceInfo == .hinted(.init(platformHint: .iOS, destinationHint: .simulator)))
		#expect(context.applicationDisplayName == "main")
	}

	@Test("Reports download progress states in order")
	func progressStates() async {
		let api = FakeArtifactoryAPI()
		let installer = FakeInstaller()
		let (model, _, _, _) = makeModel(api: api, installer: installer)
		let build = sampleBuilds[0]

		var observed: [ArtifactoryBuildsModel.InstallState?] = []
		api.onDownload = { observed.append(model.installStates[build.id]) }
		installer.onInstall = { observed.append(model.installStates[build.id]) }

		await model.install(build)

		#expect(observed == [.downloading, .installing])
		#expect(model.installStates[build.id] == .succeeded)
	}

	@Test("Marks the build failed, reports the error, and removes the download when installing fails")
	func installFailure() async {
		let installer = FakeInstaller()
		installer.error = TestError.boom
		let api = FakeArtifactoryAPI()
		let (model, _, _, _) = makeModel(api: api, installer: installer)
		let build = sampleBuilds[0]

		await model.install(build)

		#expect(model.installStates[build.id] == .failed(TestError.boom.localizedDescription))
		#expect(installer.reported.count == 1)
		#expect(api.removedDownloads == [api.downloadURL])
	}

	@Test("Marks the build failed without installing when the download fails")
	func downloadFailure() async {
		let api = FakeArtifactoryAPI()
		api.downloadError = ArtifactoryError.notFound
		let installer = FakeInstaller()
		let (model, _, _, _) = makeModel(api: api, installer: installer)
		let build = sampleBuilds[0]

		await model.install(build)

		#expect(model.installStates[build.id] == .failed(ArtifactoryError.notFound.localizedDescription))
		#expect(installer.calls.isEmpty)
		#expect(api.removedDownloads.isEmpty)
	}

	@Test("Ignores a second install of a build that is already running")
	func ignoresDuplicateInstall() async {
		let api = FakeArtifactoryAPI()
		let installer = FakeInstaller()
		let gate = Gate()
		installer.gate = gate
		let (model, _, _, _) = makeModel(api: api, installer: installer)
		let build = sampleBuilds[0]

		let first = Task { await model.install(build) }
		await gate.waitUntilEntered()

		await model.install(build)

		#expect(api.downloads.count == 1)

		await gate.open()
		await first.value

		#expect(installer.calls.count == 1)
	}

	@Test("Allows retrying a failed build")
	func retryAfterFailure() async {
		let installer = FakeInstaller()
		installer.error = TestError.boom
		let api = FakeArtifactoryAPI()
		let (model, _, _, _) = makeModel(api: api, installer: installer)
		let build = sampleBuilds[0]

		await model.install(build)
		installer.error = nil
		await model.install(build)

		#expect(model.installStates[build.id] == .succeeded)
		#expect(api.downloads.count == 2)
	}

	@Test("Asks for a token instead of installing when none is stored")
	func installWithoutToken() async {
		let (model, api, _, _) = makeModel(token: nil)

		await model.install(sampleBuilds[0])

		#expect(model.listState == .needsToken(.missing))
		#expect(api.downloads.isEmpty)
	}

	// MARK: - Submitting a token

	@Test("Saves a valid token and loads builds")
	func submitValidToken() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let (model, _, store, _) = makeModel(api: api, token: nil)
		await model.load()

		let result = await model.submit(token: "  new-token \n")

		#expect(result == .saved)
		#expect(api.validatedTokens == ["new-token"])
		#expect(store.token == "new-token")
		#expect(model.listState == .loaded)
		#expect(api.recentBuildsTokens == ["new-token"])
	}

	@Test("Does not save a token the server rejects")
	func submitRejectedToken() async {
		let api = FakeArtifactoryAPI()
		api.validateError = ArtifactoryError.unauthorized
		let (model, _, store, _) = makeModel(api: api, token: nil)
		await model.load()

		let result = await model.submit(token: "bad")

		#expect(result == .rejected)
		#expect(store.token == nil)
		#expect(model.listState == .needsToken(.missing))
	}

	@Test("Does not save a token that cannot read the repository")
	func submitForbiddenToken() async {
		let api = FakeArtifactoryAPI()
		api.validateError = ArtifactoryError.forbidden
		let (model, _, store, _) = makeModel(api: api, token: nil)

		let result = await model.submit(token: "limited")

		#expect(result == .noAccess)
		#expect(store.token == nil)
	}

	@Test("Does not save a token when the network fails")
	func submitNetworkFailure() async {
		let api = FakeArtifactoryAPI()
		api.validateError = ArtifactoryError.network("offline")
		let (model, _, store, _) = makeModel(api: api, token: nil)

		let result = await model.submit(token: "token")

		#expect(result == .failed(ArtifactoryError.network("offline").localizedDescription))
		#expect(store.token == nil)
	}

	@Test("Rejects a blank token without contacting the server")
	func submitBlankToken() async {
		let (model, api, store, _) = makeModel(token: nil)

		let result = await model.submit(token: "  \n ")

		#expect(result == .failed("Enter a token."))
		#expect(api.validatedTokens.isEmpty)
		#expect(store.token == nil)
	}

	@Test("Reports a Keychain failure and does not load")
	func submitKeychainFailure() async {
		let (model, api, store, _) = makeModel(token: nil)
		store.saveError = TestError.boom

		let result = await model.submit(token: "token")

		#expect(result == .failed("Tophat could not save the token to the Keychain."))
		#expect(api.recentBuildsTokens.isEmpty)
	}

	@Test("Never exposes the token through published state or error text")
	func tokenIsNotExposed() async {
		let api = FakeArtifactoryAPI()
		api.validateError = ArtifactoryError.unauthorized
		let (model, _, _, _) = makeModel(api: api, token: nil)

		let result = await model.submit(token: "super-secret-token")

		#expect(!String(describing: result).contains("super-secret-token"))
		#expect(!String(describing: model.listState).contains("super-secret-token"))
	}

	// MARK: - Rejected tokens

	@Test("Asks for a new token when the stored one is rejected while listing")
	func listRejected() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let (model, _, _, _) = makeModel(api: api)
		await model.load()

		api.listError = ArtifactoryError.unauthorized
		await model.load()

		#expect(model.listState == .needsToken(.rejected))
		#expect(model.builds.isEmpty)
	}

	@Test("Explains when the stored token cannot read the repository")
	func listForbidden() async {
		let api = FakeArtifactoryAPI()
		api.listError = ArtifactoryError.forbidden
		let (model, _, _, _) = makeModel(api: api)

		await model.load()

		#expect(model.listState == .needsToken(.noAccess))
	}

	@Test("A rejected download fails the build and asks for a new token without an alert")
	func downloadRejected() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let installer = FakeInstaller()
		let (model, _, _, _) = makeModel(api: api, installer: installer)
		await model.load()

		api.downloadError = ArtifactoryError.unauthorized
		let build = sampleBuilds[0]
		await model.install(build)

		#expect(model.installStates[build.id] == .failed(ArtifactoryError.unauthorized.localizedDescription))
		#expect(model.listState == .needsToken(.rejected))
		#expect(installer.reported.isEmpty)
		#expect(installer.calls.isEmpty)
	}

	@Test("A new valid token replaces the rejected one and loads builds")
	func replaceRejectedToken() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		api.listError = ArtifactoryError.unauthorized
		let (model, _, store, _) = makeModel(api: api, token: "old")
		await model.load()

		api.listError = nil
		let result = await model.submit(token: "new")

		#expect(result == .saved)
		#expect(store.token == "new")
		#expect(model.listState == .loaded)
	}

	// MARK: - Refreshing

	@Test("Refresh always reloads")
	func refreshReloads() async {
		let api = FakeArtifactoryAPI()
		api.builds = [sampleBuilds[1]]
		let (model, _, _, _) = makeModel(api: api)
		await model.load()

		api.builds = sampleBuilds
		await model.refresh()

		#expect(model.builds == sampleBuilds)
		#expect(api.recentBuildsTokens.count == 2)
	}

	@Test("Reopening within a minute does not reload")
	func freshListIsKept() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let clock = FakeClock()
		let (model, _, _, _) = makeModel(api: api, clock: clock)
		await model.load()

		clock.advance(by: 59)
		await model.refreshIfStale()

		#expect(api.recentBuildsTokens.count == 1)
	}

	@Test("Reopening after a minute reloads")
	func staleListReloads() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let clock = FakeClock()
		let (model, _, _, _) = makeModel(api: api, clock: clock)
		await model.load()

		clock.advance(by: 61)
		await model.refreshIfStale()

		#expect(api.recentBuildsTokens.count == 2)
	}

	@Test("Reopening retries after a failure or a missing token")
	func retriesWhenNotLoaded() async {
		let api = FakeArtifactoryAPI()
		api.listError = ArtifactoryError.network("offline")
		let (model, _, _, _) = makeModel(api: api)
		await model.load()

		api.listError = nil
		api.builds = sampleBuilds
		await model.refreshIfStale()

		#expect(model.listState == .loaded)
	}

	@Test("Keeps showing the previous builds while reloading")
	func keepsRowsWhileLoading() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let gate = Gate()
		let (model, _, _, _) = makeModel(api: api)
		await model.load()

		api.listGate = gate
		let reload = Task { await model.refresh() }
		await gate.waitUntilEntered()

		#expect(model.listState == .loading)
		#expect(model.builds == sampleBuilds)

		await gate.open()
		await reload.value
	}

	@Test("Overlapping refreshes make one request")
	func refreshesCoalesce() async {
		let api = FakeArtifactoryAPI()
		api.builds = sampleBuilds
		let gate = Gate()
		api.listGate = gate
		let (model, _, _, _) = makeModel(api: api)

		let first = Task { await model.refresh() }
		await gate.waitUntilEntered()

		await model.refresh()
		await model.refreshIfStale()

		await gate.open()
		await first.value

		#expect(api.recentBuildsTokens.count == 1)
	}
}

// MARK: - Fakes

enum TestError: Error, LocalizedError {
	case boom

	var errorDescription: String? { "boom" }
}

final class FakeArtifactoryAPI: ArtifactoryAPI, @unchecked Sendable {
	var builds: [ArtifactoryBuild] = []
	var listError: Error?
	var downloadError: Error?
	var validateError: Error?
	var onDownload: (@MainActor () -> Void)?
	var listGate: Gate?

	let downloadURL = URL(fileURLWithPath: "/tmp/fake/app.zip")

	private(set) var recentBuildsTokens: [String] = []
	private(set) var validatedTokens: [String] = []
	private(set) var downloads: [String] = []
	private(set) var removedDownloads: [URL] = []
	private(set) var staleCleanups = 0

	func validateToken(_ token: String) async throws {
		validatedTokens.append(token)

		if let validateError {
			throw validateError
		}
	}

	func recentBuilds(token: String) async throws -> [ArtifactoryBuild] {
		recentBuildsTokens.append(token)

		if let listGate {
			await listGate.enter()
		}

		if let listError {
			throw listError
		}

		return builds
	}

	func download(_ build: ArtifactoryBuild, token: String) async throws -> URL {
		downloads.append(build.id)

		if let onDownload {
			await onDownload()
		}

		if let downloadError {
			throw downloadError
		}

		return downloadURL
	}

	func removeDownload(at url: URL) {
		removedDownloads.append(url)
	}

	func removeStaleDownloads() {
		staleCleanups += 1
	}
}

final class FakeTokenStore: TokenStoring, @unchecked Sendable {
	private(set) var token: String?
	var saveError: Error?

	init(token: String?) {
		self.token = token
	}

	func read() -> String? {
		token
	}

	func save(_ token: String) throws {
		if let saveError {
			throw saveError
		}

		self.token = token
	}

	func delete() throws {
		token = nil
	}
}

final class FakeClock: @unchecked Sendable {
	private(set) var now = Date(timeIntervalSince1970: 1_000_000)

	func advance(by seconds: TimeInterval) {
		now = now.addingTimeInterval(seconds)
	}
}

@MainActor
final class FakeInstaller {
	var error: Error?
	var gate: Gate?
	var onInstall: (() -> Void)?

	private(set) var calls: [(InstallRecipe, OperationContext)] = []
	var reported: [Error] = []

	func install(_ recipe: InstallRecipe, _ context: OperationContext) async throws {
		calls.append((recipe, context))
		onInstall?()

		if let gate {
			await gate.enter()
		}

		if let error {
			throw error
		}
	}
}

/// Holds an install open until a test releases it.
actor Gate {
	private var entered = false
	private var opened = false
	private var enterWaiters: [CheckedContinuation<Void, Never>] = []
	private var openWaiters: [CheckedContinuation<Void, Never>] = []

	func enter() async {
		entered = true
		enterWaiters.forEach { $0.resume() }
		enterWaiters = []

		if !opened {
			await withCheckedContinuation { openWaiters.append($0) }
		}
	}

	func waitUntilEntered() async {
		if !entered {
			await withCheckedContinuation { enterWaiters.append($0) }
		}
	}

	func open() {
		opened = true
		openWaiters.forEach { $0.resume() }
		openWaiters = []
	}
}
