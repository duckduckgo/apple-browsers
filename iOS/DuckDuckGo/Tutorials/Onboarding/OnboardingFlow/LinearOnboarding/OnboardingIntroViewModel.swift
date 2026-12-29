//
//  OnboardingIntroViewModel.swift
//  DuckDuckGo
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

import class UIKit.UIApplication
import AIChat
import class UIKit.UIDevice
import Common
import FeatureFlags_iOS
import FoundationExtensions
import AppEnvironment
import AppStatistics
import AppTelemetry
import BrowserPrivacy
import Foundation
import Onboarding
import Persistence
import PrivacyConfig
import SetDefaultBrowserCore
import SystemSettingsPiPTutorial
import PixelKit

@MainActor
final class OnboardingIntroViewModel: ObservableObject {

    struct IntroState {
        var showDaxDialogBox = false
        var showIntroViewContent = true
        var showIntroButton = false
        var animateIntroText = false
    }

    struct SkipOnboardingState {
        var animateTitle = true
        var animateMessage = false
        var showContent = false
    }

    struct RestorePromptState {
        var animateTitle = false
        var animateBody = false
        var showContent = false
    }

    struct SetDefaultBrowserState {
        var showComparisonButton = false
        var animateComparisonText = false
    }

    struct AppIconPickerContentState {
        var animateTitle = true
        var animateMessage = false
        var showContent = false
    }

    struct AddressBarPositionContentState {
        var animateTitle = true
        var showContent = false
    }

    struct SearchExperienceContentState {
        var animateTitle = true
        var showContent = false
    }

    struct AddToDockState {
        var isAnimating = true
    }

    @Published private(set) var state: OnboardingIntroViewState {
        didSet {
            measureScreenImpression()
        }
    }

    @Published var skipOnboardingState = SkipOnboardingState()
    @Published var appIconPickerContentState = AppIconPickerContentState()
    @Published var addressBarPositionContentState = AddressBarPositionContentState()
    @Published var searchExperienceContentState = SearchExperienceContentState()
    @Published var addToDockState = AddToDockState()
    @Published var setDefaultBrowserState = SetDefaultBrowserState()
    @Published var introState = IntroState()
    @Published var restorePromptState = RestorePromptState()

    /// Set to true when the view controller is tapped
    @Published var isSkipped = false

    var onCompletingOnboardingIntro: (() -> Void)?
    /// Opens the onboarding Duck.ai chat with the prompt, the auto-send flag and the model picked on the AI model step (if any).
    var onOpenAIChatFromOnboarding: ((String?, Bool, String?) -> Void)?
    var onSearchFromOnboarding: ((String) -> Void)?
    /// Invoked when the flow reaches an `OnboardingIntroStep.interlude(_)` step. The host is expected to dismiss the onboarding UI, run its own experience, and call `resumeOnboardingFromInterlude()` once finished.
    var onOnboardingInterlude: ((OnboardingIntroStep.Interlude) -> Void)?
    /// Invoked when the user taps "Try for Free" on the Try VPN step. The host presents the subscription paywall and calls the closure once it's dismissed.
    var onTryVPNFromOnboarding: ((_ onPaywallDismissed: @escaping () -> Void) -> Void)?
    private var introSteps: [OnboardingIntroStep]
    private var currentIntroStep: OnboardingIntroStep

    private let defaultBrowserManager: DefaultBrowserManaging
    private let contextualDaxDialogs: ContextualDaxDialogDisabling
    private let pixelReporter: LinearOnboardingPixelReporting
    private let quickSetupExperimentMetrics: OnboardingQuickSetupExperimentMetrics
    private let onboardingManager: OnboardingManaging
    private let systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging
    private let onboardingSearchExperienceProvider: OnboardingSearchExperienceProvider
    private let appIconProvider: () -> AppIcon
    private let addressBarPositionStore: AddressBarPositionManaging
    private let featureFlagger: FeatureFlagger
    private let restorePromptHandler: OnboardingRestorePromptHandling
    private let tutorialSettings: TutorialSettings
    private let onboardingResumeStepStore: any KeyedStoring<OnboardingStoringKeys>
    private let contentProvider: OnboardingIntroContentProviding
    /// The facade for the personalization flow.  Exposed so the reason-tailored step views can be injected with the
    /// slice they need.
    let personalizationManager: OnboardingPersonalizationManaging
    /// Fetches the AI models ahead of the model-picker step. Kicked off when the `.privateAIChat`
    /// reason is chosen so the options are ready by the time that step appears.
    private let aiModelsPrefetcher: OnboardingAIModelsPrefetching
    private let tryVPNFollowUpProvider: OnboardingTryVPNFollowUpProviding
    private let isIphone: Bool
    private let nextStepsItems: NextStepsItemsVisibility

