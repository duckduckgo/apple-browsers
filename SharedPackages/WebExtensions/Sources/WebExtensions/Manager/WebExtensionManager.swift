//
//  WebExtensionManager.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Combine
import Foundation
import PrivacyConfig
import os.log
import Persistence
import WebKit

/// Manages web extensions including installation, loading, and lifecycle.
/// Platform-specific behavior is delegated to the windowTabProvider and lifecycleDelegate.
@available(macOS 15.4, iOS 18.4, *)
open class WebExtensionManager: NSObject, WebExtensionManaging, WebExtensionInstallationPathResolving {

    private enum Selector {
        static let backgroundWebView = NSSelectorFromString("_backgroundWebView")
    }

    private enum InstalledExtensionsLoadLifecycle {
        case initial
        case reloadAll(trigger: WebExtensionReloadTrigger, identifiers: Set<String>)
        /// Completes lifecycle reporting for identifiers whose data-clearing unload already emitted `willReload`.
        case reloadFallback(trigger: WebExtensionReloadTrigger, identifiers: Set<String>)

        func reloadFailureContext(for identifier: String) -> (trigger: WebExtensionReloadTrigger, phase: WebExtensionReloadFailurePhase)? {
            switch self {
            case .initial:
                return nil
            case .reloadAll(let trigger, let identifiers):
                return identifiers.contains(identifier) ? (trigger, .fullLoad) : nil
            case .reloadFallback(let trigger, let identifiers):
                return identifiers.contains(identifier) ? (trigger, .fallbackLoad) : nil
            }
        }

        func loadSucceededEvent(identifier: String, type: DuckDuckGoWebExtensionType?) -> WebExtensionLifecycleEvent? {
            switch self {
            case .initial:
                return .loaded(identifier: identifier, type: type)
            case .reloadAll(let trigger, let identifiers):
                guard identifiers.contains(identifier) else { return nil }
                return .reloaded(identifier: identifier, type: type, trigger: trigger)
            case .reloadFallback(let trigger, let identifiers):
                guard identifiers.contains(identifier) else { return nil }
                return .reloaded(identifier: identifier, type: type, trigger: trigger)
            }
        }

        func loadFailedEvent(identifier: String, type: DuckDuckGoWebExtensionType?) -> WebExtensionLifecycleEvent? {
            switch self {
            case .reloadAll(let trigger, let identifiers):
                guard identifiers.contains(identifier) else { return nil }
                return .reloadFailed(identifier: identifier, type: type, trigger: trigger)
            case .reloadFallback(let trigger, let identifiers):
                guard identifiers.contains(identifier) else { return nil }
                return .reloadFailed(identifier: identifier, type: type, trigger: trigger)
            case .initial:
                return nil
            }
        }
    }

    private struct InstalledExtensionsLoadSummary {
        var failures: [(identifier: String, error: Error)] = []
        var successCount = 0
        var firstError: Error?
    }

    // MARK: - Dependencies

    public let installationStore: InstalledWebExtensionStoring
    public let storageProvider: WebExtensionStorageProviding
    let cpmBaseURLPolicy: CPMExtensionBaseURLPolicy
    public let loader: WebExtensionLoading
    private let storedPermissionController: WebExtensionPermissionController?
    private let isPermissionEnforcementEnabled: @MainActor () -> Bool

    /// `nil` while permission enforcement is off, so loaded extensions get every permission they ask for.
    @MainActor
    public var permissionController: WebExtensionPermissionController? {
        isPermissionEnforcementEnabled() ? storedPermissionController : nil
    }
    public var chromeWebStore: ChromeWebStoreManaging?
    /// Disables extensions that remote configuration lists. `nil` until the host starts enforcement.
    public var remoteDisableEnforcer: WebExtensionRemoteDisableEnforcer?
    /// Tells the embedded extension when the user's allowlist changes. See `installUserAllowlistNotifier`.
    var userAllowlistNotifier: UserAllowlistChangeNotifier?
    /// Subscription events waiting for the embedded extension to pull them. See `sendSubscriptionEvent`.
    let subscriptionEventOutbox = WebExtensionEventOutbox()
    let controller: WKWebExtensionController
    public var eventsListener: WebExtensionEventsListening { listener }
    private let listener = WebExtensionEventsListener()

    /// Resolves shipped extension resources; tests can supply temporary fixtures.
    let bundledExtensionURL: (EmbeddedWebExtensionDescriptor) -> URL?

    /// Platform-specific window/tab operations.
    public let windowTabProvider: WebExtensionWindowTabProviding

    /// Platform-specific lifecycle hooks.
    public private(set) weak var lifecycleDelegate: WebExtensionLifecycleDelegate?

    /// Optional internal site handler for platform-specific URL handling.
    public private(set) var internalSiteHandler: (any WebExtensionInternalSiteHandling)?

    /// Message router for handling native messages from extensions.
    public let messageRouter: WebExtensionMessageRouting

    /// Provider for creating extension-specific message handlers.
    public private(set) var handlerProvider: WebExtensionHandlerProviding?

    let storedNativeMessagingHandler: WebExtensionNativeMessagingHandling?
    private let isNativeMessagingEnabled: @MainActor () -> Bool

    /// Talks to native messaging hosts. `nil` where hosts are unavailable, such as on iOS, or while native messaging is off.
    @MainActor
    var nativeMessagingHandler: WebExtensionNativeMessagingHandling? {
        isNativeMessagingEnabled() ? storedNativeMessagingHandler : nil
    }

    /// Permissions this build never grants at runtime, such as `nativeMessaging` in the App Store build.
    let unavailablePermissions: Set<WKWebExtension.Permission>

    /// Records extensions that tried native messaging where it's unavailable. `nil` where nothing should be recorded.
    let nativeMessagingLimitationStore: NativeMessagingLimitationStoreProtocol?

    /// Coordinator for managing scriptlet installation to extensions (created internally from scriptlet configuration).
    private(set) var scriptletCoordinator: WebExtensionScriptletCoordinator?

    /// The scriptlet configuration, if scriptlet support is enabled.
    private let scriptletConfiguration: ScriptletConfiguration?

    /// Tracks whether `loadInstalledExtensions()` is currently running.
    /// Used to prevent `syncEmbeddedExtensions` from interleaving during load,
    /// which can cause race conditions where sync deletes files that load still needs.
    @MainActor
    private(set) var isLoadingInstalledExtensions = false

    /// Parsed extensions an update turned off, which have no context to read their icon and name from.
    @MainActor
    private var updateDisabledExtensionCache: [String: WKWebExtension] = [:]

    /// Parsed extensions captured by `unloadAllExtensions()` or `unloadEmbeddedExtensions()` so that `reloadInstalledExtensions()`
    /// can re-create their contexts without re-reading and re-parsing them from disk. Cleared once
    /// consumed by a reload.
    private var unloadedExtensionsCache: [String: WKWebExtension] = [:]
    /// Invalidated by user/lifecycle mutations so a suspended update cannot commit stale state.
    private var extensionUpdateGenerations: [String: UUID] = [:]
    private lazy var extensionUpdatePackages = WebExtensionUpdatePackageStore(extensionsDirectory: storageProvider.extensionsDirectory,
                                                                                   fileManager: storageProvider.fileManager)
    weak var updateInstaller: ChromeWebStoreUpdateInstaller?
    /// A failed debug-state write retains the transaction for retry without failing an already committed update.
    var didCommitStoreUpdate: (InstalledWebExtension, UUID?) -> Bool = { _, _ in true }
    /// Distinguishes the next full load as restoration after data clearing rather than initial startup.
    private var isDataClearingReloadPending = false
    /// Extensions whose data-clearing reload lifecycle began before their contexts were unloaded.
    private var dataClearingReloadIdentifiers: Set<String> = []

    /// Store identities available before a successful first load creates the installation record.
    var installingStoreIdentities: [String: WebExtensionStoreIdentity] = [:]

    /// Verified bundled installations whose first load precedes their installation record.
    var installingEmbeddedIdentifiers: Set<String> = []

    /// Tasks that keep background pages with open native messaging ports loaded, by extension identifier.
    var nativePortKeepAliveTasks: [String: NativePortKeepAlive] = [:]

    /// See `WebExtensionUnloadGuard`. Settable only so tests can inject a controlled clock.
    var unloadGuard: WebExtensionUnloadGuard

    /// Receives the API compatibility reports of extension pages.
    private let apiCompatibilityHandler: WebExtensionAPICompatibilityMessageHandler

#if os(macOS)
    /// The keyboard shortcuts the user picked for extension commands. `nil` without a key-value store.
    public let commandShortcuts: WebExtensionCommandShortcutStore?

    /// The `chrome.privacy.services` values extensions set, which let one take over DuckDuckGo autofill.
    /// `nil` without a key-value store.
    public let privacySettings: WebExtensionPrivacySettingsStore?

    private let isAutofillTakeoverEnabled: @MainActor () -> Bool

    /// The installation that DuckDuckGo leaves autofill to, if any: the one that turned
    /// `passwordSavingEnabled` off, or else the first loaded extension in
    /// `ChromeWebStoreID.takingOverAutofillWhileLoaded`.
    @MainActor
    public var autofillManagingIdentifier: String? {
        guard isAutofillTakeoverEnabled() else { return nil }
        if let identifier = privacySettings?.identifierTurningOff(.passwordSavingEnabled) {
            return identifier
        }
        let takingOver = Set(ChromeWebStoreID.takingOverAutofillWhileLoaded.map {
            WebExtensionStoreIdentity(store: .chromeWebStore, id: $0.rawValue)
        })
        return installationStore.installedExtensions.first { installedExtension in
            installedExtension.storeIdentity.map(takingOver.contains) == true
                && context(for: installedExtension.uniqueIdentifier) != nil
        }?.uniqueIdentifier
    }
#endif

    private let storePixelsReporter: WebExtensionStorePixelsReporter?

    /// Deduplicates compatibility issues reported by JavaScript and native extension APIs.
    private let compatibilityReporter: WebExtensionAPICompatibilityReporter

#if os(macOS)
    /// Answers `chrome.idle.queryState` for extension pages.
    private let idleHandler = WebExtensionIdleMessageHandler()
    private let clipboardReadHandler: WebExtensionClipboardReadMessageHandler
    /// Answers `navigator.credentials.get` for the extensions allowed to use their service's passkeys.
    private let passkeyHandler: WebExtensionPasskeyMessageHandler
    private let downloadHandler: WebExtensionDownloadMessageHandler

    /// Answers `chrome.privacy.services` calls for extension pages.
    private let privacyHandler = WebExtensionPrivacyMessageHandler()
    private let permissionsHandler = WebExtensionPermissionsMessageHandler()
#endif

    /// The badge colors extensions set, which WebKit doesn't pass to the app.
    public let badgeColors = WebExtensionBadgeColorStore()

    private let badgeColorHandler = WebExtensionBadgeColorMessageHandler()

    /// Pixel firing for analytics.
    let pixelFiring: WebExtensionPixelFiring
    /// Shared monitor because all tabs communicate through the same embedded-extension process.
    public let cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring
    /// Captured at manager creation so one startup cannot mix the enabled and disabled upgrade paths.
    public let isCPMUpgradeBeforeLoadEnabled: Bool
    /// Read once at creation, so a change applies after an app restart.
    public let isBlankFrameOptimizationEnabled: Bool
    /// Independent kill switch for restarting the context when a failed background view is still retained.
    private let isCPMBackgroundLoadRestartEnabled: @MainActor () -> Bool
    private let isUpdatePermissionsPromptEnabled: @MainActor () -> Bool
    /// Whether the app is suspended; background-load recovery waits for the foreground.
    private let isApplicationInBackground: @MainActor () -> Bool

    /// Concurrent navigations share one wake; a replacement context must start its own preparation.
    private weak var preferredEmbeddedBackgroundContext: WKWebExtensionContext?
    private var embeddedBackgroundStartup: Task<Void, Never>?
    private weak var embeddedBackgroundStartupContext: WKWebExtensionContext?
    private var embeddedBackgroundStartupCompletion: AsyncStream<Void>.Continuation?
    private var isCPMMessagingRecoveryInProgress = false
    private var lastBackgroundLoadRecoveryAt: Date?
    private let backgroundLoadRecoveryCooldown: TimeInterval
    private var backgroundLoadRecoveryCooldownTask: Task<Void, Never>?
    private struct BackgroundLoadRecoveryAttempt {
        weak var context: WKWebExtensionContext?
        weak var failedView: WKWebView?
    }
    private var pendingBackgroundLoadRecovery: BackgroundLoadRecoveryAttempt?
    private var isBackgroundLoadRecoveryScheduled = false
    private var backgroundLoadErrorObserver: NSObjectProtocol?
    /// WebKit can retain historical errors after recovery. Weak keys keep generations independent.
    private let observedBackgroundLoadErrors = NSMapTable<WKWebExtensionContext, NSArray>.weakToStrongObjects()
    /// Restarts since the current embedded extension last sent a message; the budget is three.
    private var backgroundLoadRestartAttempts = 0
    private let now: () -> Date
    /// Keeps the health monitor informed of app suspension for as long as the manager lives.
    private var cpmInterruptionObserver: CPMInterruptionObserver?

    private let cpmNetworkProcessRecovery: CPMNetworkProcessRecovery

    // MARK: - AsyncStream

    private var continuation: AsyncStream<Void>.Continuation?
    public private(set) lazy var extensionUpdates = AsyncStream<Void> { [weak self] continuation in
        self?.continuation = continuation
    }
    /// Continuation retained for observers of detailed extension lifecycle transitions.
    private var lifecycleEventsContinuation: AsyncStream<WebExtensionLifecycleEvent>.Continuation?
    public private(set) lazy var lifecycleEvents = AsyncStream<WebExtensionLifecycleEvent> { [weak self] continuation in
        self?.lifecycleEventsContinuation = continuation
    }

    // MARK: - Init

