//
//  DataClearingSettingsViewModel.swift
//  DuckDuckGo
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

import AppExtensionTelemetry
import Foundation
import SwiftUI
import AppTelemetry
import AIChat
import PixelKit
import PrivacyConfig
import FeatureFlags_iOS

@MainActor
protocol DataClearingSettingsViewModelDelegate: AnyObject {
    func navigateToFireproofSites()
    func navigateToAutoClearData()
    func presentFireConfirmation(from sourceRect: CGRect)
}

@MainActor
final class DataClearingSettingsViewModel: ObservableObject {
    
    // MARK: - Observers
    
    private var appDataClearingObserver: Any?
    
    // MARK: - Dependencies

    private let appSettings: AppSettings
    private let aiChatSettings: AIChatSettingsProvider
    private let animator: FireButtonAnimator
    private let fireproofing: Fireproofing
    private let featureFlagger: FeatureFlagger
    private let pixelFiring: PixelFiring?
    private let source: DataClearingPixels.SettingsSource
    
    // MARK: - Delegate
    
    weak var delegate: DataClearingSettingsViewModelDelegate?
        
    // MARK: - Published State
    
    @Published private var fireButtonAnimation: FireButtonAnimationType
    @Published private var autoclearDataEnabled: Bool = false
    @Published private var fireproofedSitesCount: Int = 0
    
    // MARK: - Elements Visibility
    
    var showAIChatsToggle: Bool {
        return aiChatSettings.isAIChatEnabled
    }
    
    // MARK: - Elements Content

    var clearDataButtonTitle: String {
        UserText.settingsDeleteTabsAndData
    }
    
    var aiChatsToggleTitle: String {
        featureFlagger.isFeatureOn(.fireSheetSettingsButton)
            ? UserText.settingsDeleteAllIncludesDuckAIChats
            : UserText.settingsDeleteDuckAIChats
    }

    var aiChatsToggleFooter: String {
        featureFlagger.isFeatureOn(.fireSheetSettingsButton)
            ? UserText.settingsDeleteAllIncludesDuckAIChatsFooter
            : UserText.settingsClearAIChatHistoryFooter
    }
    
    var fireproofedSitesTitle: String {
        UserText.settingsFireproofedSites
    }
    
    var fireproofedSitesSubtitle: String? {
        UserText.settingsFireproofedSitesSubtitle(withCount: fireproofedSitesCount)
    }
    
    var autoClearTitle: String {
        UserText.settingsAutomaticallyDeleteData
    }
    
    var autoClearAccessibilityLabel: String {
        autoclearDataEnabled
        ? UserText.autoClearAccessoryOn
        : UserText.autoClearAccessoryOff
    }
    
    // MARK: - Bindings
    
    var fireButtonAnimationBinding: Binding<FireButtonAnimationType> {
        Binding<FireButtonAnimationType>(
            get: { self.fireButtonAnimation },
            set: {
                PixelKit.fire(Pixel.Event.settingsFireButtonSelectorPressed, options: .parameters([PixelParameters.fireAnimation: $0.rawValue]))
                self.appSettings.currentFireButtonAnimation = $0
                self.fireButtonAnimation = $0
                NotificationCenter.default.post(name: AppUserDefaults.Notifications.currentFireButtonAnimationChange, object: self)
                self.animator.animate {
                    // no op
                } onTransitionCompleted: {
                    // no op
                } completion: {
                    // no op
                }
            }
        )
    }
    
    // MARK: - Initialization
    
    init(appSettings: AppSettings = AppDependencyProvider.shared.appSettings,
         aiChatSettings: AIChatSettingsProvider,
         fireproofing: Fireproofing,
         featureFlagger: FeatureFlagger,
         pixelFiring: PixelFiring? = PixelKit.shared,
         source: DataClearingPixels.SettingsSource,
         delegate: DataClearingSettingsViewModelDelegate) {
        self.featureFlagger = featureFlagger
        self.pixelFiring = pixelFiring
        self.source = source
        self.appSettings = appSettings
        self.aiChatSettings = aiChatSettings
        self.animator = FireButtonAnimator(appSettings: appSettings)
        self.fireButtonAnimation = appSettings.currentFireButtonAnimation
        self.fireproofing = fireproofing
        self.delegate = delegate
        refreshFireproofedSitesCount()
        updateAutoclearDataEnabled()
        setupObserver()
    }
    
    deinit {
        if let token = appDataClearingObserver {
            NotificationCenter.default.removeObserver(token)
        }
        appDataClearingObserver = nil
    }
    
    // MARK: - Actions
    
    func openFireproofSites() {
        pixelFiring?.fire(DataClearingPixels.fireproofSitesOpened(source: source), frequency: .dailyAndCount)
        delegate?.navigateToFireproofSites()
    }

    /// Wraps the Duck.ai chats toggle's binding so each change is counted.
    func aiChatsToggleBinding(_ binding: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { binding.wrappedValue },
            set: { [pixelFiring, source] isOn in
                guard isOn != binding.wrappedValue else { return }
                binding.wrappedValue = isOn
                pixelFiring?.fire(DataClearingPixels.aiChatsToggled(enabled: isOn, source: source), frequency: .dailyAndCount)
            }
        )
    }
    
    func openAutoClearData() {
        delegate?.navigateToAutoClearData()
    }
    
    func presentFireConfirmation(from sourceRect: CGRect) {
        PixelKit.fire(Pixel.Event.forgetAllPressedSettings,
                      frequency: .dailyAndStandard)
        delegate?.presentFireConfirmation(from: sourceRect)
    }
    
    func refreshFireproofedSitesCount() {
        fireproofedSitesCount = fireproofing.allowedDomains.count
    }
    
    
    // MARK: - Private Helpers
    
    private func setupObserver() {
        appDataClearingObserver = NotificationCenter.default.addObserver(forName: AppUserDefaults.Notifications.appDataClearingUpdated,
                                                                         object: nil,
                                                                         queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.updateAutoclearDataEnabled()
            }
        }
    }
    
    private func updateAutoclearDataEnabled() {
        autoclearDataEnabled = !appSettings.autoClearAction.isEmpty
    }
}
