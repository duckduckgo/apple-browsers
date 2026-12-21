//
//  OnboardingActionsManager.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AppKit
import AppKitExtensions

import AIChat
import Combine
import Common
import ConcurrencyExtensions
import FeatureFlags_macOS
import DuckPlayer
import FoundationExtensions
import Foundation
import Onboarding
import os.log
import Persistence
import PixelKit
import PrivacyConfig

enum OnboardingSteps: String, CaseIterable {
    case welcome
    case getStarted
    case makeDefaultSingle
    case systemSettings
    case duckPlayerSingle
    case customize
    case topSitesPicker
    case addressBarMode
    case searchOrChat
    case downloadReason
    case aiModel
    case aiSearchSettings
    case adBlocking
    case keepDuckAI
    case newTabMode

    /// Steps only the segmented onboarding treatment shows.
    static let segmentedSteps: Set<OnboardingSteps> = [.downloadReason, .aiModel, .aiSearchSettings, .adBlocking, .keepDuckAI, .newTabMode]
}

/// What the segmented onboarding saves: the reason the user picked, and where to restart after a relaunch
struct OnboardingResumeSettings: StoringKeys {
    /// Kept after onboarding ends, for features that tailor to the reason later
    let downloadReason = StorageKey<String>(.onboardingDownloadReason)
    /// The step the page showed last once a reason was picked, as the page names it
    let step = StorageKey<String>(.onboardingResumeStep)
}

enum OnboardingRow: String, Decodable {
    case dock
    case dockInstructions = "dock-instructions"
    case dataImport = "import"
    case theme
    case bookmarks
    case sessionRestore = "session-restore"
    case homeShortcut = "home-shortcut"
}

enum OnboardingOption: String {
    case chromeExtensionInstall = "chrome-extension-install"
}

protocol OnboardingActionsManaging {
    /// Provides the configuration needed to set up the FE onboarding
    var configuration: OnboardingConfiguration { get }

    /// Used for any setup necessary for during the onboarding
    @MainActor
    func onboardingStarted()

    /// At the end of the onboarding the user will be taken to the DuckDuckGo search page
    func goToAddressBar()

    /// At the end of the onboarding the user can be taken to the Settings page
    func goToSettings()

    /// At user imput adds the app to the dock
    func addToDock()

    /// At user imput shows the import data flow
    func importData() async -> Bool

    /// At user imput shows the system prompt to change default browser
    func setAsDefault()

    /// At user imput shows the bookmarks bar
    func setBookmarkBar(enabled: Bool)

    /// At user imput set the session restoration on startup
    func setSessionRestore(enabled: Bool)

    /// At user imput set the session restoration on startup
    func setHomeButtonPosition(enabled: Bool)

    /// Applies and persists the browser colour picked by the onboarding page.
    @MainActor
    func setThemeVariant(_ themeVariant: ThemeName)

    /// At user input set the Duck.ai toggle visibility in the address bar
    func setDuckAiInAddressBar(enabled: Bool)

    /// Changes one of the personalization settings the segmented onboarding offers.
    @MainActor
    func setPersonalization(_ setting: OnboardingPersonalizationSetting, enabled: Bool)

    /// Remembers the reason the user picked and applies its defaults.
    @MainActor
    func setDownloadReason(_ reason: OnboardingDownloadReason)

    /// Current values for the Search without AI step.
    @MainActor
    func aiSearchSettings() -> OnboardingUserScript.AISearchSettings

    /// Current values for the Internet without the noise step.
    @MainActor
    func adBlockingSettings() -> OnboardingUserScript.AdBlockingSettings

    /// Which version of the Search or Duck.ai step to show.
    @MainActor
    func searchOrChatMode() -> OnboardingUserScript.SearchOrChatMode

    /// The models the AI model step offers. Never waits for the fetch.
    @MainActor
    func aiModels() -> OnboardingUserScript.AIModels

    /// Remembers the model picked on the AI model step, by the page's model id.
    @MainActor
    func setAIModel(_ id: String)

    /// At user input installs the Chrome browser extension
    func installChromeExtension()

    /// It is called every time the user ends an onboarding step
    func stepCompleted(step _: OnboardingSteps)

    /// It is called every time the user ends an onboarding step with another step to show next
    func stepShown(step _: OnboardingSteps)

    /// The step the page moves on to, or nil after the last one; saved so the segmented flow can resume there
    func nextStep(_ next: String?)

    /// It is called in case of error loading the pages
    func reportException(with param: [String: String])

    /// Used for any event sent exclusively for telemetry
    @MainActor
    func reportTelemetryEvent(_ event: OnboardingUserScript.TelemetryEvent)

    /// At the end of the onboarding the user submits a search or a Duck.ai prompt
    func submitQuery(_ query: OnboardingUserScript.SubmitQuery)

    /// Right before the top sites picker step, whether to show it and which favorites the user already has
    func topSitesPickerAnswer() -> TopSitesPickerAnswer

    /// At user input adds the sites picked on the top sites picker step as favorites, in the order the page sends them
    func addFavorites(_ sites: [OnboardingUserScript.FavoriteSite])
}

protocol OnboardingNavigating: AnyObject {
    func replaceTabWith(_ tab: Tab)
    func focusOnAddressBar()
    func showImportDataView()
    func updatePreventUserInteraction(prevent: Bool)
}

final class OnboardingActionsManager: OnboardingActionsManaging {

