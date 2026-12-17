//
//  ScheduleTaskBrowserTool.swift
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

import AIChat
import DataBrokerProtection_macOS
import Foundation

/// Lets the chat schedule a price, stock or reminder job. The background agent runs it, also while the browser is closed.
@MainActor
final class ScheduleTaskBrowserTool: BrowserTool {

    let name = ClientToolCapability.scheduleTask.name
    let permissionMode = BrowserToolPermissionMode.auto

    let inputSchema: JSONValue = [
        "type": "object",
        "properties": [
            "kind": ["type": "string", "enum": ["priceWatch", "stockWatch", "reminder"]],
            "title": ["type": "string", "description": "Short name shown in the Scheduled list and in the notification."],
            "url": ["type": "string", "description": "Product page. Required for priceWatch and stockWatch."],
            "targetPrice": ["type": "number", "description": "priceWatch only. Notify when the price is at or below this."],
            "currency": ["type": "string", "description": "Optional ISO 4217 code, for example USD."],
            "intervalMinutes": ["type": "integer", "minimum": 15, "description": "How often a watch checks. Default 60."],
            "notifyAt": ["type": "string", "description": "reminder only. ISO 8601 time to notify."]
        ],
        "required": ["kind", "title"]
    ]

    private struct Input: Decodable {
        let kind: ScheduledTask.Kind
        let title: String
        let url: String?
        let targetPrice: Double?
        let currency: String?
        let intervalMinutes: Int?
        let notifyAt: String?

        var newTask: NewScheduledTask? {
            let date = notifyAt.flatMap { Self.date(from: $0) }
            guard notifyAt == nil || date != nil else { return nil }
            return NewScheduledTask(kind: kind, title: title, url: url, targetPrice: targetPrice,
                                    currency: currency, intervalMinutes: intervalMinutes, notifyAt: date)
        }

        private static func date(from string: String) -> Date? {
            let plain = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return plain.date(from: string) ?? fractional.date(from: string)
        }
    }

    private let service: ScheduledTasksService

    init(service: ScheduledTasksService) {
        self.service = service
    }

    func acceptsArguments(_ arguments: JSONValue?) -> Bool {
        newTask(from: arguments).flatMap { ScheduledTaskScheduling.makeTask(from: $0, id: "", now: Date()) } != nil
    }

    func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        guard !context.isBurner else { return .failure(.unavailable) }
        guard let new = newTask(from: arguments) else { return .failure(.invalidArguments) }

        switch await service.add(new) {
        case .success(let task):
            return .success(["taskId": .string(task.id), "nextRunAt": task.nextRunAt.map { .string(ScheduledTaskWire.string(from: $0)) } ?? .null])
        case .failure(.needsApproval): return .failure(.denied)
        case .failure(.invalidTask): return .failure(.invalidArguments)
        case .failure(.agentUnavailable): return .failure(.unavailable)
        }
    }

    private func newTask(from arguments: JSONValue?) -> NewScheduledTask? {
        guard let arguments, let data = try? JSONEncoder().encode(arguments) else { return nil }
        return (try? JSONDecoder().decode(Input.self, from: data))?.newTask
    }
}