    private(set) lazy var quickSetupViewModel = QuickSetupViewModel(
        context: QuickSetupContext(
            isIPhone: isIphone,
            selectsSearchAndAI: onboardingManager.selectsSearchAndAI,
            isDuckAIAvailable: personalizationManager.isDuckAIEnabled
        ),
        addressBarPositionStore: addressBarPositionStore,
        searchExperienceProvider: onboardingSearchExperienceProvider,
        defaultBrowserManager: defaultBrowserManager,
        store: onboardingResumeStepStore,
        nextStepsItems: nextStepsItems,
        tutorialSettings: tutorialSettings,
        openDefaultBrowserSettings: { [systemSettingsPiPTutorialManager] in
            systemSettingsPiPTutorialManager.playPiPTutorialAndNavigateTo(destination: .defaultBrowser)
        }
    )

    private var pendingOnboardingIntroActions: (() -> Void)?

    convenience init(pixelReporter: LinearOnboardingPixelReporting,
                     systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging,
                     daxDialogsManager: ContextualDaxDialogDisabling,
                     restorePromptHandler: OnboardingRestorePromptHandling,
                     onboardingManager: OnboardingManaging,
                     personalizationManager: OnboardingPersonalizationManaging,
                     tryVPNFollowUpProvider: OnboardingTryVPNFollowUpProviding,
                     nextStepsItems: NextStepsItemsVisibility,
                     onboardingResumeStepStore: (any KeyedStoring<OnboardingStoringKeys>)? = nil) {
        let defaultBrowserInfoStore = DefaultBrowserInfoStore()
        let defaultBrowserEventMapper = DefaultBrowserPromptManagerDebugPixelHandler()
        let onboardingSearchExperienceProvider = OnboardingSearchExperience()
        let featureFlagger = AppDependencyProvider.shared.featureFlagger
        let tutorialSettings = DefaultTutorialSettings()
        self.init(
            defaultBrowserManager: DefaultBrowserManager(defaultBrowserInfoStore: defaultBrowserInfoStore,
                                                         defaultBrowserEventMapper: defaultBrowserEventMapper, defaultBrowserChecker: SystemCheckDefaultBrowserService(application: UIApplication.shared)),
            contextualDaxDialogs: daxDialogsManager,
            pixelReporter: pixelReporter,
            onboardingManager: onboardingManager,
            systemSettingsPiPTutorialManager: systemSettingsPiPTutorialManager,
            currentOnboardingStep: onboardingManager.onboardingSteps.first ?? .introDialog(isReturningUser: false),
            onboardingSearchExperienceProvider: onboardingSearchExperienceProvider,
            appIconProvider: { AppIconManager.shared.appIcon },
            addressBarPositionStore: AppUserDefaults(),
            featureFlagger: featureFlagger,
            restorePromptHandler: restorePromptHandler,
            tutorialSettings: tutorialSettings,
            contentProvider: OnboardingIntroContentProvider(
                flowType: onboardingManager.currentOnboardingFlow,
                featureFlagger: featureFlagger,
                downloadReasonProvider: { onboardingManager.currentDownloadReason },
                isVPNDownloadReasonAvailable: { onboardingManager.isVPNDownloadReasonAvailable },
                onboardingSourceProvider: { tutorialSettings.onboardingSource }
            ),
            personalizationManager: personalizationManager,
            aiModelsPrefetcher: OnboardingAIModelsPrefetcher(
                service: OnboardingAIChatModelsFetcher(service: AIChatModelsService()),
                fallback: OnboardingAIModelsFallback(remoteSettings: {
                    ContentBlocking.shared.privacyConfigurationManager.privacyConfig.settings(for: .iOSBrowserConfig)
                })
            ),
            tryVPNFollowUpProvider: tryVPNFollowUpProvider,
            nextStepsItems: nextStepsItems,
            onboardingResumeStepStore: onboardingResumeStepStore
        )
    }