    private let navigation: OnboardingNavigating
    /// Looked up when used: the dialogs manager is created after the onboarding scripts.
    private let pathStarter: () -> ContextualOnboardingPathStarting
    private let dockCustomization: DockCustomization
    private let defaultBrowserProvider: DefaultBrowserProvider
    private let appearancePreferences: AppearancePreferences
    private let startupPreferences: StartupPreferences
    private let dataImportProvider: DataImportStatusProviding
    private let bookmarkManager: BookmarkManager
    private var aiChatPreferencesStorage: AIChatPreferencesStorage
    /// Read on submit: the remote settings aren't ready when the onboarding scripts are created.
    private let aiChatURL: () -> URL
    private let homepageSearchModeSeedPersistor: HomepageSearchModeSeedPersistor
    private let featureFlagger: FeatureFlagger
    private let topSitesPickerExperiment: TopSitesPickerExperimentProtocol
    private let segmentedExperimentMetrics: OnboardingSegmentedExperimentMetrics
    private let themeVariantExperiment: ThemeVariantExperimentInstrumentation
    private let topSitesPickerFaviconSeeder: TopSitesPickerFaviconSeederProtocol
    /// Read when the page starts: the OS region as an ISO 3166-1 alpha-2 code
    private let regionCode: () -> String?
    private let onboardingSharedPixelHandler: OnboardingSharedPixelHandling
    private let chromeExtensionInstaller: ThirdPartyBrowserExtensionInstalling
    private let makePersonalizationManager: @MainActor () -> OnboardingPersonalizationManaging
    /// Shared by every manager, so the models fetched while picking a reason are there for the AI model step.
    private let aiModelsPrefetcher: @MainActor () -> OnboardingAIModelsPrefetching
    /// Hands Duck.ai the onboarding chat's first prompt, with the picked model.
    private let setNativePrompt: (AIChatNativePrompt) -> Void
    /// Built on first use: this manager can be created off the main thread, the settings behind it can't.
    private let resumeStorage: any KeyedStoring<OnboardingResumeSettings>
    /// The reason the user picked in the segmented onboarding, if any.
    private var downloadReason: OnboardingDownloadReason? {
        resumeStorage.downloadReason.flatMap(OnboardingDownloadReason.init(rawValue:))
    }
    @MainActor private lazy var personalizationManager: OnboardingPersonalizationManaging = makePersonalizationManager()
    private var cancellables = Set<AnyCancellable>()

    @UserDefaultsWrapper(key: .onboardingFinished, defaultValue: false)
    static var isOnboardingFinished: Bool

    // Skip arrives before the page restores the starting color. Both script managers need the same snapshot.
    @MainActor private static var themeVariantAtRowStart: ThemeName?

    /// Keys written by the retired non-blocking onboarding experiment.
    static let retiredNonBlockingOnboardingKeys = ["onboarding-experiment.outcome", "onboarding-experiment.contextual-initialized"]

    /// Users of the retired non-blocking onboarding could browse without finishing onboarding,
    /// so they're treated as finished instead of being locked into onboarding on their next launch.
    static func migrateRetiredNonBlockingOnboarding(keyValueStore: ThrowingKeyValueStoring) {
        let keys = retiredNonBlockingOnboardingKeys
        guard keys.contains(where: { (try? keyValueStore.object(forKey: $0)) != nil }) else { return }
        isOnboardingFinished = true
        keys.forEach { try? keyValueStore.removeObject(forKey: $0) }
    }

    var configuration: OnboardingConfiguration {
        let systemSettings: SystemSettings
        let platform = OnboardingPlatform(name: "macos")
        if dockCustomization.supportsAddingToDock {
            systemSettings = SystemSettings(rows: [
                OnboardingRow.dock.rawValue,
                OnboardingRow.dataImport.rawValue,
            ])
        } else {
            systemSettings = SystemSettings(rows: [
                OnboardingRow.dockInstructions.rawValue,
                OnboardingRow.dataImport.rawValue
            ])
        }
        var getStartedOptions: [String] = []
        if shouldShowChromeInstallOption {
            getStartedOptions.append(OnboardingOption.chromeExtensionInstall.rawValue)
        }
        let stepDefinitions = StepDefinitions(
            systemSettings: systemSettings,
            getStarted: GetStarted(options: getStartedOptions),
            themeVariantCustomization: themeVariantCustomization()
        )
        let preferredLocale = Bundle.main.preferredLocalizations.first ?? "en"
        var env: String
        let buildType = StandardApplicationBuildType()
        if buildType.isDebugBuild || buildType.isReviewBuild {
            env = "development"
        } else {
            env = "production"
        }

        let cohort = featureFlagger.resolveOnboardingSegmentedCohort()
        let flow = stepsAndPaths(for: cohort)

        return OnboardingConfiguration(stepDefinitions: stepDefinitions,
                                       steps: flow.steps.map(\.rawValue),
                                       order: "v4",
                                       env: env,
                                       locale: preferredLocale,
                                       region: regionCode(),
                                       platform: platform,
                                       paths: flow.paths,
                                       resume: resume(for: cohort))
    }

    /// Only treatment resumes: once the flag is off, for example, the saved step is dropped and onboarding starts over.
    private func resume(for cohort: FeatureFlag.OnboardingSegmentedCohort?) -> OnboardingResume? {
        guard cohort == .treatment else {
            clearResumeStep()
            return nil
        }
        guard let reason = downloadReason, let step = resumeStorage.step else { return nil }
        if reason == .privateAIChat {
            // The reason step is skipped on resume: fetch so a saved model Duck.ai no longer offers is dropped.
            Task { @MainActor [weak self] in self?.aiModelsPrefetcher().prefetch() }
        }
        return OnboardingResume(step: OnboardingSteps.downloadReason.rawValue, path: reason.rawValue, substep: step)
    }

    private func clearResumeStep() {
        resumeStorage.step = nil
        onMainThreadIfNeeded { [self] in
            MainActor.assumeMainThread { personalizationManager.clearAIChatModel() }
        }
    }

    /// Enrols unfinished onboarding when the page asks for `init`; the framework reuses an existing cohort on resume.
    private func themeVariantCustomization() -> Customize? {
        guard !Self.isOnboardingFinished else { return nil }
        let cohort = themeVariantExperiment.resolveCohort(initialThemeVariant: appearancePreferences.themeName)
        guard cohort == .treatment else { return nil }

        return Customize(
            rows: [OnboardingRow.theme, .bookmarks, .sessionRestore, .homeShortcut].map(\.rawValue),
            themeVariant: appearancePreferences.themeName.rawValue
        )
    }

