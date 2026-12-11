//
//  DaxDialogs.swift
//  DuckDuckGo
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import Foundation
import AppEnvironment
import AppStatistics
import AppTelemetry
import TrackerRadarKit
import BrowserServicesKit
import Common
import FoundationExtensions
import PrivacyDashboard
import Combine
import AIChat
import os.log
import Onboarding
import Persistence

protocol EntityProviding {
    
    func entity(forHost host: String) -> Entity?
    
}

protocol NewTabDialogSpecProvider {
    func nextHomeScreenMessageNew() -> DaxDialogs.HomeScreenSpec?
    func setFinalOnboardingDialogSeen()
    func dismiss()
}

protocol ContextualDaxDialogDisabling {
    func disableContextualDaxDialogs()
}

protocol ContextualDaxDialogStatusProvider {
    var hasSeenOnboarding: Bool { get }
    /// `true` while a contextual onboarding NTP dialog is currently visible on screen —
    /// i.e. a home-screen spec has been returned but `setDaxDialogDismiss()` has not yet been called.
    var isShowingContextualOnboardingDialog: Bool { get }
}

protocol ContextualOnboardingLogic {
    var shouldShowPrivacyButtonPulse: Bool { get }
    var shouldShowFireButtonPulse: Bool { get }
    /// Ends contextual onboarding when its time limit is reached. Returns whether it has ended by the time limit.
    @discardableResult
    func checkTimeLimit() -> Bool

    var isShowingFireDialog: Bool { get }
    var isShowingSearchSuggestions: Bool { get }
    var isShowingSitesSuggestions: Bool { get }
    var isAddFavoriteFlow: Bool { get }
    var isDismissedPublisher: PassthroughSubject<Bool, Never> { get }

    func setLastShownDialog(type: DaxDialogs.BrowsingSpec.SpecType)

    var tryAnonymousSearchMessageSeen: Bool { get }

    func setTryAnonymousSearchMessageSeen()
    func setSearchMessageSeen()

    func setTryVisitSiteMessageSeen()
    func setPrivacyButtonPulseSeen()

    func setFireEducationMessageSeen()
    var fireEducationMessageSeen: Bool { get }
    func fireButtonPulseStarted()
    func fireButtonPulseCancelled()

    func setDialogsPriorFinalSeen()

    func setFinalOnboardingDialogSeen()

    func setDaxDialogDismiss()

    /// Marks that the "try visiting a site" step has been shown in the chat-first (Duck.ai) onboarding path.
    func setChatPathVisitSiteSeen()

    /// Marks the user as having entered the Duck.ai chat-first onboarding path.
    func setAsChatFirstPath()

    /// The current phase of the Duck.ai chat-first onboarding path.
    var chatPathPhase: DaxDialogs.ChatPathPhase { get }

    /// Whether the user entered the Duck.ai chat-first onboarding path.
    /// Unlike `chatPathPhase`, this stays `true` even after the path completes (e.g. past `finalDialogSeen`).
    var isChatFirstPath: Bool { get }

    /// Whether Duck.ai is currently enabled in app settings.
    /// When false, chat-path onboarding UI should fall back to the standard search-path equivalent.
    var isAIChatEnabled: Bool { get }

    func enableAddFavoriteFlow()
    func resumeRegularFlow()

    func isStillOnboarding() -> Bool

    func clearHeldURLData() -> Result<Void, Error>
    func clearedBrowserData()

    func nextBrowsingMessageIfShouldShow(for privacyInfo: PrivacyInfo) -> DaxDialogs.BrowsingSpec?
    func overrideShownFlagFor(_ spec: DaxDialogs.BrowsingSpec, flag: Bool)
}

typealias DaxDialogsManaging = ContextualOnboardingLogic & SubscriptionPromotionCoordinating & NewTabDialogSpecProvider & ContextualDaxDialogDisabling & ContextualDaxDialogStatusProvider

protocol SubscriptionPromotionCoordinating {
    /// Indicates whether the Subscription promotion dialog is currently being displayed
    var isShowingSubscriptionPromotion: Bool { get }

    /// Indicates whether the user has seen the Subscription promotion dialog
    var subscriptionPromotionDialogSeen: Bool { get set }

    /// True when the subscription promotion dialog is eligible to be shown but hasn't been shown yet.
    /// Used to defer `disableContextualDaxDialogs()` until after the promo is dismissed.
    var subscriptionPromotionPending: Bool { get }
}

extension ContentBlockerRulesManager: EntityProviding {
    
    func entity(forHost host: String) -> Entity? {
        currentMainRules?.trackerData.findParentEntityOrFallback(forHost: host)
    }
    
}

final class DaxDialogs: NewTabDialogSpecProvider, ContextualOnboardingLogic, ContextualDaxDialogStatusProvider {

    /// Represents the current phase of the Duck.ai chat-first onboarding path.
    enum ChatPathPhase {
        /// Not in the chat-first path, or the path has been completed.
        case none
        /// Fire step done; the "try visiting a site" NTP prompt is pending.
        case visitSite
        /// Visit-site step shown; the user needs to see the trackers-blocked dialog and then the EOJ dialog.
        case trackerToEOJ
    }