    init(
        defaultBrowserManager: DefaultBrowserManaging,
        contextualDaxDialogs: ContextualDaxDialogDisabling,
        pixelReporter: LinearOnboardingPixelReporting,
        onboardingManager: OnboardingManaging,
        systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging,
        currentOnboardingStep: OnboardingIntroStep,
        onboardingSearchExperienceProvider: OnboardingSearchExperienceProvider,
        appIconProvider: @escaping () -> AppIcon,
        addressBarPositionStore: AddressBarPositionManaging,
        featureFlagger: FeatureFlagger,
        restorePromptHandler: OnboardingRestorePromptHandling,
        tutorialSettings: TutorialSettings,
        contentProvider: OnboardingIntroContentProviding,
        personalizationManager: OnboardingPersonalizationManaging,
        aiModelsPrefetcher: OnboardingAIModelsPrefetching,
        tryVPNFollowUpProvider: OnboardingTryVPNFollowUpProviding,
        nextStepsItems: NextStepsItemsVisibility,
        onboardingResumeStepStore: (any KeyedStoring<OnboardingStoringKeys>)? = nil,
        quickSetupExperimentMetrics: OnboardingQuickSetupExperimentMetrics = .live,
        isIphone: Bool = UIDevice.current.userInterfaceIdiom == .phone
    ) {
        self.defaultBrowserManager = defaultBrowserManager
        self.contextualDaxDialogs = contextualDaxDialogs
        self.pixelReporter = pixelReporter
        self.onboardingManager = onboardingManager
        self.systemSettingsPiPTutorialManager = systemSettingsPiPTutorialManager
        self.onboardingSearchExperienceProvider = onboardingSearchExperienceProvider
        self.appIconProvider = appIconProvider
        self.addressBarPositionStore = addressBarPositionStore
        self.featureFlagger = featureFlagger
        self.restorePromptHandler = restorePromptHandler
        self.tutorialSettings = tutorialSettings
        self.contentProvider = contentProvider
        self.personalizationManager = personalizationManager
        self.aiModelsPrefetcher = aiModelsPrefetcher
        self.tryVPNFollowUpProvider = tryVPNFollowUpProvider
        self.isIphone = isIphone
        self.nextStepsItems = nextStepsItems
        self.quickSetupExperimentMetrics = quickSetupExperimentMetrics
        self.onboardingResumeStepStore = if let onboardingResumeStepStore { onboardingResumeStepStore } else { UserDefaults.app.keyedStoring() }

        introSteps = onboardingManager.onboardingSteps
        state = .landing(contentProvider.landingContent)
        currentIntroStep = currentOnboardingStep
        restorePendingOnboardingStepIfNeeded()
    }

    func onAppear() {
        makeInitialViewState()
    }

    func startOnboardingAction(isResumingOnboarding: Bool = false) {
        if isResumingOnboarding {
            pixelReporter.measureResumeOnboardingCTAAction()
        } else {
            pixelReporter.measureStartOnboardingCTAAction()
            enrollInDownloadReasonVPNExperimentIfNeeded()
        }
        // Also runs on Skip → Resume, which starts from the intro too.
        applyDownloadReasonFromInstallSourceIfNeeded()
        makeNextViewState()
    }

    func skipOnboardingAction() {
        pixelReporter.measureSkipOnboardingCTAAction()
    }

    func skipOnboardingPresented() {
        pixelReporter.measureSkipOnboardingScreenImpression()
    }

    func confirmSkipOnboardingAction() {
        pixelReporter.measureConfirmSkipOnboardingCTAAction()
        onboardingSearchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoice(enable: true)
        tutorialSettings.hasSkippedOnboarding = true
        OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
        contextualDaxDialogs.disableContextualDaxDialogs()
        onCompletingOnboardingIntro?()
    }

    /// Determines where a returning user is routed from the intro dialog. Call only on the tap: it enrolls the device in the experiment.
    func returningUserIntroRouting() -> ReturningUserIntroRouting {
        ReturningUserIntroRouting(cohort: featureFlagger.resolveCohort(for: FeatureFlag.onboardingReinstallerQuickSetup))
    }

    /// Replaces the default tutorial steps with the Quick Setup step.
    func showQuickSetupAction() {
        guard case .renderable(.introDialog) = currentIntroStep,
              let introIndex = introSteps.firstIndex(of: currentIntroStep) else { return }
        introSteps.replaceSubrange((introIndex + 1)..., with: [.quickSetup])
        makeNextViewState()
    }

    func continueAfterRestoreAction() {
        switch returningUserIntroRouting() {
        case .quickSetup:
            pixelReporter.measureStartOnboardingCTAAction()
            showQuickSetupAction()
        case .legacy:
            startOnboardingAction(isResumingOnboarding: false)
        }
    }

    func confirmQuickSetupAction() {
        let selection = quickSetupViewModel.startBrowsingSelection
        pixelReporter.measureQuickSetupStartBrowsing(selection)
        quickSetupExperimentMetrics.recordStartBrowsing(isDefaultBrowser: selection.setAsDefault == .on)
        onboardingSearchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoice(enable: quickSetupViewModel.enablesAIChatSearchInput)
        tutorialSettings.hasSkippedOnboarding = true
        OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
        contextualDaxDialogs.disableContextualDaxDialogs()
        completeOnboardingIntro()
    }

    func setDefaultBrowserAction() {
        pixelReporter.measureChooseBrowserCTAAction()
        systemSettingsPiPTutorialManager.playPiPTutorialAndNavigateTo(destination: .defaultBrowser)
        makeNextViewState()
    }

    func cancelSetDefaultBrowserAction() {
        pixelReporter.measureSetDefaultBrowserSkipped()
        makeNextViewState()
    }

    func aiIntroAction() {
        pixelReporter.measureAiIntroCTAAction()
        makeNextViewState()
    }