    /// The steps and paths the page gets for the segmented onboarding cohort.
    private func stepsAndPaths(for cohort: FeatureFlag.OnboardingSegmentedCohort?) -> (steps: [OnboardingSteps], paths: OnboardingPaths?) {
        switch cohort {
        case .treatment:
            Logger.general.debug("Segmented onboarding cohort: treatment")
            // The rest of the steps come from the path of the reason the user picks.
            return ([.welcome, .getStarted, .downloadReason], downloadReasonPaths)
        case .control:
            Logger.general.debug("Segmented onboarding cohort: control")
            return (standardSteps, nil)
        case nil:
            Logger.general.debug("Segmented onboarding cohort: not enrolled")
            return (standardSteps, nil)
        }
    }

    /// Today's onboarding steps.
    private var standardSteps: [OnboardingSteps] {
        OnboardingSteps.allCases.filter { !OnboardingSteps.segmentedSteps.contains($0) && isStepActive($0) }
    }

    /// The steps of each download reason macOS supports, without the ones this user can't be shown.
    private var downloadReasonPaths: OnboardingPaths {
        let reasons: [OnboardingDownloadReason] = [.browserPrivately, .privateAIChat, .noAI, .blockAds]
        let paths = reasons.map { reason in
            (reason.rawValue, OnboardingPath(steps: Self.steps(for: reason).filter(isStepActive).map(\.rawValue)))
        }
        return OnboardingPaths(downloadReason: Dictionary(uniqueKeysWithValues: paths))
    }

    private static func steps(for reason: OnboardingDownloadReason) -> [OnboardingSteps] {
        switch reason {
        case .browserPrivately:
            return [.makeDefaultSingle, .systemSettings, .customize, .topSitesPicker, .addressBarMode, .searchOrChat]
        case .privateAIChat:
            return [.makeDefaultSingle, .aiModel, .systemSettings, .customize, .newTabMode, .searchOrChat]
        case .noAI:
            return [.makeDefaultSingle, .aiSearchSettings, .systemSettings, .customize, .topSitesPicker, .keepDuckAI, .searchOrChat]
        case .blockAds:
            return [.makeDefaultSingle, .adBlocking, .systemSettings, .customize, .topSitesPicker, .addressBarMode, .searchOrChat]
        case .vpn:
            // Not offered on macOS.
            return []
        }
    }

    /// Whether the page may show `step`; the page decides the order.
    private func isStepActive(_ step: OnboardingSteps) -> Bool {
        switch step {
        case .welcome, .getStarted, .makeDefaultSingle, .systemSettings, .customize, .addressBarMode:
            return true
        case .topSitesPicker:
            return topSitesPickerExperiment.isStepOffered
        case .duckPlayerSingle:
            return false
        case .searchOrChat:
            // The Duck.ai path's dialogs need the rebranded layout, which needs macOS 13.
            guard #available(macOS 13, *) else { return false }
            return featureFlagger.isFeatureOn(.onboardingSearchOrChat)
        case .downloadReason, .aiModel, .aiSearchSettings, .adBlocking, .keepDuckAI, .newTabMode:
            return true
        }
    }

    private var didRequestDefaultBrowser: Bool = false
    private var didAddTopSitesPickerFavorites: Bool = false

    // MARK: Chrome extension install

    private var isEligibleForChromeExtensionInstall: Bool {
        chromeExtensionInstaller.canInstallDDGExtension
    }

    private var shouldShowChromeInstallOption: Bool {
        isEligibleForChromeExtensionInstall
            && featureFlagger.isFeatureOn(.onboardingChromeExtension)
    }

    convenience init(
        navigationDelegate: OnboardingNavigating,
        pathStarter: @escaping () -> ContextualOnboardingPathStarting,
        dockCustomization: DockCustomization,
        defaultBrowserProvider: DefaultBrowserProvider,
        appearancePreferences: AppearancePreferences,
        startupPreferences: StartupPreferences,
        bookmarkManager: BookmarkManager,
        pinningManager: PinningManager,
        featureFlagger: FeatureFlagger,
        reinstallUserDetection: ReinstallingUserDetecting,
        installDateProvider: @escaping () -> Date,
        topSitesPickerFaviconSeeder: TopSitesPickerFaviconSeederProtocol,
        aiModelsPrefetcher: OnboardingAIModelsPrefetching
    ) {
        let chromeExtensionInstaller = ChromeExtensionInstaller(
            buildType: StandardApplicationBuildType(),
            isChromeInstalled: { ThirdPartyBrowser.chrome.isInstalled },
            applicationSupportURL: .nonSandboxApplicationSupportDirectoryURL,
            fileManager: .default,
            pixelFiring: PixelKit.shared
        )
        self.init(
            navigationDelegate: navigationDelegate,
            pathStarter: pathStarter,
            dockCustomization: dockCustomization,
            defaultBrowserProvider: defaultBrowserProvider,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            dataImportProvider: BookmarksAndPasswordsImportStatusProvider(bookmarkManager: bookmarkManager, pinningManager: pinningManager),
            bookmarkManager: bookmarkManager,
            aiChatPreferencesStorage: DefaultAIChatPreferencesStorage(),
            featureFlagger: featureFlagger,
            topSitesPickerExperiment: TopSitesPickerExperiment(featureFlagger: featureFlagger, bookmarkManager: bookmarkManager),
            topSitesPickerFaviconSeeder: topSitesPickerFaviconSeeder,
            onboardingSharedPixelHandler: OnboardingVariantPixelHandler(handler: OnboardingSharedPixelHandler(
                platform: .macOS,
                installTypeProvider: {
                    reinstallUserDetection.isReinstallingUser ? .reinstall : .newInstall
                },
                installDateProvider: installDateProvider
             ), isSegmentedTreatment: { featureFlagger.isOnboardingSegmentedTreatment }),
            chromeExtensionInstaller: chromeExtensionInstaller,
            aiModelsPrefetcher: { aiModelsPrefetcher },
            makePersonalizationManager: {
                OnboardingPersonalizationManager.make(
                    cookiePopupProtectionPreferences: NSApp.delegateTyped.cookiePopupProtectionPreferences,
                    keyValueStore: NSApp.delegateTyped.keyValueStore,
                    adBlockingAvailability: NSApp.delegateTyped.adBlockingAvailability,
                    aiModelsPrefetcher: aiModelsPrefetcher
                )
            }
        )
    }