    struct MajorTrackers {
        
        static let facebookDomain = "facebook.com"
        static let googleDomain = "google.com"
        
        static let domains = [facebookDomain, googleDomain]
        
    }
    
    enum HomeScreenSpec: Equatable {
        case initial
        case subsequent
        case final
        case addFavorite
        case subscriptionPromotion
    }
    
    func overrideShownFlagFor(_ spec: BrowsingSpec, flag: Bool) {
        switch spec.type {
        case .withMultipleTrackers, .withOneTracker:
            settings.browsingWithTrackersShown = flag
        case .afterSearch:
            settings.browsingAfterSearchShown = flag
        case .visitWebsite:
            break
        case .withoutTrackers:
            settings.browsingWithoutTrackersShown = flag
        case .siteIsMajorTracker, .siteOwnedByMajorTracker:
            settings.browsingMajorTrackingSiteShown = flag
            settings.browsingWithoutTrackersShown = flag
        case .fire:
            settings.fireMessageExperimentShown = flag
        case .final:
            settings.browsingFinalDialogShown = flag
        }
    }
    
    struct BrowsingSpec: Equatable {
        // swiftlint:disable nesting

        enum SpecType: Equatable {
            enum FireVariant: Equatable {
                case standard
                case duckAIOnboarding
            }

            case afterSearch
            case visitWebsite
            case withoutTrackers
            case siteIsMajorTracker
            case siteOwnedByMajorTracker
            case withOneTracker
            case withMultipleTrackers
            case fire(FireVariant)
            case final
        }
        // swiftlint:enable nesting

        static let afterSearch = BrowsingSpec(type: .afterSearch, pixelName: .daxDialogsSerpUnique)

        static let visitWebsite = BrowsingSpec(type: .visitWebsite, pixelName: .onboardingContextualTryVisitSiteUnique)

        static let withoutTrackers = BrowsingSpec(type: .withoutTrackers,
                                                  pixelName: .daxDialogsWithoutTrackersUnique,
                                                  message: UserText.Onboarding.ContextualOnboarding.daxDialogBrowsingWithoutTrackers)

        static let siteIsMajorTracker = BrowsingSpec(type: .siteIsMajorTracker,
                                                     pixelName: .daxDialogsSiteIsMajorUnique,
                                                     message: UserText.Onboarding.ContextualOnboarding.daxDialogBrowsingSiteIsMajorTracker)

        static let siteOwnedByMajorTracker = BrowsingSpec(type: .siteOwnedByMajorTracker,
                                                          pixelName: .daxDialogsSiteOwnedByMajorUnique,
                                                          message: UserText.Onboarding.ContextualOnboarding.daxDialogBrowsingSiteOwnedByMajorTracker)

        static let withOneTracker = BrowsingSpec(type: .withOneTracker,
                                                 pixelName: .daxDialogsWithTrackersUnique,
                                                 message: UserText.Onboarding.ContextualOnboarding.daxDialogBrowsingWithOneTracker)

        static let withMultipleTrackers = BrowsingSpec(type: .withMultipleTrackers,
                                                       pixelName: .daxDialogsWithTrackersUnique,
                                                       message: UserText.Onboarding.ContextualOnboarding.daxDialogBrowsingWithMultipleTrackers)

        static let fire = BrowsingSpec(type: .fire(.standard),
                                       pixelName: .daxDialogsFireEducationShownUnique,
                                       message: UserText.Onboarding.ContextualOnboarding.onboardingTryFireButtonMessage)

        static let fireDuckAIOnboarding = BrowsingSpec(type: .fire(.duckAIOnboarding),
                                                       pixelName: .onboardingDuckAIFireDialogShownUnique,
                                                       title: UserText.Onboarding.DuckAIQuery.fireOnboardingTitle,
                                                       message: UserText.Onboarding.DuckAIQuery.fireOnboardingMessage,
                                                       allowsManualDismiss: false)

        static let final = BrowsingSpec(type: .final,
                                        pixelName: .daxDialogsEndOfJourneyTabUnique,
                                        message: UserText.Onboarding.ContextualOnboarding.onboardingFinalScreenMessage)

        let title: String?
        let message: String
        let pixelName: Pixel.Event
        let type: SpecType
        let allowsManualDismiss: Bool

        init(type: SpecType, pixelName: Pixel.Event, title: String? = nil, message: String = "", allowsManualDismiss: Bool = true) {
            self.type = type
            self.pixelName = pixelName
            self.title = title
            self.message = message
            self.allowsManualDismiss = allowsManualDismiss
        }

        func format(args: CVarArg...) -> BrowsingSpec {
            format(message: message, args: args)
        }

        func format(message: String, args: CVarArg...) -> BrowsingSpec {
            withUpdatedMessage(String(format: message, arguments: args))
        }