    func addToDockContinueAction(isShowingAddToDockTutorial: Bool) {
        makeNextViewState()

        if isShowingAddToDockTutorial {
            pixelReporter.measureAddToDockTutorialDismissCTAAction()
        } else {
            pixelReporter.measureAddToDockPromoDismissCTAAction()
        }
    }

    func addToDockShowTutorialAction() {
        pixelReporter.measureAddToDockPromoShowTutorialCTAAction()
    }

    func appIconPickerContinueAction() {
        pixelReporter.measureChooseAppIconColor(appIconProvider())
        makeNextViewState()
    }

    func selectAddressBarPositionAction() {
        pixelReporter.measureChooseAddressBarPosition(addressBarPositionStore.currentAddressBarPosition)
        makeNextViewState()
    }

    func selectSearchExperienceAction() {
        if onboardingSearchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding {
            pixelReporter.measureChooseAIChat()
            insertDuckAIQuerySelectionStepIfNeeded()
        } else {
            pixelReporter.measureChooseSearchOnly()
        }
        makeNextViewState()
    }

    /// Handles the user's answer on the Download Screen: persists the reason, splices in the
    /// resulting steps, and advances. Called from the Download Screen's primary CTA.
    func selectDownloadReasonAction(_ reason: OnboardingDownloadReason) {
        // Only valid on the Download Screen. A repeated tap is expected and benign (after the first
        // tap we've already advanced past `.downloadReasonSelection`), so short-circuit the whole
        // action — otherwise we'd advance a second time and skip a step.
        guard currentIntroStep == .downloadReasonSelection else { return }

        postDownloadSelectionPersonalizationSetup(for: reason)

        pixelReporter.measureDownloadReasonSelection(reason)
        let remainingSteps = onboardingManager.selectDownloadReason(reason)
        if let currentStepIndex = introSteps.firstIndex(of: currentIntroStep) {
            introSteps.insert(contentsOf: remainingSteps, at: currentStepIndex + 1)
        }

        makeNextViewState()
    }

    // NA Experiment: per-step actions for the reason-tailored screens.
    func aiSearchSettingsContinueAction() {
        pixelReporter.measureAISearchSettingsSelection(
            searchAssistEnabled: personalizationManager.isSearchAssistEnabled,
            aiGeneratedImagesEnabled: !personalizationManager.areAIGeneratedImagesHidden
        )
        makeNextViewState()
    }

    func aiModelContinueAction() {
        // Report the model's provider (e.g. "openai") rather than the specific model id — coarser and
        // more privacy-preserving.
        let selectedModelID = personalizationManager.selectedAIChatModelID
        let provider = aiModelsPrefetcher.resolvedModel.models.first { $0.id == selectedModelID }?.provider
        pixelReporter.measureAIModelSelection(model: provider?.rawValue ?? "unknown")
        makeNextViewState()
    }

    func toggleInputModeContinueAction(opensWithAIChat: Bool) {
        personalizationManager.setNewTabOpensWithAIChat(opensWithAIChat)
        pixelReporter.measureToggleInputModeSelection(openNewTabsWithAIChat: personalizationManager.doesNewTabOpenWithAIChat)
        makeNextViewState()
    }

    func keepDuckAIContinueAction(shouldKeep: Bool) {
        personalizationManager.setDuckAIEnabled(shouldKeep)
        onboardingSearchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoice(enable: shouldKeep)
        pixelReporter.measureKeepDuckAISelection(shouldKeep: shouldKeep)

        makeNextViewState()
    }

    /// Presents the subscription paywall, then moves on to the follow-up step once it's dismissed.
    /// - Parameter transition: Runs the step change, e.g. inside the view's content transition.
    func tryVPNAction(transition: @escaping (_ advance: @escaping () -> Void) -> Void = { $0() }) {
        guard currentIntroStep == .tryVPN else { return }
        pixelReporter.measureTryVPNAction()
        guard let onTryVPNFromOnboarding else {
            makeNextViewState()
            return
        }
        onTryVPNFromOnboarding { [weak self] in
            Task { [weak self] in
                await self?.tryVPNFollowUpProvider.refreshVPNAccess()
                guard self?.currentIntroStep == .tryVPN else { return }
                transition { [weak self] in
                    guard let self, self.currentIntroStep == .tryVPN else { return }
                    self.makeNextViewState()
                }
            }
        }
    }

    func skipTryVPNAction() {
        guard currentIntroStep == .tryVPN else { return }
        pixelReporter.measureSkipTryVPNAction()
        // They declined the offer, so don't wait on a pending subscription check.
        tryVPNFollowUpProvider.cancelVPNAccessCheck()
        makeNextViewState()
    }

    /// "Next" (the VPN is on) or "Skip" (it's off) on the Turn on VPN step after Try VPN.
    func vpnActivationContinueAction(isVPNOn: Bool) {
        guard currentIntroStep == .tryVPNFollowUp else { return }
        pixelReporter.measureVPNActivationContinue(isVPNOn: isVPNOn)
        makeNextViewState()
    }

