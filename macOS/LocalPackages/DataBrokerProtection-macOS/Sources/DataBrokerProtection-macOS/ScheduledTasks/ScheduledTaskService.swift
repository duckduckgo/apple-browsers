//
//  ScheduledTaskService.swift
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

import AppKit
import Foundation
import Network
import os.log

/// Name of the Darwin notification the agent posts when the store changes, so the browser re-reads the list.
public enum ScheduledTasksChangeSignal {
    public static func name(appGroup: String) -> String { "\(appGroup).scheduledTasksChanged" }
}

/// Runs in the background agent. Owns the store, runs due jobs and answers the browser's requests.
@MainActor
public final class ScheduledTaskService {

    nonisolated(unsafe) private let store: ScheduledTaskStore?
    private var fetcher: ScheduledTaskPageFetching?
    nonisolated(unsafe) private let notifier: ScheduledTaskNotifying
    nonisolated(unsafe) private let appGroup: String
    nonisolated(unsafe) private let now: () -> Date
    private var isRunning = false
    private var activityScheduler: NSBackgroundActivityScheduler?
    private var wakeObserver: NSObjectProtocol?

    nonisolated public init(appGroup: String) {
        self.appGroup = appGroup
        self.store = ScheduledTaskStore(appGroup: appGroup)
        self.notifier = ScheduledTaskNotifier()
        self.now = Date.init
    }

    init(store: ScheduledTaskStore, fetcher: ScheduledTaskPageFetching, notifier: ScheduledTaskNotifying, now: @escaping () -> Date) {
        self.appGroup = "test"
        self.store = store
        self.fetcher = fetcher
        self.notifier = notifier
        self.now = now
    }

    // MARK: - Triggers

    /// Starts the wake and timer triggers when there is something to run, then runs what is due.
    /// Returns whether the agent has scheduled jobs, so the caller can keep PIR scanning off for people who don't use PIR.
    @discardableResult
    public func startIfNeeded() -> Bool {
        guard let store, !store.load().tasks.isEmpty else { return false }
        startTriggers()
        Task { await runDueTasks(reason: "launch") }
        return true
    }