    @MainActor
    public init(configuration: WebExtensionConfigurationProviding,
                controllerConfiguration: WKWebExtensionController.Configuration? = nil,
                windowTabProvider: WebExtensionWindowTabProviding,
                storageProvider: WebExtensionStorageProviding,
                installationStore: InstalledWebExtensionStoring = InstalledWebExtensionStore(),
                permissionController: WebExtensionPermissionController? = nil,
                isPermissionEnforcementEnabled: @escaping @MainActor () -> Bool = { true },
                loader: WebExtensionLoading? = nil,
                lifecycleDelegate: WebExtensionLifecycleDelegate? = nil,
                internalSiteHandler: (any WebExtensionInternalSiteHandling)? = nil,
                pixelFiring: WebExtensionPixelFiring = NoOpWebExtensionPixelFiring(),
                cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring? = nil,
                isCPMNetworkProcessRecoveryEnabled: @escaping @MainActor () -> Bool = { false },
                cpmNetworkProcessRecoveryFeatureFlagUpdates: AnyPublisher<Void, Never>? = nil,
                isCPMBackgroundLoadRestartEnabled: @escaping @MainActor () -> Bool = { false },
                backgroundLoadRecoveryCooldown: TimeInterval = 60,
                isApplicationInBackground: @escaping @MainActor () -> Bool = { false },
                isCPMStableBaseURLEnabled: @escaping @MainActor () -> Bool = { false },
                isCPMUpgradeBeforeLoadEnabled: Bool = false,
                isUpdatePermissionsPromptEnabled: @escaping @MainActor () -> Bool = { false },
                isBlankFrameOptimizationEnabled: Bool = false,
                messageRouter: WebExtensionMessageRouting? = nil,
                handlerProvider: WebExtensionHandlerProviding? = nil,
                nativeMessagingHandler: WebExtensionNativeMessagingHandling? = nil,
                isNativeMessagingEnabled: @escaping @MainActor () -> Bool = { true },
                unavailablePermissions: Set<WKWebExtension.Permission> = [],
                nativeMessagingLimitationStore: NativeMessagingLimitationStoreProtocol? = nil,
                keyValueStore: (any ThrowingKeyValueStoring)? = nil,
                retentionStore: WebExtensionRetentionStore? = nil,
                isAutofillTakeoverEnabled: @escaping @MainActor () -> Bool = { true },
                scriptletConfiguration: ScriptletConfiguration? = nil,
                bundledExtensionURL: @escaping (EmbeddedWebExtensionDescriptor) -> URL? = { $0.bundledURL },
                now: @escaping () -> Date = Date.init) {
        let compatibilityReporter = WebExtensionAPICompatibilityReporter()
        self.compatibilityReporter = compatibilityReporter
        self.apiCompatibilityHandler = WebExtensionAPICompatibilityMessageHandler(reporter: compatibilityReporter)
        let controllerConfiguration = controllerConfiguration ?? WKWebExtensionController.Configuration.default()
        controllerConfiguration.webViewConfiguration.applicationNameForUserAgent = configuration.applicationNameForUserAgent

        // The API compatibility script, which `WebExtensionLoader` adds for each third-party extension,
        // reports which unsupported APIs the extension touches, for the API compatibility log.
        controllerConfiguration.webViewConfiguration.userContentController.add(apiCompatibilityHandler,
                                                                                name: WebExtensionAPICompatibilityScript.messageHandlerName)

#if os(macOS)
        downloadHandler = WebExtensionDownloadMessageHandler()
        controllerConfiguration.webViewConfiguration.userContentController.addScriptMessageHandler(
            downloadHandler, contentWorld: .page, name: WebExtensionAPIStubScript.downloadMessageHandlerName)
        // `chrome.idle.queryState` asks the app for the idle state and waits for the reply.
        controllerConfiguration.webViewConfiguration.userContentController.addScriptMessageHandler(
            idleHandler, contentWorld: .page, name: WebExtensionAPIStubScript.idleMessageHandlerName)
        clipboardReadHandler = WebExtensionClipboardReadMessageHandler()
        controllerConfiguration.webViewConfiguration.userContentController.addScriptMessageHandler(
            clipboardReadHandler, contentWorld: .page, name: WebExtensionAPIStubScript.clipboardReadMessageHandlerName)
        passkeyHandler = WebExtensionPasskeyMessageHandler()
        controllerConfiguration.webViewConfiguration.userContentController.addScriptMessageHandler(
            passkeyHandler, contentWorld: .page, name: WebExtensionAPIStubScript.passkeyMessageHandlerName)
        // `chrome.privacy.services` settings are kept by the app, which decides who controls each one.
        controllerConfiguration.webViewConfiguration.userContentController.addScriptMessageHandler(
            privacyHandler, contentWorld: .page, name: WebExtensionAPIStubScript.privacyMessageHandlerName)
        // `chrome.permissions` asks the app for the permissions WebKit doesn't know, such as `privacy`.
        controllerConfiguration.webViewConfiguration.userContentController.addScriptMessageHandler(
            permissionsHandler, contentWorld: .page, name: WebExtensionAPIStubScript.permissionsMessageHandlerName)
        controllerConfiguration.webViewConfiguration.userContentController.add(
            permissionsHandler, contentWorld: .defaultClient, name: WebExtensionPermissionUserGestureScript.messageHandlerName)
        controllerConfiguration.webViewConfiguration.userContentController.addUserScript(
            WKUserScript(source: WebExtensionPermissionUserGestureScript.source,
                         injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
#endif
        controllerConfiguration.webViewConfiguration.userContentController.add(
            badgeColorHandler, contentWorld: .page, name: WebExtensionAPIStubScript.badgeColorMessageHandlerName)

        self.controller = WKWebExtensionController(configuration: controllerConfiguration)

        self.windowTabProvider = windowTabProvider
        self.storageProvider = storageProvider
        self.installationStore = installationStore
        self.storedPermissionController = permissionController
        self.isPermissionEnforcementEnabled = isPermissionEnforcementEnabled
        self.bundledExtensionURL = bundledExtensionURL
        let baseURLPolicy = CPMExtensionBaseURLPolicy(installationStore: installationStore, isEnabled: isCPMStableBaseURLEnabled)
        self.cpmBaseURLPolicy = baseURLPolicy
        self.loader = loader ?? WebExtensionLoader(storageProvider: storageProvider,
                                                   isInspectable: configuration.isInspectable,
                                                   permissionController: permissionController,
                                                   isPermissionEnforcementEnabled: isPermissionEnforcementEnabled,
                                                   baseURLProvider: { identifier, webExtension in
                                                       // NordPass's server accepts sign-in only from Safari's origin.
                                                       guard webExtension.chromeExtensionIdentifier == ChromeWebStoreID.nordPass.rawValue else {
                                                           return baseURLPolicy.baseURL(for: identifier, webExtension: webExtension)
                                                       }
                                                       // `baseURL` rejects a scheme WebKit doesn't know.
                                                       WKWebExtension.MatchPattern.registerCustomURLScheme(URL.NavigationalScheme.safariWebExtension.rawValue)
                                                       return URL(string: "\(URL.NavigationalScheme.safariWebExtension.separated())\(identifier.lowercased())/")
                                                   }, installationStore: installationStore)
        self.lifecycleDelegate = lifecycleDelegate
        self.internalSiteHandler = internalSiteHandler
        self.pixelFiring = pixelFiring
        self.now = now
        self.cpmMessagingHealthMonitor = cpmMessagingHealthMonitor ?? CPMMessagingHealthMonitor(pixelFiring: pixelFiring, isUnmeasuredPage: { _ in false })
        self.isCPMUpgradeBeforeLoadEnabled = isCPMUpgradeBeforeLoadEnabled
        self.isBlankFrameOptimizationEnabled = isBlankFrameOptimizationEnabled
        self.cpmNetworkProcessRecovery = CPMNetworkProcessRecovery(
            isEnabled: isCPMNetworkProcessRecoveryEnabled,
            featureFlagUpdates: cpmNetworkProcessRecoveryFeatureFlagUpdates
        )
        self.isCPMBackgroundLoadRestartEnabled = isCPMBackgroundLoadRestartEnabled
        self.isUpdatePermissionsPromptEnabled = isUpdatePermissionsPromptEnabled
        self.backgroundLoadRecoveryCooldown = backgroundLoadRecoveryCooldown
        self.isApplicationInBackground = isApplicationInBackground
        self.messageRouter = messageRouter ?? WebExtensionMessageRouter()
        self.handlerProvider = handlerProvider
        self.storedNativeMessagingHandler = nativeMessagingHandler
        self.isNativeMessagingEnabled = isNativeMessagingEnabled
        self.unavailablePermissions = unavailablePermissions
        self.nativeMessagingLimitationStore = nativeMessagingLimitationStore
        self.storePixelsReporter = retentionStore.map { WebExtensionStorePixelsReporter(store: $0, installationStore: installationStore, pixelFiring: pixelFiring, now: now) }
#if os(macOS)
        self.commandShortcuts = keyValueStore.map { WebExtensionCommandShortcutStore(keyValueStore: $0) }
        self.privacySettings = keyValueStore.map { WebExtensionPrivacySettingsStore(keyValueStore: $0) }
        self.isAutofillTakeoverEnabled = isAutofillTakeoverEnabled
#endif
        self.scriptletConfiguration = scriptletConfiguration
        self.unloadGuard = WebExtensionUnloadGuard()

        super.init()

        // A closed tab stops waiting for the extension; the tab itself says which identifier the monitor knows it by.
        listener.onTabClosed = { [weak monitor = self.cpmMessagingHealthMonitor] tab in
            MainActor.assumeMainThread {
                guard let identifier = (tab as? CPMMonitoredTab)?.cpmTabIdentifier else {
                    Logger.webExtensions.error("[CPM Health Monitor] A closed tab has no CPM identifier, so its wait is not dropped")
                    return
                }
                monitor?.handle(.tabClosed(tabIdentifier: identifier))
            }
        }

        badgeColorHandler.store = badgeColors
        badgeColorHandler.extensionContext = { [weak self] url in
            self?.extensionContext(for: url)
        }

        apiCompatibilityHandler.resolveExtension = { [weak self] url in
            guard let webExtension = self?.extensionContext(for: url)?.webExtension else { return nil }
            return (WebExtensionAPICompatibilityLog.sanitizedField(webExtension.displayName),
                    WebExtensionAPICompatibilityLog.sanitizedField(webExtension.version))
        }

#if os(macOS)
        idleHandler.isLoadedExtension = { [weak self] url in
            self?.extensionContext(for: url) != nil
        }

        downloadHandler.automaticDownloadDirectory = { configuration.automaticDownloadDirectory }
        downloadHandler.contextForOrigin = { [weak self] in self?.extensionContext(for: $0) }
        downloadHandler.backgroundWebView = { [weak self] in self?.backgroundWebView(in: $0) }
        downloadHandler.presentationWindow = { [weak self] in self?.downloadPresentationWindow(for: $0, context: $1, boundTo: $2) }
        downloadHandler.permissionController = { [weak self] in self?.permissionController }
        privacyHandler.store = privacySettings
        clipboardReadHandler.extensionContext = { [weak self] in self?.extensionContext(for: $0) }
        clipboardReadHandler.hasPermission = { [weak self] in self?.permissionController?.isGranted(.clipboardRead, to: $0.uniqueIdentifier) == true }
        passkeyHandler.extensionContext = { [weak self] in self?.extensionContext(for: $0) }
        passkeyHandler.chromeWebStoreIdentifier = { [weak self] context in
            let storeIdentity = self?.installationStore.installedExtension(withUniqueIdentifier: context.uniqueIdentifier)?.storeIdentity
            return storeIdentity?.store == .chromeWebStore ? storeIdentity?.id : nil
        }
        privacyHandler.extensionIdentifier = { [weak self] url in
            self?.extensionContext(for: url)?.uniqueIdentifier
        }
        permissionsHandler.controller = { [weak self] in self?.permissionController }
        permissionsHandler.extensionContext = { [weak self] url in
            self?.extensionContext(for: url)
        }
        // Granting `privacy` can make an extension's earlier setting count; taking it back hands autofill
        // back to DuckDuckGo, so the extension's settings go too.
        permissionController?.appPermissionsDidChange = { [weak self] identifier in
            guard let self, let privacySettings else { return }
            if permissionController?.isGranted(.privacy, to: identifier) != true {
                privacySettings.removeSettings(for: identifier)
            }
            privacySettings.notifyControlMayHaveChanged()
        }
        launchDate = now()
        listener.onUpdateActivity = { [weak self] force in
            MainActor.assumeIsolated { self?.updateInstaller?.activityDidChange(force: force) }
        }
        listener.onBrowsingActivity = { [weak self] in
            MainActor.assumeIsolated {
                self?.fireBitwardenDailyActiveIfLoaded()
                self?.fireAPICompatibilityGapsIfDue()
                self?.storePixelsReporter?.reportIfDue(chromeWebStore: self?.chromeWebStore)
            }
        }
        apiCompatibilityHandler.onIssue = { [weak self] issue, url in
            MainActor.assumeIsolated {
                guard let identifier = self?.extensionContext(for: url)?.uniqueIdentifier else { return }
                self?.recordAPICompatibilityIssue(issue, for: identifier)
            }
        }
        privacySettings?.onDefaultPasswordManagerSet = { [weak self] identifier in
            guard let self else { return }
            let storeIdentity = installationStore.installedExtension(withUniqueIdentifier: identifier)?.storeIdentity
            pixelFiring.fire(.defaultPasswordManagerSet(extension: pixelExtension(for: storeIdentity)))
        }
        // Only a loaded extension that declares `privacy` and that the user granted it can take over autofill,
        // and only while the app allows it. Without a permission controller nothing is granted.
        privacySettings?.canControl = { [weak self] identifier in
            guard let self, isAutofillTakeoverEnabled(),
                  context(for: identifier)?.webExtension.declaresPermission(WebExtensionPrivacySettingsStore.permission) == true else {
                return false
            }
            return permissionController?.isGranted(.privacy, to: identifier) == true
        }
#endif

        if let scriptletConfiguration {
            let coordinator = WebExtensionScriptletCoordinator(
                scriptletProvider: scriptletConfiguration.provider,
                installationTracker: scriptletConfiguration.installationTracker,
                installer: scriptletConfiguration.installer,
                pixelFiring: scriptletConfiguration.pixelFiring,
                cacheRootDirectory: scriptletConfiguration.cacheRootDirectory,
                installationPathResolver: self
            )
            self.scriptletCoordinator = coordinator
        }

        controller.delegate = self
        self.loader.delegate = self

        configureCPMMonitoring()
    }

    @MainActor
    private func configureCPMMonitoring() {
        if let healthMonitor = self.cpmMessagingHealthMonitor as? CPMMessagingHealthMonitor {
            healthMonitor.isCurrentEmbeddedExtension = { [weak self] identifier in
                guard let self, !self.isCPMMessagingRecoveryInProgress else { return false }
                return self.embeddedBackgroundContextForNavigation?.uniqueIdentifier == identifier
            }
            healthMonitor.onHealthyResponse = { [weak self] in
                self?.backgroundLoadRestartAttempts = 0
            }
        }
        self.cpmInterruptionObserver = CPMInterruptionObserver(monitor: cpmMessagingHealthMonitor) { [weak self] in
            self?.resumePendingBackgroundLoadRecovery()
        }

        backgroundLoadErrorObserver = NotificationCenter.default.addObserver(
            forName: WKWebExtensionContext.errorsDidUpdateNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let context = notification.object as? WKWebExtensionContext else { return }
            MainActor.assumeIsolated {
                guard let self, self.context(for: context.uniqueIdentifier) === context else { return }
                let errors = context.errors.map(NSError.webKitSafe).filter(\.isBackgroundContentLoadFailure)
                var previousErrors = self.observedBackgroundLoadErrors.object(forKey: context) as? [NSError] ?? []
                // Consume equal historical entries individually: another equal entry is a new failure.
                let newErrors = errors.filter { error in
                    guard let index = previousErrors.firstIndex(where: { $0.isEqual(error) }) else { return true }
                    previousErrors.remove(at: index)
                    return false
                }
                self.observedBackgroundLoadErrors.setObject(errors as NSArray, forKey: context)
                guard let error = newErrors.first else { return }
                self.cpmBaseURLPolicy.recordBackgroundLoadFailure(in: context, errors: [error])
                // WebKit can record a service-worker load failure without invoking pending
                // loadBackgroundContent callbacks. Release callers before retrying its background.
                if self.embeddedBackgroundStartupContext === context {
                    self.clearEmbeddedBackgroundStartup()
                }
                // Capture the failing view on this notification's turn, before WebKit can replace it.
                self.recoverEmbeddedBackgroundLoadFailure(error, context: context)
            }
        }
    }

    deinit {
        backgroundLoadRecoveryCooldownTask?.cancel()
        if let backgroundLoadErrorObserver {
            NotificationCenter.default.removeObserver(backgroundLoadErrorObserver)
        }
    }

    // MARK: - Computed Properties

    public var contexts: [WKWebExtensionContext] {
        Array(controller.extensionContexts)
    }

    public var webExtensionIdentifiers: [String] {
        installationStore.installedExtensions.map(\.uniqueIdentifier)
    }

    public var loadedExtensions: Set<WKWebExtensionContext> {
        controller.extensionContexts
    }

    public var extensionsDirectory: URL {
        storageProvider.extensionsDirectory
    }

    /// Whether the embedded autoconsent web extension is loaded and active.
    public var isAutoconsentExtensionLoaded: Bool {
        contexts.contains { $0.duckDuckGoWebExtensionType == .embedded }
    }

    // MARK: - Install/Uninstall

    @MainActor
    public func installExtension(from sourceURL: URL) async throws {
        try await installExtension(from: sourceURL, storeIdentity: nil, replacing: nil)
    }

    @MainActor
    // swiftlint:disable:next cyclomatic_complexity
    public func installExtension(from sourceURL: URL,
                                 storeIdentity: WebExtensionStoreIdentity?,
                                 replacing oldIdentifier: String? = nil) async throws {
        Logger.webExtensions.debug("🔄 Installing extension from: \(sourceURL.path)")

        if let oldIdentifier {
            extensionUpdateGenerations.removeValue(forKey: oldIdentifier)
            await updateInstaller?.cancelAndWait()
            guard let storeIdentity,
                  let installed = installationStore.installedExtension(withUniqueIdentifier: oldIdentifier),
                  installed.storeIdentity == storeIdentity else {
                throw WebExtensionError.updateIdentityMismatch
            }
        }

        let metadata = try await WKWebExtension.metadata(from: sourceURL)
        let identifier = UUID().uuidString
        var embeddedType = storeIdentity == nil ? metadata.type : nil

        if embeddedType != nil {
            // A manifest's DDG identifier is not proof that it came from the app bundle. Verify its source URL, too.
            let isBundled = EmbeddedWebExtensionRegistry.allPackages.contains {
                bundledExtensionURL($0)?.standardizedFileURL == sourceURL.standardizedFileURL
            }
            if isBundled {
                installingEmbeddedIdentifiers.insert(identifier)
                permissionController?.trustedInstallations.insert(identifier)
            } else {
                embeddedType = nil
            }
        }
        defer {
            installingEmbeddedIdentifiers.remove(identifier)
            permissionController?.trustedInstallations.remove(identifier)
        }

        let packageIdentifier = storeIdentity?.store == .chromeWebStore ? UUID() : nil
        let resourceIdentifier = InstalledWebExtension.resourceIdentifier(for: identifier, packageIdentifier: packageIdentifier)
        var replacedContext: WKWebExtensionContext?
        do {
            if metadata.requiresExtraction {
                _ = try storageProvider.extractExtension(from: sourceURL, identifier: resourceIdentifier)
            } else {
                _ = try storageProvider.copyExtension(from: sourceURL, identifier: resourceIdentifier)
            }

            Logger.webExtensions.debug("🔄 Extension stored with identifier: \(identifier)")

            if let oldIdentifier {
                try permissionController?.copyPermissionsForUpdate(from: oldIdentifier, to: identifier)
#if os(macOS)
                commandShortcuts?.copyShortcutsForUpdate(from: oldIdentifier, to: identifier)
                privacySettings?.copySettingsForUpdate(from: oldIdentifier, to: identifier)
#endif
            }
            if storeIdentity?.store == .chromeWebStore,
               let oldIdentifier, let oldContext = context(for: oldIdentifier) {
                await unloadGuard.awaitSettled(oldContext)
                try loader.unloadExtension(identifier: oldIdentifier, from: controller)
                replacedContext = oldContext
                cpmNetworkProcessRecovery.stopWatching(identifier: oldIdentifier)
                unregisterHandlers(for: oldIdentifier)
            }
            installingStoreIdentities[identifier] = storeIdentity
            defer { installingStoreIdentities.removeValue(forKey: identifier) }
            let loadResult = try await loader.loadWebExtension(identifier: identifier, resourceIdentifier: resourceIdentifier,
                                                             into: controller, beforeActivation: { _ in })
            unloadGuard.recordLoad(of: identifier)

            let webExtension = context(for: identifier)?.webExtension
            let installedExtension = InstalledWebExtension(
                uniqueIdentifier: identifier,
                filename: loadResult.filename,
                name: loadResult.displayName,
                version: loadResult.version,
                embeddedType: embeddedType,
                storeIdentity: storeIdentity,
                permissions: webExtension?.requiredPermissionNames,
                matchPatterns: webExtension?.allRequestedMatchPatterns.map(\.string),
                packageIdentifier: packageIdentifier
            )

            installationStore.add(installedExtension)
            reportLifecycleEvent(.loaded(identifier: identifier, type: embeddedType))

            Logger.webExtensions.info("✅ Successfully installed extension \(installedExtension.filename) v\(installedExtension.version ?? "unknown") (\(identifier))")
            reportInstalled(storeIdentity: storeIdentity, replacing: oldIdentifier)

            if let type = embeddedType {
                await scriptletCoordinator?.onExtensionEnabled(for: type)
            }
        } catch {
            unregisterHandlers(for: identifier)
            do {
                try permissionController?.forget(identifier)
            } catch {
                Logger.webExtensions.error("Failed to remove extension consent after installation failure: \(error.localizedDescription)")
            }
#if os(macOS)
            commandShortcuts?.removeShortcuts(for: identifier)
            privacySettings?.removeSettings(for: identifier)
#endif
            try? storageProvider.removeExtension(identifier: identifier)

            if let replacedContext {
                let oldIdentifier = replacedContext.uniqueIdentifier
                do {
                    try await permissionController?.prepare(replacedContext)
                    webExtensionLoader(loader, willLoad: replacedContext, identifier: oldIdentifier)
                    try controller.loadCopyingErrors(replacedContext)
                    unloadGuard.recordLoad(of: oldIdentifier)
                } catch {
                    permissionController?.didUnload(oldIdentifier)
                    unregisterHandlers(for: oldIdentifier)
                    Logger.webExtensions.error("Failed to restore extension after replacement failure: \(error.localizedDescription)")
                }
                notifyUpdate()
            }

            if let preparationError = error as? WebExtensionLoader.PermissionPreparationError,
               let permissionError = preparationError.underlyingError as? WebExtensionPermissionController.PermissionError,
               case .installationDenied = permissionError {
                Logger.webExtensions.info("Extension installation cancelled by the user (\(identifier))")
                throw WebExtensionError.installationCancelled
            }

            Logger.webExtensions.error("❌ Failed to load extension '\(identifier)': \(error.localizedDescription)")
            pixelFiring.fire(.installError(extension: pixelExtension(for: storeIdentity), error: error))
            throw WebExtensionError.failedToLoadWebExtension(error)
        }

        notifyUpdate()
        if let storeIdentity, storeIdentity.store == .chromeWebStore {
            NotificationCenter.default.post(name: .chromeWebStoreExtensionChanged, object: self,
                                            userInfo: ["extensionId": storeIdentity.id])
        }
    }

    @MainActor
    public func uninstallExtension(identifier: String) throws {
        extensionUpdateGenerations.removeValue(forKey: identifier)
        updateInstaller?.uninstalling(identifier)
        Logger.webExtensions.debug("🔄 Uninstalling extension '\(identifier)'")

        let installedExtension = installationStore.installedExtension(withUniqueIdentifier: identifier)
        let embeddedType = installedExtension?.embeddedType

        do {
            try loader.unloadExtension(identifier: identifier, from: controller)
            cpmNetworkProcessRecovery.stopWatching(identifier: identifier)
            Logger.webExtensions.debug("✅ Unloaded extension '\(identifier)' from memory")
        } catch {
            if context(for: identifier) != nil {
                throw WebExtensionError.failedToUnloadWebExtension(error)
            }
            Logger.webExtensions.debug("⚠️ Extension '\(identifier)' was not loaded in memory: \(error.localizedDescription)")
        }

        clearEmbeddedBackgroundStartup(identifier: identifier)
        do {
            try permissionController?.forget(identifier)
        } catch {
            // Consent cleanup must not leave an unloaded extension installed.
            Logger.webExtensions.error("Could not remove extension permissions during uninstall: \(error.localizedDescription)")
        }
#if os(macOS)
        commandShortcuts?.removeShortcuts(for: identifier)
        privacySettings?.removeSettings(for: identifier)
#endif
        installationStore.remove(uniqueIdentifier: identifier)
        forgetNativeMessagingLimitation(of: installedExtension)
        unloadedExtensionsCache.removeValue(forKey: identifier)
        dataClearingReloadIdentifiers.remove(identifier)
        unregisterHandlers(for: identifier)
        if let embeddedType {
            scriptletCoordinator?.onExtensionDisabled(for: embeddedType)
        }

        do {
            try storageProvider.removeExtension(identifier: identifier)
        } catch {
            Logger.webExtensions.error("❌ Failed to remove extension files for '\(identifier)': \(error.localizedDescription)")
            pixelFiring.fire(.uninstallError(error: error))
            throw WebExtensionError.failedToRemoveWebExtension(error)
        }

        Logger.webExtensions.info("✅ Successfully uninstalled extension '\(identifier)'")
        if embeddedType == .embedded { cpmMessagingHealthMonitor.handle(.embeddedExtensionRemoved) }
        reportUninstalled(installedExtension)
        notifyUpdate()
        if let storeIdentity = installedExtension?.storeIdentity, storeIdentity.store == .chromeWebStore {
            NotificationCenter.default.post(name: .chromeWebStoreExtensionChanged, object: self,
                                            userInfo: ["extensionId": storeIdentity.id])
        }
    }

    @MainActor
    @discardableResult
    public func uninstallAllExtensions() -> [Result<Void, Error>] {
        let installedExtensions = installationStore.installedExtensions
        Logger.webExtensions.debug("🔄 Uninstalling all extensions (count: \(installedExtensions.count))")

        let results: [Result<Void, Error>] = installedExtensions.map { ext in
            do {
                try uninstallExtension(identifier: ext.uniqueIdentifier)
                return .success(())
            } catch {
                return .failure(error)
            }
        }

        let successCount = results.filter { if case .success = $0 { return true } else { return false } }.count
        let failureCount = results.count - successCount
        if failureCount > 0 {
            Logger.webExtensions.error("❌ Uninstall all completed with errors: \(successCount) succeeded, \(failureCount) failed")
            if let firstError = results.compactMap({ result -> Error? in
                if case .failure(let error) = result { return error }
                return nil
            }).first {
                pixelFiring.fire(.uninstallAllError(error: firstError))
            }
        } else {
            Logger.webExtensions.info("✅ Uninstall all completed: \(successCount) extensions removed")
            pixelFiring.fire(.uninstalledAll)
        }

        storageProvider.cleanupOrphanedExtensions(keeping: Set(installationStore.installedExtensions.map(\.uniqueIdentifier)))

        return results
    }

    @MainActor
    public func unloadAllExtensions() {
        unloadForDataClearing(controller.extensionContexts)
    }

    @MainActor
    public func unloadEmbeddedExtensions() {
        unloadForDataClearing(controller.extensionContexts.filter {
            installationStore.installedExtension(withUniqueIdentifier: $0.uniqueIdentifier)?.isEmbedded == true
        })
    }

    @MainActor
    private func unloadForDataClearing(_ contexts: Set<WKWebExtensionContext>) {
        extensionUpdateGenerations.removeAll()
        updateInstaller?.cancelStartup()
        isDataClearingReloadPending = true
        Logger.webExtensions.debug("🔄 Unloading extensions from memory (count: \(contexts.count))")

        var successCount = 0
        var failureCount = 0

        for context in contexts {
            let identifier = context.uniqueIdentifier
            let type = installationStore.installedExtension(withUniqueIdentifier: identifier)?.embeddedType
            reportLifecycleEvent(.willReload(identifier: identifier, type: type, trigger: .dataClearing))
            do {
                try controller.unloadCopyingErrors(context)
                cpmBaseURLPolicy.prepareForDataClearingReload(of: context)
                permissionController?.didUnload(identifier)
                cpmNetworkProcessRecovery.stopWatching(identifier: identifier)
                // Capture the parsed extension only after a confirmed unload, so the cache never
                // holds an extension still loaded in the controller. reloadInstalledExtensions()
                // uses it to re-create the context without re-reading and re-parsing from disk.
                unloadedExtensionsCache[identifier] = context.webExtension
                dataClearingReloadIdentifiers.insert(identifier)
                unregisterHandlers(for: identifier)
                successCount += 1
            } catch {
                Logger.webExtensions.error("❌ Failed to unload extension '\(identifier)': \(error.localizedDescription)")
                pixelFiring.fire(.reloadError(type: type,
                                              trigger: .dataClearing,
                                              phase: .unload,
                                              error: error))
                reportLifecycleEvent(.reloadFailed(identifier: identifier, type: type, trigger: .dataClearing))
                failureCount += 1
            }
        }

        if failureCount > 0 {
            Logger.webExtensions.warning("⚠️ Unload all completed with \(failureCount) error(s): \(successCount) succeeded, \(failureCount) failed")
        } else {
            Logger.webExtensions.debug("✅ Successfully unloaded \(successCount) extension(s) from memory")
        }
    }

    @MainActor
    public func clearCachedScriptlets() {
        scriptletConfiguration?.provider.clearCachedScriptlets()
    }

    /// Debug: moves pending store installs `interval` earlier, so the next browsing activity reports their retention.
    @MainActor
    public func backdateStoreInstalls(by interval: TimeInterval) {
        storePixelsReporter?.backdateInstalls(by: interval)
    }

    /// Debug: turns the extension off as an update needing new permissions would, by forgetting what the user approved.
    @MainActor
    public func simulateUpdateDisabled(identifier: String) async throws {
        try await disableExtension(identifier: identifier)

        guard var installed = installationStore.installedExtension(withUniqueIdentifier: identifier) else {
            throw WebExtensionError.extensionNotInstalled
        }

        try permissionController?.forget(identifier)
        installed.isDisabledByUpdate = true
        installationStore.update(installed)

        await cacheUpdateDisabledExtensions()
        notifyUpdate()
    }

    @MainActor
    public func scriptletDebugInfo() -> [ScriptletDebugInfo] {
        guard let config = scriptletConfiguration else { return [] }

        return DuckDuckGoWebExtensionType.allCases.compactMap { type in
            let cachedVersion = config.provider.scriptletVersion(for: type)
            let installedVersion = config.installationTracker.installedVersion(for: type)
            let scriptletPaths = config.provider.scriptlets(for: type)?.map(\.path)

            guard cachedVersion != nil || installedVersion != nil else { return nil }

            return ScriptletDebugInfo(
                extensionType: type,
                cachedVersion: cachedVersion,
                installedVersion: installedVersion,
                scriptletPaths: scriptletPaths ?? []
            )
        }
    }

    @MainActor
    public func reloadExtension(identifier: String) async throws {
        try await reloadExtension(identifier: identifier, trigger: .explicit)
    }

    @MainActor
    func reloadExtension(identifier: String, trigger: WebExtensionReloadTrigger) async throws {
        extensionUpdateGenerations.removeValue(forKey: identifier)
        await updateInstaller?.cancelAndWait()
        Logger.webExtensions.debug("🔄 Reloading extension '\(identifier)'")

        let type = installationStore.installedExtension(withUniqueIdentifier: identifier)?.embeddedType
        reportLifecycleEvent(.willReload(identifier: identifier, type: type, trigger: trigger))
        await unloadGuard.awaitSettled(context(for: identifier))

        let previousContext = context(for: identifier)
        let previousErrors = previousContext?.errors ?? []
        do {
            try loader.unloadExtension(identifier: identifier, from: controller)
            if let previousContext {
                cpmBaseURLPolicy.recordBackgroundLoadFailure(in: previousContext, errors: previousErrors)
            }
            cpmNetworkProcessRecovery.stopWatching(identifier: identifier)
        } catch {
            // The extension and its native handlers are still active when unload fails.
            pixelFiring.fire(.reloadError(type: type,
                                          trigger: trigger,
                                          phase: .unload,
                                          error: error))
            reportLifecycleEvent(.reloadFailed(identifier: identifier, type: type, trigger: trigger))
            throw error
        }

        // Safe to unregister up front only because the unload above succeeded: the context these
        // handlers served is gone, so the gap before `loadWebExtension` re-registers them is not a
        // window in which a live context is left without handlers. (An earlier revision unregistered
        // before the unload, which did open that window — hence the ordering here.)
        unregisterHandlers(for: identifier)

        do {
            _ = try await loader.loadWebExtension(identifier: identifier, into: controller)
            unloadGuard.recordLoad(of: identifier)
        } catch {
            // `loadWebExtension` registers handlers as part of loading, so a partially completed
            // load can leave some behind for a context that never became active. Clear them again.
            unregisterHandlers(for: identifier)
            pixelFiring.fire(.reloadError(type: type,
                                          trigger: trigger,
                                          phase: .load,
                                          error: error))
            reportLifecycleEvent(.reloadFailed(identifier: identifier, type: type, trigger: trigger))
            throw error
        }

        reportLifecycleEvent(.reloaded(identifier: identifier, type: type, trigger: trigger))
        Logger.webExtensions.info("✅ Reloaded extension '\(identifier)'")
        notifyUpdate()
    }

    @MainActor
    public func disableExtension(identifier: String) async throws {
        extensionUpdateGenerations.removeValue(forKey: identifier)
        await updateInstaller?.cancelAndWait()
        if isRemotelyDisabled(identifier: identifier) { updateInstaller?.uninstalling(identifier) }
        guard let installedExtension = installationStore.installedExtension(withUniqueIdentifier: identifier) else {
            throw WebExtensionError.extensionNotInstalled
        }
        guard !installedExtension.isEmbedded else {
            throw WebExtensionError.embeddedExtensionCannotBeDisabled
        }
        // A disabled extension can still be loaded when it was disabled while installed extensions were loading.
        // An explicit disable also replaces the state an update left behind.
        guard !installedExtension.isDisabled || installedExtension.isDisabledByUpdate || context(for: identifier) != nil else { return }

        Logger.webExtensions.debug("🔄 Disabling extension '\(identifier)'")
        await unloadGuard.awaitSettled(context(for: identifier))

        // An extension whose consent could not be read at launch is installed but has no context.
        if context(for: identifier) != nil {
            do {
                // The loader saves the extension's permissions before it forgets the context.
                try loader.unloadExtension(identifier: identifier, from: controller)
            } catch {
                Logger.webExtensions.error("❌ Failed to disable extension '\(identifier)': \(error.localizedDescription)")
                throw WebExtensionError.failedToUnloadWebExtension(error)
            }
        }
        unregisterHandlers(for: identifier)
        // Keep a pending data-clearing reload from loading the extension again.
        unloadedExtensionsCache.removeValue(forKey: identifier)
        dataClearingReloadIdentifiers.remove(identifier)

        var disabledExtension = installedExtension
        disabledExtension.isDisabled = true
        disabledExtension.isDisabledByUpdate = false
        installationStore.update(disabledExtension)

        // Unloading an extension that was disabled while loading doesn't change its state.
        if !installedExtension.isDisabled {
            reportEnabledStateChange(isEnabled: false, storeIdentity: installedExtension.storeIdentity)
        }

        Logger.webExtensions.info("✅ Disabled extension '\(identifier)'")
        notifyUpdate()
    }

    /// Whether the extension is installed and not disabled. Loads re-check it after each suspension point,
    /// because the extension can be disabled while they wait.
    @MainActor
    private func isInstalledAndEnabled(_ identifier: String) -> Bool {
        installationStore.installedExtension(withUniqueIdentifier: identifier)?.isDisabled == false
    }

    /// Unloads an extension that was disabled while it was loading. Disabling found no context to unload
    /// then, so the load put the extension back into the controller.
    @MainActor
    private func unloadExtensionDisabledWhileLoading(_ identifier: String) async {
        guard installationStore.installedExtension(withUniqueIdentifier: identifier) != nil else {
            // A removed extension isn't recorded anymore, so unload its context directly.
            try? loader.unloadExtension(identifier: identifier, from: controller)
            unregisterHandlers(for: identifier)
            return
        }
        do {
            try await disableExtension(identifier: identifier)
        } catch {
            Logger.webExtensions.error("❌ Failed to unload extension '\(identifier)' disabled while loading: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func enableExtension(identifier: String) async throws {
        let generation = beginStoreExtensionEnable(identifier: identifier)
        defer { endStoreExtensionEnable(identifier: identifier, generation: generation) }
        await updateInstaller?.cancelAndWait()
        try await validateStoreExtensionEnable(identifier: identifier, generation: generation, installed: nil)
        guard let installedExtension = installationStore.installedExtension(withUniqueIdentifier: identifier) else {
            throw WebExtensionError.extensionNotInstalled
        }
        guard installedExtension.isDisabled else { return }

        Logger.webExtensions.debug("🔄 Enabling extension '\(identifier)'")
        var enabledContext: WKWebExtensionContext?
        do {
            _ = try await loadStoreExtensionForEnable(installedExtension, generation: generation)
            enabledContext = context(for: identifier)
            unloadGuard.recordLoad(of: identifier)
        } catch {
            // A partially completed load can leave handlers behind for a context that never became active.
            unregisterHandlers(for: identifier)
            try await validateStoreExtensionEnable(identifier: identifier, generation: generation, installed: installedExtension,
                                                   ownedContext: context(for: identifier))
            throw WebExtensionError.failedToLoadWebExtension(error)
        }

        try await validateStoreExtensionEnable(identifier: identifier, generation: generation, installed: installedExtension, ownedContext: enabledContext)
        var enabledExtension = installedExtension
        enabledExtension.isDisabled = false
        enabledExtension.isDisabledByUpdate = false
        enabledExtension.needsInitialUpdateActivationValidation = false
        installationStore.update(enabledExtension)
        reportLifecycleEvent(.loaded(identifier: identifier, type: nil))

        reportEnabledStateChange(isEnabled: true, storeIdentity: installedExtension.storeIdentity)

        Logger.webExtensions.info("✅ Enabled extension '\(identifier)'")
        notifyUpdate()
    }

    // MARK: - Loading

    @MainActor
    func connectEventsListener() {
        listener.controller = controller
    }

    @MainActor
    public func loadInstalledExtensions() async {
        if let updateInstaller {
            await updateInstaller.runOnce()
        }
        let lifecycle: InstalledExtensionsLoadLifecycle = isDataClearingReloadPending
            ? .reloadAll(trigger: .dataClearing, identifiers: dataClearingReloadIdentifiers)
            : .initial
        isDataClearingReloadPending = false
        dataClearingReloadIdentifiers.removeAll()
        await loadInstalledExtensions(lifecycle: lifecycle)
    }

    /// Tracks the exact replacement while the old and new installations coexist during upgrade.
    @MainActor
    func trackEmbeddedBackgroundStartup(identifier: String) {
        guard let context = context(for: identifier), context.webExtension.hasBackgroundContent else { return }
        preferredEmbeddedBackgroundContext = context
        Task { @MainActor [weak self] in
            await self?.loadEmbeddedExtensionBackgroundContent(in: context)
        }
    }

    @MainActor
    var embeddedBackgroundContextForNavigation: WKWebExtensionContext? {
        if let preferred = preferredEmbeddedBackgroundContext, context(for: preferred.uniqueIdentifier) === preferred {
            return preferred
        }
        // Installations are appended before the previous version is removed; prefer the newest.
        for installed in installationStore.installedExtensions.reversed() where installed.embeddedType == .embedded {
            if let context = context(for: installed.uniqueIdentifier) { return context }
        }
        // Lightweight clients may load a context without an installation store. Never guess
        // between overlapping versions when their installation order is unavailable.
        let contexts = controller.extensionContexts.filter { $0.webExtension.duckDuckGoWebExtensionType == .embedded }
        return contexts.count == 1 ? contexts.first : nil
    }

    @MainActor
    public var pendingEmbeddedBackgroundStartup: Task<Void, Never>? { embeddedBackgroundStartup }

    @MainActor
    public func prepareEmbeddedBackgroundForNavigation() -> Task<Void, Never>? {
        guard let context = embeddedBackgroundContextForNavigation, context.webExtension.hasBackgroundContent else { return nil }
        return startEmbeddedBackgroundContent(in: context)
    }

    @MainActor
    public func loadEmbeddedExtensionBackgroundContent() async {
        guard let context = embeddedBackgroundContextForNavigation else { return }
        await loadEmbeddedExtensionBackgroundContent(in: context)
    }

    @MainActor
    private func loadEmbeddedExtensionBackgroundContent(in context: WKWebExtensionContext) async {
        await startEmbeddedBackgroundContent(in: context)?.value
    }

    @MainActor
    private func startEmbeddedBackgroundContent(in context: WKWebExtensionContext) -> Task<Void, Never>? {
        guard self.context(for: context.uniqueIdentifier) === context, context.webExtension.hasBackgroundContent else { return nil }

        if let startup = embeddedBackgroundStartup, embeddedBackgroundStartupContext === context {
            return startup
        }

        clearEmbeddedBackgroundStartup()
        let (completion, continuation) = AsyncStream<Void>.makeStream()
        let startup = Task<Void, Never> { for await _ in completion { } }
        embeddedBackgroundStartup = startup
        embeddedBackgroundStartupContext = context
        embeddedBackgroundStartupCompletion = continuation
        let started = Date()
        let identifier = context.uniqueIdentifier
        Logger.webExtensions.debug("[CPM Background] Starting background wait for \(identifier, privacy: .public)")
        // Copies WebKit's error on the main thread, as the other background-load paths do.
        context.loadBackgroundContentCopyingErrors { [weak self] error in
            let elapsed = Date().timeIntervalSince(started)
            if elapsed >= 1 {
                Logger.webExtensions.info("[CPM Background] Background callback for \(identifier, privacy: .public) after \(elapsed, privacy: .public)s")
            }
            if let error {
                Logger.webExtensions.error("❌ Failed to load embedded extension background content: \(error.localizedDescription)")
            }
            if self?.embeddedBackgroundStartup == startup {
                self?.clearEmbeddedBackgroundStartup()
            }
            continuation.finish()
        }
        return startup
    }

    @MainActor
    private func clearEmbeddedBackgroundStartup(identifier: String? = nil) {
        if let identifier, embeddedBackgroundStartupContext?.uniqueIdentifier != identifier { return }
        embeddedBackgroundStartupCompletion?.finish()
        embeddedBackgroundStartup = nil
        embeddedBackgroundStartupContext = nil
        embeddedBackgroundStartupCompletion = nil
    }

    @discardableResult
    @MainActor
    func recoverEmbeddedBackgroundLoadFailure(_ error: Error, context: WKWebExtensionContext) -> Bool {
        guard NSError.webKitSafe(error).isBackgroundContentLoadFailure else { return false }
        let attempt = BackgroundLoadRecoveryAttempt(context: context, failedView: backgroundWebView(in: context))
        return scheduleBackgroundLoadRecovery(attempt)
    }

    @MainActor
    private func canRecoverBackgroundLoad(in context: WKWebExtensionContext) -> Bool {
        context.webExtension.duckDuckGoWebExtensionType == .embedded
            && self.context(for: context.uniqueIdentifier) === context
            && embeddedBackgroundContextForNavigation === context
            && isCPMBackgroundLoadRestartEnabled()
            && !isCPMMessagingRecoveryInProgress
    }

    @MainActor
    private func resumePendingBackgroundLoadRecovery() {
        guard !isApplicationInBackground(), !isBackgroundLoadRecoveryScheduled,
              let attempt = pendingBackgroundLoadRecovery else { return }
        // Scheduling consumes invalid attempts, but preserves failures still waiting for cooldown.
        pendingBackgroundLoadRecovery = nil
        _ = scheduleBackgroundLoadRecovery(attempt)
    }

    @MainActor
    private func scheduleBackgroundLoadRecovery(_ attempt: BackgroundLoadRecoveryAttempt) -> Bool {
        guard let context = attempt.context, canRecoverBackgroundLoad(in: context) else { return false }
        guard !isApplicationInBackground(), !isBackgroundLoadRecoveryScheduled else {
            // Preserve the newest failure even in foreground: a queued attempt may skip its old view.
            pendingBackgroundLoadRecovery = attempt
            return false
        }
        let remainingCooldown = lastBackgroundLoadRecoveryAt.map {
            backgroundLoadRecoveryCooldown - now().timeIntervalSince($0)
        } ?? 0
        guard remainingCooldown <= 0 else {
            pendingBackgroundLoadRecovery = attempt
            scheduleBackgroundLoadRecoveryAfterCooldown(remainingCooldown)
            return false
        }
        backgroundLoadRecoveryCooldownTask?.cancel()
        backgroundLoadRecoveryCooldownTask = nil
        pendingBackgroundLoadRecovery = nil
        isBackgroundLoadRecoveryScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isBackgroundLoadRecoveryScheduled = false
            // A foreground notification can precede this task's turn. Preserve and service any
            // newer deferred failure after this attempt has finished or skipped its obsolete view.
            defer { self.resumePendingBackgroundLoadRecovery() }
            guard let context = attempt.context, self.canRecoverBackgroundLoad(in: context) else { return }
            guard !self.isApplicationInBackground() else {
                // A newer error observed in the background takes precedence over this queued attempt.
                if self.pendingBackgroundLoadRecovery == nil { self.pendingBackgroundLoadRecovery = attempt }
                return
            }
            let currentView = self.backgroundWebView(in: context)
            // Keep the original failure's view across suspension. A new view is WebKit's own recovery,
            // even if the replacement is still loading; do not restart it or join its load.
            // Without a retained view WebKit recreates the background on the next navigation by itself.
            guard let currentView, currentView === attempt.failedView else { return }
            // WebKit cannot replace a retained failed view with a background-only retry.
            await self.restartEmbeddedExtensionAfterRetainedBackgroundLoadFailure(context)
        }
        return true
    }

    @MainActor
    private func scheduleBackgroundLoadRecoveryAfterCooldown(_ delay: TimeInterval) {
        guard backgroundLoadRecoveryCooldownTask == nil else { return }
        backgroundLoadRecoveryCooldownTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.backgroundLoadRecoveryCooldownTask = nil
            // If expiry happens in background, keep the attempt for the next recovery-ready event.
            // Otherwise scheduling rechecks its context, view, runtime flags and cooldown.
            self.resumePendingBackgroundLoadRecovery()
        }
    }

    @MainActor
    func backgroundWebView(in context: WKWebExtensionContext) -> WKWebView? {
        guard context.responds(to: Selector.backgroundWebView) else { return nil }
        return context.value(forKey: NSStringFromSelector(Selector.backgroundWebView)) as? WKWebView
    }

    @MainActor
    private func restartEmbeddedExtensionAfterRetainedBackgroundLoadFailure(_ context: WKWebExtensionContext) async {
        guard !isCPMMessagingRecoveryInProgress, self.context(for: context.uniqueIdentifier) === context else { return }
        guard backgroundLoadRestartAttempts < 3 else { return }
        backgroundLoadRestartAttempts += 1
        lastBackgroundLoadRecoveryAt = now()
        await reloadEmbeddedContext(identifier: context.uniqueIdentifier, trigger: .cpmBackgroundLoadFailure)
    }

    @MainActor
    private func reloadEmbeddedContext(identifier: String, trigger: WebExtensionReloadTrigger) async {
        guard !isCPMMessagingRecoveryInProgress else { return }
        isCPMMessagingRecoveryInProgress = true
        defer { isCPMMessagingRecoveryInProgress = false }
        do {
            try await reloadExtension(identifier: identifier, trigger: trigger)
            // A missing WebKit completion must not hold the recovery guard forever.
            Task { @MainActor [weak self] in await self?.loadEmbeddedExtensionBackgroundContent() }
        } catch {
            Logger.webExtensions.error("[CPM] Failed to reload the embedded extension during recovery: \(error.localizedDescription)")
        }
    }

    @MainActor
    private func loadInstalledExtensions(lifecycle: InstalledExtensionsLoadLifecycle) async {

        isLoadingInstalledExtensions = true
        defer {
            isLoadingInstalledExtensions = false
            updateInstaller?.activityDidChange(force: true)
        }

        listener.controller = controller

        lifecycleDelegate?.webExtensionManagerWillLoadExtensions(self)

        // Disabled extensions stay installed, so orphan cleanup below keeps their files.
        let extensions = installationStore.installedExtensions.filter { !$0.isDisabled }
        Logger.webExtensions.debug("🔄 Loading installed extensions (count: \(extensions.count))")

        let results = await loadInstalledExtensionsWithUpdateValidation(extensions)

        let summary = processInstalledExtensionLoadResults(extensions: extensions, results: results, lifecycle: lifecycle)

        for (installedExtension, result) in zip(extensions, results) {
            guard case .success = result, !isInstalledAndEnabled(installedExtension.uniqueIdentifier) else { continue }
            await unloadExtensionDisabledWhileLoading(installedExtension.uniqueIdentifier)
        }

        await processInstalledExtensionLoadFailures(summary.failures)

        if summary.failures.isEmpty {
            Logger.webExtensions.info("✅ Extension loading completed: \(summary.successCount) loaded")
            if summary.successCount > 0 {
                pixelFiring.fire(.loaded)
            }
        } else {
            Logger.webExtensions.error("❌ Extension loading completed with errors: \(summary.successCount) loaded, \(summary.failures.count) failed")
            if let firstError = summary.firstError {
                pixelFiring.fire(.loadError(error: firstError))
            }
        }

        let knownIdentifiers = Set(installationStore.installedExtensions.map(\.uniqueIdentifier))
        storageProvider.cleanupOrphanedExtensions(keeping: knownIdentifiers)

        await scriptletCoordinator?.initialLoadDidFinish()
        for ext in installationStore.installedExtensions {
            if let type = ext.embeddedType {
                await scriptletCoordinator?.onExtensionEnabled(for: type)
            }
        }

        await cacheUpdateDisabledExtensions()
        notifyUpdate()
    }

    /// Parses the extensions an earlier update turned off, since they are never loaded.
    /// Runs whatever the prompt's flag says, so turning the flag on later needs no relaunch.
    @MainActor
    private func cacheUpdateDisabledExtensions() async {
        for installed in installationStore.installedExtensions where installed.isDisabledByUpdate && updateDisabledExtensionCache[installed.uniqueIdentifier] == nil {
            guard let url = storageProvider.resolveInstalledExtension(identifier: installed.resourceIdentifier),
                  let webExtension = try? await WKWebExtension.makeCopyingErrors(at: url),
                  installationStore.installedExtension(withUniqueIdentifier: installed.uniqueIdentifier) == installed else { continue }
            updateDisabledExtensionCache[installed.uniqueIdentifier] = webExtension
        }
    }

    @MainActor
    private func processInstalledExtensionLoadFailures(_ failures: [(identifier: String, error: Error)]) async {
        for (identifier, error) in failures {
            if Self.isUpdateInstallationDeferral(error) { continue }
            // Uninstall broken 3rd-party extensions, unless they only failed to load because of a consent/settings read failure.
            if installationStore.installedExtension(withUniqueIdentifier: identifier)?.isEmbedded == false,
               error is WebExtensionLoader.PermissionPreparationError
            {
                continue
            }
            do {
                try uninstallExtension(identifier: identifier)
            } catch {
                Logger.webExtensions.error("❌ Failed to uninstall broken extension '\(identifier)': \(error.localizedDescription)")
            }
        }
    }

    @MainActor
    private func processInstalledExtensionLoadResults(
        extensions: [InstalledWebExtension],
        results: [Result<WebExtensionLoadResult, Error>],
        lifecycle: InstalledExtensionsLoadLifecycle
    ) -> InstalledExtensionsLoadSummary {
        var summary = InstalledExtensionsLoadSummary()
        for (installedExtension, result) in zip(extensions, results) {
            switch result {
            case .success:
                Logger.webExtensions.debug("✅ Loaded extension `\(installedExtension.name ?? "")` v\(installedExtension.version ?? "unknown") | \(installedExtension.filename) | \(installedExtension.uniqueIdentifier)")
                unloadGuard.recordLoad(of: installedExtension.uniqueIdentifier)
                if let event = lifecycle.loadSucceededEvent(
                    identifier: installedExtension.uniqueIdentifier,
                    type: installedExtension.embeddedType
                ) {
                    reportLifecycleEvent(event)
                }
                summary.successCount += 1
            case .failure(let error):
                Logger.webExtensions.error("❌ Failed to load web extension \(installedExtension.filename) (\(installedExtension.uniqueIdentifier)): \(error.localizedDescription)")
                if let event = lifecycle.loadFailedEvent(
                    identifier: installedExtension.uniqueIdentifier,
                    type: installedExtension.embeddedType
                ) {
                    reportLifecycleEvent(event)
                }
                summary.failures.append((identifier: installedExtension.uniqueIdentifier, error: error))
                summary.firstError = summary.firstError ?? error
                if let failureContext = lifecycle.reloadFailureContext(for: installedExtension.uniqueIdentifier) {
                    pixelFiring.fire(.reloadError(type: installedExtension.embeddedType,
                                                  trigger: failureContext.trigger,
                                                  phase: failureContext.phase,
                                                  error: error))
                }
            }
        }
        return summary
    }

    /// Reloads the extensions that the most recent unload for data clearing removed, reusing the
    /// parsed `WKWebExtension` objects captured at unload time. This deliberately skips the disk
    /// resolution, manifest parsing, installed-store reads and orphaned-file cleanup performed by
    /// `loadInstalledExtensions()`; the only retained work is the `controller.load` that restarts
    /// each extension's background page (resetting its in-memory state).
    ///
    /// Intended for the data-clearing (fire) flow, where the installed set is unchanged. Falls back
    /// to `loadInstalledExtensions()` when there is nothing cached, or when a cached extension fails
    /// to reload.
    @MainActor
    public func reloadInstalledExtensions() async {
        extensionUpdateGenerations.removeAll()
        await updateInstaller?.cancelAndWait()
        guard !unloadedExtensionsCache.isEmpty else {
            if isDataClearingReloadPending, !controller.extensionContexts.isEmpty, enabledExtensionsWithoutContext().isEmpty {
                // The unload kept every enabled extension loaded (store extensions stay loaded), so there is nothing to restore.
                isDataClearingReloadPending = false
                dataClearingReloadIdentifiers.removeAll()
                return
            }
            await loadInstalledExtensions()
            return
        }

        isDataClearingReloadPending = false
        dataClearingReloadIdentifiers.removeAll()

        // Mirror loadInstalledExtensions(): block syncEmbeddedExtensions from interleaving across
        // this method's await points, so a concurrent sync (e.g. a remote config change during a
        // fire) can't mutate the installed set while the reload is in progress.
        isLoadingInstalledExtensions = true
        defer { isLoadingInstalledExtensions = false }

        let cachedExtensions = unloadedExtensionsCache
        unloadedExtensionsCache.removeAll()

        listener.controller = controller

        var successCount = 0
        var failedExtensionIdentifiers: [String] = []
        for (identifier, webExtension) in cachedExtensions {
            let type = installationStore.installedExtension(withUniqueIdentifier: identifier)?.embeddedType

            // Yield between extensions so the main run loop can service system events,
            // mirroring loadWebExtensions' watchdog (0x8badf00d) mitigation.
            await Task.yield()
            guard isInstalledAndEnabled(identifier) else {
                Logger.webExtensions.debug("Skipping reload of extension '\(identifier)' because it was disabled or removed")
                continue
            }
            do {
                try await loader.reloadWebExtension(webExtension, identifier: identifier, into: controller)
                guard isInstalledAndEnabled(identifier) else {
                    await unloadExtensionDisabledWhileLoading(identifier)
                    continue
                }
                unloadGuard.recordLoad(of: identifier)
                reportLifecycleEvent(.reloaded(identifier: identifier, type: type, trigger: .dataClearing))
                successCount += 1
            } catch {
                Logger.webExtensions.error("❌ Failed to reload web extension '\(identifier)': \(error.localizedDescription)")
                pixelFiring.fire(.reloadError(type: type,
                                              trigger: .dataClearing,
                                              phase: .lightweightLoad,
                                              error: error))
                failedExtensionIdentifiers.append(identifier)
            }
        }

        // An enabled extension the unload kept but that isn't loaded, e.g. after an update the burn cut short, needs a full load too.
        let notLoadedIdentifiers = enabledExtensionsWithoutContext().subtracting(cachedExtensions.keys)
        if !failedExtensionIdentifiers.isEmpty || !notLoadedIdentifiers.isEmpty {
            // Recover anything that failed the lightweight reload via a full load from disk.
            // Already-loaded contexts are skipped by the idempotent loader.
            Logger.webExtensions.error("⚠️ Lightweight reload incomplete; falling back to loadInstalledExtensions()")
            let fallbackIdentifiers = Set(failedExtensionIdentifiers).union(notLoadedIdentifiers)
            await loadInstalledExtensions(lifecycle: .reloadFallback(trigger: .dataClearing, identifiers: fallbackIdentifiers))
            return
        }

        Logger.webExtensions.info("✅ Reloaded \(successCount) extension(s) from memory")
        notifyUpdate()
    }

    @MainActor
    private func enabledExtensionsWithoutContext() -> Set<String> {
        Set(installationStore.installedExtensions.filter { !$0.isDisabled && context(for: $0.uniqueIdentifier) == nil }.map(\.uniqueIdentifier))
    }

    /// Loads installed extensions and then syncs embedded extensions as an atomic sequence.
    /// This prevents race conditions where a concurrent sync could delete extension files
    /// that the loader still needs.
    @MainActor
    public func loadAndSyncExtensions(enabledTypes: Set<DuckDuckGoWebExtensionType>) async {
        await loadInstalledExtensions()
        guard !Task.isCancelled else { return }
        await syncEmbeddedExtensions(enabledTypes: enabledTypes)
    }

    // MARK: - Web view configuration

    public func attachExtensions(to configuration: WKWebViewConfiguration) {
        configuration.webExtensionController = controller
    }

    // MARK: - Lookups

    public func extensionName(for identifier: String) -> String? {
        // An unloaded extension has no context, so fall back to the name saved at installation.
        contexts.first { $0.uniqueIdentifier == identifier }?.webExtension.displayName
            ?? installationStore.installedExtension(withUniqueIdentifier: identifier)?.name
    }

    public func installedExtension(identifier: String) -> InstalledWebExtension? {
        installationStore.installedExtension(withUniqueIdentifier: identifier)
    }

    @MainActor
    public func updatePermissionRequest(for identifier: String) -> WebExtensionPermissionRequest? {
        guard let webExtension = updateDisabledExtensions[identifier] else { return nil }
        return permissionController?.accessMissingForUpdate(webExtension, for: identifier)
    }

    @MainActor
    public func acceptUpdatePermissions(_ request: WebExtensionPermissionRequest, identifier: String) async throws {
        guard let current = updatePermissionRequest(for: identifier) else { throw WebExtensionError.extensionNotInstalled }
        // The user approved what they were shown, and another update since then may need more.
        guard current == request else { throw WebExtensionError.updatePermissionsChanged }
        try permissionController?.approveUpdate(request, for: identifier)
        try await enableExtension(identifier: identifier)
    }

    @MainActor
    public var updateDisabledExtensions: [String: WKWebExtension] {
        guard isUpdatePermissionsPromptEnabled() else {
            return [:]
        }

        // The saved record decides, so enabling, disabling or removing the extension needs no cache upkeep.
        return updateDisabledExtensionCache.filter { identifier, _ in
            installationStore.installedExtension(withUniqueIdentifier: identifier)?.isDisabledByUpdate == true && context(for: identifier) == nil
        }
    }

    @MainActor
    public var loadedAndUpdateDisabledExtensions: [String: WKWebExtension] {
        updateDisabledExtensions.merging(contexts.map { ($0.uniqueIdentifier, $0.webExtension) }) { $1 }
    }

    @MainActor
    public func isRemotelyDisabled(identifier: String) -> Bool {
        guard let remoteDisableEnforcer, let installedExtension = installedExtension(identifier: identifier) else { return false }
        return remoteDisableEnforcer.isRemotelyDisabled(installedExtension)
    }

    public func extensionVersion(for identifier: String) -> String? {
        installationStore.installedExtension(withUniqueIdentifier: identifier)?.version
    }

    public func extensionPermissions(for identifier: String) -> [String] {
        // Records saved before permissions were stored fall back to the loaded extension.
        installationStore.installedExtension(withUniqueIdentifier: identifier)?.permissions
            ?? context(for: identifier)?.webExtension.requiredPermissionNames
            ?? []
    }

    public func extensionMatchPatterns(for identifier: String) -> [String] {
        installationStore.installedExtension(withUniqueIdentifier: identifier)?.matchPatterns
            ?? context(for: identifier)?.webExtension.allRequestedMatchPatterns.map(\.string)
            ?? []
    }

    @MainActor
    public func hasHitNativeMessagingLimitation(identifier: String) -> Bool {
        guard let nativeMessagingLimitationStore, let key = nativeMessagingLimitationKey(for: identifier) else { return false }
        return nativeMessagingLimitationStore.hasHitLimitation(extensionKey: key)
    }

    @MainActor
    public func isNativeMessagingAlertSuppressed(identifier: String) -> Bool {
        guard let nativeMessagingLimitationStore, let key = nativeMessagingLimitationKey(for: identifier) else { return false }
        return nativeMessagingLimitationStore.isAlertSuppressed(extensionKey: key)
    }

    @MainActor
    public func suppressNativeMessagingAlert(identifier: String) {
        guard let nativeMessagingLimitationStore, let key = nativeMessagingLimitationKey(for: identifier) else { return }
        nativeMessagingLimitationStore.suppressAlert(extensionKey: key)
    }

    @MainActor
    public func pixelExtension(identifier: String) -> WebExtensionPixelExtension {
        pixelExtension(for: installedExtension(identifier: identifier)?.storeIdentity)
    }

    @MainActor
    func recordNativeMessagingLimitation(for extensionContext: WKWebExtensionContext) {
        guard let nativeMessagingLimitationStore,
              let key = nativeMessagingLimitationKey(for: extensionContext.uniqueIdentifier),
              !nativeMessagingLimitationStore.hasHitLimitation(extensionKey: key) else { return }
        nativeMessagingLimitationStore.recordLimitation(extensionKey: key)
        pixelFiring.fire(.nativeMessagingBlocked(extension: pixelExtension(identifier: extensionContext.uniqueIdentifier)))
        NotificationCenter.default.post(name: .webExtensionNativeMessagingLimitationDidChange, object: self)
    }

    /// The store ID, so the state survives updates, or the installation ID for extensions from elsewhere.
    @MainActor
    private func nativeMessagingLimitationKey(for identifier: String) -> String? {
        guard let installed = installedExtension(identifier: identifier) else { return nil }
        return installed.storeIdentity?.id ?? installed.uniqueIdentifier
    }

    /// Updates install the new version before removing the old one, so the state stays while any version is installed.
    @MainActor
    private func forgetNativeMessagingLimitation(of installedExtension: InstalledWebExtension?) {
        guard let nativeMessagingLimitationStore, let installedExtension else { return }
        guard let storeIdentity = installedExtension.storeIdentity else {
            nativeMessagingLimitationStore.forget(extensionKey: installedExtension.uniqueIdentifier)
            return
        }
        guard installationStore.installedExtensions(withStoreIdentity: storeIdentity).isEmpty else { return }
        nativeMessagingLimitationStore.forget(extensionKey: storeIdentity.id)
    }

    @MainActor
    public func hasAccessToPrivateData(for identifier: String) -> Bool? {
        permissionController?.hasAccessToPrivateData(for: identifier)
    }

    @MainActor
    public func setHasAccessToPrivateData(_ allowed: Bool, for identifier: String) throws {
        try permissionController?.setHasAccessToPrivateData(allowed, for: identifier)
    }

    public func extensionContext(for url: URL) -> WKWebExtensionContext? {
        contexts.first { Self.url(url, isWithin: $0.baseURL) }
    }

    /// Hosts are case-insensitive, and a security origin's host does not always keep the case the
    /// extension's base URL was created with, so the prefix is compared without regard to case.
    static func url(_ url: URL, isWithin baseURL: URL) -> Bool {
        url.absoluteString.range(of: baseURL.absoluteString, options: [.anchored, .caseInsensitive]) != nil
    }

    public func context(for identifier: String) -> WKWebExtensionContext? {
        contexts.first { $0.uniqueIdentifier == identifier }
    }

    /// Hands a script message from an extension page in a tab, where the controller's own message
    /// handlers are not installed, to the API compatibility log.
    public func handleAPICompatibilityMessage(_ message: WKScriptMessage) {
        apiCompatibilityHandler.handle(message)
    }

#if os(macOS)
    @MainActor
    func downloadPresentationWindow(for webView: WKWebView, context: WKWebExtensionContext, boundTo originalWindow: NSWindow? = nil) -> NSWindow? {
        let source: NSWindow?
        if backgroundWebView(in: context) === webView {
            // A background request can arrive after the user switches apps while 1Password fetches the attachment.
            source = originalWindow ?? NSApp.keyWindow ?? NSApp.mainWindow ?? windowTabProvider.lastActiveWindowForDownload
        } else {
            source = webView.window
        }
        guard let source else { return nil }
        for window in sequence(first: source, next: { $0.parent ?? $0.sheetParent }) {
            guard let controller = window.windowController as? any WKWebExtensionWindow else { continue }
            guard originalWindow == nil || originalWindow === window,
                  controller.isPrivate?(for: context) == false || context.hasAccessToPrivateData else { return nil }
            return window.isVisible || window.isMiniaturized ? window : nil
        }
        return nil
    }

    @MainActor
    public func handleDownloadMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        downloadHandler.reply(to: message, replyHandler: replyHandler)
    }

    /// Answers an idle state request from an extension page in a tab, where the controller's own
    /// message handlers are not installed.
    public func handleIdleMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        idleHandler.reply(to: message, replyHandler: replyHandler)
    }