    /// Turning on the VPN failed on the Turn on VPN step after Try VPN.
    func vpnActivationFailedAction(reason: OnboardingSharedPixelEvent.VPNActivationEvent.FailureReason) {
        guard currentIntroStep == .tryVPNFollowUp else { return }
        pixelReporter.measureVPNActivationFailed(reason)
    }

    /// The button on the "If you change your mind" step after Try VPN.
    func subscriptionReminderContinueAction() {
        guard currentIntroStep == .tryVPNFollowUp else { return }
        pixelReporter.measureSubscriptionReminderContinue()
        makeNextViewState()
    }

    func adBlockingContinueAction() {
        pixelReporter.measureAdBlockingSelection(
            youTubeAdBlockingEnabled: personalizationManager.isYouTubeAdBlockingEnabled,
            cookiePopUpProtectionEnabled: personalizationManager.isCookiePopUpProtectionEnabled,
            popUpsWithoutOptOutsEnabled: personalizationManager.isPopUpsWithoutOptOutsEnabled
        )
        makeNextViewState()
    }

    func selectDuckAIQueryAction(selection: DuckAIQueryMode) {
        switch selection {
        case .duckAI:
            pixelReporter.measureDuckAIQueryChooseAIChat()
        case .search:
            pixelReporter.measureDuckAIQueryChooseSearchOnly()
        }
        makeNextViewState()
    }

    func tapped() {
        isSkipped = true
    }

    func openAIChatFromOnboarding(prompt: String?, autoSend: Bool) {
        // Record that the user took the AI route at the Search/Duck.ai junction, so the end-of-journey step
        // shows the standard completion instead of the "Try Duck.ai" nudge (they already tried AI).
        onboardingSearchExperienceProvider.storeDidStartAIChatDuringOnboarding(true)
        // The model picked on the AI model step applies to this onboarding chat only.
        onOpenAIChatFromOnboarding?(prompt, autoSend, personalizationManager.selectedAIChatModelID)
    }

    func searchFromOnboarding(query: String) {
        onSearchFromOnboarding?(query)
    }

    func measureDuckAIQuerySubmission(selection: DuckAIQueryMode, promptSource: DuckAIQueryPromptSource) {
        pixelReporter.measureDuckAIQuerySubmission(
            selection: selection,
            promptSource: promptSource
        )
    }

    func restoreSyncAccountAction() {
        pixelReporter.measureAutoRestoreOnboardingRestoreCTAAction()
        restorePromptHandler.restoreSyncAccount()
        pendingOnboardingIntroActions = { [weak self] in
            self?.contextualDaxDialogs.disableContextualDaxDialogs()
        }
    }

    func restorePromptSkipAction() {
        pixelReporter.measureAutoRestoreOnboardingSkipCTAAction()
    }

    /// Resumes the linear onboarding after the host has finished an interlude.
    ///
    /// Call this once the host's interlude experience completes. The view model will advance to the step immediately after the current interlude in `introSteps`.
    func resumeOnboardingFromInterlude() {
        guard case .interlude = currentIntroStep else {
            assertionFailure("resumeOnboardingFromInterlude() called outside an interlude step (current: \(currentIntroStep))")
            return
        }
        makeNextViewState()
    }

#if DEBUG || ALPHA
    public func overrideOnboardingCompleted() {
        onboardingSearchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoice(enable: true)
        tutorialSettings.hasSkippedOnboarding = true
        contextualDaxDialogs.disableContextualDaxDialogs()
        LaunchOptionsHandler().overrideOnboardingCompleted()
        onCompletingOnboardingIntro?()
    }
#endif
}

// MARK: - Private

private extension OnboardingIntroViewModel {

    func makeInitialViewState() {
        setViewState(introStep: currentIntroStep)
    }