    init(
        navigationDelegate: OnboardingNavigating,
        pathStarter: @escaping () -> ContextualOnboardingPathStarting,
        dockCustomization: DockCustomization,
        defaultBrowserProvider: DefaultBrowserProvider,
        appearancePreferences: AppearancePreferences,
        startupPreferences: StartupPreferences,
        dataImportProvider: DataImportStatusProviding,
        bookmarkManager: BookmarkManager,
        aiChatPreferencesStorage: AIChatPreferencesStorage = DefaultAIChatPreferencesStorage(),
        aiChatURL: @escaping () -> URL = { AIChatRemoteSettings().aiChatURL },
        homepageSearchModeSeedPersistor: HomepageSearchModeSeedPersistor = HomepageSearchModeSeedUserDefaultsPersistor(),
        featureFlagger: FeatureFlagger,
        topSitesPickerExperiment: TopSitesPickerExperimentProtocol,
        themeVariantExperiment: ThemeVariantExperimentInstrumentation? = nil,
        topSitesPickerFaviconSeeder: TopSitesPickerFaviconSeederProtocol,
        segmentedExperimentMetrics: OnboardingSegmentedExperimentMetrics = .live,
        regionCode: @escaping () -> String? = { Locale.current.regionCode },
        onboardingSharedPixelHandler: OnboardingSharedPixelHandling,
        chromeExtensionInstaller: ThirdPartyBrowserExtensionInstalling,
        resumeStorage: any KeyedStoring<OnboardingResumeSettings> = UserDefaults.standard.keyedStoring(),
        aiModelsPrefetcher: @escaping @MainActor () -> OnboardingAIModelsPrefetching,
        setNativePrompt: @escaping (AIChatNativePrompt) -> Void = { AIChatPromptHandler.shared.setData($0) },
        makePersonalizationManager: @escaping @MainActor () -> OnboardingPersonalizationManaging
    ) {
        self.navigation = navigationDelegate
        self.pathStarter = pathStarter
        self.dockCustomization = dockCustomization
        self.defaultBrowserProvider = defaultBrowserProvider
        self.appearancePreferences = appearancePreferences
        self.startupPreferences = startupPreferences
        self.dataImportProvider = dataImportProvider
        self.bookmarkManager = bookmarkManager
        self.aiChatPreferencesStorage = aiChatPreferencesStorage
        self.aiChatURL = aiChatURL
        self.homepageSearchModeSeedPersistor = homepageSearchModeSeedPersistor
        self.featureFlagger = featureFlagger
        self.topSitesPickerExperiment = topSitesPickerExperiment
        self.themeVariantExperiment = themeVariantExperiment ?? ThemeVariantExperiment(
            featureFlagger: featureFlagger,
            keyValueStore: Application.appDelegate.keyValueStore
        )
        self.topSitesPickerFaviconSeeder = topSitesPickerFaviconSeeder
        self.segmentedExperimentMetrics = segmentedExperimentMetrics
        self.regionCode = regionCode
        self.onboardingSharedPixelHandler = onboardingSharedPixelHandler
        self.chromeExtensionInstaller = chromeExtensionInstaller
        self.resumeStorage = resumeStorage
        self.makePersonalizationManager = makePersonalizationManager
        self.aiModelsPrefetcher = aiModelsPrefetcher
        self.setNativePrompt = setNativePrompt
    }

    func onboardingStarted() {
        Self.themeVariantAtRowStart = nil
        navigation.updatePreventUserInteraction(prevent: true)

        stepShown(step: .welcome)
    }

    @MainActor
    func goToAddressBar() {
        let tab = leaveOnboarding(content: .url(URL.duckDuckGo, source: .ui))
        tab.navigationDidEndPublisher
            .first()
            .sink { [weak self] _ in
                self?.navigation.focusOnAddressBar()
            }
            .store(in: &cancellables)
    }

    @MainActor
    func goToSettings() {
        _ = leaveOnboarding(content: .settings(pane: nil))
    }

    @MainActor
    func submitQuery(_ query: OnboardingUserScript.SubmitQuery) {
        let text = query.query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing to search or send: leave onboarding as without the junction.
        guard !text.isEmpty else {
            goToAddressBar()
            return
        }
        onboardingSharedPixelHandler.fire(.searchChatToggle(.clicked(.init(query))))
        switch query.mode {
        case .search:
            // Before the tab changes, so the results page already gets the search path's dialogs.
            pathStarter().startPath(.search, query: text)
            _ = leaveOnboarding(content: .url(URL.makeSearchUrl(from: text) ?? .duckDuckGo, source: .ui))
        case .duckAi:
            // Read before leaving onboarding, which clears it. Dropped only once a finished fetch shows Duck.ai no longer offers it.
            let offered = aiModelsPrefetcher().fetchedModel?.models.map(\.id)
            let modelId = personalizationManager.selectedAIChatModelID.flatMap { offered?.contains($0) == false ? nil : $0 }
            if let modelId {
                // The URL keeps onboarding mode; the native prompt makes the picked model answer it.
                setNativePrompt(.queryPrompt(text, autoSubmit: true, modelId: modelId))
            }
            // After the tab changes: the Duck.ai path will lock the UI, and a locked window can't replace its tab.
            _ = leaveOnboarding(content: .aiChat(AIChatURLParameters.desktopOnboardingPromptURL(from: aiChatURL(), prompt: text)))
            pathStarter().startPath(.duckAI, query: text, modelID: modelId)
        }
    }