    @MainActor
    public func handleClipboardReadMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        replyHandler(clipboardReadHandler.readText(for: message), nil)
    }

    /// Answers a passkey request from an extension page in a tab, where the controller's own message
    /// handlers are not installed.
    @MainActor
    public func handlePasskeyMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        passkeyHandler.reply(to: message, replyHandler: replyHandler)
    }

    /// Answers a `chrome.privacy.services` call from an extension page in a tab, where the
    /// controller's own message handlers are not installed.
    @MainActor
    public func handlePrivacyMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        privacyHandler.reply(to: message, replyHandler: replyHandler)
    }

    /// Answers a `chrome.permissions` call for an app permission from an extension page in a tab, where
    /// the controller's own message handlers are not installed.
    @MainActor
    public func handlePermissionsMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        permissionsHandler.reply(to: message, replyHandler: replyHandler)
    }

    @MainActor
    public func handlePermissionUserGestureMessage(_ message: WKScriptMessage) {
        permissionsHandler.recordUserGesture(from: message)
    }

    @MainActor
    public func recordUserGesture(for context: WKWebExtensionContext) {
        guard self.context(for: context.uniqueIdentifier) === context else { return }
        permissionController?.recordUserGesture(for: context)
    }
#endif

    @MainActor
    func reportLifecycleEvent(_ event: WebExtensionLifecycleEvent) {
        if case .willReload(let identifier, _, _) = event,
           embeddedBackgroundStartupContext?.uniqueIdentifier == identifier {
            clearEmbeddedBackgroundStartup()
        }
        lifecycleEventsContinuation?.yield(event)
        cpmMessagingHealthMonitor.handle(.extensionLifecycle(event))
    }

    @MainActor
    public func recoverEmbeddedBackgroundAfterNetworkProcessReplacement() {
        cpmNetworkProcessRecovery.recoverIfNeeded()
    }

    /// The extension pixels report: its Chrome Web Store catalog entry, or `other` for one the catalog
    /// doesn't list.
    @MainActor
    func pixelExtension(for storeIdentity: WebExtensionStoreIdentity?) -> WebExtensionPixelExtension {
        guard let storeIdentity, storeIdentity.store == .chromeWebStore,
              let entry = chromeWebStore?.catalogEntry(of: storeIdentity.id)
                ?? ChromeWebStoreID.pixelEntriesOutsideTheCatalog[storeIdentity.id] else {
            return .other
        }
        return .catalog(entry)
    }

    /// Native unsupported APIs use the same log and gap accounting as extension-page reports.
    @MainActor
    func reportUnsupportedAPI(_ api: String, for context: WKWebExtensionContext) {
        guard !declaresDuckDuckGoSettings(inManifest: context.webExtension.manifest),
              let issue = WebExtensionAPICompatibilityClassifier.issue(kind: .missing, reportedAPI: api) else { return }
        compatibilityReporter.report(kind: issue.kind, api: issue.api,
                                     extensionName: WebExtensionAPICompatibilityLog.sanitizedField(context.webExtension.displayName),
                                     version: WebExtensionAPICompatibilityLog.sanitizedField(context.webExtension.version))
#if os(macOS)
        recordAPICompatibilityIssue(issue, for: context.uniqueIdentifier)
#endif
    }

