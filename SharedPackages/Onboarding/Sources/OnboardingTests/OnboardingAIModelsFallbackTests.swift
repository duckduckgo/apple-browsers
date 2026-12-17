//
//  OnboardingAIModelsFallbackTests.swift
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

import Foundation
import PrivacyConfig
import Testing
@testable import Onboarding

@Suite("Onboarding - AI Models Fallback")
struct OnboardingAIModelsFallbackTests {

    // The baked last-resort list, restated independently so a change to it is caught here.
    private enum BakedDefault {
        static let ids = ["gpt-5.4-nano", "claude-haiku-4-5", "tinfoil/gemma4-31b"]
        static let providers: [OnboardingAIProvider] = [.openai, .anthropic, .tinfoil]
        static let defaultModelId = "gpt-5.4-nano"
    }

    // Distinct from the baked default so we can tell the config was actually used.
    static let supportedAIModelsJSON = """
        { "defaultModelId": "config-openai", "models": [{"id": "config-openai", "provider": "openai", "modelShortName": "Config GPT"}, {"id": "config-claude", "provider": "anthropic", "modelShortName": "Config Claude"}] }
        """

    static let modelsWithUnsupportedProviderJSON = """
    { "defaultModelId": "o", "models": [{"id": "o", "provider": "openai", "modelShortName": "O"}, {"id": "t", "provider": "tinfoil", "modelShortName": "T"}] }
    """

    static let modelsWithAllUnsupportedProviderJSON = """
    { "defaultModelId": "o", "models": [{"id": "t0", "provider": "tinfoil", "modelShortName": "T0"}, {"id": "t1", "provider": "tinfoil", "modelShortName": "T1"}] }
    """