    @MainActor
    private func leaveOnboarding(content: TabContent) -> Tab {
        finishOnboarding()
        navigation.updatePreventUserInteraction(prevent: false)
        let tab = Tab(content: content)
        navigation.replaceTabWith(tab)
        return tab
    }

    func addToDock() {
        dockCustomization.addToDock()
        onboardingSharedPixelHandler.fire(.addToDock(.clicked(.engage)))
        segmentedExperimentMetrics.fire(.addToDock)
    }

    @MainActor
    func importData() async -> Bool {
        onboardingSharedPixelHandler.fire(.importData(.clicked(.engage)))
        return await withCheckedContinuation { continuation in
            dataImportProvider.showImportWindow(completion: { [weak self] in
                guard let self else {
                    continuation.resume(returning: false)
                    return
                }
                if dataImportProvider.didImport {
                    onboardingSharedPixelHandler.fire(.importData(.confirmed))
                }
                continuation.resume(returning: self.dataImportProvider.didImport)
            })
        }
    }

    func topSitesPickerAnswer() -> TopSitesPickerAnswer {
        guard isStepActive(.topSitesPicker), topSitesPickerExperiment.shouldShowStep() else {
            return TopSitesPickerAnswer(show: false)
        }
        return TopSitesPickerAnswer(show: true)
    }

    /// New bookmarks go in one batch: each bookmark store save uses its own context, so separate saves can land out of order.
    /// Sites already bookmarked are marked as favorites separately, so their order relative to the new ones isn't kept.
    /// Each site without a favicon then gets the icon the page showed for it.
    /// Picking any site turns the bookmarks bar on, so the new favorites show up right away.
    func addFavorites(_ sites: [OnboardingUserScript.FavoriteSite]) {
        if !sites.isEmpty {
            appearancePreferences.showBookmarksBar = true
            didAddTopSitesPickerFavorites = true
        }
        var newFavorites: [WebsiteInfo] = []
        for site in sites {
            if let bookmark = bookmarkManager.getBookmark(forVariantUrl: site.url) {
                guard !bookmark.isFavorite else { continue }
                bookmark.isFavorite = true
                bookmarkManager.update(bookmark: bookmark)
            } else {
                newFavorites.append(WebsiteInfo(url: site.url, title: site.title))
            }
        }
        bookmarkManager.makeBookmarks(for: newFavorites, isFavorite: true, index: nil, parent: nil)
        Task { @MainActor [topSitesPickerFaviconSeeder] in
            await topSitesPickerFaviconSeeder.seedFavicons(for: sites)
        }
        if !sites.isEmpty {
            onboardingSharedPixelHandler.fire(.topSitesPicker(.clicked(siteCount: sites.count)))
        }
    }

    func setAsDefault() {
        try? defaultBrowserProvider.presentDefaultBrowserPrompt()
        onboardingSharedPixelHandler.fire(.setDefault(.clicked(.engage)))
        segmentedExperimentMetrics.fire(.setAsDefault)
        didRequestDefaultBrowser = true
    }

    func setBookmarkBar(enabled: Bool) {
        appearancePreferences.showBookmarksBar = enabled
    }

    func setSessionRestore(enabled: Bool) {
        startupPreferences.restorePreviousSession = enabled
    }

    func setHomeButtonPosition(enabled: Bool) {
        onMainThreadIfNeeded {
            self.startupPreferences.homeButtonPosition = enabled ? .left : .hidden
            self.startupPreferences.updateHomeButton()
        }
    }

    @MainActor
    func setThemeVariant(_ themeVariant: ThemeName) {
        appearancePreferences.themeName = themeVariant
        themeVariantExperiment.record(.themeVariantChanged)
    }

    func setDuckAiInAddressBar(enabled: Bool) {
        aiChatPreferencesStorage.showSearchAndDuckAIToggle = enabled
        aiChatPreferencesStorage.showShortcutOnNewTabPage = enabled
        homepageSearchModeSeedPersistor.pendingShowSearchModeToggle = enabled
    }

    @MainActor
    func setPersonalization(_ setting: OnboardingPersonalizationSetting, enabled: Bool) {
        switch setting {
        case .searchAssist: personalizationManager.setSearchAssist(enabled)
        case .hideAIImages: personalizationManager.setAIGeneratedImagesHidden(enabled)
        case .duckAI:
            personalizationManager.setDuckAIEnabled(enabled)
            // As on iOS, keeping Duck.ai or not also turns the address bar Search | Duck.ai toggle on or off.
            setDuckAiInAddressBar(enabled: enabled)
            // The page sends this only from the keep Duck.ai step's buttons.
            onboardingSharedPixelHandler.fire(.preferencesDuckAI(.clicked(enabled ? .on : .off)))
        case .newTabOpensDuckAI:
            personalizationManager.setNewTabOpensWithAIChat(enabled)
            // The page sends this only from the new tab mode step's buttons.
            onboardingSharedPixelHandler.fire(.preferencesAIToggleMode(.clicked(openNewTabsWithAIChat: enabled)))
        case .youTubeAdBlocking: personalizationManager.setYouTubeAdBlocking(enabled)
        case .cookiePopUpProtection: personalizationManager.setCookiePopUpProtection(enabled)
        case .acceptSomeCookies: personalizationManager.setPopUpsWithoutOptOuts(enabled)
        }
    }