#if os(macOS)
    /// When the Bitwarden daily pixel was last sent, to skip checking again within the hour.
    private var lastBitwardenDailyActiveDate: Date?

    /// When this manager was created, at launch or when web extensions are turned back on.
    private var launchDate = Date.distantPast
    /// When the gap counts were last reported, to skip reporting again within the hour.
    private var lastAPICompatibilityGapsDate: Date?
    /// The distinct missing APIs and Chrome pages each installation ran into since launch, by identifier.
    private var apiCompatibilityGaps: [String: (missingAPIs: Set<String>, unsupportedURLs: Set<String>)] = [:]

    /// Counts what the compatibility log takes. A permission WebKit dropped is not an API the extension
    /// used, a stub stands in for its API, and a call WebKit rejected for its arguments is not a missing
    /// API, so none of them counts.
    @MainActor
    func recordAPICompatibilityIssue(_ issue: WebExtensionAPICompatibilityClassifier.Issue, for identifier: String) {
        switch issue.kind {
        case .missing:
            guard !issue.api.hasPrefix(WebExtensionAPICompatibilityClassifier.permissionPrefix) else { return }
            apiCompatibilityGaps[identifier, default: ([], [])].missingAPIs.insert(issue.api)
        case .unsupportedURL:
            apiCompatibilityGaps[identifier, default: ([], [])].unsupportedURLs.insert(issue.api)
        case .stubbed, .invalidArgs:
            return
        }
    }

    /// Reports each loaded catalog extension's gap counts since launch, zeros included, once the app has
    /// been running for an hour, so the counts cover some use. It runs on browsing activity at most once
    /// an hour; each pixel is daily, so each extension reports once a day.
    @MainActor
    private func fireAPICompatibilityGapsIfDue() {
        let date = now()
        guard date.timeIntervalSince(launchDate) >= 60 * 60 else { return }
        if let lastAPICompatibilityGapsDate, date.timeIntervalSince(lastAPICompatibilityGapsDate) < 60 * 60 {
            return
        }
        lastAPICompatibilityGapsDate = date
        for installedExtension in installationStore.installedExtensions {
            guard let context = context(for: installedExtension.uniqueIdentifier),
                  case .catalog(let catalogEntry) = pixelExtension(for: installedExtension.storeIdentity) else { continue }
            let gaps = apiCompatibilityGaps[installedExtension.uniqueIdentifier]
            pixelFiring.fire(.apiCompatibilityGaps(extension: catalogEntry,
                                                   version: WebExtensionPixelExtension.version(context.webExtension.version),
                                                   missingAPICount: gaps?.missingAPIs.count ?? 0,
                                                   unsupportedURLCount: gaps?.unsupportedURLs.count ?? 0))
        }
    }

    /// Reports that Bitwarden is loaded while the browser is in use, and whether it's the default password
    /// manager. It runs on browsing activity, which is frequent; the pixel is daily, so each device counts once a day.
    @MainActor
    private func fireBitwardenDailyActiveIfLoaded() {
        if let lastBitwardenDailyActiveDate, now().timeIntervalSince(lastBitwardenDailyActiveDate) < 60 * 60 {
            return
        }
        let bitwarden = installationStore.installedExtensions.first { installedExtension in
            context(for: installedExtension.uniqueIdentifier) != nil
                && pixelExtension(for: installedExtension.storeIdentity) == .catalog(.bitwarden)
        }
        guard let bitwarden else { return }
        let isDefault = privacySettings?.identifierTurningOff(.passwordSavingEnabled) == bitwarden.uniqueIdentifier
        pixelFiring.fire(.bitwardenDailyActive(isDefault: isDefault))
        lastBitwardenDailyActiveDate = now()
    }
