//
//  AIChatUserSkillFolder.swift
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

import CoreServices
import Foundation
import os.log

/// The user's own skills, one folder each: `<root>/<folder>/SKILL.md`, the layout of the bundled skills and of the
/// Windows browser's user Skills folder.
public final class AIChatUserSkillFolder: @unchecked Sendable {

    /// Windows' `MaxSkillFileBytes`. Any local process can write here, so a larger file is skipped, never read.
    public static let maxSkillFileBytes = 19_000

    static let skillFileName = "SKILL.md"

    public let root: URL
    private let debounce: TimeInterval
    private let retryDelay: TimeInterval
    private let latency: CFTimeInterval = 0.3

    // Only touched on `queue`.
    private let queue = DispatchQueue(label: "com.duckduckgo.aichat.user-skill-folder")
    private var stream: FSEventStreamRef?
    private var onChange: (@Sendable () -> Void)?
    private var pendingChange: DispatchWorkItem?
    private var pendingRetry: DispatchWorkItem?

    /// `debounce` and `retryDelay` are the Windows values; tests shorten them.
    public init(root: URL, debounce: TimeInterval = 1, retryDelay: TimeInterval = 30) {
        self.root = root
        self.debounce = debounce
        self.retryDelay = retryDelay
    }

    deinit {
        // The stream only holds a weak reference, so nothing calls back into this object from here on.
        if let stream {
            Self.tearDown(stream)
        }
    }

    public func createIfNeeded() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Reads every valid skill now, tagged `.user`. Blocking: call it off the main thread.
    public func loadSkills() -> [AIChatSkill] {
        let fileManager = FileManager.default
        guard let folders = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
            return []
        }

        return folders
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { folder in
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
                return Self.skill(in: folder)
            }
    }

    private static func skill(in folder: URL) -> AIChatSkill? {
        // Resolved, so a link can't point the size check at itself and the read at something larger.
        let file = folder.appendingPathComponent(skillFileName).resolvingSymlinksInPath()
        // A folder without a SKILL.md may be anything the user keeps here, so it isn't reported as a broken skill.
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return nil }

        let name = folder.lastPathComponent
        // A pipe or device would block the read forever.
        guard values.isRegularFile == true, let size = values.fileSize else {
            Logger.aiChat.error("Skipping user skill \(name, privacy: .private): not a regular file")
            return nil
        }
        guard size <= maxSkillFileBytes else {
            Logger.aiChat.error("Skipping user skill \(name, privacy: .private): \(size) bytes is over the \(maxSkillFileBytes) byte limit")
            return nil
        }
        guard let content = read(file) else {
            Logger.aiChat.error("Skipping unreadable user skill \(name, privacy: .private)")
            return nil
        }
        guard var skill = AIChatSkillParser.parse(content) else {
            Logger.aiChat.error("Skipping invalid user skill \(name, privacy: .private)")
            return nil
        }
        skill.origin = .user
        return skill
    }

    /// Reads one byte past the limit, so a file that grew after the size check is still refused.
    private static func read(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxSkillFileBytes + 1), data.count <= maxSkillFileBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Calls `onChange` on a background queue once the watch runs, so the caller's first scan can't miss an edit made
    /// while the watch was starting, then once per burst of edits anywhere under the root. A watch that fails is
    /// retried, and its start counts the same way. Creates the root if it is missing. Replaces an earlier watch.
    public func startWatching(onChange: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            stopStream()
            self.onChange = onChange
            if startStream() {
                onChange()
            } else {
                scheduleRetry()
            }
        }
    }

    public func stopWatching() {
        queue.async { [self] in
            stopStream()
            onChange = nil
        }
    }

    // MARK: - Stream

    /// A `DispatchSource` on the root would miss edits inside the skill folders, so the watch uses FSEvents, which
    /// reports the whole tree.
    private func startStream() -> Bool {
        do {
            try createIfNeeded()
        } catch {
            Logger.aiChat.error("Can't create the user skills folder: \(error.localizedDescription, privacy: .private)")
            return false
        }

        let box = WeakBox(self)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<WeakBox>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                guard let info else { return }
                Unmanaged<WeakBox>.fromOpaque(info).release()
            },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<WeakBox>.fromOpaque(info).takeUnretainedValue().folder?.scheduleChange()
        }
        // Watching the root too reports the folder itself being deleted or renamed away.
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [root.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else {
            Logger.aiChat.error("Can't create the user skills folder stream")
            return false
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            Logger.aiChat.error("Can't start the user skills folder stream")
            Self.tearDown(stream)
            return false
        }
        self.stream = stream
        return true
    }

    private func stopStream() {
        pendingChange?.cancel()
        pendingChange = nil
        pendingRetry?.cancel()
        pendingRetry = nil
        if let stream {
            Self.tearDown(stream)
            self.stream = nil
        }
    }

    private static func tearDown(_ stream: FSEventStreamRef) {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    private func scheduleChange() {
        pendingChange?.cancel()
        let change = DispatchWorkItem { [weak self] in
            self?.onChange?()
        }
        pendingChange = change
        queue.asyncAfter(deadline: .now() + debounce, execute: change)
    }

    /// Long enough not to hammer a folder that stays unwritable, short enough that fixing it needs no restart.
    private func scheduleRetry() {
        Logger.aiChat.error("Watching the user skills folder failed; retrying in \(self.retryDelay) s")
        let retry = DispatchWorkItem { [weak self] in
            guard let self, onChange != nil else { return }
            if startStream() {
                onChange?()
            } else {
                scheduleRetry()
            }
        }
        pendingRetry = retry
        queue.asyncAfter(deadline: .now() + retryDelay, execute: retry)
    }

    private final class WeakBox {
        weak var folder: AIChatUserSkillFolder?

        init(_ folder: AIChatUserSkillFolder) {
            self.folder = folder
        }
    }
}

#endif