    @MainActor
    func setDownloadReason(_ reason: OnboardingDownloadReason) {
        onboardingSharedPixelHandler.fire(.downloadChoice(.clicked(.init(reason))))
        segmentedExperimentMetrics.fireReasonSelected(reason)
        resumeStorage.downloadReason = reason.rawValue
        clearResumeStep()
        personalizationManager.applyDefaults(for: reason)
        if reason == .privateAIChat {
            // As on iOS, private AI chat turns the address bar Search | Duck.ai toggle on.
            setDuckAiInAddressBar(enabled: true)
            aiModelsPrefetcher().prefetch()
        }
    }

    @MainActor
    func aiModels() -> OnboardingUserScript.AIModels {
        OnboardingUserScript.AIModels(models: aiModelsPrefetcher().resolvedModel.models.map { OnboardingUserScript.AIModel($0.provider) })
    }

    /// Saves the first model of the picked provider; an unknown pick saves none, so the chat uses the default model.
    @MainActor
    func setAIModel(_ id: String) {
        let provider = OnboardingAIProvider.allCases.first { OnboardingUserScript.AIModel($0).id == id }
        let option = aiModelsPrefetcher().resolvedModel.models.first { $0.provider == provider }
        if let option {
            personalizationManager.setAIChatModel(OnboardingAIModel(option))
        } else {
            personalizationManager.clearAIChatModel()
        }
        onboardingSharedPixelHandler.fire(.preferencesAIModel(.clicked(model: option?.provider.rawValue ?? "unknown")))
    }

    @MainActor
    func aiSearchSettings() -> OnboardingUserScript.AISearchSettings {
        OnboardingUserScript.AISearchSettings(
            searchAssist: personalizationManager.isSearchAssistEnabled,
            hideAIImages: personalizationManager.areAIGeneratedImagesHidden
        )
    }

    @MainActor
    func adBlockingSettings() -> OnboardingUserScript.AdBlockingSettings {
        OnboardingUserScript.AdBlockingSettings(
            youTubeAdBlocking: personalizationManager.isYouTubeAdBlockingEnabled,
            cookiePopUpProtection: personalizationManager.isCookiePopUpProtectionEnabled,
            acceptSomeCookies: personalizationManager.isPopUpsWithoutOptOutsEnabled
        )
    }

    /// Duck.ai for private AI chat. Otherwise both while Duck.ai and the address bar Duck.ai toggle are on, else search.
    @MainActor
    func searchOrChatMode() -> OnboardingUserScript.SearchOrChatMode {
        if downloadReason == .privateAIChat {
            return .init(mode: .duckAi)
        }
        let showsDuckAI = personalizationManager.isDuckAIEnabled && aiChatPreferencesStorage.showSearchAndDuckAIToggle
        return .init(mode: showsDuckAI ? .both : .search)
    }

    func installChromeExtension() {
        chromeExtensionInstaller.installDDGExtension()
        onboardingSharedPixelHandler.fire(.chromeExtensionInstall(.clicked(.engage)))
    }

    private func onMainThreadIfNeeded(_ function: @escaping () -> Void) {
        if Thread.isMainThread {
            function()
        } else {
            DispatchQueue.main.sync(execute: function)
        }
    }

    func stepCompleted(step: OnboardingSteps) {
        if step == .customize {
            themeVariantExperiment.record(.customizeStepCompleted(currentThemeVariant: appearancePreferences.themeName.rawValue))
        }
        Logger.general.debug("Onboarding step completed: \("\(step)", privacy: .public)")
        fireStepCompletedPixel(for: step)
        fireSharedPixelOnStepCompletion(for: step)
    }

    func nextStep(_ next: String?) {
        guard let next else {
            clearResumeStep()
            return
        }
        if downloadReason != nil {
            resumeStorage.step = next
        }
    }

    private func fireStepCompletedPixel(for step: OnboardingSteps) {
        let pixel: GeneralPixel?
        switch step {
        case .welcome:
            pixel = .onboardingStepCompleteWelcome
        case .getStarted:
            pixel = .onboardingStepCompleteGetStarted
        case .makeDefaultSingle:
            pixel = .onboardingStepCompletePrivateByDefault
        case .systemSettings:
            pixel = .onboardingStepCompleteSystemSettings
        case .duckPlayerSingle:
            pixel = .onboardingStepCompleteCleanerBrowsing
        case .customize:
            pixel = .onboardingStepCompleteCustomize
        case .topSitesPicker:
            // Measured with the shared onboarding pixel only, from addFavorites.
            pixel = nil
        case .addressBarMode, .searchOrChat, .downloadReason, .aiModel, .aiSearchSettings, .adBlocking, .keepDuckAI, .newTabMode:
            // Newer steps have no step-complete pixel; the cross-platform onboarding pixels (`OnboardingSharedPixelEvent`) measure them.
            pixel = nil
        }
        if let pixel {
            PixelKit.fire(pixel, frequency: .dailyAndCount)
        }
    }

