//
//  WebExtensionFeatureFlagHandler.swift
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
import Common
import FoundationExtensions
import Foundation

/// Handles feature flag changes for web extensions.
///
/// When the embedded extension feature flag is disabled, only embedded extensions are uninstalled.
/// When enabled, it calls the provided callback for installation.
///
/// When the ad blocking extension feature flag is disabled, the ad blocking extension is uninstalled.
/// When enabled, it calls the provided callback for installation.
///
/// When the web scriptlets feature flag is disabled, the web scriptlets extension is uninstalled.
/// When enabled, it calls the provided callback for installation.
///
/// When the ad blocking defaults rollout flag flips in either direction, the change callback is
/// invoked so the host can re-sync embedded extensions — this flag controls the default user
/// preference (not a kill switch), so both transitions just trigger reconciliation rather than a
/// targeted install or uninstall.
@available(macOS 15.4, iOS 18.4, *)
public final class WebExtensionFeatureFlagHandler {

    private var embeddedExtensionCancellable: AnyCancellable?
    private var adBlockingExtensionCancellable: AnyCancellable?
    private var adBlockingDefaultsCancellable: AnyCancellable?
    private var webScriptletsCancellable: AnyCancellable?
    private let webExtensionManagerProvider: () -> WebExtensionManaging?
    private let onEmbeddedExtensionFlagEnabled: (() async -> Void)?
    private let onAdBlockingExtensionFlagEnabled: (() async -> Void)?
    private let onAdBlockingDefaultsFlagChanged: (() async -> Void)?
    private let onWebScriptletsFlagEnabled: (() async -> Void)?

    private var isEmbeddedExtensionFlagEnabled = false
    private var isAdBlockingExtensionFlagEnabled = false
    private var isWebScriptletsFlagEnabled = false
    private var embeddedExtensionEnableTask: Task<Void, Never>?
    private var adBlockingExtensionEnableTask: Task<Void, Never>?
    private var adBlockingDefaultsChangedTask: Task<Void, Never>?
    private var webScriptletsEnableTask: Task<Void, Never>?

    /// Creates a feature flag handler.
    /// - Parameters:
    ///   - webExtensionManagerProvider: A closure that returns the current web extension manager. Called when uninstalling extensions.
    ///   - embeddedExtensionFlagPublisher: A publisher that emits `true` when the embedded extension feature is enabled.
    ///   - adBlockingExtensionFlagPublisher: A publisher that emits `true` when the ad blocking extension feature is enabled.
    ///   - adBlockingDefaultsFlagPublisher: A publisher that emits the current value of the ad
    ///     blocking defaults rollout flag whenever it changes. Both transitions trigger the change
    ///     callback because this flag drives the default user preference, not extension lifecycle.
    ///   - webScriptletsFlagPublisher: A publisher that emits `true` when the web scriptlets feature is enabled.
    ///   - onEmbeddedExtensionFlagEnabled: Callback invoked when the embedded extension feature flag is enabled. Use this to sync/install embedded extensions.
    ///   - onAdBlockingExtensionFlagEnabled: Callback invoked when the ad blocking extension feature flag is enabled. Use this to sync/install the ad blocking extension.
    ///   - onAdBlockingDefaultsFlagChanged: Callback invoked when the ad blocking defaults rollout
    ///     flag flips in either direction. Use this to re-sync embedded extensions so users with no
    ///     stored YouTube Ad Block preference pick up the new default mid-session.
    ///   - onWebScriptletsFlagEnabled: Callback invoked when the web scriptlets feature flag is enabled. Use this to sync/install the web scriptlets extension.
    public init(webExtensionManagerProvider: @escaping () -> WebExtensionManaging?,
                embeddedExtensionFlagPublisher: AnyPublisher<Bool, Never>? = nil,
                adBlockingExtensionFlagPublisher: AnyPublisher<Bool, Never>? = nil,
                adBlockingDefaultsFlagPublisher: AnyPublisher<Bool, Never>? = nil,
                webScriptletsFlagPublisher: AnyPublisher<Bool, Never>? = nil,
                onEmbeddedExtensionFlagEnabled: (() async -> Void)? = nil,
                onAdBlockingExtensionFlagEnabled: (() async -> Void)? = nil,
                onAdBlockingDefaultsFlagChanged: (() async -> Void)? = nil,
                onWebScriptletsFlagEnabled: (() async -> Void)? = nil) {
        self.webExtensionManagerProvider = webExtensionManagerProvider
        self.onEmbeddedExtensionFlagEnabled = onEmbeddedExtensionFlagEnabled
        self.onAdBlockingExtensionFlagEnabled = onAdBlockingExtensionFlagEnabled
        self.onAdBlockingDefaultsFlagChanged = onAdBlockingDefaultsFlagChanged
        self.onWebScriptletsFlagEnabled = onWebScriptletsFlagEnabled
        subscribeToEmbeddedExtensionFlagChanges(embeddedExtensionFlagPublisher)
        subscribeToAdBlockingExtensionFlagChanges(adBlockingExtensionFlagPublisher)
        subscribeToAdBlockingDefaultsFlagChanges(adBlockingDefaultsFlagPublisher)
        subscribeToWebScriptletsFlagChanges(webScriptletsFlagPublisher)
    }