        func withUpdatedMessage(_ message: String) -> BrowsingSpec {
            BrowsingSpec(
                type: type,
                pixelName: pixelName,
                title: title,
                message: message,
                allowsManualDismiss: allowsManualDismiss
            )
        }

        func withManualDismissAllowed(_ allowsManualDismiss: Bool) -> BrowsingSpec {
            BrowsingSpec(
                type: type,
                pixelName: pixelName,
                title: title,
                message: message,
                allowsManualDismiss: allowsManualDismiss
            )
        }
    }

    private enum Constants {
        static let homeScreenMessagesSeenMaxCeiling = 2
    }

    private var settings: DaxDialogsSettings
    private var entityProviding: EntityProviding
    private let variantManager: VariantManager
    private let launchOptionsHandler: LaunchOptionsHandler
    let timeLimit: ContextualOnboardingTimeLimit
    private let timeLimitReporter: OnboardingTimeLimitReporting
    private let onboardingResumeStepStore: any KeyedStoring<OnboardingStoringKeys>
    private let tutorialSettings: TutorialSettings

    private var nextHomeScreenMessageOverride: HomeScreenSpec?
    
    // So we can avoid showing two dialogs for the same page
    private var lastURLDaxDialogReturnedFor: URL?

    private var currentHomeSpec: HomeScreenSpec?

    private let onboardingSubscriptionPromotionHelper: OnboardingSubscriptionPromotionHelping
    private let aiChatSettings: AIChatSettingsProvider
    private let onboardingSearchExperienceProvider: OnboardingSearchExperienceProvider

    public let isDismissedPublisher: PassthroughSubject<Bool, Never>

    init(settings: DaxDialogsSettings = DefaultDaxDialogsSettings(),
         entityProviding: EntityProviding,
         variantManager: VariantManager = DefaultVariantManager(),
         launchOptionsHandler: LaunchOptionsHandler = LaunchOptionsHandler(),
         onboardingSubscriptionPromotionHelper: OnboardingSubscriptionPromotionHelping = OnboardingSubscriptionPromotionHelper(),
         aiChatSettings: AIChatSettingsProvider = AIChatSettings(),
         onboardingSearchExperienceProvider: OnboardingSearchExperienceProvider = OnboardingSearchExperience(),
         timeLimit: ContextualOnboardingTimeLimit,
         timeLimitReporter: OnboardingTimeLimitReporting,
         onboardingResumeStepStore: any KeyedStoring<OnboardingStoringKeys> = KeyedStorage<OnboardingStoringKeys>(storage: UserDefaults.app),
         tutorialSettings: TutorialSettings = DefaultTutorialSettings()
    ) {
        self.settings = settings
        self.entityProviding = entityProviding
        self.variantManager = variantManager
        self.launchOptionsHandler = launchOptionsHandler
        self.timeLimit = timeLimit
        self.timeLimitReporter = timeLimitReporter
        self.onboardingResumeStepStore = onboardingResumeStepStore
        self.tutorialSettings = tutorialSettings
        self.onboardingSubscriptionPromotionHelper = onboardingSubscriptionPromotionHelper
        self.aiChatSettings = aiChatSettings
        self.onboardingSearchExperienceProvider = onboardingSearchExperienceProvider
        self.isDismissedPublisher = PassthroughSubject<Bool, Never>()
    }

    private var firstBrowsingMessageSeen: Bool {
        return settings.browsingAfterSearchShown
            || settings.browsingWithTrackersShown
            || settings.browsingWithoutTrackersShown
            || settings.browsingMajorTrackingSiteShown
    }

    private var firstSearchSeenButNoSiteVisited: Bool {
        return settings.browsingAfterSearchShown
            && !settings.browsingWithTrackersShown
            && !settings.browsingWithoutTrackersShown
            && !settings.browsingMajorTrackingSiteShown
    }

    private var nonDDGBrowsingMessageSeen: Bool {
        settings.browsingWithTrackersShown
        || settings.browsingWithoutTrackersShown
        || settings.browsingMajorTrackingSiteShown
    }

    private var finalDaxDialogSeen: Bool {
        settings.browsingFinalDialogShown
    }

    private var visitedSiteAndFireButtonSeen: Bool {
        settings.fireMessageExperimentShown &&
        firstBrowsingMessageSeen
    }

    private var shouldDisplayFinalContextualBrowsingDialog: Bool {
        !finalDaxDialogSeen &&
        visitedSiteAndFireButtonSeen
    }

    /// `true` when onboarding continues with a Duck.ai chat: the Duck.ai CPP flow, the "Chat with AI" download reason,
    /// or a user who picked Duck.ai on the Search / Duck.ai screen.
    /// These users don't see the search dialogs. They only see the Fire dialog, the end of journey and the Subscription promotion.
    /// Not used for the trackers demo path, or when Duck.ai is off: those users see the search dialogs.
    private var isAIFirstOnboarding: Bool {
        guard !settings.isChatFirstPath, isAIChatEnabled else { return false }
        return tutorialSettings.onboardingFlowType == .duckAI
            || tutorialSettings.onboardingDownloadReason == .privateAIChat
            || onboardingSearchExperienceProvider.didStartAIChatDuringOnboarding
    }

