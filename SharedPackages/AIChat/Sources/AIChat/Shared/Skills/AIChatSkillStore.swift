//
//  AIChatSkillStore.swift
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

/// The bundled skills merged with the user's Skills folder, reloaded whenever the folder changes. The merge rules are
/// the Windows browser's `SkillStore`.
///
/// While stopped it serves the bundled skills only and never touches the folder, so users without the feature pay
/// nothing for it.
@MainActor
public final class AIChatSkillStore: AIChatSkillProviding {

    public let userFolder: AIChatUserSkillFolder
    public private(set) var isRunning = false

    public var skills: [AIChatSkill] {
        if let merged {
            return merged
        }
        let skills = Self.merge(user: userSkills, bundled: bundledSkills)
        merged = skills
        return skills
    }

    public var skillsDidChange: AnyPublisher<Void, Never> {
        skillsDidChangeSubject.eraseToAnyPublisher()
    }

    // Not read at init, so the bundled files aren't read at launch.
    private lazy var bundledSkills: [AIChatSkill] = loadBundledSkills()
    private let loadBundledSkills: () -> [AIChatSkill]
    private var userSkills: [AIChatSkill] = []
    private var merged: [AIChatSkill]?
    private let skillsDidChangeSubject = PassthroughSubject<Void, Never>()
    /// Bumped by every reload and by `stop()`, so a scan that finishes late can't overwrite newer state.
    private var generation = 0
    private var enabledCancellable: AnyCancellable?
    private nonisolated let winningUserSkills = Locked<[String: AIChatSkill]>([:])

    public init(userFolder: AIChatUserSkillFolder, bundledSkills: @escaping () -> [AIChatSkill] = { AIChatBundledSkills.all }) {
        self.userFolder = userFolder
        self.loadBundledSkills = bundledSkills
    }

    public func skill(named name: String) -> AIChatSkill? {
        skills.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The user skill with this name that won the merge, readable from any thread. The selection tools read prompts
    /// from code that isn't isolated to the main actor.
    public nonisolated func userSkill(named name: String) -> AIChatSkill? {
        winningUserSkills.withLock { $0[name.lowercased()] }
    }

    /// Starts and stops the store as `isEnabled` changes, read now and again on every `changes` event, such as a
    /// feature flag and its updates publisher.
    public func run(isEnabled: @escaping () -> Bool, changes: AnyPublisher<Void, Never>) {
        apply(isEnabled: isEnabled())
        enabledCancellable = changes.sink { [weak self] in
            // Read when the task runs, so events delivered out of order still end on the latest state.
            Task { @MainActor [weak self] in
                self?.apply(isEnabled: isEnabled())
            }
        }
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        // The first change comes once the watch runs, so no edit falls between the first scan and the watch.
        userFolder.startWatching { [weak self] in
            Task { @MainActor [weak self] in
                self?.reload()
            }
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        generation += 1
        userFolder.stopWatching()
        publish(userSkills: [])
    }

    private func apply(isEnabled: Bool) {
        if isEnabled {
            start()
        } else {
            stop()
        }
    }

    private func reload() {
        guard isRunning else { return }
        generation += 1
        let generation = generation
        let folder = userFolder
        Task.detached(priority: .utility) { [weak self] in
            let started = DispatchTime.now()
            let skills = folder.loadSkills()
            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
            await self?.finishReload(skills, generation: generation, milliseconds: milliseconds)
        }
    }

    private func finishReload(_ skills: [AIChatSkill], generation: Int, milliseconds: Double) {
        guard isRunning, generation == self.generation else { return }
        publish(userSkills: skills)
        Logger.aiChat.info("Skills reloaded: \(self.skills.count) (\(skills.count) user, scan \(milliseconds, format: .fixed(precision: 1)) ms)")
    }

    private func publish(userSkills: [AIChatSkill]) {
        let previous = skills
        self.userSkills = userSkills
        let current = Self.merge(user: userSkills, bundled: bundledSkills)
        merged = current
        winningUserSkills.withLock { winners in
            winners = Dictionary(current.filter { $0.origin == .user }.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        }
        if current != previous {
            skillsDidChangeSubject.send()
        }
    }

    /// User skills first, then bundled ones, each by name. A user skill replaces a bundled one with the same name, unless
    /// it has no `duckai` block: a standard skill file from elsewhere must not knock out a bundled action by accident.
    nonisolated static func merge(user: [AIChatSkill], bundled: [AIChatSkill]) -> [AIChatSkill] {
        let bundledNames = Set(bundled.map { $0.name.lowercased() })
        var names = Set<String>()
        return (byName(Array(user.reversed())) + byName(bundled)).filter { skill in
            let name = skill.name.lowercased()
            if skill.origin == .user, !skill.hasPresentation, bundledNames.contains(name) {
                return false
            }
            return names.insert(name).inserted
        }
    }

    /// Stable. The user list is reversed first, so of two user skills with the same name the one in the last folder by
    /// name wins, as on Windows.
    private nonisolated static func byName(_ skills: [AIChatSkill]) -> [AIChatSkill] {
        skills.enumerated()
            .sorted { ($0.element.name.lowercased(), $0.offset) < ($1.element.name.lowercased(), $1.offset) }
            .map(\.element)
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