    func setViewState(introStep: OnboardingIntroStep) {
        func stepInfo() -> OnboardingIntroViewState.Intro.StepInfo {
            // Count only steps that appear in the progress indicator (excludes the intro dialog, interludes, and the Download Screen).
            let flowType = onboardingManager.currentOnboardingFlow
            let progressSteps = introSteps.filter { $0.countsTowardProgress(flow: flowType) }

            guard let currentStepIndex = progressSteps.firstIndex(of: introStep) else { return .hidden }

            // currentStep is 1-based (the first counted step shows as 1 / total).
            return OnboardingIntroViewState.Intro.StepInfo(currentStep: currentStepIndex + 1, totalSteps: progressSteps.count)
        }

        func mapToViewState(renderableStep: OnboardingIntroStep.RenderableStep) -> OnboardingIntroViewState {
            switch renderableStep {
            case .introDialog(let isReturningUser):
                return .onboarding(
                    .init(
                        type: .startOnboardingDialog(content: contentProvider.introStepContent, type: introDialogType(isReturningUser: isReturningUser)),
                        step: .hidden
                    )
                )
            case .downloadReasonSelection:
                return .onboarding(
                    .init(
                        type: .downloadReasonDialog(content: contentProvider.downloadReasonContent),
                        step: .hidden
                    )
                )
            // NA Experiment: reason-tailored steps. View bodies/content are built in the UI task.
            case .aiSearchSettingsSelection:
                return .onboarding(
                    .init(
                        type: .aiSearchSettingsDialog(content: contentProvider.aiSearchPersonalizationContent),
                        step: stepInfo()
                    )
                )
            case .aiModelSelection:
                let resolved = aiModelsPrefetcher.resolvedModel
                let persistedId = personalizationManager.selectedAIChatModelID
                let selectedId = resolved.models.contains(where: { $0.id == persistedId }) ? persistedId : resolved.defaultModelId
                return .onboarding(
                    .init(
                        type: .aiModelDialog(
                            content: contentProvider.aiModelPersonalizationContent,
                            options: resolved.models,
                            selectedID: selectedId
                        ),
                        step: stepInfo()
                    )
                )
            case .toggleInputModeSelection:
                return .onboarding(
                    .init(
                        type: .toggleInputModeDialog(content: contentProvider.addressBarToggleModePersonalizationContent),
                        step: stepInfo()
                    )
                )
            case .keepDuckAISelection:
                return .onboarding(
                    .init(
                        type: .keepDuckAIDialog(content: contentProvider.aiChatEnabledPersonalizationContent),
                        step: stepInfo()
                    )
                )
            case .adBlockingPersonalization:
                return .onboarding(
                    .init(
                        type: .adBlockingDialog(content: contentProvider.adBlockingPersonalizationContent),
                        step: stepInfo()
                    )
                )
            case .tryVPN:
                return .onboarding(
                    .init(
                        type: .tryVPNDialog(content: contentProvider.tryVPNContent),
                        step: stepInfo()
                    )
                )
            case .tryVPNFollowUp:
                let type: OnboardingIntroViewState.Intro.IntroType = tryVPNFollowUpProvider.hasVPNAccess == true
                    ? .vpnActivationDialog(content: contentProvider.vpnActivationContent)
                    : .subscriptionReminderDialog(content: contentProvider.subscriptionReminderContent)
                return .onboarding(
                    .init(
                        type: type,
                        step: stepInfo()
                    )
                )
            case .setDefaultBrowser:
                return .onboarding(
                    .init(
                        type: .setDefaultBrowserDialog(content: contentProvider.setDefaultBrowserContent),
                        step: stepInfo()
                    )
                )
            case .aiIntro:
                return .onboarding(
                    .init(
                        type: .aiIntroDialog(content: contentProvider.aiIntroContent),
                        step: stepInfo()
                    )
                )
            case .addToDockPromo:
                return .onboarding(
                    .init(
                        type: .addToDockPromoDialog(content: contentProvider.addToDockContent),
                        step: stepInfo()
                    )
                )
            case .appIconSelection:
                return .onboarding(
                    .init(
                        type: .chooseAppIconDialog(content: contentProvider.appIconColorContent),
                        step: stepInfo()
                    )
                )
            case .addressBarPositionSelection:
                return .onboarding(
                    .init(
                        type: .chooseAddressBarPositionDialog(content: contentProvider.addressBarPositionContent),
                        step: stepInfo()
                    )
                )
            case .searchExperienceSelection:
                return .onboarding(
                    .init(
                        type: .chooseSearchExperienceDialog(content: contentProvider.searchExperienceContent),
                        step: stepInfo()
                    )
                )
            case .quickSetup:
                return .onboarding(
                    .init(
                        type: .quickSetupDialog(content: contentProvider.quickSetupContent),
                        step: .hidden
                    )
                )
            case .duckAIQuerySelection:
                // Duck.ai Tailored flow shows the step counter; the default flow hides it.
                let progressStep: OnboardingIntroViewState.Intro.StepInfo = onboardingManager.currentOnboardingFlow == .duckAI ? stepInfo() : .hidden
                return .onboarding(
                    .init(
                        type: .duckAIQueryDialog(content: contentProvider.duckAIQueryContent),
                        step: progressStep
                    )
                )
            }
        }

        switch introStep {
        case let .interlude(interlude):
            // Interlude steps don't render a view state. They inform the delegate that an interlude is starting.
            // The delegate will resume the onboarding by calling `resumeOnboardingFromInterlude()` when finished.
            onOnboardingInterlude?(interlude)
        case .renderable(.tryVPNFollowUp) where tryVPNFollowUpProvider.hasVPNAccess == nil:
            resolveVPNAccessThenShowTryVPNFollowUp()
        case .renderable(.tryVPN):
            // Check ahead so the follow-up step knows which screen to show.
            Task { [tryVPNFollowUpProvider] in await tryVPNFollowUpProvider.refreshVPNAccess() }
            state = mapToViewState(renderableStep: .tryVPN)
        case let .renderable(renderable):
            state = mapToViewState(renderableStep: renderable)
        }
    }