    var hasSeenOnboarding: Bool {
        !isEnabled
    }

    var isShowingSearchSuggestions: Bool {
        return currentHomeSpec == .initial
    }

    var isShowingSitesSuggestions: Bool {
        return lastShownDaxDialogType == .visitWebsite || currentHomeSpec == .subsequent
    }

    var isEnabled: Bool {
        if launchOptionsHandler.onboardingStatus.isOverriddenCompleted {
            return false
        }
        return !settings.isDismissed
    }

    var isShowingFireDialog: Bool {
        guard let lastShownDaxDialogType else { return false }
        if case .fire = lastShownDaxDialogType {
            return true
        }
        return false
    }

    var isShowingContextualOnboardingDialog: Bool {
        lastShownDaxDialogType != nil || currentHomeSpec != nil
    }

    func setLastShownDialog(type: BrowsingSpec.SpecType) {
        lastShownDaxDialogType = type
    }

    var isAddFavoriteFlow: Bool {
        return nextHomeScreenMessageOverride == .addFavorite
    }
    
    var shouldShowFireButtonPulse: Bool {
        // Show fire the user hasn't seen the fire education dialog or the fire button has not animated before.
        nonDDGBrowsingMessageSeen && (!settings.fireMessageExperimentShown && settings.fireButtonPulseDateShown == nil) && isEnabled
    }

    var shouldShowPrivacyButtonPulse: Bool {
        return settings.browsingWithTrackersShown && !settings.privacyButtonPulseShown && fireButtonPulseTimer == nil && isEnabled
    }

    func isStillOnboarding() -> Bool {
        if peekNextHomeScreenMessageExperiment() != nil {
            return true
        }
        // Chat-path users suppress the standard NTP spec while their EOJ is driven by
        // presentChatPathOnboardingCompletionIfNeeded, so peekNextHomeScreenMessageExperiment
        // returns nil during that window. Keep isStillOnboarding = true until the EOJ is seen
        // to prevent unrelated NTP widgets (e.g. fire-mode promotion) from appearing.
        if settings.isChatFirstPath && !finalDaxDialogSeen {
            return true
        }
        // AI-first users have no NTP dialog before the Fire step, so they are still onboarding until the end of journey is shown.
        if isEnabled && isAIFirstOnboarding && !finalDaxDialogSeen {
            return true
        }
        return false
    }

    func dismiss() {
        Logger.onboarding.debug("DaxDialogs.dismiss() called – ending onboarding, isDismissed will be set to true")
        // Chat-path EOJ is dismissed via this method rather than via setFinalOnboardingDialogSeen()
        // (which the standard path calls inside the factory's onCompletion). Ensure the flag is set
        // so isStillOnboarding() resolves to false and finalDaxDialogSeen-gated paths work correctly.
        if settings.isChatFirstPath {
            settings.browsingFinalDialogShown = true
        }
        settings.isDismissed = true
        // Reset last shown dialog as we don't have to show it anymore.
        isDismissedPublisher.send(true)
        clearOnboardingBrowsingData()
    }
    
    func primeForUse() {
        guard !timeLimit.endedByTimeLimit else { return }
        settings.isDismissed = false
        isDismissedPublisher.send(false)
    }

    func recordForegroundOpen() {
        guard isEnabled else { return }
        timeLimit.recordAppOpen()
        checkTimeLimit()
    }

    @discardableResult
    func checkTimeLimit() -> Bool {
        guard tutorialSettings.hasSeenOnboarding || onboardingResumeStepStore.resumeStep == .duckAIAnswerStep,
              isEnabled, let reason = timeLimit.reachedLimit() else { return timeLimit.endedByTimeLimit }
        // Set before `dismiss()`: MainCoordinator's synchronous `isDismissedPublisher` sink reads it to tell a time-limit end from a regular dismissal.
        timeLimit.endedByTimeLimit = true
        if onboardingResumeStepStore.resumeStep == .duckAIAnswerStep {
            tutorialSettings.hasSeenOnboarding = true
            OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
        }
        dismiss()
        timeLimitReporter.measureTimeLimitReached(reason)
        return true
    }

    func enableAddFavoriteFlow() {
        nextHomeScreenMessageOverride = .addFavorite
    }

    func resumeRegularFlow() {
        nextHomeScreenMessageOverride = nil
    }

    func clearHeldURLData() -> Result<Void, Error> {
        lastURLDaxDialogReturnedFor = nil
        return .success(())
    }

    private var fireButtonPulseTimer: Timer?
    private static let timeToFireButtonExpire: TimeInterval = 1 * 60 * 60
    
    private(set) var lastVisitedOnboardingWebsiteURL: URL?
    private(set) var lastShownDaxDialogType: BrowsingSpec.SpecType?

    private var shouldShowNetworkTrackerDialog: Bool {
        !settings.browsingMajorTrackingSiteShown && !settings.browsingWithTrackersShown
    }

