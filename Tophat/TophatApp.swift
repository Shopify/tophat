//
//  TophatApp.swift
//  Tophat
//
//  Created by Lukas Romsicki on 2022-10-26.
//  Copyright © 2022 Shopify. All rights reserved.
//

import SwiftUI
import Combine
import Logging
import LoggingOSLog
import ServiceManagement
import UserNotifications
import Sparkle
import TophatServer
import AndroidDeviceKit
import AppleDeviceKit
import TophatFoundation
import TophatControlServices
import SwiftData

let log = Logger(label: Bundle.main.bundleIdentifier!)

@main
struct TophatApp: App {
	// Weak delegate rule doesn't apply in SwiftUI structures.
	// swiftlint:disable weak_delegate
	@NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

	init() {
		LoggingSystem.bootstrap(LoggingOSLog.init)

		log.info("Launching Tophat application")

		AndroidDeviceKit.log = log
		AppleDeviceKit.log = log
		TophatControlServices.log = log
	}

	var body: some Scene {
		Settings {
			SettingsView()
				.showDockIconWhenOpen()
				.environment(appDelegate.updateController)
				.environment(appDelegate.extensionHost)
				.environment(appDelegate.deviceManager)
				.environmentObject(appDelegate.utilityPathPreferences)
				.environmentObject(appDelegate.launchAtLoginController)
				.environmentObject(appDelegate.symbolicLinkManager)
		}
		.modelContainer(appDelegate.modelContainer)
	}
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
	// Hope nobody is running a Jedi Academy server...
	@AppStorage("ListenPort") private var listenPort: Int = 29070
	@AppStorage("HasCompletedFirstLaunch") private var hasCompletedFirstLaunch = false

	let modelContainer = try! ModelContainer(
		for: QuickLaunchEntry.self,
		configurations: ModelConfiguration(
			url: .applicationSupportDirectory
				.appending(component: Bundle.main.bundleIdentifier!)
				.appending(component: "Tophat.store")
		)
	)

	private var menuBarExtra: FluidMenuBarExtra?

	private let sparkleUpdaterController = SPUStandardUpdaterController(
		startingUpdater: true,
		updaterDelegate: nil,
		userDriverDelegate: nil
	)

	let extensionHost = ExtensionHost()
	private let server = TophatServer()
	private let urlHandler = URLReader()
	private let remoteControlReceiver: RemoteControlReceiver

	let deviceManager: DeviceManager
	let utilityPathPreferences: UtilityPathPreferences
	let symbolicLinkManager = TophatCtlSymbolicLinkManager()
	let launchAtLoginController = LaunchAtLoginController()

	let updateController: UpdateController

	private let deviceSelectionManager: DeviceSelectionManager
	private let taskStatusReporter: TaskStatusReporter
	private let installCoordinator: InstallCoordinator

	private let launchApp: LaunchAppAction
	private let artifactoryBuildsModel: ArtifactoryBuildsModel
	private let prepareDevice: PrepareDeviceAction
	private let mirrorDeviceDisplay: MirrorDeviceDisplayAction
	private let showOnboardingWindow: ShowOnboardingWindowAction

	private var onboardingWindow: NSWindow?

	private var cancellables = Set<AnyCancellable>()