    /// Used when resuming on the follow-up step, before the subscription has been checked.
    func resolveVPNAccessThenShowTryVPNFollowUp() {
        Task { [weak self] in
            await self?.tryVPNFollowUpProvider.refreshVPNAccess()
            guard let self, self.currentIntroStep == .tryVPNFollowUp else { return }
            self.setViewState(introStep: .tryVPNFollowUp)
        }
    }

    /// Enrolls the user in the VPN download-reason experiment when they start onboarding from the intro.
    func enrollInDownloadReasonVPNExperimentIfNeeded() {
        guard currentIntroStep == introSteps.first else { return }
        onboardingManager.enrollInDownloadReasonVPNExperimentIfNeeded()
    }

    /// Runs the Download Screen setup for a reason preset from the install (the flow has no Download Screen).
    func applyDownloadReasonFromInstallSourceIfNeeded() {
        guard currentIntroStep == introSteps.first,
              !introSteps.contains(.downloadReasonSelection),
              let reason = onboardingManager.currentDownloadReason else { return }
        postDownloadSelectionPersonalizationSetup(for: reason)
    }

    func makeNextViewState() {
        guard let currentStepIndex = introSteps.firstIndex(of: currentIntroStep) else {
            assertionFailure("Onboarding Step index not found.")
            OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
            completeOnboardingIntro()
            return
        }

        // Get next onboarding step index
        let nextStepIndex = currentStepIndex + 1

        // If the flow does not have any step remaining dismiss it
        guard let nextIntroStep = introSteps[safe: nextStepIndex] else {
            if currentIntroStep != .duckAIQuerySelection {
                OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
            }
            completeOnboardingIntro()
            return
        }

        // Otherwise advance to the next onboarding step
        isSkipped = false
        currentIntroStep = nextIntroStep
        persistPendingOnboardingStep(for: currentIntroStep)
        setViewState(introStep: currentIntroStep)
    }

    func completeOnboardingIntro() {
        performPendingOnboardingIntroActions()
        onCompletingOnboardingIntro?()
    }

    func performPendingOnboardingIntroActions() {
        pendingOnboardingIntroActions?()
        pendingOnboardingIntroActions = nil
    }

    func restorePendingOnboardingStepIfNeeded() {
        guard let resumeStep = onboardingResumeStepStore.resumeStep else { return }

        switch resumeStep {
        case .duckAIQuerySelection:
            if !introSteps.contains(.duckAIQuerySelection) {
                let insertIndex = introSteps.firstIndex(of: .searchExperienceSelection).map { $0 + 1 } ?? introSteps.count
                introSteps.insert(.duckAIQuerySelection, at: insertIndex)
            }
            currentIntroStep = .duckAIQuerySelection

        case .downloadReasonSelection where introSteps.contains(.downloadReasonSelection):
            currentIntroStep = .downloadReasonSelection
        case .setDefaultBrowser where introSteps.contains(.setDefaultBrowser):
            currentIntroStep = .setDefaultBrowser
        case .aiIntro where introSteps.contains(.aiIntro):
            currentIntroStep = .aiIntro
        case .addToDockPromo where introSteps.contains(.addToDockPromo):
            currentIntroStep = .addToDockPromo
        case .appIconSelection where introSteps.contains(.appIconSelection):
            currentIntroStep = .appIconSelection
        case .addressBarPositionSelection where introSteps.contains(.addressBarPositionSelection):
            currentIntroStep = .addressBarPositionSelection
        case .searchExperienceSelection where introSteps.contains(.searchExperienceSelection):
            currentIntroStep = .searchExperienceSelection
        // NA Experiment: reason-tailored steps.
        case .aiSearchSettingsSelection where introSteps.contains(.aiSearchSettingsSelection):
            currentIntroStep = .aiSearchSettingsSelection
        case .aiModelSelection where introSteps.contains(.aiModelSelection):
            currentIntroStep = .aiModelSelection
        case .toggleInputModeSelection where introSteps.contains(.toggleInputModeSelection):
            currentIntroStep = .toggleInputModeSelection
        case .keepDuckAISelection where introSteps.contains(.keepDuckAISelection):
            currentIntroStep = .keepDuckAISelection
        case .adBlockingPersonalization where introSteps.contains(.adBlockingPersonalization):
            currentIntroStep = .adBlockingPersonalization
        case .tryVPN where introSteps.contains(.tryVPN):
            currentIntroStep = .tryVPN
        case .tryVPNFollowUp where introSteps.contains(.tryVPNFollowUp):
            currentIntroStep = .tryVPNFollowUp
        case .duckAIAnswerStep:
            break // handled separately by restorePendingDuckAIAnswerStepIfNeeded in MainViewController
        case .interludeDuckAI where introSteps.contains(.interlude(.duckAI)):
            currentIntroStep = .interlude(.duckAI)
        case .quickSetup where ReturningUserIntroRouting(cohort: featureFlagger.assignedCohort(for: FeatureFlag.onboardingReinstallerQuickSetup)) == .quickSetup:
            introSteps = Array(introSteps.prefix(1)) + [.quickSetup]
            currentIntroStep = .quickSetup

        default:
            // Stored step is not available in the current flow — clear and start from the beginning.
            OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
        }
    }