    private func subscribeToEmbeddedExtensionFlagChanges(_ publisher: AnyPublisher<Bool, Never>?) {
        guard let publisher else { return }

        embeddedExtensionCancellable = publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                Task { @MainActor in
                    if enabled {
                        self?.handleEmbeddedExtensionFlagEnabled()
                    } else {
                        self?.handleEmbeddedExtensionFlagDisabled()
                    }
                }
            }
    }

    @MainActor
    private func handleEmbeddedExtensionFlagEnabled() {
        guard let onEmbeddedExtensionFlagEnabled else { return }
        isEmbeddedExtensionFlagEnabled = true
        embeddedExtensionEnableTask?.cancel()
        embeddedExtensionEnableTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, self?.isEmbeddedExtensionFlagEnabled == true else { return }
            await onEmbeddedExtensionFlagEnabled()
        }
    }

    @MainActor
    private func handleEmbeddedExtensionFlagDisabled() {
        isEmbeddedExtensionFlagEnabled = false
        embeddedExtensionEnableTask?.cancel()
        embeddedExtensionEnableTask = nil
        webExtensionManagerProvider()?.uninstallEmbeddedExtension(type: .embedded)
    }

    private func subscribeToAdBlockingExtensionFlagChanges(_ publisher: AnyPublisher<Bool, Never>?) {
        guard let publisher else { return }

        adBlockingExtensionCancellable = publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                Task { @MainActor in
                    if enabled {
                        self?.handleAdBlockingExtensionFlagEnabled()
                    } else {
                        self?.handleAdBlockingExtensionFlagDisabled()
                    }
                }
            }
    }

    @MainActor
    private func handleAdBlockingExtensionFlagEnabled() {
        guard let onAdBlockingExtensionFlagEnabled else { return }
        isAdBlockingExtensionFlagEnabled = true
        adBlockingExtensionEnableTask?.cancel()
        adBlockingExtensionEnableTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, self?.isAdBlockingExtensionFlagEnabled == true else { return }
            await onAdBlockingExtensionFlagEnabled()
        }
    }

    @MainActor
    private func handleAdBlockingExtensionFlagDisabled() {
        isAdBlockingExtensionFlagEnabled = false
        adBlockingExtensionEnableTask?.cancel()
        adBlockingExtensionEnableTask = nil
        webExtensionManagerProvider()?.uninstallEmbeddedExtension(type: .adBlockingExtension)
    }

    private func subscribeToWebScriptletsFlagChanges(_ publisher: AnyPublisher<Bool, Never>?) {
        guard let publisher else { return }

        webScriptletsCancellable = publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                Task { @MainActor in
                    if enabled {
                        self?.handleWebScriptletsFlagEnabled()
                    } else {
                        self?.handleWebScriptletsFlagDisabled()
                    }
                }
            }
    }

    @MainActor
    private func handleWebScriptletsFlagEnabled() {
        guard let onWebScriptletsFlagEnabled else { return }
        isWebScriptletsFlagEnabled = true
        webScriptletsEnableTask?.cancel()
        webScriptletsEnableTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, self?.isWebScriptletsFlagEnabled == true else { return }
            await onWebScriptletsFlagEnabled()
        }
    }

    @MainActor
    private func handleWebScriptletsFlagDisabled() {
        isWebScriptletsFlagEnabled = false
        webScriptletsEnableTask?.cancel()
        webScriptletsEnableTask = nil
        webExtensionManagerProvider()?.uninstallEmbeddedExtension(type: .webScriptlets)
    }

    private func subscribeToAdBlockingDefaultsFlagChanges(_ publisher: AnyPublisher<Bool, Never>?) {
        guard let publisher else { return }

        adBlockingDefaultsCancellable = publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.handleAdBlockingDefaultsFlagChanged()
                }
            }
    }

    @MainActor
    private func handleAdBlockingDefaultsFlagChanged() {
        guard let onAdBlockingDefaultsFlagChanged else { return }
        adBlockingDefaultsChangedTask?.cancel()
        adBlockingDefaultsChangedTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            await onAdBlockingDefaultsFlagChanged()
        }
    }
}