#endif

    func notifyUpdate() {
        if let installer = updateInstaller {
            Task { @MainActor [weak installer] in installer?.activityDidChange() }
        }
        continuation?.yield()
        lifecycleDelegate?.webExtensionManagerDidUpdateExtensions(self)
        NotificationCenter.default.post(name: .webExtensionsDidChangeLoadedExtensions, object: self)
#if os(macOS)
        // Only loaded extensions control settings, so loading or unloading one can change who does.
        privacySettings?.notifyControlMayHaveChanged()
#endif
    }
}

public extension Notification.Name {

    /// Posted after successful installation or removal and the corresponding installation-state update.
    /// `userInfo["extensionId"]` contains the Chrome Web Store ID, not the local installation UUID.
    static let chromeWebStoreExtensionChanged = Notification.Name("chromeWebStoreExtensionChanged")

    /// Posted by `WebExtensionManager` when the set of loaded extensions changes.
    ///
    /// Unlike `extensionUpdates`, which an `AsyncStream` limits to a single consumer,
    /// this notification reaches every observer. Per-window UI needs that, because each
    /// browser window keeps its own set of extension toolbar buttons.
    static let webExtensionsDidChangeLoadedExtensions = Notification.Name("webExtensionsDidChangeLoadedExtensions")

    /// Posted by `WebExtensionManager` when an extension first tries native messaging where it's unavailable.
    static let webExtensionNativeMessagingLimitationDidChange = Notification.Name("webExtensionNativeMessagingLimitationDidChange")

