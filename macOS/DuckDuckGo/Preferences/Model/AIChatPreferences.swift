//
//  AIChatPreferences.swift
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

import AIChat
import AppKit
import Combine
import CombineExtensions
import Foundation
import PixelKit
import PrivacyConfig
import SERPSettings
import SwiftUI

final class AIChatPreferences: ObservableObject {

    private var storage: AIChatPreferencesStorage
    private var cancellables = Set<AnyCancellable>()
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private var windowControllersManager: WindowControllersManagerProtocol
    private let featureFlagger: FeatureFlagger
    private let duckAIChromeButtonsVisibilityManager: DuckAIChromeButtonsVisibilityManaging
    let promptBarPreferences: PromptBarPreferences
    private let localModelService: AIChatLocalModelService?
    private let confirmLocalModelTurnOn: @MainActor () async -> Bool
    private let selectionToolsPixels: SelectionToolsInstrumentation
    private var localModelAvailabilityCancellable: AnyCancellable?
    // Lazy: built on first use, not during early/transient inits when the store isn't ready yet.
    private lazy var serpSettings: SERPSettingsProviding = SERPSettingsProvider()
    /// A provider, since the app delegate creates the handler after these preferences.
    private let duckAiNativeStorageHandler: () -> DuckAiNativeStorageHandling?
    lazy var duckAiSettingsStore = DuckAiSettingsStore(
        storage: duckAiNativeStorageHandler(),
        isNativeStorageEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.aiChatNativeStorage) })
    lazy var duckAiSettings = DuckAiSettingsModel(
        store: duckAiSettingsStore,
        deleteAllChats: { [windowControllersManager] in
            await AIChatMenu.Actions.deleteAllChats(historyCleaner: NSApp.delegateTyped.aiChatHistoryCleaner,
                                                    windowControllersManager: windowControllersManager,
                                                    aiChatSyncCleaner: NSApp.delegateTyped.aiChatSyncCleaner)
        })

    init(storage: AIChatPreferencesStorage = DefaultAIChatPreferencesStorage(),
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable = Application.appDelegate.aiChatMenuConfiguration,
         windowControllersManager: WindowControllersManagerProtocol = Application.appDelegate.windowControllersManager,
         featureFlagger: FeatureFlagger = Application.appDelegate.featureFlagger,
         duckAIChromeButtonsVisibilityManager: DuckAIChromeButtonsVisibilityManaging = LocalDuckAIChromeButtonsVisibilityManager(),
         promptBarPreferences: PromptBarPreferences = Application.appDelegate.promptBarPreferences,
         localModelService: AIChatLocalModelService? = nil,
         confirmLocalModelTurnOn: @escaping @MainActor () async -> Bool = { NSAlert.turnOnLocalModelConfirmation().runModal() == .OK },
         selectionToolsPixels: SelectionToolsInstrumentation = SelectionToolsPixels(),
         duckAiNativeStorageHandler: @escaping () -> DuckAiNativeStorageHandling? = { Application.appDelegate.duckAiNativeStorageHandler }) {
        self.storage = storage
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.windowControllersManager = windowControllersManager
        self.featureFlagger = featureFlagger
        self.duckAIChromeButtonsVisibilityManager = duckAIChromeButtonsVisibilityManager
        self.promptBarPreferences = promptBarPreferences
        self.localModelService = localModelService
        self.confirmLocalModelTurnOn = confirmLocalModelTurnOn
        self.selectionToolsPixels = selectionToolsPixels
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        pageSummariesModel = storage.pageSummariesModel

        isAIFeaturesEnabled = storage.isAIFeaturesEnabled
        showShortcutOnNewTabPage = storage.showShortcutOnNewTabPage
        showShortcutInApplicationMenu = storage.showShortcutInApplicationMenu
        showShortcutInAddressBarWhenTyping = storage.showShortcutInAddressBarWhenTyping
        showShortcutInAddressBar = storage.showShortcutInAddressBar
        openAIChatInSidebar = storage.openAIChatInSidebar
        shouldAutomaticallySendPageContext = storage.shouldAutomaticallySendPageContext
        showSearchAndDuckAIToggle = storage.showSearchAndDuckAIToggle
        showSelectionTools = storage.showSelectionTools
        showSelectionToolsExpanded = storage.showSelectionToolsExpanded
        showDuckAIButtonInTabBar = !duckAIChromeButtonsVisibilityManager.isHidden(.duckAI)
        showSidebarButtonInTabBar = !duckAIChromeButtonsVisibilityManager.isHidden(.sidebar)

        subscribeToShowInApplicationMenuSettingsChanges()
        subscribeToDuckAIChromeButtonsVisibilityChanges()
        subscribeToSERPSettingsChanges()
    }

    /// Apple Intelligence can be turned on or off in System Settings while the pane is open, and the
    /// downloadable model's download moves on. Called by the pane, because the service lives on the
    /// main actor and this init may not.
    @MainActor
    func observeLocalModelAvailability() {
        guard localModelAvailabilityCancellable == nil else { return }
        localModelAvailabilityCancellable = localModelService?.changesPublisher
            // A download reports progress for every megabyte; the row doesn't need more than a few updates a second.
            .throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    // Refresh the Search Assist / Hide AI Images pickers when the SERP changes them on the web side.
    private func subscribeToSERPSettingsChanges() {
        NotificationCenter.default.publisher(for: .serpSettingsDidReceiveWebUpdate)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func subscribeToShowInApplicationMenuSettingsChanges() {
        storage.pageSummariesModelPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.pageSummariesModel, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.isAIFeaturesEnabledPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.isAIFeaturesEnabled, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.showShortcutOnNewTabPagePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.showShortcutOnNewTabPage, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.showShortcutInApplicationMenuPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.showShortcutInApplicationMenu, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.showShortcutInAddressBarPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.showShortcutInAddressBar, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.showShortcutInAddressBarWhenTypingPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.showShortcutInAddressBarWhenTyping, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.openAIChatInSidebarPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.openAIChatInSidebar, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.showSearchAndDuckAITogglePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.showSearchAndDuckAIToggle, onWeaklyHeld: self)
            .store(in: &cancellables)

        // "Always hide selection tools" on the toolbar turns the setting off while the pane may be open.
        storage.showSelectionToolsPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.showSelectionTools, onWeaklyHeld: self)
            .store(in: &cancellables)

        storage.showSelectionToolsExpandedPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.showSelectionToolsExpanded, onWeaklyHeld: self)
            .store(in: &cancellables)
    }

    // Options visibility

    var shouldShowAIFeatures: Bool {
        aiChatMenuConfiguration.shouldDisplayAnyAIChatFeature
    }

    // Read on each render so a flag change shows the next time the pane appears.
    var isNativeSettingsLayout: Bool {
        featureFlagger.isFeatureOn(.aiChatNativeSettings)
    }

    var shouldShowSelectionToolsToggles: Bool {
        featureFlagger.isFeatureOn(.aiChatSelectionTools) && shouldShowAIFeatures
    }

    var shouldShowPageContextToggle: Bool {
        featureFlagger.isFeatureOn(.aiChatPageContext) && !featureFlagger.isFeatureOn(.aiChatPageContextAutoAttach)
    }

    var shouldShowNewTabPageToggle: Bool {
        featureFlagger.isFeatureOn(.newTabPageOmnibar)
    }

    /// Where Apple Intelligence is ready, or where the downloadable model can run instead.
    @MainActor
    var shouldShowLocalModelAccess: Bool {
        guard let localModelService, featureFlagger.isFeatureOn(.aiChatLocalModels),
              let state = localModelService.currentState else { return false }
        return state != .unsupported
    }

    @MainActor
    var localModelName: String {
        localModelService?.model.name ?? ""
    }

    /// The downloadable model's install state, or nil when Settings shows Apple Intelligence.
    @MainActor
    var downloadableModelState: AIChatLocalModelInstallState? {
        guard let localModelService, localModelService.activeEngineKind == .llama else { return nil }
        return localModelService.installer?.state
    }

    @MainActor
    var downloadableModelBytes: Int64 {
        localModelService?.installer?.spec.bytes ?? 0
    }

    @MainActor
    func installDownloadableModel() {
        localModelService?.installDownloadableModel(source: .settings)
    }

    @MainActor
    func cancelDownloadableModelInstall() {
        localModelService?.cancelDownloadableModelInstall(source: .settings)
    }

    @MainActor
    func uninstallDownloadableModel() {
        localModelService?.uninstallDownloadableModel(source: .settings)
    }

    var isLocalModelOn: Bool {
        pageSummariesModel == .appleIntelligence
    }

    @MainActor
    func turnOnLocalModel() async {
        guard await confirmLocalModelTurnOn() else { return }
        selectLocalModel(.appleIntelligence)
    }

    @MainActor
    func turnOffLocalModel() {
        selectLocalModel(.duckAI)
    }

    /// The service saves the choice and sends the pixel. Setting the property as well keeps the pane
    /// from waiting for the store's publisher; the store ignores the repeated value.
    @MainActor
    private func selectLocalModel(_ model: AIChatPageSummariesModel) {
        localModelService?.select(model, source: .settings)
        pageSummariesModel = model
    }

    var shouldShowTabBarButtonVisibilityOptions: Bool {
        featureFlagger.isFeatureOn(.aiChatChromeSidebar)
    }

    /// Single "Ask Duck.ai" menu pill: hides the separate sidebar-button option and rewords a few labels.
    var isMenuButtonLayout: Bool {
        shouldShowTabBarButtonVisibilityOptions && featureFlagger.isFeatureOn(.aiChatChromeMenuButton)
    }

    /// The separate "Show sidebar button" option only applies to the two-part split control.
    var shouldShowSidebarButtonVisibilityOption: Bool {
        shouldShowTabBarButtonVisibilityOptions && !isMenuButtonLayout
    }

    var automaticallySendPageContentLabel: String {
        isMenuButtonLayout ? UserText.aiChatAutomaticallySendPageContentWhenNavigatingToggle : UserText.aiChatAutomaticallySendPageContentToggle
    }

    var isPageContextToggleDisabled: Bool {
        if shouldShowTabBarButtonVisibilityOptions {
            return false
        }
        return !showShortcutInAddressBar || !openAIChatInSidebar
    }

    // Native SERP AI settings (Search Assist / Hide AI Images), backed by the shared SERP settings store.

    var searchAssistFrequencyBinding: Binding<SearchAssistFrequency> {
        Binding(
            get: { self.serpSettings.searchAssistFrequency },
            set: { newValue in
                guard newValue != self.serpSettings.searchAssistFrequency else { return }
                self.objectWillChange.send()
                self.serpSettings.searchAssistFrequency = newValue
                PixelKit.fire(Self.searchAssistPixel(for: newValue),
                              frequency: .dailyAndCount,
                              includeAppVersionParameter: true)
            }
        )
    }

    var hideAIImagesBinding: Binding<HideAIImagesOption> {
        Binding(
            get: { HideAIImagesOption(hidden: self.serpSettings.hideAIGeneratedImages) },
            set: { newValue in
                guard newValue.hidden != self.serpSettings.hideAIGeneratedImages else { return }
                self.objectWillChange.send()
                self.serpSettings.hideAIGeneratedImages = newValue.hidden
                PixelKit.fire(newValue.hidden ? AIChatPixel.aiFeaturesHideImagesOn : .aiFeaturesHideImagesOff,
                              frequency: .dailyAndCount,
                              includeAppVersionParameter: true)
            }
        )
    }

    // Duck.ai on/off, exposed as a dropdown in the native-controls layout. Fires the global-toggle
    // pixel only on user-driven changes (not external/storage-driven updates to isAIFeaturesEnabled).
    var duckAIEnabledBinding: Binding<Bool> {
        Binding(
            get: { self.isAIFeaturesEnabled },
            set: { newValue in
                guard newValue != self.isAIFeaturesEnabled else { return }
                self.isAIFeaturesEnabled = newValue
                PixelKit.fire(newValue ? AIChatPixel.aiChatSettingsGlobalToggleTurnedOn : .aiChatSettingsGlobalToggleTurnedOff,
                              frequency: .dailyAndCount,
                              includeAppVersionParameter: true)
            }
        )
    }

    // Only the user's change sends the setting pixel: "Always hide selection tools" on the toolbar changes the stored
    // value and sends its own.
    var showSelectionToolsBinding: Binding<Bool> {
        selectionToolsBinding(\.showSelectionTools, setting: .show)
    }

    var showSelectionToolsExpandedBinding: Binding<Bool> {
        selectionToolsBinding(\.showSelectionToolsExpanded, setting: .expanded)
    }

    private func selectionToolsBinding(_ value: ReferenceWritableKeyPath<AIChatPreferences, Bool>, setting: SelectionToolsSetting) -> Binding<Bool> {
        Binding(
            get: { self[keyPath: value] },
            set: { newValue in
                guard newValue != self[keyPath: value] else { return }
                self[keyPath: value] = newValue
                self.selectionToolsPixels.settingChanged(setting, enabled: newValue)
            }
        )
    }

    /// Maps a Search Assist frequency to its value-in-name AI Features pixel.
    private static func searchAssistPixel(for frequency: SearchAssistFrequency) -> AIChatPixel {
        switch frequency {
        case .never: return .aiFeaturesSearchAssistNever
        case .onDemand: return .aiFeaturesSearchAssistOnDemand
        case .sometimes: return .aiFeaturesSearchAssistSometimes
        case .often: return .aiFeaturesSearchAssistOften
        }
    }

    // Duck.ai-only; `isAIFeaturesEnabled` is the legacy name (kept to avoid an app-wide rename).
    private var isDuckAIEnabled: Bool {
        get { isAIFeaturesEnabled }
        set { isAIFeaturesEnabled = newValue }
    }

    var isAllAIDisabled: Bool {
        !isDuckAIEnabled
            && serpSettings.searchAssistFrequency == .never
            && serpSettings.hideAIGeneratedImages
    }

    @MainActor func disableAllAI() {
        objectWillChange.send()
        isDuckAIEnabled = false
        serpSettings.searchAssistFrequency = .never
        serpSettings.hideAIGeneratedImages = true
        PixelKit.fire(AIChatPixel.aiFeaturesDisabled,
                      frequency: .dailyAndCount,
                      includeAppVersionParameter: true)
    }

    // Properties for managing the current state of AI Chat preference options

    @Published var isAIFeaturesEnabled: Bool {
        didSet { storage.isAIFeaturesEnabled = isAIFeaturesEnabled }
    }

    var isAIFeaturesEnabledPublisher: AnyPublisher<Bool, Never> {
        $isAIFeaturesEnabled.eraseToAnyPublisher()
    }

    @Published var showShortcutOnNewTabPage: Bool {
        didSet { storage.showShortcutOnNewTabPage = showShortcutOnNewTabPage }
    }

    @Published var showShortcutInAddressBarWhenTyping: Bool {
        didSet { storage.showShortcutInAddressBarWhenTyping = showShortcutInAddressBarWhenTyping }
    }

    @Published var showShortcutInApplicationMenu: Bool {
        didSet { storage.showShortcutInApplicationMenu = showShortcutInApplicationMenu }
    }

    @Published var showShortcutInAddressBar: Bool {
        didSet { storage.showShortcutInAddressBar = showShortcutInAddressBar }
    }

    @Published var openAIChatInSidebar: Bool {
        didSet { storage.openAIChatInSidebar = openAIChatInSidebar }
    }

    @Published var shouldAutomaticallySendPageContext: Bool {
        didSet { storage.shouldAutomaticallySendPageContext = shouldAutomaticallySendPageContext }
    }

    @Published var pageSummariesModel: AIChatPageSummariesModel {
        didSet { storage.pageSummariesModel = pageSummariesModel }
    }

    @Published var showSearchAndDuckAIToggle: Bool {
        didSet { storage.showSearchAndDuckAIToggle = showSearchAndDuckAIToggle }
    }

    @Published var showSelectionTools: Bool {
        didSet { storage.showSelectionTools = showSelectionTools }
    }

    @Published var showSelectionToolsExpanded: Bool {
        didSet { storage.showSelectionToolsExpanded = showSelectionToolsExpanded }
    }

    @Published var showDuckAIButtonInTabBar: Bool {
        didSet { duckAIChromeButtonsVisibilityManager.setHidden(!showDuckAIButtonInTabBar, for: .duckAI) }
    }

    @Published var showSidebarButtonInTabBar: Bool {
        didSet { duckAIChromeButtonsVisibilityManager.setHidden(!showSidebarButtonInTabBar, for: .sidebar) }
    }

    @MainActor func openLearnMoreLink() {
        windowControllersManager.show(url: URL.aiChatApproachToAI, source: .ui, newTab: true, selected: true)
    }

    @MainActor func openAIChatLink() {
        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.settings)
        NSApp.delegateTyped.aiChatTabOpener.openNewAIChat(in: .currentTab)
    }

    /// The Duck.ai help pages until a Local Models page exists.
    @MainActor func openLocalModelLearnMore() {
        windowControllersManager.show(url: URL.aiChatHelpPages, source: .ui, newTab: true, selected: true)
    }

    @MainActor func openApproximateLocationLearnMore() {
        windowControllersManager.show(url: URL.aiChatApproximateLocationLearnMore, source: .ui, newTab: true, selected: true)
    }

    @MainActor func openSharedChatsLearnMore() {
        windowControllersManager.show(url: URL.aiChatSharingChatsHelp, source: .ui, newTab: true, selected: true)
    }

    @MainActor func openHideAIGeneratedImagesLearnMore() {
        windowControllersManager.show(url: URL.hideAIGeneratedImagesLearnMore, source: .ui, newTab: true, selected: true)
    }

    /// Opens duck.ai in a new tab and triggers the Duck.ai Settings modal once the page
    /// has wired up its message subscriptions.
    @MainActor func openDuckAiSettings() {
        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.settings)
        NSApp.delegateTyped.aiChatTabOpener.openAIChatTab(with: .openSettings, behavior: .newTab(selected: true))
    }

    @MainActor func openDuckAiSharedLinks() {
        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.settings)
        NSApp.delegateTyped.aiChatTabOpener.openAIChatTab(with: .sharedLinksSettings, behavior: .newTab(selected: true))
    }

    private func subscribeToDuckAIChromeButtonsVisibilityChanges() {
        NotificationCenter.default.publisher(for: .duckAIChromeButtonsVisibilityChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let shouldShowDuckAIButton = !duckAIChromeButtonsVisibilityManager.isHidden(.duckAI)
                let shouldShowSidebarButton = !duckAIChromeButtonsVisibilityManager.isHidden(.sidebar)

                if showDuckAIButtonInTabBar != shouldShowDuckAIButton {
                    showDuckAIButtonInTabBar = shouldShowDuckAIButton
                }
                if showSidebarButtonInTabBar != shouldShowSidebarButton {
                    showSidebarButtonInTabBar = shouldShowSidebarButton
                }
            }
            .store(in: &cancellables)
    }
}
