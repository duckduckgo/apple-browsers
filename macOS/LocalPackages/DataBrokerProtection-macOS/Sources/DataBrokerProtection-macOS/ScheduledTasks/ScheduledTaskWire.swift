//
//  ScheduledTaskWire.swift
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

/// A job as the Duck.ai page reads it: dates are ISO 8601 strings, whatever encoder the bridge uses.
public struct ScheduledTaskWire: Encodable, Equatable {

    public struct LastRun: Encodable, Equatable {
        public let at: String
        public let outcome: String
        public let summary: String
        public let chatId: String?
    }

    public let id: String
    public let kind: String
    public let title: String
    public let url: String?
    public let prompt: String?
    public let targetPrice: Double?
    public let currency: String?
    public let intervalMinutes: Int?
    public let status: String
    public let nextRunAt: String?
    public let lastRun: LastRun?

    public init(_ task: ScheduledTask) {
        id = task.id
        kind = task.kind.rawValue
        title = task.title
        url = task.url
        prompt = task.prompt
        targetPrice = task.targetPrice
        currency = task.currency
        intervalMinutes = task.intervalMinutes
        status = task.status.rawValue
        nextRunAt = task.nextRunAt.map(Self.string(from:))
        lastRun = task.lastRun.map { LastRun(at: Self.string(from: $0.at), outcome: $0.outcome.rawValue, summary: $0.summary, chatId: $0.chatId) }
    }

    public static func string(from date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}

/// The `{ tasks }` object every `scheduledTasks/*` reply and push carries.
public struct ScheduledTasksWirePayload: Encodable, Equatable {
    public let tasks: [ScheduledTaskWire]

    public init(tasks: [ScheduledTask]) {
        self.tasks = tasks.map(ScheduledTaskWire.init)
    }
}
