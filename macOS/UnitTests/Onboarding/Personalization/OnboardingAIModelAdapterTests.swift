//
//  OnboardingAIModelAdapterTests.swift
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

import Onboarding
import Testing
@_spi(Testing) import Persistence
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Onboarding personalization – AI model")
struct OnboardingAIModelAdapterTests {

    private let store = MockKeyValueStore()
    private let prefetcher = StubOnboardingAIModelsPrefetcher()

    private func makeSUT() -> OnboardingAIModelAdapter {
        OnboardingAIModelAdapter(storage: store.keyedStoring(), aiModelsPrefetcher: { [prefetcher] in prefetcher })
    }

    @available(macOS 13, *)
    @Test("The picked model is read back by a new adapter, named after its provider", .timeLimit(.minutes(1)))
    func pickedModelSurvivesARelaunch() {
        makeSUT().selectedAIModel = OnboardingAIModel(id: "claude-sonnet", name: "Claude")

        #expect(makeSUT().selectedAIModel == OnboardingAIModel(id: "claude-sonnet", name: "Claude"))
    }

    @available(macOS 13, *)
    @Test("A picked model the list no longer has is kept", .timeLimit(.minutes(1)))
    func modelMissingFromTheListIsKept() {
        makeSUT().selectedAIModel = OnboardingAIModel(id: "claude-retired", name: "Claude")

        #expect(makeSUT().selectedAIModel?.id == "claude-retired")
    }

    @available(macOS 13, *)
    @Test("Clearing the model forgets it after a relaunch", .timeLimit(.minutes(1)))
    func clearedModelStaysCleared() {
        let sut = makeSUT()
        sut.selectedAIModel = OnboardingAIModel(id: "claude-sonnet", name: "Claude")

        sut.selectedAIModel = nil

        #expect(makeSUT().selectedAIModel == nil)
    }

    @available(macOS 13, *)
    @Test("Reset Onboarding removing the key forgets the model", .timeLimit(.minutes(1)))
    func removingTheKeyForgetsTheModel() {
        let sut = makeSUT()
        sut.selectedAIModel = OnboardingAIModel(id: "claude-sonnet", name: "Claude")

        store.removeObject(forKey: UserDefaultsKeys.onboardingAIModel.rawValue)

        #expect(sut.selectedAIModel == nil)
    }
}

@MainActor
private final class StubOnboardingAIModelsPrefetcher: OnboardingAIModelsPrefetching {
    let resolvedModel = OnboardingAIModelResponse(models: [
        OnboardingAIModelOption(id: "claude-sonnet", provider: .anthropic, modelShortName: "Sonnet"),
        OnboardingAIModelOption(id: "gpt-4o-mini", provider: .openai, modelShortName: "4o-mini"),
    ], defaultModelId: "gpt-4o-mini")
    let fetchedModel: OnboardingAIModelResponse? = nil

    func prefetch() -> Task<Void, Never> { Task {} }
}