	override init() {
		self.deviceManager = DeviceManager(sources: [
			AppleDevices.self,
			AndroidDevices.self
		])

		self.remoteControlReceiver = RemoteControlReceiver(
			extensionHost: extensionHost,
			modelContainer: modelContainer,
			deviceEnumerator: deviceManager
		)

		self.deviceSelectionManager = DeviceSelectionManager(deviceManager: deviceManager)
		self.taskStatusReporter = TaskStatusReporter()

		let artifactDownloader = ArtifactDownloader(
			artifactRetrievalCoordinator: ArtifactRetrievalCoordinator(appExtensionIdentityResolver: extensionHost)
		)

		let quickLaunchEntryIconUpdater = QuickLaunchEntryIconUpdater(modelContainer: modelContainer)

		self.installCoordinator = InstallCoordinator(
			artifactDownloader: artifactDownloader,
			deviceListLoader: deviceManager,
			deviceSelector: deviceSelectionManager,
			quickLaunchEntryIconUpdater: quickLaunchEntryIconUpdater,
			taskStatusReporter: taskStatusReporter
		)

		self.utilityPathPreferences = UtilityPathPreferences()

		self.updateController = UpdateController(updater: sparkleUpdaterController.updater)

		let launchApp = LaunchAppAction(installCoordinator: installCoordinator)
		self.launchApp = launchApp

		var artifactoryAPI: ArtifactoryAPI = ArtifactoryClient()
		var artifactoryTokenStore: TokenStoring = KeychainTokenStore()

		var artifactoryInstall: ArtifactoryBuildsModel.Installer = { recipe, context in
			try await launchApp.install(recipes: [recipe], context: context)
		}

		#if DEBUG
		if let stub = ArtifactoryStub.dependencies() {
			artifactoryAPI = stub.api
			artifactoryTokenStore = stub.tokenStore
			artifactoryInstall = stub.install
		}
		#endif

		self.artifactoryBuildsModel = ArtifactoryBuildsModel(
			api: artifactoryAPI,
			tokenStore: artifactoryTokenStore,
			install: artifactoryInstall,
			reportError: { error in
				ErrorNotifier().notify(error: error)
			}
		)

		self.prepareDevice = PrepareDeviceAction(taskStatusReporter: taskStatusReporter)
		self.mirrorDeviceDisplay = MirrorDeviceDisplayAction(taskStatusReporter: taskStatusReporter)
		self.showOnboardingWindow = ShowOnboardingWindowAction(
			symbolicLinkManager: symbolicLinkManager,
			utilityPathPreferences: utilityPathPreferences
		)

		AndroidPathResolver.delegate = self.utilityPathPreferences

		super.init()

		configureEventSubscriptions()

		self.server.delegate = self
		self.taskStatusReporter.delegate = self
	}

	func applicationWillFinishLaunching(_ notification: Notification) {
		UNUserNotificationCenter.current().delegate = self
	}

	func applicationDidFinishLaunching(_ notification: Notification) {
		do {
			log.info("Starting Tophat server on port \(listenPort)")
			try server.start(on: listenPort)

		} catch {
			log.error("Failed to start Tophat server: \(error)")
			Notifications.alert(
				title: "Unable to Start Tophat",
				content: "An error occurred while starting Tophat. Make sure no other instances of Tophat are running and try again.",
				style: .critical,
				buttonText: "Quit"
			)

			NSApplication.shared.terminate(nil)
		}

		Task {
			await self.deviceManager.loadDevices()
		}

		menuBarExtra = FluidMenuBarExtra(title: "Tophat", image: "TaskrabbitMenuBar") {
			MainMenu()
				.modifier(ShowingAlternateItemsViewModifier())
				.modifier(ShowingAdvancedOptions())
				.environmentObject(self.deviceSelectionManager)
				.environmentObject(self.taskStatusReporter)
				.environment(self.deviceManager)
				.environment(self.updateController)
				.environment(self.artifactoryBuildsModel)
				.environment(\.launchApp, self.launchApp)
				.environment(\.prepareDevice, self.prepareDevice)
				.environment(\.mirrorDeviceDisplay, self.mirrorDeviceDisplay)
				.environment(\.showOnboardingWindow, self.showOnboardingWindow)
				.modelContainer(self.modelContainer)
		}

		performFirstLaunchTasks()

		Notifications.requestPermissions()
		extensionHost.discover()
	}

	func application(_ application: NSApplication, open urls: [URL]) {
		handle(urls: urls)
	}

	private func performFirstLaunchTasks() {
		guard !hasCompletedFirstLaunch else {
			return
		}

		showOnboardingWindow()

		#if !DEBUG
		// Configure the application to launch at login.
		if !hasCompletedFirstLaunch {
			launchAtLoginController.isEnabled = true
		}
		#endif

		hasCompletedFirstLaunch = true
	}

	private func configureEventSubscriptions() {
		self.remoteControlReceiver.start(delegate: self)

		Task { @MainActor in
			// Companion to the showDockIconWhenOpen() modifier to hide the dock icon when all
			// modified windows are closed.
			for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification).compactMap({ _ in }) {
				guard NSApp.activationPolicy() != .accessory else {
					continue
				}

				let visibleWindows = NSApp.windows.filter { window in
					// _NSOrderOutAnimationProxyWindow appears momentarily while a window is ordering out.
					window.isVisible && !window.className.contains("NSOrderOutAnimationProxyWindow")
				}

				// The application is considered "inactive" when only the NSStatusBarWindow, and the window
				// that is about to be closed are visible.
				if visibleWindows.count < 2 {
					NSApp.setActivationPolicy(.accessory)
				}
			}
		}
	}

	private func handle(urls: [URL]) {
		do {
			for url in urls {
				let urlReaderResult = try urlHandler.read(url: url)

				Task {
					switch urlReaderResult {
						case .localFile(let url):
							await launchApp(artifactURL: url)
						case .install(let recipes):
							await launchApp(recipes: recipes)
					}
				}
			}
		} catch let error {
			if let error = error as? URLReaderError {
				switch error {
					case .malformedURL(let url):
						log.error("Attempting to handle URL but it was malformed: \(url.absoluteString)")
					case .unsupportedURL(let url):
						log.error("Attempting to handle unsupported URL: \(url.absoluteString)")
				}
			} else {
				log.error("Failed to handle URL. Error: \(error)")
			}
		}
	}
}