    /// Posted by `WebExtensionManager` when an extension changes its toolbar action, such as its icon,
    /// from JavaScript. The object is the extension's `WKWebExtensionContext`.
    static let webExtensionActionDidChange = Notification.Name("webExtensionActionDidChange")
}

// MARK: - WKWebExtensionControllerDelegate

@available(macOS 15.4, iOS 18.4, *)
extension WebExtensionManager: WKWebExtensionControllerDelegate {

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       didUpdate action: WKWebExtension.Action,
                                       forExtensionContext context: WKWebExtensionContext) {
        NotificationCenter.default.post(name: .webExtensionActionDidChange, object: context)
    }

    @objc(_webExtensionController:didCreateBackgroundWebView:forExtensionContext:)
    public func webExtensionController(_ controller: WKWebExtensionController,
                                       didCreateBackgroundWebView webView: WKWebView,
                                       forExtensionContext extensionContext: WKWebExtensionContext) {
        guard extensionContext.webExtension.duckDuckGoWebExtensionType == .embedded else { return }
        MainActor.assumeIsolated {
            // WebKit clears background-load errors just after this callback. Reset this view's history
            // now: delayed clear/add notifications may both see an equal error from the new view.
            observedBackgroundLoadErrors.removeObject(forKey: extensionContext)
            cpmNetworkProcessRecovery.watch(webView, identifier: extensionContext.uniqueIdentifier) { [weak self, weak controller, weak extensionContext, weak webView] in
                guard let extensionContext, let webView,
                      controller?.extensionContexts.contains(extensionContext) == true else { return false }
                return self?.backgroundWebView(in: extensionContext) === webView
            }
        }
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        windowTabProvider.openWindows(for: extensionContext)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        windowTabProvider.focusedWindow(for: extensionContext)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
                                       for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionWindow)? {
        try await windowTabProvider.openNewWindow(using: configuration, for: extensionContext)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                       for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        // A Chrome page such as `chrome://password-manager/settings` opens the browser's counterpart.
        // Without one, it opens nothing and goes to the compatibility log instead.
        if let url = configuration.url, url.scheme == "chrome" {
            if windowTabProvider.openChromePage(url, for: extensionContext) {
                return nil
            }
            let page = "chrome://" + (url.host ?? "") + url.path
            compatibilityReporter.report(kind: .unsupportedURL,
                                         api: page,
                                         extensionName: WebExtensionAPICompatibilityLog.sanitizedField(extensionContext.webExtension.displayName),
                                         version: WebExtensionAPICompatibilityLog.sanitizedField(extensionContext.webExtension.version))
#if os(macOS)
            recordAPICompatibilityIssue(.init(kind: .unsupportedURL, api: page), for: extensionContext.uniqueIdentifier)
#endif
            return nil
        }
        return try await windowTabProvider.openNewTab(using: configuration, for: extensionContext)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       openOptionsPageFor extensionContext: WKWebExtensionContext) async throws {
        throw WebExtensionControllerDelegateError.notSupported
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       presentActionPopup action: WKWebExtension.Action,
                                       for extensionContext: WKWebExtensionContext) async throws {
        try await windowTabProvider.presentPopup(action, for: extensionContext)
    }

    // MARK: - Permissions

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                       in tab: (any WKWebExtensionTab)?,
                                       for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        let unavailable = permissions.intersection(unavailablePermissions)
        if unavailable.contains(.nativeMessaging) {
            recordNativeMessagingLimitation(for: extensionContext)
        }
        let request = WebExtensionPermissionRequest(permissions: permissions.subtracting(unavailable), unavailablePermissions: unavailable)
        guard let permissionController else { return (request.permissions, nil) }
        let granted = await permissionController.request(request, for: extensionContext)
        return (granted ? request.permissions : [], nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       promptForPermissionToAccess urls: Set<URL>,
                                       in tab: (any WKWebExtensionTab)?,
                                       for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        guard let permissionController else { return (urls, nil) }
        let granted = await permissionController.request(WebExtensionPermissionRequest(urls: urls), for: extensionContext)
        return (granted ? urls : [], nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                       in tab: (any WKWebExtensionTab)?,
                                       for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        guard let permissionController else { return (matchPatterns, nil) }
        let granted = await permissionController.request(WebExtensionPermissionRequest(matchPatterns: matchPatterns), for: extensionContext)
        return (granted ? matchPatterns : [], nil)
    }
}

