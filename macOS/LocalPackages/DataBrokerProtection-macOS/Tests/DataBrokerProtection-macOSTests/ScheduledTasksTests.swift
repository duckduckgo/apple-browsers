//
//  ScheduledTasksTests.swift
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
import XCTest
@testable import DataBrokerProtection_macOS

final class ScheduledTasksTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func watch(id: String = "a", status: ScheduledTask.Status = .active, nextRunAt: Date?, interval: Int? = 60) -> ScheduledTask {
        ScheduledTask(id: id, kind: .priceWatch, title: "Shoes", url: "https://example.com/p", targetPrice: 50,
                      intervalMinutes: interval, status: status, nextRunAt: nextRunAt)
    }

    // MARK: Due selection and collapse

    func test_dueSelection() {
        let tasks = [
            watch(id: "past", nextRunAt: now.addingTimeInterval(-60)),
            watch(id: "exact", nextRunAt: now),
            watch(id: "future", nextRunAt: now.addingTimeInterval(60)),
            watch(id: "paused", status: .paused, nextRunAt: now.addingTimeInterval(-60)),
            watch(id: "done", nextRunAt: nil)
        ]
        XCTAssertEqual(ScheduledTaskScheduling.dueTasks(in: tasks, now: now).map(\.id), ["past", "exact"])
    }

    func test_collapse() {
        let missedForADay = watch(nextRunAt: now.addingTimeInterval(-86_400), interval: 30)
        XCTAssertEqual(ScheduledTaskScheduling.nextRunAt(after: now, for: missedForADay), now.addingTimeInterval(30 * 60))
    }

    func test_reminderIsOneShot() {
        let reminder = ScheduledTask(id: "r", kind: .reminder, title: "Call", intervalMinutes: 30, nextRunAt: now)
        XCTAssertEqual(ScheduledTaskScheduling.nextRunAt(after: now, for: reminder), nil)
    }

    func test_makeTask() {
        let fast = NewScheduledTask(kind: .stockWatch, title: "Console", url: "https://example.com", intervalMinutes: 1)
        XCTAssertEqual(ScheduledTaskScheduling.makeTask(from: fast, id: "1", now: now)?.intervalMinutes, ScheduledTaskScheduling.minimumIntervalMinutes)
        XCTAssertEqual(ScheduledTaskScheduling.makeTask(from: .init(kind: .priceWatch, title: "x", url: "file:///etc"), id: "2", now: now), nil)
        XCTAssertEqual(ScheduledTaskScheduling.makeTask(from: .init(kind: .reminder, title: "x"), id: "3", now: now), nil)
        XCTAssertEqual(ScheduledTaskScheduling.makeTask(from: .init(kind: .reminder, title: "x", notifyAt: now), id: "4", now: now)?.nextRunAt, now)
    }

    // MARK: Store

    func test_storeRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ScheduledTaskStore(fileURL: url)
        var task = watch(nextRunAt: now)
        task.lastRun = .init(at: now, outcome: .conditionMet, summary: "Price dropped")
        try store.save(ScheduledTaskStoreContents(tasks: [task], runLog: []))

        XCTAssertEqual(store.load().tasks, [task])
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("2027-01-15T08:00:00Z"))
    }

    func test_storeCorrupt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(ScheduledTaskStore(fileURL: url).load().tasks.isEmpty)
        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(ScheduledTaskStore(fileURL: url).load().tasks.isEmpty)
    }

    // MARK: Page parsing

    func test_jsonLD() {
        let ld = """
        {"@context":"https://schema.org","@graph":[{"@type":"WebSite"},
        {"@type":"Product","name":"Shoes","offers":{"@type":"Offer","price":"1,299.50","priceCurrency":"USD","availability":"https://schema.org/OutOfStock"}}]}
        """
        let result = ScheduledTaskPageParser.observation(from: .init(jsonLD: ["broken{", ld], meta: [:]))
        XCTAssertEqual(result, ScheduledTaskObservation(price: 1299.5, currency: "USD", inStock: false))
    }

    func test_offerList() {
        let ld = #"[{"@type":["Product"],"offers":[{"@type":"Offer","price":19.99,"priceCurrency":"EUR","availability":"InStock"}]}]"#
        let result = ScheduledTaskPageParser.observation(from: .init(jsonLD: [ld], meta: [:]))
        XCTAssertEqual(result, ScheduledTaskObservation(price: 19.99, currency: "EUR", inStock: true))
    }

    func test_metaFallback() {
        let meta = ["og:price:amount": "12,50", "og:price:currency": "EUR", "product:availability": "in stock"]
        let result = ScheduledTaskPageParser.observation(from: .init(jsonLD: [], meta: meta))
        XCTAssertEqual(result, ScheduledTaskObservation(price: 12.5, currency: "EUR", inStock: true))
    }

    func test_nothingFound() {
        XCTAssertEqual(ScheduledTaskPageParser.observation(from: .init(jsonLD: [], meta: [:])), ScheduledTaskObservation())
    }

    // MARK: Evaluation

    func test_priceCondition() {
        let task = watch(nextRunAt: now)
        XCTAssertEqual(ScheduledTaskEvaluator.evaluate(task, observation: .init(price: 50, currency: "USD")).outcome, .conditionMet)
        XCTAssertEqual(ScheduledTaskEvaluator.evaluate(task, observation: .init(price: 50.01)).outcome, .ok)
        XCTAssertEqual(ScheduledTaskEvaluator.evaluate(task, observation: .init()).outcome, .failed)
    }

    func test_stockCondition() {
        let task = ScheduledTask(id: "s", kind: .stockWatch, title: "Console", url: "https://example.com", intervalMinutes: 60, nextRunAt: now)
        XCTAssertEqual(ScheduledTaskEvaluator.evaluate(task, observation: .init(inStock: true)).outcome, .conditionMet)
        XCTAssertEqual(ScheduledTaskEvaluator.evaluate(task, observation: .init(inStock: false)).outcome, .ok)
        XCTAssertEqual(ScheduledTaskEvaluator.evaluate(task, observation: .init()).outcome, .failed)
    }

    // MARK: Wire

    func test_wirePayloadMatchesTheDuckAIContract() throws {
        var task = watch(nextRunAt: now)
        task.lastRun = .init(at: now, outcome: .conditionMet, summary: "Price dropped")
        let data = try JSONEncoder().encode(ScheduledTasksWirePayload(tasks: [task]))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
        let wire = try XCTUnwrap(json["tasks"]?.first)

        XCTAssertEqual(wire["kind"] as? String, "priceWatch")
        XCTAssertEqual(wire["status"] as? String, "active")
        XCTAssertEqual(wire["nextRunAt"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertEqual((wire["lastRun"] as? [String: Any])?["outcome"] as? String, "conditionMet")
    }

    // MARK: Prompt jobs

    func test_oldJSONStillDecodes() throws {
        let json = #"{"id":"a","kind":"priceWatch","title":"Shoes","status":"active","lastRun":{"at":"2027-01-15T08:00:00Z","outcome":"ok","summary":"x"}}"#
        let task = try ScheduledTaskCoding.decoder().decode(ScheduledTask.self, from: Data(json.utf8))
        XCTAssertNil(task.prompt)
        XCTAssertNil(task.lastRun?.chatId)
    }

    func test_makePromptTask() {
        let new = NewScheduledTask(kind: .prompt, title: "News", prompt: " Summarise ", intervalMinutes: 5)
        let task = ScheduledTaskScheduling.makeTask(from: new, id: "p", now: now)
        XCTAssertEqual(task?.prompt, "Summarise")
        XCTAssertEqual(task?.intervalMinutes, ScheduledTaskScheduling.minimumIntervalMinutes)
        XCTAssertEqual(task?.nextRunAt, now.addingTimeInterval(15 * 60))
        XCTAssertNil(ScheduledTaskScheduling.makeTask(from: .init(kind: .prompt, title: "News"), id: "p", now: now))
    }

    @MainActor
    private func makeService(_ notifier: SpyNotifier, now: @escaping () -> Date) -> (ScheduledTaskService, ScheduledTaskStore) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let store = ScheduledTaskStore(fileURL: url)
        return (ScheduledTaskService(store: store, fetcher: NeverFetcher(), notifier: notifier, now: now), store)
    }

    @MainActor
    func test_recordRun() async throws {
        let (service, store) = makeService(SpyNotifier(), now: { self.now })
        let task = ScheduledTask(id: "p", kind: .prompt, title: "News", prompt: "Hi", intervalMinutes: 30, nextRunAt: now.addingTimeInterval(-60))
        try store.save(.init(tasks: [task], runLog: []))

        let response = await service.handle(.recordRun(taskId: "p", chatId: "chat-1"))
        let updated = try XCTUnwrap(response.tasks.first)
        XCTAssertEqual(updated.lastRun, .init(at: now, outcome: .ok, summary: "Ran on schedule", chatId: "chat-1"))
        XCTAssertEqual(updated.nextRunAt, now.addingTimeInterval(30 * 60))
        let missing = await service.handle(.recordRun(taskId: "nope", chatId: "c"))
        XCTAssertEqual(missing.error, "not found")
    }

    @MainActor
    func test_duePromptOnlyNotifiesAndAdvances() async throws {
        let notifier = SpyNotifier()
        let (service, store) = makeService(notifier, now: { self.now })
        let task = ScheduledTask(id: "p", kind: .prompt, title: "News", prompt: "Hi", intervalMinutes: 30, nextRunAt: now.addingTimeInterval(-60))
        try store.save(.init(tasks: [task], runLog: []))

        await service.runDueTasks(reason: "timer")

        XCTAssertEqual(notifier.titles, ["Scheduled task ready: News"])
        let saved = try XCTUnwrap(store.load().tasks.first)
        XCTAssertEqual(saved.nextRunAt, now.addingTimeInterval(30 * 60))
        XCTAssertNil(saved.lastRun)
    }

    @MainActor
    func test_runNowIsNoOpForPrompt() async throws {
        let notifier = SpyNotifier()
        let (service, store) = makeService(notifier, now: { self.now })
        let task = ScheduledTask(id: "p", kind: .prompt, title: "News", prompt: "Hi", intervalMinutes: 30, nextRunAt: now.addingTimeInterval(600))
        try store.save(.init(tasks: [task], runLog: []))

        let response = await service.handle(.update(taskId: "p", action: .runNow))

        XCTAssertEqual(response.tasks, [task])
        XCTAssertTrue(notifier.titles.isEmpty)
    }
}

private final class SpyNotifier: ScheduledTaskNotifying {
    var titles: [String] = []
    func notify(title: String, body: String, url: String?) { titles.append(title) }
}

private struct NeverFetcher: ScheduledTaskPageFetching {
    func snapshot(of url: URL) async throws -> ScheduledTaskPageSnapshot { throw URLError(.cannotConnectToHost) }
}
