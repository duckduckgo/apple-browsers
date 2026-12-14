//
//  OnboardingAIModelsResolverTests.swift
//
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
import Testing
@testable import AIChat

@Suite("Onboarding - AI Models Resolver")
struct OnboardingAIModelsResolverTests {

    private func model(id: String, provider: String, hasAccess: Bool = true, shortName: String? = nil) -> AIChatRemoteModel {
        AIChatRemoteModel(
            id: id,
            name: id,
            modelShortName: shortName,
            provider: provider,
            entityHasAccess: hasAccess,
            supportsImageUpload: false,
            supportedTools: [],
            accessTier: []
        )
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check models the entity has no access to are dropped", .timeLimit(.minutes(1)))
    func dropsInaccessibleModels() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "openai-yes", provider: "openai", hasAccess: true),
            model(id: "anthropic-no", provider: "anthropic", hasAccess: false)
        ])

        // THEN
        #expect(result.models.map(\.id) == ["openai-yes"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check models from unsupported providers are dropped", .timeLimit(.minutes(1)))
    func dropsUnsupportedProviders() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "openai", provider: "openai"),
            model(id: "tinfoil", provider: "tinfoil"),
            model(id: "google", provider: "google")
        ])

        // THEN
        #expect(result.models.map(\.id) == ["openai"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check only the first accessible model per provider is kept, in appearance order", .timeLimit(.minutes(1)))
    func onePerProviderFirstInAppearanceOrder() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "openai-1", provider: "openai"),
            model(id: "openai-2", provider: "openai")
        ])

        // THEN
        #expect(result.models.map(\.id) == ["openai-1"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check only Gemma models are kept from the tinfoil provider", .timeLimit(.minutes(1)))
    func onlyGemmaIsKeptFromTinfoil() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "tinfoil/gpt-oss-120b", provider: "tinfoil"),
            model(id: "tinfoil/gemma4-31b", provider: "tinfoil", shortName: "Gemma")
        ])

        // THEN
        #expect(result.models.map(\.id) == ["tinfoil/gemma4-31b"])
        #expect(result.models.map(\.provider) == [.tinfoil])
        #expect(result.models.map(\.modelShortName) == ["Gemma"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check Mistral models are dropped", .timeLimit(.minutes(1)))
    func mistralIsDropped() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "openai", provider: "openai"),
            model(id: "mistral-small-2603", provider: "mistral")
        ])

        // THEN
        #expect(result.models.map(\.id) == ["openai"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check providers are returned in the API (first-appearance) order", .timeLimit(.minutes(1)))
    func ordersByProviderAppearanceOrder() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "tinfoil/gemma4-31b", provider: "tinfoil"),
            model(id: "openai", provider: "openai"),
            model(id: "anthropic", provider: "anthropic")
        ])

        // THEN the order matches the input, not a fixed provider order
        #expect(result.models.map(\.provider) == [.tinfoil, .openai, .anthropic])
        #expect(result.models.map(\.id) == ["tinfoil/gemma4-31b", "openai", "anthropic"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check default is the OpenAI model when present", .timeLimit(.minutes(1)))
    func defaultIsOpenAIWhenPresent() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "anthropic", provider: "anthropic"),
            model(id: "openai", provider: "openai"),
            model(id: "tinfoil/gemma4-31b", provider: "tinfoil")
        ])

        // THEN
        #expect(result.defaultModelId == "openai")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check default falls back to the first model shown when OpenAI is absent", .timeLimit(.minutes(1)))
    func defaultFallsBackToFirstShownWhenNoOpenAI() {
        // WHEN
        let result = OnboardingAIModelsResolver.resolve(from: [
            model(id: "tinfoil/gemma4-31b", provider: "tinfoil"),
            model(id: "anthropic", provider: "anthropic")
        ])

        // THEN default is the first model in API (first-appearance) order.
        #expect(result.defaultModelId == "tinfoil/gemma4-31b")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check empty input yields no models and no default", .timeLimit(.minutes(1)))
    func emptyInput() {
        let result = OnboardingAIModelsResolver.resolve(from: [])

        #expect(result.models.isEmpty)
        #expect(result.defaultModelId == nil)
    }
}