    private func lastShownDaxDialog(privacyInfo: PrivacyInfo) -> BrowsingSpec? {
        guard let dialogType = lastShownDaxDialogType else { return  nil }
        switch dialogType {
        case BrowsingSpec.SpecType.afterSearch:
            return BrowsingSpec.afterSearch
        case BrowsingSpec.SpecType.visitWebsite:
            return nil
        case BrowsingSpec.SpecType.withoutTrackers:
            return BrowsingSpec.withoutTrackers
        case BrowsingSpec.SpecType.siteIsMajorTracker:
            guard let host = privacyInfo.domain else { return nil }
            return majorTrackerMessage(host, isReloadingDialog: true)
        case BrowsingSpec.SpecType.siteOwnedByMajorTracker:
            guard let host = privacyInfo.domain, let owner = isOwnedByFacebookOrGoogle(host) else { return nil }
            return majorTrackerOwnerMessage(host, owner, isReloadingDialog: true)
        case BrowsingSpec.SpecType.withOneTracker, BrowsingSpec.SpecType.withMultipleTrackers:
            guard let entityNames = blockedEntityNames(privacyInfo.trackerInfo) else { return nil }
            return trackersBlockedMessage(entityNames, isReloadingDialog: true)
        case .fire(let variant):
            switch variant {
            case .standard:
                return .fire
            case .duckAIOnboarding:
                return .fireDuckAIOnboarding
            }
        case BrowsingSpec.SpecType.final:
            return nil
        }
    }

    func fireButtonPulseStarted() {
        ViewHighlighter.dismissPrivacyIconPulseAnimation()
        // Treat the fire button pulse as having seen the fire education, so the End Of Journey dialog
        // can appear on the next NTP visit even if the user never taps the fire button.
        setFireEducationMessageSeen()
        if settings.fireButtonPulseDateShown == nil {
            settings.fireButtonPulseDateShown = Date()
        }
        if fireButtonPulseTimer == nil, let date = settings.fireButtonPulseDateShown {
            let timeSinceShown = Date().timeIntervalSince(date)
            let timerTime = DaxDialogs.timeToFireButtonExpire - timeSinceShown
            fireButtonPulseTimer = Timer(timeInterval: timerTime, repeats: false) { _ in
                self.settings.fireButtonEducationShownOrExpired = true
                ViewHighlighter.hideAll()
            }
            RunLoop.current.add(fireButtonPulseTimer!, forMode: RunLoop.Mode.common)
        }
    }
    
    func fireButtonPulseCancelled() {
        fireButtonPulseTimer?.invalidate()
        settings.fireButtonEducationShownOrExpired = true
    }

    func setTryAnonymousSearchMessageSeen() {
        settings.tryAnonymousSearchShown = true
    }

    var tryAnonymousSearchMessageSeen: Bool {
        settings.tryAnonymousSearchShown
    }

    func setTryVisitSiteMessageSeen() {
        settings.tryVisitASiteShown = true
    }

    func setSearchMessageSeen() {
        lastShownDaxDialogType = BrowsingSpec.visitWebsite.type
    }

    func setFireEducationMessageSeen() {
        // Set also privacy button pulse seen as we don't have to show anymore if we saw the fire educational message.
        settings.privacyButtonPulseShown = true
        settings.fireMessageExperimentShown = true
        lastShownDaxDialogType = BrowsingSpec.fire.type
    }

    var fireEducationMessageSeen: Bool {
        settings.fireMessageExperimentShown
    }

    func clearedBrowserData() {
        setDaxDialogDismiss()
    }

    func setPrivacyButtonPulseSeen() {
        settings.privacyButtonPulseShown = true
    }

    func setDaxDialogDismiss() {
        clearOnboardingBrowsingData()
    }

    func setDialogsPriorFinalSeen() {
        settings.tryAnonymousSearchShown = true
        settings.tryVisitASiteShown = true
        settings.browsingAfterSearchShown = true
        settings.browsingWithTrackersShown = true
        settings.browsingWithoutTrackersShown = true
        settings.browsingMajorTrackingSiteShown = true
        settings.fireButtonEducationShownOrExpired = true
        settings.fireMessageExperimentShown = true
        settings.privacyButtonPulseShown = true
    }

    func setFinalOnboardingDialogSeen() {
        settings.browsingFinalDialogShown = true
    }

    func setChatPathVisitSiteSeen() {
        settings.chatPathVisitSiteSeen = true
    }

    func setAsChatFirstPath() {
        settings.isChatFirstPath = true
        // Reset visit-site progress so stale state from a previous run doesn't skip straight to EOJ.
        settings.chatPathVisitSiteSeen = false
        settings.browsingWithTrackersShown = false
        settings.browsingWithoutTrackersShown = false
        settings.browsingMajorTrackingSiteShown = false
        settings.browsingFinalDialogShown = false
        settings.browsingAfterSearchShown = false
    }

    var chatPathPhase: ChatPathPhase {
        settings.chatPathPhase
    }

