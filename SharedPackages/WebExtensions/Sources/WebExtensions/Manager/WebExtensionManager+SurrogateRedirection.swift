//
//  WebExtensionManager+SurrogateRedirection.swift
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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
import os.log

/// Names shared with the embedded extension's `SurrogateRedirectionSetting` component.
public enum SurrogateRedirectionSync {
    /// The native messaging feature the subscription belongs to.
    public static let featureName = "trackerProtection"
    /// The subscription event native sends, with `enabled`, when surrogate redirection turns on or off.
    public static let changedSubscriptionName = "onSurrogateRedirectionChanged"
}

/// Follows whether the embedded extension serves surrogates instead of content-scope-scripts and the content
/// blocker. Calls `onChange` on the main actor with the current value, then each time it changes.
@MainActor
public final class SurrogateRedirectionObserver {

    public private(set) var isEnabled: Bool
    private var cancellable: AnyCancellable?

    /// - Parameters:
    ///   - changes: Fires when the answer of `isEnabled` may have changed.
    ///   - isEnabled: The app's check for surrogate redirection.
    ///   - onChange: Called with the initial value, and with each new value.
    public init(changes: AnyPublisher<Void, Never>,
                isEnabled: @escaping @MainActor () -> Bool,
                onChange: @escaping @MainActor (Bool) -> Void) {
        self.isEnabled = isEnabled()
        onChange(self.isEnabled)
        cancellable = changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    let newValue = isEnabled()
                    guard newValue != self.isEnabled else { return }
                    self.isEnabled = newValue
                    onChange(newValue)
                }
            }
    }
}

@available(macOS 15.4, iOS 18.4, *)
extension WebExtensionManager {

    /// Starts following whether surrogate redirection is enabled, telling the embedded extension with
    /// `SurrogateRedirectionSync.changedSubscriptionName` subscription events, and the app with `onChange`.
    ///
    /// The check is re-evaluated when feature flags change and when extensions load or unload, since it requires the
    /// embedded extension to be loaded.
    ///
    /// - Parameters:
    ///   - isEnabled: The app's check for surrogate redirection (`isAppleSurrogateRedirectionEnabled`).
    ///   - featureFlagChanges: Fires when feature flags may have changed.
    ///   - onChange: Called on the main actor with the initial value, and with each new value, e.g. to update content
    ///     blocking rules.
    @MainActor
    public func installSurrogateRedirectionObserver(isEnabled: @escaping @MainActor () -> Bool,
                                                    featureFlagChanges: AnyPublisher<Void, Never>,
                                                    onChange: @escaping @MainActor (Bool) -> Void) {
        guard surrogateRedirectionObserver == nil else { return }
        let loadedExtensionsChanges = NotificationCenter.default
            .publisher(for: .webExtensionsDidChangeLoadedExtensions, object: self)
            .map { _ in () }
        surrogateRedirectionObserver = SurrogateRedirectionObserver(
            changes: featureFlagChanges.merge(with: loadedExtensionsChanges).eraseToAnyPublisher(),
            isEnabled: isEnabled
        ) { [weak self] enabled in
            Logger.webExtensions.debug("🔀 Surrogate redirection \(enabled ? "enabled" : "disabled", privacy: .public)")
            self?.sendSubscriptionEvent(WebExtensionSubscriptionEvent(
                featureName: SurrogateRedirectionSync.featureName,
                subscriptionName: SurrogateRedirectionSync.changedSubscriptionName,
                params: ["enabled": enabled]
            ))
            onChange(enabled)
        }
    }
}
