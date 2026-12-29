//
//  AIChatUserSkillFolderTests.swift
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

#if os(macOS)

import Foundation
import Testing
@testable import AIChat

@Suite("User skill folder")
struct AIChatUserSkillFolderTests {

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func readsOnlyValidSkillFilesOneLevelDown() throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem"), to: root, folder: "page-poem")
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "mangled", duckai: "duckai: mangled"), to: root, folder: "mangled")
        let oversize = SkillFolderFixture.skillFile(name: "oversize", prompt: String(repeating: "a", count: AIChatUserSkillFolder.maxSkillFileBytes))
        try SkillFolderFixture.write(oversize, to: root, folder: "oversize")
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "too-deep"), to: root, folder: "outer/too-deep")
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "readme"), to: root, folder: "readme", file: "README.md")
        try SkillFolderFixture.skillFile(name: "at-root").write(to: root.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let skills = AIChatUserSkillFolder(root: root).loadSkills()

        #expect(skills.map(\.name) == ["page-poem"])
        #expect(skills.first?.origin == .user)
        #expect(skills.first?.prompt == "Write a poem about this page.")
    }

    // The limit is on the file, front matter included, as on Windows.
    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func readsAFileExactlyAtTheSizeLimit() throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let header = SkillFolderFixture.skillFile(name: "at-limit", prompt: "")
        let file = header + String(repeating: "a", count: AIChatUserSkillFolder.maxSkillFileBytes - header.utf8.count)
        try SkillFolderFixture.write(file, to: root, folder: "at-limit")

        #expect(AIChatUserSkillFolder(root: root).loadSkills().map(\.name) == ["at-limit"])
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func readsNothing_AndCreatesNothing_WhenTheRootIsMissing() {
        let root = SkillFolderFixture.uniqueURL()

        #expect(AIChatUserSkillFolder(root: root).loadSkills().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    // A link would pass the size check on itself and read its target; a pipe would block the read forever.
    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func refusesALinkToALargeFile_AndAPipe() throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let large = root.appendingPathComponent("large.md")
        try SkillFolderFixture.skillFile(name: "linked", prompt: String(repeating: "a", count: 50_000)).write(to: large, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("linked"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked/SKILL.md"), withDestinationURL: large)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("pipe"), withIntermediateDirectories: true)
        #expect(mkfifo(root.appendingPathComponent("pipe/SKILL.md").path, 0o644) == 0)
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "page-poem"), to: root, folder: "page-poem")

        #expect(AIChatUserSkillFolder(root: root).loadSkills().map(\.name) == ["page-poem"])
    }

    // A link to a small file is how many people keep their skills in one place, so it still works.
    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func readsALinkToASmallFile() throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("poem.md")
        try SkillFolderFixture.skillFile(name: "page-poem").write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("page-poem"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("page-poem/SKILL.md"), withDestinationURL: target)

        #expect(AIChatUserSkillFolder(root: root).loadSkills().map(\.name) == ["page-poem"])
    }

    // The first change comes once the watch runs, so the caller's first scan can't miss an edit made meanwhile.
    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func reportsTheStart_ThenABurstOfEditsOnce_AndCreatesTheRoot() async throws {
        let root = SkillFolderFixture.uniqueURL()
        defer { try? FileManager.default.removeItem(at: root) }
        // Above the 0.3 s FSEvents latency, as the 1 s default is, so one burst's events can't land in two debounce windows.
        let folder = AIChatUserSkillFolder(root: root, debounce: 0.6)
        let changes = ChangeCounter()
        folder.startWatching { changes.increment() }
        defer { folder.stopWatching() }

        try await SkillFolderFixture.waitUntil { changes.count == 1 }
        #expect(FileManager.default.fileExists(atPath: root.path))
        // Lets any event from creating the root itself arrive before counting.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let started = changes.count
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "one"), to: root, folder: "one")
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "two"), to: root, folder: "two")

        try await SkillFolderFixture.waitUntil(timeout: 3) { changes.count > started }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(changes.count == started + 1)
    }

    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func reportsNothing_AfterStopping() async throws {
        let root = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = AIChatUserSkillFolder(root: root, debounce: 0.1)
        let changes = ChangeCounter()
        folder.startWatching { changes.increment() }
        try await SkillFolderFixture.waitUntil { changes.count == 1 }

        folder.stopWatching()
        try SkillFolderFixture.write(SkillFolderFixture.skillFile(name: "one"), to: root, folder: "one")
        try await Task.sleep(nanoseconds: 1_000_000_000)

        #expect(changes.count == 1)
    }

    // Edits made while the folder couldn't be watched went unreported, so recovering counts as a change.
    @available(macOS 13, iOS 16, *)
    @Test(.timeLimit(.minutes(1)))
    func retriesAFailedWatch_AndReportsTheRecovery() async throws {
        let parent = try SkillFolderFixture.makeRoot()
        defer { try? FileManager.default.removeItem(at: parent) }
        let blocker = parent.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        let root = blocker.appendingPathComponent("Skills")
        let folder = AIChatUserSkillFolder(root: root, debounce: 0.1, retryDelay: 0.3)
        let changes = ChangeCounter()
        folder.startWatching { changes.increment() }
        defer { folder.stopWatching() }

        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(changes.count == 0)
        try FileManager.default.removeItem(at: blocker)

        try await SkillFolderFixture.waitUntil(timeout: 3) { changes.count >= 1 }
        #expect(FileManager.default.fileExists(atPath: root.path))
    }
}

final class ChangeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int { lock.withLock { value } }

    func increment() {
        lock.withLock { value += 1 }
    }
}

enum SkillFolderFixture {

    struct Timeout: Error {}

    static func uniqueURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AIChatSkills-\(UUID().uuidString)", isDirectory: true)
    }

    static func makeRoot() throws -> URL {
        let root = uniqueURL()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func skillFile(name: String,
                          scope: String = "page",
                          duckai: String? = nil,
                          prompt: String = "Write a poem about this page.") -> String {
        let block = duckai ?? """
        duckai:
          label: \(name)
          order: 100
          scope: \(scope)
        """
        return """
        ---
        name: \(name)
        description: A test skill.
        \(block)
        ---
        \(prompt)
        """
    }

    static func write(_ content: String, to root: URL, folder: String, file: String = "SKILL.md") throws {
        let directory = root.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try content.write(to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }

    static func waitUntil(timeout: TimeInterval = 3, _ condition: @escaping () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while await !condition() {
            guard Date() < deadline else { throw Timeout() }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

#endif