    func persistPendingOnboardingStep(for step: OnboardingIntroStep) {
        if step == .duckAIQuerySelection {
            onboardingResumeStepStore.resumeDuckAIQueryPrompt = nil
            onboardingResumeStepStore.resumeDuckAIQueryModelID = nil
        }
        onboardingResumeStepStore.resumeStep = step.resumeStep
    }

    func measureScreenImpression() {
        guard let intro = state.intro else { return }
        switch intro.type {
        case .startOnboardingDialog(_, let dialogType):
            pixelReporter.measureOnboardingIntroImpression()
            measureAutoRestorePromptImpressionIfNeeded(dialogType: dialogType)
        case .setDefaultBrowserDialog:
            pixelReporter.measureSetDefaultBrowserImpression()
        case .aiIntroDialog:
            pixelReporter.measureAiIntroImpression()
        case .addToDockPromoDialog:
            pixelReporter.measureAddToDockPromoImpression()
        case .chooseAppIconDialog:
            pixelReporter.measureChooseAppIconImpression()
        case .chooseAddressBarPositionDialog:
            pixelReporter.measureAddressBarPositionSelectionImpression()
        case .chooseSearchExperienceDialog:
            pixelReporter.measureSearchExperienceSelectionImpression()
        case .duckAIQueryDialog:
            pixelReporter.measureDuckAIQuerySelectionImpression()
        case .downloadReasonDialog:
            pixelReporter.measureDownloadReasonImpression()
        case .aiSearchSettingsDialog:
            pixelReporter.measureAISearchSettingsImpression()
        case .aiModelDialog:
            pixelReporter.measureAIModelImpression()
        case .toggleInputModeDialog:
            pixelReporter.measureToggleInputModeImpression()
        case .keepDuckAIDialog:
            pixelReporter.measureKeepDuckAIImpression()
        case .adBlockingDialog:
            pixelReporter.measureAdBlockingImpression()
        case .tryVPNDialog:
            pixelReporter.measureTryVPNImpression()
        case .vpnActivationDialog:
            pixelReporter.measureVPNActivationImpression()
        case .subscriptionReminderDialog:
            pixelReporter.measureSubscriptionReminderImpression()
        case .quickSetupDialog:
            pixelReporter.measureQuickSetupImpression()
        }
    }

    func insertDuckAIQuerySelectionStepIfNeeded() {
        guard let currentStepIndex = introSteps.firstIndex(of: currentIntroStep),
              onboardingManager.currentOnboardingFlow == .default,
              !introSteps.contains(.duckAIQuerySelection) else {
            return
        }
        introSteps.insert(.duckAIQuerySelection, at: currentStepIndex + 1)
    }

    func introDialogType(isReturningUser: Bool) -> OnboardingIntroViewState.Intro.IntroDialogType {
        guard isReturningUser else {
            return .default
        }
        // Restore-data prompt is suppressed in the Duck.ai tailored flow.
        guard onboardingManager.currentOnboardingFlow != .duckAI else {
            // Fire a pixel to measure the volume of re‑installers who previously synced their device and would normally see the restore-data flow but instead experience the CPP onboarding (honouring the CPP install context).
            // Consider deleting this pixel ini the future if the information is no longer needed
            if restorePromptHandler.isEligibleForRestorePrompt() {
                PixelKit.fire(Pixel.Event.onboardingSyncAutoRestoreUserFromDuckAiFlow, frequency: .dailyAndCount)
            }
            return .skipTutorial
        }
        return restorePromptHandler.isEligibleForRestorePrompt() ? .restoreData : .skipTutorial
    }

    func measureAutoRestorePromptImpressionIfNeeded(dialogType: OnboardingIntroViewState.Intro.IntroDialogType) {
        guard dialogType == .restoreData else {
            return
        }
        pixelReporter.measureAutoRestoreOnboardingPromptShown()
    }

    func postDownloadSelectionPersonalizationSetup(for reason: OnboardingDownloadReason) {
        personalizationManager.applyDefaults(for: reason)

        switch reason {
        case .privateAIChat:
            // Users who selected AI Chat reason will have the Toggle Search/AI enabled by default.
            onboardingSearchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoice(enable: true)
            aiModelsPrefetcher.prefetch()
        default:
            break
        }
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