    private func startTriggers() {
        guard activityScheduler == nil else { return }

        let scheduler = NSBackgroundActivityScheduler(identifier: "\(Bundle.main.bundleIdentifier ?? "agent").scheduledTasks")
        scheduler.repeats = true
        scheduler.interval = 15 * 60
        scheduler.tolerance = 5 * 60
        scheduler.qualityOfService = .utility
        scheduler.schedule { [weak self] completion in
            Task { @MainActor in
                await self?.runDueTasks(reason: "timer")
                completion(.finished)
            }
        }
        activityScheduler = scheduler

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                await Self.waitForNetwork()
                await self?.runDueTasks(reason: "wake")
            }
        }
    }

    /// Wake fires before Wi-Fi is back. Waits for a usable path, up to a minute, then runs anyway.
    private static func waitForNetwork() async {
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "scheduledTasks.network")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let lock = NSLock()
            var resumed = false
            let resume: @Sendable () -> Void = {
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                monitor.cancel()
                continuation.resume()
            }
            monitor.pathUpdateHandler = { path in
                if path.status == .satisfied { resume() }
            }
            monitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 60, execute: resume)
        }
    }

    // MARK: - Requests from the browser

    public func handle(_ requestData: Data) async -> Data? {
        let response: ScheduledTasksResponse
        if let request = try? ScheduledTaskCoding.decoder().decode(ScheduledTasksRequest.self, from: requestData) {
            response = await handle(request)
        } else {
            response = ScheduledTasksResponse(tasks: store?.load().tasks ?? [], error: "invalid request")
        }
        return try? ScheduledTaskCoding.encoder().encode(response)
    }

    func handle(_ request: ScheduledTasksRequest) async -> ScheduledTasksResponse {
        guard let store else { return ScheduledTasksResponse(tasks: [], error: "store unavailable") }
        var contents = store.load()

        switch request {
        case .list:
            return ScheduledTasksResponse(tasks: contents.tasks)
        case .runLog:
            return ScheduledTasksResponse(tasks: contents.tasks, runLog: contents.runLog)
        case .runDue:
            await runDueTasks(reason: "debug")
            return ScheduledTasksResponse(tasks: store.load().tasks)
        case .add(let new):
            guard let task = ScheduledTaskScheduling.makeTask(from: new, id: UUID().uuidString, now: now()) else {
                return ScheduledTasksResponse(tasks: contents.tasks, error: "invalid task")
            }
            contents.tasks.append(task)
            guard save(contents) else { return ScheduledTasksResponse(tasks: contents.tasks, error: "could not save") }
            startTriggers()
            Task { await runDueTasks(reason: "added") }
            return ScheduledTasksResponse(tasks: contents.tasks, addedTask: task)
        case .recordRun(let taskId, let chatId):
            guard let index = contents.tasks.firstIndex(where: { $0.id == taskId }) else {
                return ScheduledTasksResponse(tasks: contents.tasks, error: "not found")
            }
            let ranAt = now()
            contents.tasks[index].lastRun = .init(at: ranAt, outcome: .ok, summary: "Ran on schedule", chatId: chatId)
            contents.tasks[index].nextRunAt = ScheduledTaskScheduling.nextRunAt(after: ranAt, for: contents.tasks[index])
            _ = save(contents)
            return ScheduledTasksResponse(tasks: contents.tasks)
        case .update(let taskId, let action):
            guard let index = contents.tasks.firstIndex(where: { $0.id == taskId }) else {
                return ScheduledTasksResponse(tasks: contents.tasks, error: "not found")
            }
            switch action {
            case .pause:
                contents.tasks[index].status = .paused
            case .resume:
                contents.tasks[index].status = .active
                if contents.tasks[index].nextRunAt == nil, contents.tasks[index].kind != .reminder {
                    contents.tasks[index].nextRunAt = now()
                }
            case .delete:
                contents.tasks.remove(at: index)
            case .runNow:
                guard contents.tasks[index].kind != .prompt else { return ScheduledTasksResponse(tasks: contents.tasks) }
                guard save(contents) else { break }
                await run([contents.tasks[index]], reason: "runNow")
                return ScheduledTasksResponse(tasks: store.load().tasks)
            }
            _ = save(contents)
            return ScheduledTasksResponse(tasks: contents.tasks)
        }
    }

    // MARK: - Running

    func runDueTasks(reason: String) async {
        guard let store else { return }
        await run(ScheduledTaskScheduling.dueTasks(in: store.load().tasks, now: now()), reason: reason)
    }

    private func run(_ tasks: [ScheduledTask], reason: String) async {
        guard let store, !tasks.isEmpty, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        for task in tasks {
            let plannedAt = task.nextRunAt
            if task.kind == .prompt {
                advancePrompt(task, plannedAt: plannedAt, reason: reason)
                continue
            }
            let (outcome, summary) = await check(task)
            let finishedAt = now()

            var contents = store.load()
            guard let index = contents.tasks.firstIndex(where: { $0.id == task.id }) else { continue }
            contents.tasks[index].lastRun = .init(at: finishedAt, outcome: outcome, summary: summary)
            contents.tasks[index].nextRunAt = ScheduledTaskScheduling.nextRunAt(after: finishedAt, for: contents.tasks[index])
            if outcome == .conditionMet, task.kind != .reminder {
                contents.tasks[index].status = .paused
            }
            contents.runLog.append(.init(taskId: task.id, reason: reason, plannedAt: plannedAt, actualAt: finishedAt, outcome: outcome, summary: summary))
            _ = save(contents)

            if outcome == .conditionMet {
                notifier.notify(title: task.title, body: summary, url: task.url)
            }
        }
    }

    /// The agent can't run a chat, so it advances the schedule and asks the user to open the browser, which runs it.
    private func advancePrompt(_ task: ScheduledTask, plannedAt: Date?, reason: String) {
        guard let store else { return }
        let firedAt = now()
        var contents = store.load()
        guard let index = contents.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        contents.tasks[index].nextRunAt = ScheduledTaskScheduling.nextRunAt(after: firedAt, for: contents.tasks[index])
        contents.runLog.append(.init(taskId: task.id, reason: reason, plannedAt: plannedAt, actualAt: firedAt, outcome: .ok, summary: "Notified"))
        _ = save(contents)
        notifier.notify(title: "Scheduled task ready: \(task.title)", body: "Open DuckDuckGo to run it.", url: ScheduledTaskNotifier.openBrowserURL)
    }

    private func check(_ task: ScheduledTask) async -> (ScheduledTask.LastRun.Outcome, String) {
        if task.kind == .reminder {
            return ScheduledTaskEvaluator.evaluate(task, observation: .init())
        }
        guard let url = task.url.flatMap(URL.init(string:)) else { return (.failed, "Invalid URL") }
        do {
            let fetcher = self.fetcher ?? ScheduledTaskPageFetcher()
            self.fetcher = fetcher
            let snapshot = try await fetcher.snapshot(of: url)
            return ScheduledTaskEvaluator.evaluate(task, observation: ScheduledTaskPageParser.observation(from: snapshot))
        } catch {
            Logger.dataBrokerProtection.error("Scheduled task check failed: \(error.localizedDescription, privacy: .public)")
            return (.failed, "Could not load the page")
        }
    }

    private func save(_ contents: ScheduledTaskStoreContents) -> Bool {
        guard let store else { return false }
        do {
            try store.save(contents)
        } catch {
            Logger.dataBrokerProtection.error("Scheduled tasks save failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(ScheduledTasksChangeSignal.name(appGroup: appGroup) as CFString),
                                             nil, nil, true)
        return true
    }
}
