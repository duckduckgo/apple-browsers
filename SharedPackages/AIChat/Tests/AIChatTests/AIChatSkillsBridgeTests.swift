//
//  AIChatSkillsBridgeTests.swift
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
import Testing
@testable import AIChat

@MainActor
struct AIChatSkillsBridgeTests {

    // MARK: - Message names

    @available(iOS 16, macOS 13, *)
    @Test("The skills messages use the slash names Duck.ai sends", .timeLimit(.minutes(1)))
    func messageNames() {
        #expect(AIChatUserScriptMessages(rawValue: "skills/list") == .skillsList)
        #expect(AIChatUserScriptMessages(rawValue: "userSkills/list") == .userSkillsList)
        #expect(AIChatUserScriptMessages.skillsListChanged.rawValue == "notifications/skills/list_changed")
    }

    // MARK: - skills/list

    @available(iOS 16, macOS 13, *)
    @Test("A skill with every field set is sent with all of them, and without its body", .timeLimit(.minutes(1)))
    func fullDescriptor() throws {
        let skill = AIChatSkill(name: "Translate-Page", label: "Translate", description: "Translates the page", icon: "translate",
                                order: 3, scope: .page, jsonLdType: ["Article"], ogType: ["article"], domain: ["example.com"],
                                fallbackOnly: true, disableModelInvocation: true, condition: .differentLanguage,
                                prompt: "Translate into {language}.")

        let json = try encoded(AIChatSkillsListResponse(publishing: [skill]))

        #expect(json == """
        {"skills":[{"description":"Translates the page","disableModelInvocation":true,"duckai":{"condition":"differentLanguage",\
        "domain":["example.com"],"fallbackOnly":true,"icon":"translate","jsonLdType":["Article"],"label":"Translate",\
        "ogType":["article"],"order":3,"scope":"page"},"name":"translate-page"}]}
        """)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Empty lists, false flags and missing optionals are left out", .timeLimit(.minutes(1)))
    func omissions() throws {
        let skill = AIChatSkill(name: "explain-selection", label: "Explain", order: 1, scope: .selection, prompt: "Explain it.")

        let json = try encoded(AIChatSkillsListResponse(publishing: [skill]))

        #expect(json == #"{"skills":[{"duckai":{"label":"Explain","order":1,"scope":"selection"},"name":"explain-selection"}]}"#)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A condition this build doesn't know is sent as written", .timeLimit(.minutes(1)))
    func unrecognizedCondition() throws {
        let skill = AIChatSkill(name: "page-poem", label: "Poem", order: 1, scope: .page, condition: .unrecognized("isWeekend"), prompt: "Poem.")

        let descriptor = try #require(AIChatSkillsListResponse(publishing: [skill]).skills.first)

        #expect(descriptor.duckai.condition == "isWeekend")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Skills without a duckai block or that fail the publishing rules are left out", .timeLimit(.minutes(1)))
    func listFilters() {
        let skills = [
            AIChatSkill(name: "kept", label: "Kept", order: 1, scope: .page, prompt: "Body."),
            AIChatSkill(name: "model-only", label: "", order: 0, scope: .page, hasPresentation: false, prompt: "Body."),
            AIChatSkill(name: "Bad_Name", label: "Bad", order: 1, scope: .page, prompt: "Body."),
            AIChatSkill(name: "blank", label: "Blank", order: 1, scope: .page, prompt: "  \n"),
            AIChatSkill(name: "change-tone-selection", label: "Tone", order: 1, scope: .selection, prompt: "Make it {tone}.")
        ]

        #expect(AIChatSkillsListResponse(publishing: skills).skills.map(\.name) == ["kept"])
    }

    // MARK: - userSkills/list

    @available(iOS 16, macOS 13, *)
    @Test("Only the user's skills with a short description are listed for the model", .timeLimit(.minutes(1)))
    func userSkillsList() throws {
        let skills = [
            AIChatSkill(name: "Page-Poem", label: "", description: "Writes a poem", order: 0, scope: .page,
                        hasPresentation: false, prompt: "Poem.", origin: .user),
            AIChatSkill(name: "bundled", label: "Bundled", description: "Bundled one", order: 1, scope: .page, prompt: "Body."),
            AIChatSkill(name: "no-description", label: "", order: 0, scope: .page, prompt: "Body.", origin: .user),
            AIChatSkill(name: "blank-description", label: "", description: " ", order: 0, scope: .page, prompt: "Body.", origin: .user),
            AIChatSkill(name: "long-description", label: "", description: String(repeating: "a", count: 513), order: 0, scope: .page,
                        prompt: "Body.", origin: .user),
            AIChatSkill(name: "manual", label: "Manual", description: "Only when asked", order: 1, scope: .page,
                        disableModelInvocation: true, prompt: "Body.", origin: .user)
        ]

        let json = try encoded(AIChatUserSkillsListResponse(publishing: skills))

        #expect(json == """
        {"skills":[{"description":"Writes a poem","disableModelInvocation":false,"name":"page-poem"},\
        {"description":"Only when asked","disableModelInvocation":true,"name":"manual"}]}
        """)
    }

    // MARK: - loadUserSkill

    @available(iOS 16, macOS 13, *)
    @Test("loadUserSkill returns the body with Duck.ai's placeholders left in", .timeLimit(.minutes(1)))
    func loadReturnsBody() async {
        let store = FakeSkillStore(skills: [AIChatSkill(name: "translate-page", label: "Translate", order: 1, scope: .page,
                                                        prompt: "Translate into {language}.")])
        let harness = SkillsInvokerHarness(store: store)

        let response = await harness.call(input: ["name": "translate-page"])

        #expect(response == .success(callId: "call", value: ["name": "translate-page", "content": "Translate into {language}."]))
    }

    @available(iOS 16, macOS 13, *)
    @Test("loadUserSkill answers not_found for a missing or unpublishable skill", .timeLimit(.minutes(1)))
    func loadNotFound() async {
        let store = FakeSkillStore(skills: [AIChatSkill(name: "blank", label: "Blank", order: 1, scope: .page, prompt: " ")])
        let harness = SkillsInvokerHarness(store: store)

        #expect(await harness.call(input: ["name": "missing"]) == .failure(callId: "call", error: .notFound))
        #expect(await harness.call(input: ["name": "blank"]) == .failure(callId: "call", error: .notFound))
    }

    @available(iOS 16, macOS 13, *)
    @Test("loadUserSkill answers invalid_arguments for a name that breaks the naming rules or extra fields",
          .timeLimit(.minutes(1)),
          arguments: [["name": "Bad_Name"], ["name": ""], ["name": "a--b"], [:], ["name": "ok", "extra": "x"]] as [JSONValue])
    func loadInvalidArguments(input: JSONValue) async {
        let harness = SkillsInvokerHarness(store: FakeSkillStore(skills: []))

        #expect(await harness.call(input: input) == .failure(callId: "call", error: .invalidArguments))
    }

    @available(iOS 16, macOS 13, *)
    @Test("loadUserSkill is unavailable in Fire", .timeLimit(.minutes(1)))
    func loadUnavailableInFire() async {
        let store = FakeSkillStore(skills: [AIChatSkill(name: "kept", label: "Kept", order: 1, scope: .page, prompt: "Body.")])
        let harness = SkillsInvokerHarness(store: store)

        #expect(await harness.call(input: ["name": "kept"], isBurner: true) == .failure(callId: "call", error: .unavailable))
    }

    @available(iOS 16, macOS 13, *)
    @Test("loadUserSkill is unavailable when its flag turns off while it runs", .timeLimit(.minutes(1)))
    func loadFlagFlippedMidCall() async {
        let store = FakeSkillStore(skills: [AIChatSkill(name: "kept", label: "Kept", order: 1, scope: .page, prompt: "Body.")])
        let harness = SkillsInvokerHarness(store: store)
        store.onLookup = { harness.configuration.isSkillsEnabled = false }

        #expect(await harness.call(input: ["name": "kept"]) == .failure(callId: "call", error: .unavailable))
    }

    @available(iOS 16, macOS 13, *)
    @Test("loadUserSkill runs without a prompt, an in-use indicator or a trace for pixels", .timeLimit(.minutes(1)))
    func loadIsSilent() async throws {
        let store = FakeSkillStore(skills: [AIChatSkill(name: "kept", label: "Kept", order: 1, scope: .page, prompt: "Body.")])
        let harness = SkillsInvokerHarness(store: store)
        harness.permissions.storedDecisions["loadUserSkill"] = .deny

        let (response, trace) = await harness.invoker.invokeClientToolWithTrace(try harness.request(input: ["name": "kept"]),
                                                                              context: harness.context(),
                                                                              permissionPrompter: harness.source)

        #expect(response == .success(callId: "call", value: ["name": "kept", "content": "Body."]))
        #expect(trace == nil)
        #expect(harness.source.prompts.isEmpty)
        #expect(harness.source.uses.isEmpty)
    }

    // MARK: - Catalog

    @available(iOS 16, macOS 13, *)
    @Test("With browser tools off, only loadUserSkill is offered and requestAccess is not", .timeLimit(.minutes(1)))
    func catalogWithBrowserToolsOff() {
        let harness = SkillsInvokerHarness(store: FakeSkillStore(skills: []))
        harness.configuration.isEnabled = false
        harness.configuration.isRequestAccessEnabled = true

        #expect(harness.catalog.enabledClientToolCapabilities == [.loadUserSkill])
        #expect(!harness.catalog.offersRequestAccess)
        #expect(!harness.catalog.hasBrowserActions)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the skills flag off, loadUserSkill is neither offered nor callable", .timeLimit(.minutes(1)))
    func catalogWithSkillsOff() async {
        let store = FakeSkillStore(skills: [AIChatSkill(name: "kept", label: "Kept", order: 1, scope: .page, prompt: "Body.")])
        let harness = SkillsInvokerHarness(store: store)
        harness.configuration.isSkillsEnabled = false

        #expect(harness.catalog.enabledClientToolCapabilities == [.listOpenTabs])
        #expect(await harness.call(input: ["name": "kept"]) == .failure(callId: "call", error: .unavailable))
    }

    @available(iOS 16, macOS 13, *)
    @Test("requestAccess is offered alongside a browser action, and never grants loadUserSkill", .timeLimit(.minutes(1)))
    func catalogWithBothOn() {
        let harness = SkillsInvokerHarness(store: FakeSkillStore(skills: []))
        harness.configuration.isRequestAccessEnabled = true

        #expect(harness.catalog.enabledClientToolCapabilities == [.listOpenTabs, .loadUserSkill, .requestAccess])
        #expect(harness.catalog.hasBrowserActions)
    }

    private func encoded(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try #require(String(data: encoder.encode(value), encoding: .utf8))
    }
}

@available(iOS 16, macOS 13, *)
@MainActor
private final class SkillsInvokerHarness {
    let configuration = SkillsTestConfiguration()
    let permissions = ClientToolTestPermissions()
    let source = ClientToolTestSource()
    let catalog: BrowserToolCatalog
    let invoker: BrowserToolInvoker

    init(store: FakeSkillStore) {
        let browserAction = ClientToolTestTool(name: "listOpenTabs")
        catalog = BrowserToolCatalog(tools: [browserAction, LoadUserSkillBrowserTool(store: store)], configuration: configuration)
        invoker = BrowserToolInvoker(catalog: catalog, clientToolPermissions: ClientToolPermissionCoordinator(permissions: permissions))
    }

    func context(isBurner: Bool = false) -> BrowserToolCallContext {
        BrowserToolCallContext(ownerTabID: "owner", isBurner: isBurner)
    }

    func request(input: JSONValue) throws -> ExecuteClientToolRequest {
        let data = try JSONEncoder().encode(JSONValue.object([
            "callId": "call", "capability": ["name": "loadUserSkill", "version": 1], "input": input
        ]))
        return try JSONDecoder().decode(ExecuteClientToolRequest.self, from: data)
    }

    func call(input: JSONValue, isBurner: Bool = false) async -> ExecuteClientToolResponse? {
        guard let request = try? request(input: input) else { return nil }
        return await invoker.invokeClientTool(request, context: context(isBurner: isBurner), permissionPrompter: source)
    }
}

@MainActor
private final class SkillsTestConfiguration: BrowserToolsConfiguration {
    var isEnabled = true
    var isRequestAccessEnabled = false
    var isSkillsEnabled = true
    func isToolEnabled(named name: String) -> Bool {
        name == ClientToolCapability.loadUserSkill.name ? isSkillsEnabled : isEnabled
    }
}

@MainActor
final class FakeSkillStore: AIChatSkillProviding {
    var skills: [AIChatSkill] {
        didSet { changes.send() }
    }
    var onLookup: (() -> Void)?
    private let changes = PassthroughSubject<Void, Never>()

    init(skills: [AIChatSkill]) {
        self.skills = skills
    }

    var skillsDidChange: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }

    func skill(named name: String) -> AIChatSkill? {
        onLookup?()
        return skills.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}
