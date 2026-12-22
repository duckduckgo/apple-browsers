//
//  AIChatImportAction.swift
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

import AIChat
import FeatureFlags_macOS
import Foundation
import PixelKit
import PrivacyConfig

/// Opens Duck.ai's import of chats from other AI assistants. The web team builds the import;
/// every native entry point (the Duck.ai menu item, the Settings row) calls this one action.
protocol AIChatImportOpening {
    /// Whether entry points show themselves.
    var isAvailable: Bool { get }

    /// Opens the import flow in a new selected tab and reports the start from `entryPoint`.
    /// Does nothing when `isAvailable` is `false`.
    @MainActor
    func open(from entryPoint: AIChatImportEntryPoint)
}

struct AIChatImportAction: AIChatImportOpening {

    static let duckAIImportURL = URL(string: "https://duck.ai/import")!

    /// `/import` on the configured Duck.ai host, so debug and custom Duck.ai URLs keep their host.
    /// The configured URL's own path and query (`/chat?duckai=2`) belong to a new chat, not the import.
    /// A duckduckgo.com chat URL (`?ia=chat`) is Duck.ai only through its query, and duckduckgo.com has no `/import`.
    static func importURL(from aiChatURL: URL) -> URL {
        if aiChatURL.isDuckAIURL && !aiChatURL.isStandaloneDuckAIURL { return duckAIImportURL }
        guard var components = URLComponents(url: aiChatURL, resolvingAgainstBaseURL: false) else { return aiChatURL }
        components.path = "/import"
        components.query = nil
        components.fragment = nil
        return components.url ?? aiChatURL
    }

    private let featureFlagger: FeatureFlagger
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private let remoteSettings: AIChatRemoteSettingsProvider
    private let tabOpener: AIChatTabOpening
    private let pixelFiring: PixelFiring?

    init(featureFlagger: FeatureFlagger,
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
         remoteSettings: AIChatRemoteSettingsProvider = AIChatRemoteSettings(),
         tabOpener: AIChatTabOpening,
         pixelFiring: PixelFiring? = PixelKit.shared) {
        self.featureFlagger = featureFlagger
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.remoteSettings = remoteSettings
        self.tabOpener = tabOpener
        self.pixelFiring = pixelFiring
    }

    var isAvailable: Bool {
        featureFlagger.isFeatureOn(.aiChatImport) && aiChatMenuConfiguration.shouldDisplayAnyAIChatFeature
    }

    @MainActor
    func open(from entryPoint: AIChatImportEntryPoint) {
        guard isAvailable else { return }
        tabOpener.openAIChatTab(with: .url(Self.importURL(from: remoteSettings.aiChatURL)), behavior: .newTab(selected: true))
        pixelFiring?.fire(AIChatImportPixel.importStarted(entryPoint: entryPoint), frequency: .dailyAndCount)
    }
}