    private func makeSUT(settingsJSON: String?) -> OnboardingAIModelsFallback {
        var settings: [String: Any] = [:]
        if let settingsJSON, let value = try? JSONSerialization.jsonObject(with: Data(settingsJSON.utf8), options: .fragmentsAllowed) {
            settings["onboardingAIModelsFallback"] = value
        }
        return OnboardingAIModelsFallback(remoteSettings: { settings })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check valid config settings are decoded and used", .timeLimit(.minutes(1)))
    func validConfigIsUsed() {
        // GIVEN
        let sut = makeSUT(settingsJSON: Self.supportedAIModelsJSON)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == ["config-openai", "config-claude"])
        #expect(result.models.map(\.provider) == [.openai, .anthropic])
        #expect(result.defaultModelId == "config-openai")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check config entries with an unsupported provider are dropped, the rest kept", .timeLimit(.minutes(1)))
    func unsupportedProviderIsDropped() {
        // GIVEN
        let sut = makeSUT(settingsJSON: Self.modelsWithUnsupportedProviderJSON)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == ["o"])
        #expect(result.defaultModelId == "o")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check a malformed model entry is dropped, the rest kept", .timeLimit(.minutes(1)))
    func malformedEntryIsDropped() {
        // GIVEN the second entry has a numeric id and the third is missing its provider
        let sut = makeSUT(settingsJSON: """
            { "defaultModelId": "o", "models": [{"id": "o", "provider": "openai"}, {"id": 1, "provider": "anthropic"}, {"id": "m"}] }
            """)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == ["o"])
        #expect(result.defaultModelId == "o")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check a default id not among the kept models falls back to the OpenAI model", .timeLimit(.minutes(1)))
    func unknownDefaultFallsBackToOpenAIModel() {
        // GIVEN the default points at a model dropped for its unsupported provider
        let sut = makeSUT(settingsJSON: """
            { "defaultModelId": "t", "models": [{"id": "c", "provider": "anthropic"}, {"id": "o", "provider": "openai"}, {"id": "t", "provider": "tinfoil"}] }
            """)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == ["c", "o"])
        #expect(result.defaultModelId == "o")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check a default id not among the kept models falls back to the first model when there is no OpenAI model", .timeLimit(.minutes(1)))
    func unknownDefaultWithoutOpenAIFallsBackToFirstModel() {
        // GIVEN no OpenAI model and a default that isn't in the list
        let sut = makeSUT(settingsJSON: """
            { "defaultModelId": "missing", "models": [{"id": "c", "provider": "anthropic"}, {"id": "tinfoil/gemma4-31b", "provider": "tinfoil"}] }
            """)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == ["c", "tinfoil/gemma4-31b"])
        #expect(result.defaultModelId == "c")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check settings that are not an object fall back to the baked default", .timeLimit(.minutes(1)))
    func malformedConfigFallsBackToBaked() {
        // GIVEN
        let sut = makeSUT(settingsJSON: #""not-an-object""#)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == BakedDefault.ids)
        #expect(result.models.map(\.provider) == BakedDefault.providers)
        #expect(result.defaultModelId == BakedDefault.defaultModelId)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check settings whose models are not an array fall back to the baked default", .timeLimit(.minutes(1)))
    func malformedModelsFallsBackToBaked() {
        // GIVEN models encoded as a string instead of an array
        let sut = makeSUT(settingsJSON: #"{ "defaultModelId": "x", "models": "[{\"id\":\"x\",\"provider\":\"openai\"}]" }"#)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == BakedDefault.ids)
        #expect(result.models.map(\.provider) == BakedDefault.providers)
        #expect(result.defaultModelId == BakedDefault.defaultModelId)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Absent config settings fall back to the baked default", .timeLimit(.minutes(1)))
    func absentConfigFallsBackToBaked() {
        // GIVEN
        let sut = makeSUT(settingsJSON: nil)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == BakedDefault.ids)
        #expect(result.models.map(\.provider) == BakedDefault.providers)
        #expect(result.defaultModelId == BakedDefault.defaultModelId)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check the remote config entry is parsed into the fallback models", .timeLimit(.minutes(1)))
    func remoteConfigEntryIsParsed() throws {
        // GIVEN the iOSBrowserConfig settings as shipped in the remote privacy config
        let configJSON = """
        {
            "features": {
                "iOSBrowserConfig": {
                    "state": "enabled",
                    "exceptions": [],
                    "settings": {
                        "onboardingAIModelsFallback": {
                            "defaultModelId": "gpt-5.4-nano",
                            "models": [
                                { "id": "gpt-5.4-nano", "provider": "openai", "modelShortName": "5.4-nano" },
                                { "id": "claude-haiku-4-5", "provider": "anthropic", "modelShortName": "Haiku 4.5" },
                                { "id": "tinfoil/gemma4-31b", "provider": "tinfoil", "modelShortName": "Gemma" }
                            ]
                        }
                    },
                    "features": {}
                }
            },
            "unprotectedTemporary": []
        }
        """
        let configData = try PrivacyConfigurationData(data: Data(configJSON.utf8))
        let settings = try #require(configData.features[PrivacyFeature.iOSBrowserConfig.rawValue]?.settings)
        let sut = OnboardingAIModelsFallback(remoteSettings: { settings })

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == ["gpt-5.4-nano", "claude-haiku-4-5", "tinfoil/gemma4-31b"])
        #expect(result.models.map(\.provider) == [.openai, .anthropic, .tinfoil])
        #expect(result.models.map(\.modelShortName) == ["5.4-nano", "Haiku 4.5", "Gemma"])
        #expect(result.defaultModelId == "gpt-5.4-nano")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check a remote config change after creation is picked up on the next read", .timeLimit(.minutes(1)))
    func remoteSettingsChangeIsPickedUp() throws {
        // GIVEN no remote settings when the fallback is created
        var settings: [String: Any] = [:]
        let sut = OnboardingAIModelsFallback(remoteSettings: { settings })
        #expect(sut.aiModels.models.map(\.id) == BakedDefault.ids)

        // WHEN the remote config arrives
        let value = try JSONSerialization.jsonObject(with: Data(Self.supportedAIModelsJSON.utf8))
        settings["onboardingAIModelsFallback"] = value

        // THEN
        #expect(sut.aiModels.models.map(\.id) == ["config-openai", "config-claude"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check config entries with all unsupported providers fallback to last resort", .timeLimit(.minutes(1)))
    func allUnsupportedProviderFallbackToLastResort() {
        // GIVEN
        let sut = makeSUT(settingsJSON: Self.modelsWithAllUnsupportedProviderJSON)

        // WHEN
        let result = sut.aiModels

        // THEN
        #expect(result.models.map(\.id) == BakedDefault.ids)
        #expect(result.models.map(\.provider) == BakedDefault.providers)
        #expect(result.defaultModelId == BakedDefault.defaultModelId)
    }
}