    private func fireSharedPixelOnStepCompletion(for step: OnboardingSteps) {
        let pixel: OnboardingSharedPixelEvent?
        switch step {
        case .welcome:
            // This step is measured as part of the getStarted step, when the button is clicked
            pixel = nil
        case .getStarted:
            pixel = .welcome(.clicked(.engage))
        case .makeDefaultSingle:
            if !didRequestDefaultBrowser {
                pixel = .setDefault(.clicked(.dismiss))
            } else {
                // If the user sets the default browser, we measure that click when it happens
                pixel = nil
            }
        case .systemSettings:
            // Each system settings row is measured separately, when it is completed
            pixel = nil
        case .duckPlayerSingle:
            // We fire the engage pixel when the user engages with the Duck Player toggle or completes the step.
            pixel = .duckPlayer(.clicked(.engage))
        case .customize:
            let enabled: [OnboardingSharedPixelEvent.CustomizeEvent.Value] = [
                appearancePreferences.showBookmarksBar ? .bookmarksBar : nil,
                startupPreferences.restorePreviousSession ? .restoreSession : nil,
                startupPreferences.homeButtonPosition == .left ? .homeButton : nil
            ].compactMap { $0 }
            pixel = .customization(.clicked(enabled))
        case .addressBarMode:
            let value: OnboardingSharedPixelEvent.SearchExperienceEvent.Value = aiChatPreferencesStorage.showSearchAndDuckAIToggle ? .searchPlusDuckAI : .searchOnly
            pixel = .searchExperience(.clicked(value))
        case .topSitesPicker:
            // The page sends no message for Skip: leaving the step without picking a site is a dismiss.
            // Picked sites fire from addFavorites.
            pixel = didAddTopSitesPickerFavorites ? nil : .topSitesPicker(.dismissed)
        case .searchOrChat:
            // Measured on submit, from the query's mode and source.
            pixel = nil
        case .downloadReason, .aiModel, .keepDuckAI, .newTabMode:
            // Measured when the page sends the step's choice, before it completes the step.
            pixel = nil
        case .aiSearchSettings, .adBlocking:
            // Each toggle is saved as it changes, so the saved settings are the user's final choice.
            pixel = settingsClickedPixel(for: step)
        }
        if let pixel {
            onboardingSharedPixelHandler.fire(pixel)
        }
    }

    func stepShown(step: OnboardingSteps) {
        if step == .customize { themeVariantExperiment.record(.customizeStepShown) }
        let pixel: OnboardingSharedPixelEvent?
        switch step {
        case .welcome:
            pixel = .welcome(.shown)
        case .getStarted:
            // This step is measured as part of the welcome step, since it is shown automatically
            // We only need to measure if the Chrome extension option is shown
            pixel = shouldShowChromeInstallOption ? .chromeExtensionInstall(.shown) : nil
        case .makeDefaultSingle:
            pixel = .setDefault(.shown)
        case .systemSettings:
            // Each system settings row is measured separately, when it is shown
            pixel = nil
        case .duckPlayerSingle:
            pixel = .duckPlayer(.shown)
        case .customize:
            pixel = .customization(.shown)
        case .addressBarMode:
            pixel = .searchExperience(.shown)
        case .topSitesPicker:
            pixel = .topSitesPicker(.shown)
        case .searchOrChat:
            pixel = .searchChatToggle(.shown)
        case .downloadReason:
            pixel = .downloadChoice(.shown)
        case .aiModel:
            pixel = .preferencesAIModel(.shown)
        case .aiSearchSettings:
            pixel = .preferencesAISearch(.shown)
        case .adBlocking:
            pixel = .preferencesAdBlocking(.shown)
        case .keepDuckAI:
            pixel = .preferencesDuckAI(.shown)
        case .newTabMode:
            pixel = .preferencesAIToggleMode(.shown)
        }
        if let pixel {
            onboardingSharedPixelHandler.fire(pixel)
        }
    }

    private func settingsClickedPixel(for step: OnboardingSteps) -> OnboardingSharedPixelEvent? {
        var pixel: OnboardingSharedPixelEvent?
        onMainThreadIfNeeded { [self] in
            MainActor.assumeMainThread {
                switch step {
                case .aiSearchSettings:
                    pixel = .preferencesAISearch(.clicked(searchAssistEnabled: personalizationManager.isSearchAssistEnabled,
                                                          aiGeneratedImagesEnabled: !personalizationManager.areAIGeneratedImagesHidden))
                case .adBlocking:
                    pixel = .preferencesAdBlocking(.clicked(youTubeAdBlockingEnabled: personalizationManager.isYouTubeAdBlockingEnabled,
                                                            cookiePopUpProtectionEnabled: personalizationManager.isCookiePopUpProtectionEnabled,
                                                            popUpsWithoutOptOutsEnabled: personalizationManager.isPopUpsWithoutOptOutsEnabled))
                default:
                    pixel = nil
                }
            }
        }
        return pixel
    }

    func reportException(with param: [String: String]) {
        let message = param["message"] ?? ""
        let id = param["id"] ?? ""
        PixelKit.fire(GeneralPixel.onboardingExceptionReported(message: message, id: id), frequency: .standard)
        Logger.general.error("Onboarding error: \("\(id): \(message)", privacy: .public)")
    }

    func reportTelemetryEvent(_ event: OnboardingUserScript.TelemetryEvent) {
        switch event {
        case .dockInstructionsShown:
            onboardingSharedPixelHandler.fire(.addToDock(.clicked(.engage)))
            segmentedExperimentMetrics.fire(.addToDock)
        case .duckPlayerToggled:
            onboardingSharedPixelHandler.fire(.duckPlayer(.clicked(.engage)))
        case .rowShown(let row):
            switch row {
            case .dock, .dockInstructions:
                onboardingSharedPixelHandler.fire(.addToDock(.shown))
            case .dataImport:
                onboardingSharedPixelHandler.fire(.importData(.shown))
            case .theme:
                if Self.themeVariantAtRowStart == nil {
                    Self.themeVariantAtRowStart = appearancePreferences.themeName
                }
                themeVariantExperiment.record(.themeRowShown)
            case .bookmarks, .sessionRestore, .homeShortcut:
                break
            }
        case .rowCompleted(let row):
            guard row == .theme else { return }
            Self.themeVariantAtRowStart = nil
            let theme = appearancePreferences.themeName
            if theme != .default && !appearancePreferences.syncAppIconWithTheme {
                appearancePreferences.syncAppIconWithTheme = true
            }
            themeVariantExperiment.record(.themeRowCompleted(currentThemeVariant: theme.rawValue))
        case .rowSkipped(let row):
            switch row {
            case .dock, .dockInstructions:
                onboardingSharedPixelHandler.fire(.addToDock(.clicked(.dismiss)))
            case .dataImport:
                onboardingSharedPixelHandler.fire(.importData(.clicked(.dismiss)))
            case .theme:
                themeVariantExperiment.record(.themeRowSkipped(themeVariantAtRowStart: Self.themeVariantAtRowStart?.rawValue))
                Self.themeVariantAtRowStart = nil
            case .bookmarks, .sessionRestore, .homeShortcut:
                break
            }
        }
    }