    var isChatFirstPath: Bool {
        settings.isChatFirstPath
    }

    var isAIChatEnabled: Bool {
        aiChatSettings.isAIChatEnabled
    }

    func nextBrowsingMessageIfShouldShow(for privacyInfo: PrivacyInfo) -> BrowsingSpec? {
        // Check the time limit first so it can still end onboarding for AI-first users.
        let timeLimitReached = checkTimeLimit()

        // AI-first users don't see browsing dialogs. The tab shows their Fire dialog directly.
        guard !isAIFirstOnboarding else {
            // Reset the dialog state on page load, as it happens for other users.
            clearOnboardingBrowsingData()
            return nil
        }

        let message = timeLimitReached
            ? nextBrowsingMessageAfterTimeLimit(privacyInfo: privacyInfo)
            : nextBrowsingMessageExperiment(privacyInfo: privacyInfo)
        if message != nil {
            lastURLDaxDialogReturnedFor = privacyInfo.url
        }
        
        return message
    }

    private func nextBrowsingMessageExperiment(privacyInfo: PrivacyInfo) -> BrowsingSpec? {

        func hasTrackers(host: String) -> Bool {
            isFacebookOrGoogle(privacyInfo.url) || isOwnedByFacebookOrGoogle(host) != nil || blockedEntityNames(privacyInfo.trackerInfo) != nil
        }

        // Reset current home spec when navigating
        currentHomeSpec = nil

        guard isEnabled, nextHomeScreenMessageOverride == nil else { return nil }

        if let lastVisitedOnboardingWebsiteURL,
            compareUrls(url1: lastVisitedOnboardingWebsiteURL, url2: privacyInfo.url) {
            return lastShownDaxDialog(privacyInfo: privacyInfo)
        }

        guard let host = privacyInfo.domain else { return nil }

        var spec: BrowsingSpec?

        if privacyInfo.url.isDuckDuckGoSearch && !settings.browsingAfterSearchShown {
            spec = searchMessage()
        } else if isFacebookOrGoogle(privacyInfo.url) && shouldShowNetworkTrackerDialog {
            // Set visit site suggestion site seen when navigating so we don't show the suggestion on new tab after visiting a site.
            setTryVisitSiteMessageSeen()
            // won't be shown if owned by major tracker message has already been shown
            spec = majorTrackerMessage(host, isReloadingDialog: false)
        } else if let owner = isOwnedByFacebookOrGoogle(host), shouldShowNetworkTrackerDialog {
            // Set visit site suggestion site seen when navigating so we don't show the suggestion on new tab after visiting a site.
            setTryVisitSiteMessageSeen()
            // won't be shown if major tracker message has already been shown
            spec = majorTrackerOwnerMessage(host, owner, isReloadingDialog: false)
        } else if let entityNames = blockedEntityNames(privacyInfo.trackerInfo), !settings.browsingWithTrackersShown {
            // Set visit site suggestion site seen when navigating so we don't show the suggestion on new tab after visiting a site.
            setTryVisitSiteMessageSeen()
            spec = trackersBlockedMessage(entityNames, isReloadingDialog: false)
        } else if !settings.browsingWithoutTrackersShown && !privacyInfo.url.isDuckDuckGoSearch && !hasTrackers(host: host) {
            // Set visit site suggestion site seen when navigating so we don't show the suggestion on new tab after visiting a site.
            setTryVisitSiteMessageSeen()
            // if non duck duck go search and no trackers found and no tracker message already shown, show no trackers message
            spec = noTrackersMessage()
        } else if shouldDisplayFinalContextualBrowsingDialog {
            // If the user visited a website and saw the fire dialog
            spec = finalMessage()
        }

        if let spec {
            lastShownDaxDialogType = spec.type
            lastVisitedOnboardingWebsiteURL = privacyInfo.url
        } else {
            clearOnboardingBrowsingData()
        }

        return spec
    }

    private func nextBrowsingMessageAfterTimeLimit(privacyInfo: PrivacyInfo) -> BrowsingSpec? {
        currentHomeSpec = nil
        guard !tutorialSettings.hasSkippedOnboarding else { return nil }

        if let lastVisitedOnboardingWebsiteURL,
           compareUrls(url1: lastVisitedOnboardingWebsiteURL, url2: privacyInfo.url),
           lastShownDaxDialogType == .withOneTracker || lastShownDaxDialogType == .withMultipleTrackers {
            return lastShownDaxDialog(privacyInfo: privacyInfo)
        }

        guard shouldShowNetworkTrackerDialog,
              !privacyInfo.url.isDuckDuckGoSearch,
              let entityNames = blockedEntityNames(privacyInfo.trackerInfo),
              let spec = trackersBlockedMessage(entityNames, isReloadingDialog: false) else {
            clearOnboardingBrowsingData()
            return nil
        }
        lastShownDaxDialogType = spec.type
        lastVisitedOnboardingWebsiteURL = privacyInfo.url
        return spec
    }

