//
//  OnboardingAIModelsPrefetcher.swift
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

// MARK: - Model

public enum OnboardingAIProvider: String, CaseIterable, Sendable {
    case anthropic
    case openai
    case tinfoil

    /// Maps a model from the `/models` API or the fallback config to the provider shown in the picker.
    /// `tinfoil` serves more than one model family, and the picker offers only its Gemma models.
    public init?(modelId: String, provider: String) {
        guard let provider = OnboardingAIProvider(rawValue: provider) else { return nil }
        if provider == .tinfoil, !modelId.localizedCaseInsensitiveContains("gemma") { return nil }
        self = provider
    }
}

public struct OnboardingAIModelOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let provider: OnboardingAIProvider
    public let modelShortName: String?

    public init(id: String, provider: OnboardingAIProvider, modelShortName: String?) {
        self.id = id
        self.provider = provider
        self.modelShortName = modelShortName
    }
}

public struct OnboardingAIModelResponse: Equatable, Sendable {
    public let models: [OnboardingAIModelOption]
    public let defaultModelId: String?

    public init(models: [OnboardingAIModelOption], defaultModelId: String?) {
        self.models = models
        self.defaultModelId = defaultModelId
    }
}

/// A model from the AI Chat `/models` API, reduced to what the onboarding picker needs.
public struct OnboardingRemoteAIModel: Equatable {
    public let id: String
    public let provider: String
    public let modelShortName: String?
    public let hasAccess: Bool

    public init(id: String, provider: String, modelShortName: String?, hasAccess: Bool) {
        self.id = id
        self.provider = provider
        self.modelShortName = modelShortName
        self.hasAccess = hasAccess
    }
}

/// Fetches the models from the AI Chat `/models` API. Each app adapts its models service to this.
@MainActor
public protocol OnboardingAIModelsFetching {
    func fetchModels() async throws -> [OnboardingRemoteAIModel]
}

// MARK: - Prefetcher

@MainActor
public protocol OnboardingAIModelsPrefetching {
    var resolvedModel: OnboardingAIModelResponse { get }

    /// The models a finished fetch returned, `nil` until one succeeds. Unlike `resolvedModel`, never the fallback list.
    var fetchedModel: OnboardingAIModelResponse? { get }

    @discardableResult
    func prefetch() -> Task<Void, Never>
}

/// Fetches the AI models ahead of the picker step so its options are ready when the view appears
/// (avoids a loading state and the bubble resize that comes with late-arriving content).
///
/// `prefetch()` is kicked off when the user picks the `.privateAIChat` reason — a couple of screens
/// before the model step — and the result is read synchronously via `resolvedModel`. If the fetch
/// isn't finished (or failed), `resolvedModel` returns the fallback list, so callers never wait.
@MainActor
public final class OnboardingAIModelsPrefetcher: OnboardingAIModelsPrefetching {
    // The service to fetch the AI Chat models from
    private let service: OnboardingAIModelsFetching
    // The fallback providing AI models in case the service fails
    private let fallback: OnboardingAIModelsFallbackProviding
    // Resolve the AI Chat Models according to the Onboarding requirements
    private let resolver: ([OnboardingRemoteAIModel]) -> OnboardingAIModelResponse

    // The current in-flight fetch, if any. Calls while one is running share it instead of starting another
    private var inFlight: Task<Void, Never>?

    // The mapped result, computed once when the fetch completes.
    private var resolved: OnboardingAIModelResponse?

    public var resolvedModel: OnboardingAIModelResponse {
        resolved ?? fallback.aiModels
    }

    public private(set) var fetchedModel: OnboardingAIModelResponse?

    public init(
        service: OnboardingAIModelsFetching,
        fallback: OnboardingAIModelsFallbackProviding = OnboardingAIModelsFallback(),
        resolver: @escaping ([OnboardingRemoteAIModel]) -> OnboardingAIModelResponse = OnboardingAIModelsResolver.resolve
    ) {
        self.service = service
        self.fallback = fallback
        self.resolver = resolver
    }

    /// Prefetch the AI Models shown in the Onboarding flow. If the fetch fails, the fallback list is used instead.
    ///
    /// Fire-and-forget in production — the result is read synchronously via `resolvedModel`. The
    /// `Task` is returned only so tests can `await` completion before asserting.
    ///
    /// - Returns: The in-flight prefetch `Task`.
    @discardableResult
    public func prefetch() -> Task<Void, Never> {
        if let inFlight { return inFlight }

        let task = Task { [weak self, service] in
            guard let self else { return }
            defer { self.inFlight = nil }
            do {
                let apiModels = try await service.fetchModels()
                let resolved = self.resolver(apiModels)
                // If the fetch resolves to zero usable models, fall back.
                self.resolved = resolved.models.isEmpty ? self.fallback.aiModels : resolved
                self.fetchedModel = resolved
            } catch {
                self.resolved = self.fallback.aiModels
            }
        }
        inFlight = task
        return task
    }
}

// MARK: - Private

public enum OnboardingAIModelsResolver {

    /// Maps raw models to options (accessible only, one per provider in first-appearance order) and
    /// picks the default (OpenAI, falling back to the first available).
    public static func resolve(from models: [OnboardingRemoteAIModel]) -> OnboardingAIModelResponse {
        let aiModels = models
            .filter(\.hasAccess)
            .compactMap(OnboardingAIModelOption.init)

        // Keep the first model per provider, preserving the order providers first appear in the API response.
        var seenProviders = Set<OnboardingAIProvider>()
        let modelsToReturn = aiModels.filter { seenProviders.insert($0.provider).inserted }

        // Prefer the OpenAI model as default, otherwise the first model shown (display order)
        let defaultProviderId = modelsToReturn.first { $0.provider == .openai }?.id ?? modelsToReturn.first?.id

        return OnboardingAIModelResponse(models: modelsToReturn, defaultModelId: defaultProviderId)
    }

}

// MARK: - OnboardingAIModelOption + OnboardingRemoteAIModel

extension OnboardingAIModelOption {

    init?(_ value: OnboardingRemoteAIModel) {
        guard let provider = OnboardingAIProvider(modelId: value.id, provider: value.provider) else { return nil }
        self.init(id: value.id, provider: provider, modelShortName: value.modelShortName)
    }

}
