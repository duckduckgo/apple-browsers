//
//  AIChatSkillStoreTests.swift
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
@Suite("Skill store")
struct AIChatSkillStoreTests {

    private static let bundled = [
        skill("summarize-page", order: 1),
        skill("explain-selection", order: 2, scope: .selection),
    ]

    // MARK: - Merge

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func aUserSkillReplacesTheBundledOne_MatchingTheNameInAnyCase() {
        let user = Self.skill("Summarize-Page", order: 5, origin: .user, prompt: "Mine.")

        let merged = AIChatSkillStore.merge(user: [user], bundled: Self.bundled)

        #expect(merged.map(\.name) == ["Summarize-Page", "explain-selection"])
        #expect(merged.first?.prompt == "Mine.")
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func aUserSkillWithoutPresentationCantShadowABundledName_ButIsKeptUnderItsOwn() {
        let shadow = Self.skill("summarize-page", origin: .user, hasPresentation: false)
        let modelOnly = Self.skill("my-notes", origin: .user, hasPresentation: false)

        let merged = AIChatSkillStore.merge(user: [shadow, modelOnly], bundled: Self.bundled)

        #expect(merged.map(\.name) == ["my-notes", "explain-selection", "summarize-page"])
        #expect(merged.last?.origin == .bundled)
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func listsUserSkillsFirst_ThenBundled_EachByName_LastDuplicateWins() {
        let user = [Self.skill("zeta", origin: .user), Self.skill("Alpha", origin: .user, prompt: "First."),
                    Self.skill("alpha", origin: .user, prompt: "Second.")]

        let merged = AIChatSkillStore.merge(user: user, bundled: Self.bundled)

        #expect(merged.map(\.name) == ["alpha", "zeta", "explain-selection", "summarize-page"])
        #expect(merged.first?.prompt == "Second.")
    }

    // MARK: - Lifecycle

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func servesBundledSkillsOnly_AndTouchesNoFiles_UntilStarted() throws {
        let root = SkillFolderFixture.uniqueURL()
        let store = AIChatSkillStore(userFolder: AIChatUserSkillFolder(root: root), bundledSkills: { Self.bundled })

        #expect(store.skills == Self.bundled.sortedByName)
        #expect(store.skill(named: "EXPLAIN-SELECTION")?.name == "explain-selection")
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func picksUpAFolderDroppedIn_WithoutARestart() async throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = makeStore(root: root)
        store.start()
        defer { store.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)

        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem"), to: root, folder: "page-poem")

        try await SkillFolderFixture.waitUntil(timeout: 3) { await store.skill(named: "page-poem") != nil }
        #expect(store.skills.map(\.name) == ["page-poem", "explain-selection", "summarize-page"])
        #expect(store.skill(named: "page-poem")?.origin == .user)
        #expect(store.userSkill(named: "PAGE-POEM")?.name == "page-poem")
        #expect(store.userSkill(named: "summarize-page") == nil)
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func announcesEachRealChangeOnce_AndNotARewriteWithTheSameContent() async throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = makeStore(root: root)
        let changes = ChangeCounter()
        let cancellable = store.skillsDidChange.sink { changes.increment() }
        defer { cancellable.cancel() }
        store.start()
        defer { store.stop() }
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(changes.count == 0)

        let poem = SkillFolderFixture.skillFile(name: "page-poem")
        try SkillFolderFixture.write(poem, to: root, folder: "page-poem")
        try await SkillFolderFixture.waitUntil(timeout: 3) { changes.count == 1 }

        try SkillFolderFixture.write(poem, to: root, folder: "page-poem")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(changes.count == 1)

        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem", prompt: "Changed."), to: root, folder: "page-poem")
        try await SkillFolderFixture.waitUntil(timeout: 3) { changes.count == 2 }
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func dropsABrokenFile_AndKeepsTheRest() async throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem"), to: root, folder: "page-poem")
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-haiku"), to: root, folder: "page-haiku")
        let store = makeStore(root: root)
        store.start()
        defer { store.stop() }
        try await SkillFolderFixture.waitUntil(timeout: 3) { await store.skills.count == 4 }

        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem", duckai: "duckai: mangled"), to: root, folder: "page-poem")

        try await SkillFolderFixture.waitUntil(timeout: 3) { await store.skills.count == 3 }
        #expect(store.skill(named: "page-haiku") != nil)
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func followsTheFlag_IncludingFlipsWhileRunning() async throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem"), to: root, folder: "page-poem")
        let store = makeStore(root: root)
        let flag = FlagState()
        let updates = PassthroughSubject<Void, Never>()

        store.run(isEnabled: { flag.isOn }, changes: updates.eraseToAnyPublisher())
        #expect(!store.isRunning)
        #expect(store.skill(named: "page-poem") == nil)

        flag.isOn = true
        updates.send()
        try await SkillFolderFixture.waitUntil(timeout: 3) { await store.skill(named: "page-poem") != nil }
        #expect(store.isRunning)

        flag.isOn = false
        updates.send()
        try await SkillFolderFixture.waitUntil(timeout: 3) { await !store.isRunning }
        #expect(store.skill(named: "page-poem") == nil)
        #expect(store.userSkill(named: "page-poem") == nil)

        // Stopped means unwatched: a new file stays out until the flag is back on.
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-haiku"), to: root, folder: "page-haiku")
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(store.skill(named: "page-haiku") == nil)
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func startsOn_WhenTheFlagIsAlreadyOn() async throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem"), to: root, folder: "page-poem")
        let store = makeStore(root: root)

        store.run(isEnabled: { true }, changes: Empty().eraseToAnyPublisher())
        defer { store.stop() }

        #expect(store.isRunning)
        try await SkillFolderFixture.waitUntil(timeout: 3) { await store.skill(named: "page-poem") != nil }
    }

    // The scan runs off the main thread, so starting costs the main thread almost nothing however many files there are.
    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)), arguments: [0, 50])
    func startsQuicklyOnMain(userSkillCount: Int) async throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<userSkillCount {
            try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "user-skill-\(index)"), to: root, folder: "user-skill-\(index)")
        }
        let store = AIChatSkillStore(userFolder: AIChatUserSkillFolder(root: root))
        _ = store.skills

        let started = DispatchTime.now()
        store.start()
        let mainMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        defer { store.stop() }
        try await SkillFolderFixture.waitUntil(timeout: 3) { await store.skills.filter { $0.origin == .user }.count == userSkillCount }
        let totalMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000

        print("Skill store start with \(userSkillCount) user skills: main \(mainMilliseconds) ms, until published \(totalMilliseconds) ms")
        #expect(mainMilliseconds < 50)
    }

    // MARK: - Helpers

    private func makeStore(root: URL) -> AIChatSkillStore {
        AIChatSkillStore(userFolder: AIChatUserSkillFolder(root: root, debounce: 0.1), bundledSkills: { Self.bundled })
    }

    private static func skill(_ name: String,
                              order: Int = 100,
                              scope: AIChatSkill.Scope = .page,
                              origin: AIChatSkill.Origin = .bundled,
                              hasPresentation: Bool = true,
                              prompt: String = "Do it.") -> AIChatSkill {
        AIChatSkill(name: name, label: name, order: order, scope: scope, hasPresentation: hasPresentation, prompt: prompt, origin: origin)
    }
}

private final class FlagState: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private extension Array where Element == AIChatSkill {
    var sortedByName: [AIChatSkill] { sorted { $0.name < $1.name } }
}