    func nextHomeScreenMessageNew() -> HomeScreenSpec? {
        checkTimeLimit()
        // Reset the last browsing information when opening a new tab so loading the previous website won't show again the Dax dialog
        clearedBrowserData()

        guard let homeScreenSpec = peekNextHomeScreenMessageExperiment() else {
            currentHomeSpec = nil
            recoverFromZombieStateIfNeeded()
            return nil
        }
        currentHomeSpec = homeScreenSpec
        return homeScreenSpec
    }

    private var subscriptionPromotionIfEligible: HomeScreenSpec? {
        onboardingSubscriptionPromotionHelper.shouldDisplay && !subscriptionPromotionDialogSeen ? .subscriptionPromotion : nil
    }

    private func peekNextHomeScreenMessageExperiment() -> HomeScreenSpec? {
        if nextHomeScreenMessageOverride != nil {
            return nextHomeScreenMessageOverride
        }

        guard isEnabled else { return nil }

        // If the user has already seen the end of journey dialog we want to check if the user is eligible to purchase Subscription and if so, display an additional Subscription promotion dialog.
        guard !finalDaxDialogSeen else { return subscriptionPromotionIfEligible }

        // Chat-first path: visit-site and trackers-blocked steps come after fire, so EOJ is
        // delivered via presentChatPathOnboardingCompletionIfNeeded — suppress .final here.
        // chatPathPhase (not chatPathVisitSiteSeen) is used because chatPathVisitSiteSeen is
        // set on first appearance and would block re-presentation after an app relaunch.
        if settings.isChatFirstPath && settings.fireMessageExperimentShown {
            if chatPathPhase == .visitSite {
                return .subsequent
            }
            // When AI Chat is enabled the EOJ is driven by presentChatPathOnboardingCompletionIfNeeded.
            // When disabled, fall through to .final so users still see an end-of-journey dialog.
            return isAIChatEnabled ? nil : .final
        }

        // AI-first users skip "Try a search" and "Try visiting a site": nothing until the Fire step, then the end of journey.
        if isAIFirstOnboarding {
            return settings.fireMessageExperimentShown ? .final : nil
        }

        // Check final first as if we skip anonymous searches we don't want to show this.
        if settings.fireMessageExperimentShown {
            return .final
        }

        // If try a visit hasn't been show return initial
        if !settings.tryAnonymousSearchShown {
            return .initial
        }

        if !settings.tryVisitASiteShown {
            return .subsequent
        }

        // If the user completed all NTP steps and visited a non-DDG site (saw a tracker dialog)
        // but skipped the fire dialog step (e.g. navigated away or opened a new tab), unblock End Of Journey (EOJ)
        // by treating the fire education as seen. This preserves the EOJ → Subscription offer flow.
        if nonDDGBrowsingMessageSeen {
            setFireEducationMessageSeen()
            return .final
        }

        return nil
    }

    private func noTrackersMessage() -> DaxDialogs.BrowsingSpec? {
        if !settings.browsingWithoutTrackersShown && !settings.browsingMajorTrackingSiteShown && !settings.browsingWithTrackersShown {
            settings.browsingWithoutTrackersShown = true
            return BrowsingSpec.withoutTrackers
        }
        return nil
    }

    func majorTrackerOwnerMessage(_ host: String, _ majorTrackerEntity: Entity, isReloadingDialog: Bool) -> DaxDialogs.BrowsingSpec? {
        if !isReloadingDialog && settings.browsingMajorTrackingSiteShown { return nil }
        
        guard let entityName = majorTrackerEntity.displayName,
            let entityPrevalence = majorTrackerEntity.prevalence else { return nil }
        settings.browsingMajorTrackingSiteShown = true
        settings.browsingWithoutTrackersShown = true
        return BrowsingSpec.siteOwnedByMajorTracker.format(args: host.droppingWwwPrefix(),
                                                           entityName,
                                                           entityPrevalence)
    }

    private func majorTrackerMessage(_ host: String, isReloadingDialog: Bool) -> DaxDialogs.BrowsingSpec? {
        if !isReloadingDialog && settings.browsingMajorTrackingSiteShown { return nil }
        guard let entityName = entityProviding.entity(forHost: host)?.displayName else { return nil }
        settings.browsingMajorTrackingSiteShown = true
        settings.browsingWithoutTrackersShown = true
        return BrowsingSpec.siteIsMajorTracker.format(args: entityName, host)
    }
    
    private func searchMessage() -> BrowsingSpec? {
        guard !settings.browsingAfterSearchShown else { return nil }
        settings.browsingAfterSearchShown = true
        return BrowsingSpec.afterSearch
    }

    private func finalMessage() -> BrowsingSpec? {
        guard !finalDaxDialogSeen else { return nil }
        return BrowsingSpec.final
    }