// MARK: - TophatServerDelegate

extension AppDelegate: TophatServerDelegate {
	nonisolated func server(didOpenURL url: URL) {
		Task {
			await handle(urls: [url])
		}
	}
}

// MARK: - RemoteControlReceiverDelegate

extension AppDelegate: RemoteControlReceiverDelegate {
	nonisolated func remoteControlReceiver(didReceiveRequestToAddQuickLaunchEntry quickLaunchEntry: QuickLaunchEntry) {
		let context = ModelContext(modelContainer)

		let existingID = quickLaunchEntry.id
		let existingEntryFetchDescriptor = FetchDescriptor<QuickLaunchEntry>(
			predicate: #Predicate { $0.id == existingID }
		)

		do {
			if let existingEntry = try context.fetch(existingEntryFetchDescriptor).first {
				existingEntry.name = quickLaunchEntry.name
				existingEntry.recipes = quickLaunchEntry.recipes
			} else {
				var fetchDescriptor = FetchDescriptor<QuickLaunchEntry>(
					sortBy: [SortDescriptor(\.order, order: .reverse)]
				)
				fetchDescriptor.fetchLimit = 1

				let existingEntries = try? context.fetch(fetchDescriptor)
				let lastOrder = existingEntries?.first?.order ?? 0
				quickLaunchEntry.order = lastOrder + 1

				context.insert(quickLaunchEntry)
			}

			try context.save()

		} catch {
			log.error("Failed to update Quick Launch entry!")
		}
	}

	nonisolated func remoteControlReceiver(didReceiveRequestToRemoveQuickLaunchEntryWithIdentifier quickLaunchEntryIdentifier: QuickLaunchEntry.ID) {
		let context = ModelContext(modelContainer)

		do {
			try context.delete(
				model: QuickLaunchEntry.self,
				where: #Predicate { $0.id == quickLaunchEntryIdentifier }
			)
		} catch {
			log.error("Failed to delete Quick Launch entry.")
		}
	}

	func remoteControlReceiver(didOpenURL url: URL, launchArguments: [String]) async throws {
		try await installCoordinator.install(
			recipes: [InstallRecipe(source: url.artifactSource, launchArguments: launchArguments)]
		)
	}

	func remoteControlReceiver(didReceiveRequestToLaunchApplicationWithRecipes recipes: [InstallRecipe]) async throws {
		try await installCoordinator.install(recipes: recipes)
	}

	func remoteControlReceiver(didReceiveRequestToLaunchQuickLaunchEntryWithIdentifier quickLaunchEntryIdentifier: QuickLaunchEntry.ID) async throws {
		let modelContext = ModelContext(modelContainer)

		let fetchDescriptor = FetchDescriptor<QuickLaunchEntry>(
			predicate: #Predicate { $0.id == quickLaunchEntryIdentifier }
		)

		guard let entry = try modelContext.fetch(fetchDescriptor).first else {
			throw QuickLaunchEntryNotFoundError(identifier: quickLaunchEntryIdentifier)
		}

		let operationContext = OperationContext(quickLaunchEntryID: entry.id, applicationDisplayName: entry.name)
		try await installCoordinator.install(recipes: entry.installRecipes, context: operationContext)
	}
}

// MARK: - TaskStatusReporterDelegate

extension AppDelegate: TaskStatusReporterDelegate {
	func taskStatusReporter(didReceiveRequestToShowNotificationWithMessage message: String) {
		Notifications.notify(message: message)
	}
}

// MARK: - UNUserNotificationCenterDelegate

extension AppDelegate: UNUserNotificationCenterDelegate {
	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		completionHandler([.badge, .banner, .sound])
	}
}