    /// Early and fully installed scripts can have different managers for the same first-run flow,
    /// so only the first completion is recorded.
    private func finishOnboarding() {
        guard !Self.isOnboardingFinished else { return }
        Self.isOnboardingFinished = true
        clearResumeStep()
        navigation.updatePreventUserInteraction(prevent: false)
        Self.applyAdBlockingRolloutDuckPlayerDefaultIfNeeded(featureFlagger: featureFlagger)
        aiChatPreferencesStorage.userDidSeeToggleOnboarding = true
        fireOnboardingFinishedPixels()
    }

    /// Applies the Duck Player default dictated by the ad-blocking defaults rollout for a
    /// newly-onboarded user (Duck Player off). Static so every onboarding-completion path can invoke
    /// it — normal completion, the debug "Skip Onboarding" action, and the automation/UI-test bypass
    /// — keeping the behavior consistent regardless of how onboarding ends.
    static func applyAdBlockingRolloutDuckPlayerDefaultIfNeeded(featureFlagger: FeatureFlagger) {
        guard AdBlockingAvailability.areAdBlockingDefaultsActive(featureFlagger: featureFlagger) else { return }
        DuckPlayerPreferencesUserDefaultsPersistor().duckPlayerModeBool = DuckPlayerMode.disabled.boolValue
        // Refresh any live DuckPlayerPreferences (e.g. the app delegate's) so its in-memory
        // @Published mode reflects the new stored value without waiting for a cold relaunch.
        NotificationCenter.default.post(name: DuckPlayerPreferences.duckPlayerModeDidChangeNotification, object: nil)
    }

    private func fireOnboardingFinishedPixels() {
        PixelKit.fire(GeneralPixel.onboardingFinalStepComplete, frequency: .dailyAndCount)
        // The page reports the address bar step itself when the search or chat step follows it.
        if !isStepActive(.searchOrChat) {
            fireSharedPixelOnStepCompletion(for: .addressBarMode)
        }
        topSitesPickerExperiment.fireOnboardingCompletedMetric()
        segmentedExperimentMetrics.fire(.onboardingCompleted)
        themeVariantExperiment.record(.onboardingCompleted(currentThemeVariant: appearancePreferences.themeName.rawValue))

        let togglePixel: AIChatPixel = aiChatPreferencesStorage.showSearchAndDuckAIToggle
            ? .aiChatOnboardingFinishedToggleOn
            : .aiChatOnboardingFinishedToggleOff
        PixelKit.fire(togglePixel, frequency: .dailyAndCount, includeAppVersionParameter: true)
    }

}

extension OnboardingAIModelsPrefetcher {
    /// One per app, so the actions managers and the model adapter share a fetch. Falls back to the list in remote config.
    @MainActor static func make(privacyConfigurationManager: PrivacyConfigurationManaging) -> OnboardingAIModelsPrefetcher {
        OnboardingAIModelsPrefetcher(
            service: OnboardingAIChatModelsFetcher(service: AIChatModelsService()),
            fallback: OnboardingAIModelsFallback(remoteSettings: {
                privacyConfigurationManager.privacyConfig.settings(for: .macOSBrowserConfig)
            })
        )
    }
}

/// Feeds the onboarding AI model picker from the AI Chat `/models` API.
private struct OnboardingAIChatModelsFetcher: OnboardingAIModelsFetching {
    let service: AIChatModelsProviding

    func fetchModels() async throws -> [OnboardingRemoteAIModel] {
        try await service.fetchModels().models.map {
            OnboardingRemoteAIModel(id: $0.id, provider: $0.provider, modelShortName: $0.modelShortName, hasAccess: $0.entityHasAccess)
        }
    }
}

extension OnboardingUserScript.AIModel {
    /// How the page names each provider's models.
    init(_ provider: OnboardingAIProvider) {
        switch provider {
        case .openai: self.init(id: "chatgpt", name: "ChatGPT")
        case .anthropic: self.init(id: "claude", name: "Claude")
        case .tinfoil: self.init(id: "gemma", name: "Gemma")
        }
    }
}

private extension OnboardingSharedPixelEvent.SuggestionOrCustomToggleEvent.Value {
    init(_ query: OnboardingUserScript.SubmitQuery) {
        switch (query.mode, query.source) {
        case (.duckAi, .typed): self = .customChat
        case (.duckAi, .suggestion): self = .suggestedChat
        case (.search, .typed): self = .customSearch
        case (.search, .suggestion): self = .suggestedSearch
        }
    }
}

extension OnboardingSharedPixelEvent.DownloadChoiceEvent.Value {
    init(_ reason: OnboardingDownloadReason) {
        switch reason {
        case .browserPrivately: self = .search
        case .privateAIChat: self = .aiChat
        case .noAI: self = .noAI
        case .blockAds: self = .adBlocking
        case .vpn: self = .vpn
        }
    }
}

extension FeatureFlagger {
    /// Enrols in the segmented onboarding experiment: call only when the page asks for `init`, before the first screen.
    /// On resume it returns the same cohort. None before macOS 13, which the segmented page doesn't support.
    func resolveOnboardingSegmentedCohort() -> FeatureFlag.OnboardingSegmentedCohort? {
        guard #available(macOS 13, *) else { return nil }
        return resolveCohort(for: FeatureFlag.onboardingSegmentedExperiment) as? FeatureFlag.OnboardingSegmentedCohort
    }

    /// Whether this device is already in treatment. Never enrols, so pixels can read it.
    var isOnboardingSegmentedTreatment: Bool {
        assignedCohort(for: FeatureFlag.onboardingSegmentedExperiment) as? FeatureFlag.OnboardingSegmentedCohort == .treatment
    }
}