    private func trackersBlockedMessage(_ entitiesBlocked: [String], isReloadingDialog: Bool) -> BrowsingSpec? {
        if !isReloadingDialog && settings.browsingWithTrackersShown { return nil }

        var spec: BrowsingSpec?
        switch entitiesBlocked.count {

        case 0:
            spec = nil

        case 1:
            settings.browsingWithTrackersShown = true
            let args = entitiesBlocked[0]
            spec = BrowsingSpec.withOneTracker.format(message: UserText.Onboarding.ContextualOnboarding.daxDialogBrowsingWithOneTracker, args: args)

        default:
            settings.browsingWithTrackersShown = true
            let args: [CVarArg] = [entitiesBlocked.count - 2, entitiesBlocked[0], entitiesBlocked[1]]
            spec = BrowsingSpec.withMultipleTrackers.format(message: UserText.Onboarding.ContextualOnboarding.daxDialogBrowsingWithMultipleTrackers, args: args)
        }
        return spec
    }
 
    private func blockedEntityNames(_ trackerInfo: TrackerInfo) -> [String]? {
        setTryVisitSiteMessageSeen()
        guard !trackerInfo.trackersBlocked.isEmpty else { return nil }
        
        return trackerInfo.trackersBlocked.removingDuplicates { $0.entityName }
            .sorted(by: { $0.prevalence ?? 0.0 > $1.prevalence ?? 0.0 })
            .compactMap { $0.entityName }
    }
    
    private func isFacebookOrGoogle(_ url: URL) -> Bool {
        return [ MajorTrackers.facebookDomain, MajorTrackers.googleDomain ].contains { domain in
            return url.isPart(ofDomain: domain)
        }
    }
    
    private func isOwnedByFacebookOrGoogle(_ host: String) -> Entity? {
        guard let entity = entityProviding.entity(forHost: host) else { return nil }
        return entity.domains?.contains(where: { MajorTrackers.domains.contains($0) }) ?? false ? entity : nil
    }

    private func compareUrls(url1: URL?, url2: URL?) -> Bool {
        guard let url1, let url2 else { return false }

        if url1 == url2 {
            return true
        }

        return url1.isSameDuckDuckGoSearchURL(other: url2)
    }

    /// Recovers from a zombie state where the final dialog was seen but `dismiss()` was never
    /// called (e.g. user tapped the X button instead of the CTA on the final dialog).
    /// This prevents `dismiss()` from ever being called and the user's settings
    /// (e.g. the Search/Duck.ai toggle) from being applied.
    private func recoverFromZombieStateIfNeeded() {
        guard isEnabled else { return }

        if finalDaxDialogSeen {
            Logger.onboarding.debug("Recovering from onboarding zombie state – isDismissed: \(self.settings.isDismissed), finalDaxDialogSeen: \(self.finalDaxDialogSeen), fireMessageExperimentShown: \(self.settings.fireMessageExperimentShown)")
            dismiss()
        }
    }

    private func clearOnboardingBrowsingData() {
        lastShownDaxDialogType = nil
        lastVisitedOnboardingWebsiteURL = nil
        currentHomeSpec = nil
    }
}

extension DaxDialogs: SubscriptionPromotionCoordinating {
    
    var isShowingSubscriptionPromotion: Bool {
        currentHomeSpec == .subscriptionPromotion
    }

    var subscriptionPromotionDialogSeen: Bool {
        get {
            settings.subscriptionPromotionDialogShown
        }
        set {
            settings.subscriptionPromotionDialogShown = newValue
        }
    }

    /// True when the subscription promotion dialog is eligible to be shown but hasn't been shown yet.
    /// Used to defer `disableContextualDaxDialogs()` until after the promo is dismissed.
    var subscriptionPromotionPending: Bool {
        isEnabled && finalDaxDialogSeen && onboardingSubscriptionPromotionHelper.shouldDisplay && !subscriptionPromotionDialogSeen
    }

}

extension DaxDialogs: ContextualDaxDialogDisabling {

    func disableContextualDaxDialogs() {
        dismiss()
    }

}

extension URL {

    func isSameDuckDuckGoSearchURL(other: URL?) -> Bool {
        guard let other else { return false }

        guard isDuckDuckGoSearch && other.isDuckDuckGoSearch else { return false }

        // Extract 'q' parameter from both URLs
        let queryValue1 = URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value
        let queryValue2 = URLComponents(url: other, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value

        let normalizedQuery1 = queryValue1?
            .replacingOccurrences(of: "+", with: " ")
            .replacingOccurrences(of: "%20", with: " ")
        let normalizedQuery2 = queryValue2?
            .replacingOccurrences(of: "+", with: " ")
            .replacingOccurrences(of: "%20", with: " ")
        
        return normalizedQuery1 == normalizedQuery2
    }
}

private extension ViewHighlighter {

    static func dismissPrivacyIconPulseAnimation() {
        guard ViewHighlighter.highlightedViews.contains(where: { $0.view is PrivacyIconView }) else { return }
        ViewHighlighter.hideAll()
    }

}

#if DEBUG
extension DaxDialogs {

    func setLastVisitedURL(_ url: URL?) {
        lastVisitedOnboardingWebsiteURL = url
    }

}
#endif