// MARK: - Verified Store Updates

@available(macOS 15.4, iOS 18.4, *)
@MainActor
extension WebExtensionManager {
    enum UpdateInstallationResult { case applied, installedDisabled }
    enum UpdateInstallationError: Error { case installationChanged, alreadyUpdating, invalidPackage }
    enum UpdateApplication { case startup, whileInactive }

    /// Prepare aside, then publish one complete record. Loading never restores an older package.
    func applyVerifiedUpdate(_ update: ChromeWebStoreVerifiedUpdate,
                             replacing installed: InstalledWebExtension,
                             reportedInstalledVersion: String? = nil,
                             versionOverrideIdentifier: UUID? = nil,
                             application: UpdateApplication = .startup,
                             isEligible: () -> Bool) async throws -> UpdateInstallationResult {
        let identifier = installed.uniqueIdentifier
        guard !installed.isEmbedded, installed.storeIdentity == .init(store: .chromeWebStore, id: update.extensionID),
              Self.isVersionEligibleForUpdate(update.version, installedVersion: installed.version,
                                              reportedInstalledVersion: reportedInstalledVersion) else {
            throw UpdateInstallationError.invalidPackage
        }
        let incumbent = context(for: identifier)
        guard extensionUpdateGenerations[identifier] == nil,
              application == .whileInactive || incumbent == nil else { throw UpdateInstallationError.alreadyUpdating }
        let generation = UUID()
        extensionUpdateGenerations[identifier] = generation
        defer { endStoreExtensionEnable(identifier: identifier, generation: generation) }
        func checkEligibility() throws {
            try Task.checkCancellation()
            guard extensionUpdateGenerations[identifier] == generation,
                  installationStore.installedExtension(withUniqueIdentifier: identifier) == installed,
                  context(for: identifier) === incumbent, isEligible(),
                  application == .startup || (!isLoadingInstalledExtensions && !isDataClearingReloadPending) else {
                throw UpdateInstallationError.installationChanged
            }
        }

        try checkEligibility()
        let prepared: WebExtensionUpdatePackageStore.Prepared
        do { prepared = try await extensionUpdatePackages.prepare(update, installationID: identifier) } catch {
            reportUpdateInstallationFailureIfNeeded(error, outcome: .storageFailure, storeIdentity: installed.storeIdentity)
            throw error
        }
        let replacement: InstalledWebExtension
        var failure: WebExtensionUpdateInstallFailure = .invalidPackage
        do {
            let candidate = try await WKWebExtension.makeCopyingErrors(at: prepared.validationURL)
            guard candidate.version == update.version else { throw UpdateInstallationError.invalidPackage }
            if application == .whileInactive {
                await unloadGuard.awaitSettled(incumbent)
            }
            try checkEligibility()
            if application == .whileInactive {
                // Save effective grants before unload; a failed save must leave the incumbent running.
                failure = .storageFailure
                try permissionController?.snapshotForUpdate(for: identifier)
            }
            let disabled = updateRequiresDisabling(candidate, installed: installed)
            replacement = InstalledWebExtension(uniqueIdentifier: identifier, filename: prepared.bundleURL.lastPathComponent,
                                                    name: candidate.displayName, version: candidate.version, storeIdentity: installed.storeIdentity,
                                                    permissions: candidate.requiredPermissionNames,
                                                    matchPatterns: candidate.allRequestedMatchPatterns.map(\.string), isDisabled: disabled,
                                                    isDisabledByUpdate: disabled && (installed.isDisabledByUpdate || !installed.isDisabled),
                                                    cpmOriginIdentifier: installed.cpmOriginIdentifier, packageIdentifier: prepared.identifier,
                                                    consumedVersionOverrideIdentifier: versionOverrideIdentifier,
                                                    needsInitialUpdateActivationValidation: true)
            failure = .loadFailure
            try unloadForStoreUpdate(incumbent, installed: installed, generation: generation)
            // This is the sole publication point. No suspension or payload deletion separates the final check and update.
            installationStore.update(replacement)
            // Kept even when the update isn't turned off here, because its first load can still turn it off.
            updateDisabledExtensionCache[identifier] = candidate
            _ = didCommitStoreUpdate(replacement, versionOverrideIdentifier)
            pixelFiring.fire(.updateApplied(extension: pixelExtension(for: replacement.storeIdentity)))
            if disabled, !installed.isDisabled {
                reportEnabledStateChange(isEnabled: false, storeIdentity: installed.storeIdentity)
                reportUpdateDisabled(replacement)
            }
            notifyUpdate()
            if let identity = replacement.storeIdentity {
                NotificationCenter.default.post(name: .chromeWebStoreExtensionChanged, object: self, userInfo: ["extensionId": identity.id])
            }
        } catch {
            await extensionUpdatePackages.discard(prepared)
            reportUpdateInstallationFailureIfNeeded(error, outcome: failure, storeIdentity: installed.storeIdentity)
            throw error
        }
        // The selected package is durable now. An activation error must never discard it or restore an older version.
        if application == .whileInactive, !replacement.isDisabled {
            // A first load that lacks approval turns the extension off, which observers need to hear about too.
            defer { notifyUpdate() }
            _ = try await loadInitialExtensionUpdate(replacement, ownedGeneration: generation)
        }
        return replacement.isDisabled ? .installedDisabled : .applied
    }

