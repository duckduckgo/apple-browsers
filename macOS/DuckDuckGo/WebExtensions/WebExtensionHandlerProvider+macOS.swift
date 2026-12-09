//
//  WebExtensionHandlerProvider+macOS.swift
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

import AppKit
import EventHub
import PrivacyConfig
import WebExtensions
import WebKit

@available(macOS 15.4, *)
final class WebExtensionHandlerProvider: WebExtensionHandlerProviding {

    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let autoconsentPreferences: AutoconsentPreferencesProviding
    private let autoconsentMessageHandler: MacOSAutoconsentMessageHandlerDelegate
    private let darkReaderExcludedDomainsProvider: DarkReaderExcludedDomainsProviding?
    private let cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring
    private let isAppleSurrogateRedirectionEnabled: @MainActor () -> Bool
    private let adBlockingAvailability: AdBlockingAvailabilityProviding?

    init(
        privacyConfigurationManager: PrivacyConfigurationManaging,
        autoconsentPreferences: AutoconsentPreferencesProviding,
        cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring,
        darkReaderExcludedDomainsProvider: DarkReaderExcludedDomainsProviding? = nil,
        eventHub: EventHubManaging,
        isAppleSurrogateRedirectionEnabled: @escaping @MainActor () -> Bool,
        adBlockingAvailability: AdBlockingAvailabilityProviding? = nil
    ) {
        self.privacyConfigurationManager = privacyConfigurationManager
        self.autoconsentPreferences = autoconsentPreferences
        self.cpmMessagingHealthMonitor = cpmMessagingHealthMonitor
        self.autoconsentMessageHandler = MacOSAutoconsentMessageHandlerDelegate(eventHub: eventHub)
        self.darkReaderExcludedDomainsProvider = darkReaderExcludedDomainsProvider
        self.isAppleSurrogateRedirectionEnabled = isAppleSurrogateRedirectionEnabled
        self.adBlockingAvailability = adBlockingAvailability
    }

    func makeHandlers(for context: WKWebExtensionContext) -> [WebExtensionMessageHandler] {
        switch context.duckDuckGoWebExtensionType {
        case .embedded:
            return [
                AutoconsentWebExtensionMessageHandler(
                    privacyConfigurationManager: privacyConfigurationManager,
                    autoconsentPreferences: autoconsentPreferences,
                    cpmMessagingHealthMonitor: cpmMessagingHealthMonitor,
                    delegate: autoconsentMessageHandler,
                    isAppleSurrogateRedirectionEnabled: isAppleSurrogateRedirectionEnabled
                ),
                UserAllowlistWebExtensionMessageHandler(privacyConfigurationManager: privacyConfigurationManager),
            ]
        case .darkReader:
            guard let provider = darkReaderExcludedDomainsProvider else { return [] }
            return [DarkReaderWebExtensionMessageHandler(excludedDomainsProvider: provider)]
        case .adBlockingExtension:
            guard let adBlockingAvailability else { return [] }
            return [AdBlockingStateWebExtensionMessageHandler(adBlockingAvailability: adBlockingAvailability)]
        default:
            return []
        }
    }
}