    private func unloadForStoreUpdate(_ incumbent: WKWebExtensionContext?, installed: InstalledWebExtension, generation: UUID) throws {
        guard let incumbent else { return }
        let identifier = installed.uniqueIdentifier
        guard context(for: identifier) === incumbent else { throw UpdateInstallationError.installationChanged }
        try loader.unloadExtension(identifier: identifier, from: controller)
        cpmNetworkProcessRecovery.stopWatching(identifier: identifier)
        unregisterHandlers(for: identifier)
        // Unload starts the commit. Activity changes now must not leave the replacement unloaded.
        guard extensionUpdateGenerations[identifier] == generation,
              installationStore.installedExtension(withUniqueIdentifier: identifier) == installed,
              context(for: identifier) == nil, !isRemotelyDisabled(identifier: identifier) else {
            throw UpdateInstallationError.installationChanged
        }
    }

    /// Collect only from the fresh startup selection, before this session publishes any package.
    func cleanupUnselectedUpdatePackages() async {
        let activated = installationStore.installedExtensions.compactMap { item -> (String, UUID)? in
            guard item.storeIdentity?.store == .chromeWebStore, !item.needsInitialUpdateActivationValidation,
                  let packageID = item.packageIdentifier else { return nil }
            return (item.uniqueIdentifier, packageID)
        }
        await extensionUpdatePackages.cleanup(activatedPackages: Dictionary(uniqueKeysWithValues: activated))
    }

    /// Only the first automatic load uses full update approval. The marker survives Quit before that load.
    private func loadInstalledExtensionsWithUpdateValidation(_ extensions: [InstalledWebExtension]) async -> [Result<WebExtensionLoadResult, Error>] {
        guard extensions.contains(where: \.needsInitialUpdateActivationValidation) else {
            return await loader.loadWebExtensions(identifiers: extensions.map(\.uniqueIdentifier), into: controller)
        }
        var results: [Result<WebExtensionLoadResult, Error>] = []
        for installed in extensions {
            await Task.yield()
            do {
                if installed.needsInitialUpdateActivationValidation {
                    results.append(.success(try await loadInitialExtensionUpdate(installed)))
                } else {
                    results.append(.success(try await loader.loadWebExtension(identifier: installed.uniqueIdentifier, into: controller)))
                }
            } catch { results.append(.failure(error)) }
        }
        return results
    }

    private func loadInitialExtensionUpdate(_ installed: InstalledWebExtension, ownedGeneration: UUID? = nil) async throws -> WebExtensionLoadResult {
        let identifier = installed.uniqueIdentifier
        // The batch snapshot may predate a manual enable; validate it before claiming this installation.
        try Task.checkCancellation()
        try requireCurrentStoreActivation(installed, generation: nil, allowsDisabled: false)
        guard context(for: identifier) == nil else {
            throw UpdateInstallationError.installationChanged
        }
        if let ownedGeneration {
            guard extensionUpdateGenerations[identifier] == ownedGeneration else { throw UpdateInstallationError.installationChanged }
        } else {
            guard extensionUpdateGenerations[identifier] == nil else { throw UpdateInstallationError.installationChanged }
        }
        let generation = ownedGeneration ?? UUID()
        extensionUpdateGenerations[identifier] = generation
        permissionController?.beginUpdate(for: identifier)
        defer {
            permissionController?.endUpdate(for: identifier)
            endStoreExtensionEnable(identifier: identifier, generation: generation)
        }
        var parsedExtension: WKWebExtension?
        do {
            try Task.checkCancellation()
            try requireCurrentStoreActivation(installed, generation: generation, allowsDisabled: false)
            let result = try await loader.loadWebExtension(identifier: identifier, into: controller, beforeActivation: { parsed in
                parsedExtension = parsed
                try Task.checkCancellation()
                guard parsed.version == installed.version else { throw UpdateInstallationError.installationChanged }
                try self.requireCurrentStoreActivation(installed, generation: generation, allowsDisabled: false)
                try self.requireSavedUpdateConsent(parsed, identifier: identifier)
            })
            try Task.checkCancellation()
            try requireCurrentStoreActivation(installed, generation: generation, allowsDisabled: false)
            var current = try currentStoreInstallation(installed, generation: generation)
            current.needsInitialUpdateActivationValidation = false
            installationStore.update(current)
            unloadGuard.recordLoad(of: identifier)
            return result
        } catch {
            if let context = context(for: identifier), context.webExtension === parsedExtension {
                do { try loader.unloadExtension(identifier: identifier, from: controller) } catch {
                    Logger.webExtensions.error("Extension update first-load cleanup could not unload its context: \(error.localizedDescription)")
                }
            }
            // A failed unload leaves a live context that still needs its handlers.
            if context(for: identifier) == nil, extensionUpdateGenerations[identifier] == generation {
                unregisterHandlers(for: identifier)
            }
            _ = try currentStoreInstallation(installed, generation: generation)
            if error is WebExtensionLoader.PermissionPreparationError,
               let current = installationStore.installedExtension(withUniqueIdentifier: identifier), current.packageIdentifier == installed.packageIdentifier {
                disableUnapprovedUpdate(current)
            } else {
                reportUpdateInstallationFailureIfNeeded(error, outcome: .loadFailure, storeIdentity: installed.storeIdentity)
            }
            throw error
        }
    }

    /// Turns off an update whose first load lacks approval, and reports it when that turns an enabled extension off.
    private func disableUnapprovedUpdate(_ current: InstalledWebExtension) {
        var disabled = current
        disabled.isDisabled = true
        disabled.isDisabledByUpdate = !current.isDisabled || current.isDisabledByUpdate
        installationStore.update(disabled)
        if current.isDisabled {
            return
        }

        reportUpdateDisabled(disabled)
    }

    private func currentStoreInstallation(_ installed: InstalledWebExtension, generation: UUID?) throws -> InstalledWebExtension {
        guard let current = installationStore.installedExtension(withUniqueIdentifier: installed.uniqueIdentifier),
              current.packageIdentifier == installed.packageIdentifier, current.storeIdentity == installed.storeIdentity,
              current.version == installed.version,
              generation.map({ extensionUpdateGenerations[installed.uniqueIdentifier] == $0 }) ?? true else {
            throw UpdateInstallationError.installationChanged
        }
        return current
    }

    static func isVersionEligibleForUpdate(_ offeredVersion: String, installedVersion: String?, reportedInstalledVersion: String? = nil) -> Bool {
        guard let installedVersion else { return false }
        let comparator = SemanticVersionComparator()
        return comparator.isVersion(offeredVersion, newerThan: reportedInstalledVersion ?? installedVersion)
            && !comparator.isVersion(installedVersion, newerThan: offeredVersion)
    }

    static func isUpdateInstallationDeferral(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        guard let failure = error as? UpdateInstallationError else { return false }
        switch failure {
        case .installationChanged, .alreadyUpdating: return true
        case .invalidPackage: return false
        }
    }

    func reportUpdateInstallationFailure(_ failure: WebExtensionUpdateInstallFailure, storeIdentity: WebExtensionStoreIdentity?) {
        pixelFiring.fire(.updateInstallFailed(extension: pixelExtension(for: storeIdentity), outcome: failure))
    }

    private func reportUpdateInstallationFailureIfNeeded(_ error: Error, outcome: WebExtensionUpdateInstallFailure, storeIdentity: WebExtensionStoreIdentity?) {
        guard !Task.isCancelled, !Self.isUpdateInstallationDeferral(error) else { return }
        reportUpdateInstallationFailure(outcome, storeIdentity: storeIdentity)
    }

    private func updateRequiresDisabling(_ candidate: WKWebExtension, installed: InstalledWebExtension) -> Bool {
        guard !installed.isDisabled else { return true }
        // When the permissions flag is off, updates use the loader's legacy implicit consent.
        guard let permissionController else { return false }
        do { try permissionController.snapshotForUpdate(for: installed.uniqueIdentifier) } catch { return true }
        return !permissionController.canActivateUpdate(candidate, for: installed.uniqueIdentifier)
    }

    private func requireSavedUpdateConsent(_ parsed: WKWebExtension, identifier: String, requiresApprovedAccess: Bool = true) throws {
        guard let permissionController else { return }
        let approved = requiresApprovedAccess
            ? permissionController.canActivateUpdate(parsed, for: identifier)
            : permissionController.hasSavedPermissions(for: identifier)
        guard approved else {
            throw WebExtensionLoader.PermissionPreparationError(underlyingError: WebExtensionPermissionController.PermissionError.updateConsentRequired)
        }
    }

    private func requireCurrentStoreActivation(_ installed: InstalledWebExtension, generation: UUID?, allowsDisabled: Bool) throws {
        _ = try currentStoreInstallation(installed, generation: generation)
        guard installationStore.installedExtension(withUniqueIdentifier: installed.uniqueIdentifier) == installed,
              allowsDisabled || !installed.isDisabled, !isRemotelyDisabled(identifier: installed.uniqueIdentifier) else {
            throw UpdateInstallationError.installationChanged
        }
    }

    private func loadStoreExtensionForEnable(_ installed: InstalledWebExtension, generation: UUID?) async throws -> WebExtensionLoadResult {
        let identifier = installed.uniqueIdentifier
        guard generation != nil else { return try await loader.loadWebExtension(identifier: identifier, into: controller) }
        permissionController?.beginUpdate(for: identifier, requiresApprovedAccess: false)
        defer { permissionController?.endUpdate(for: identifier) }
        return try await loader.loadWebExtension(identifier: identifier, into: controller, beforeActivation: { parsed in
            try self.requireCurrentStoreActivation(installed, generation: generation, allowsDisabled: true)
            try self.requireSavedUpdateConsent(parsed, identifier: identifier, requiresApprovedAccess: false)
        })
    }

    private func beginStoreExtensionEnable(identifier: String) -> UUID? {
        extensionUpdateGenerations.removeValue(forKey: identifier)
        guard let installed = installationStore.installedExtension(withUniqueIdentifier: identifier),
              installed.storeIdentity?.store == .chromeWebStore,
              updateInstaller != nil || installed.needsInitialUpdateActivationValidation else { return nil }
        let generation = UUID()
        extensionUpdateGenerations[identifier] = generation
        return generation
    }

    private func endStoreExtensionEnable(identifier: String, generation: UUID?) {
        if let generation, extensionUpdateGenerations[identifier] == generation { extensionUpdateGenerations.removeValue(forKey: identifier) }
    }

    private func validateStoreExtensionEnable(identifier: String, generation: UUID?, installed: InstalledWebExtension?,
                                              ownedContext: WKWebExtensionContext? = nil) async throws {
        guard let generation else { return }
        let current = installationStore.installedExtension(withUniqueIdentifier: identifier)
        let generationMatches = extensionUpdateGenerations[identifier] == generation
        let installationMatches = installed == nil || current == installed
        if generationMatches && installationMatches { return }
        if let ownedContext, context(for: identifier) === ownedContext {
            await unloadGuard.awaitSettled(ownedContext)
            if context(for: identifier) === ownedContext {
                try loader.unloadExtension(identifier: identifier, from: controller)
                unregisterHandlers(for: identifier)
            }
        }
        throw UpdateInstallationError.installationChanged
    }
}

// MARK: - WebExtensionInternalSiteHandlerDataSource

@available(macOS 15.4, iOS 18.4, *)
extension WebExtensionManager: WebExtensionInternalSiteHandlerDataSource {

    public func webExtensionContext(for url: URL) -> WKWebExtensionContext? {
        extensionContext(for: url)
    }
}

// MARK: - Errors

@available(macOS 15.4, iOS 18.4, *)
public enum WebExtensionControllerDelegateError: Error {
    case notSupported
}

// MARK: - Extension Management Pixels

@available(macOS 15.4, iOS 18.4, *)
@MainActor
private extension WebExtensionManager {

    /// An update isn't an install, matching Windows, and keeps the original installation's retention wait.
    func reportInstalled(storeIdentity: WebExtensionStoreIdentity?, replacing oldIdentifier: String?) {
        guard oldIdentifier == nil else { return }
        pixelFiring.fire(.installed(extension: pixelExtension(for: storeIdentity)))
        if let storeIdentity {
            storePixelsReporter?.recordInstall(storeIdentity.id)
        }
    }

    func reportUninstalled(_ installedExtension: InstalledWebExtension?) {
        pixelFiring.fire(.uninstalled(extension: pixelExtension(for: installedExtension?.storeIdentity)))
    }

    func reportEnabledStateChange(isEnabled: Bool, storeIdentity: WebExtensionStoreIdentity?) {
        let reported = pixelExtension(for: storeIdentity)
        pixelFiring.fire(isEnabled ? .enabled(extension: reported) : .disabled(extension: reported))
    }

    /// Reports an update that turned the extension off. Only catalog extensions report it.
    private func reportUpdateDisabled(_ updated: InstalledWebExtension) {
        guard case .catalog(let catalogEntry) = pixelExtension(for: updated.storeIdentity) else { return }
        pixelFiring.fire(.updateDisabled(extension: catalogEntry, version: WebExtensionPixelExtension.version(updated.version)))
    }
}
