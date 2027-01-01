//
//  ScheduledTask.swift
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

/// A job the background agent runs on a schedule. Field names and raw values are the Duck.ai "Scheduled" page contract.
public struct ScheduledTask: Codable, Equatable, Identifiable, Sendable {

    public enum Kind: String, Codable, Sendable {
        case priceWatch, stockWatch, reminder
        /// A Duck.ai chat prompt the browser runs on schedule. The agent only reminds; it can't run a chat.
        case prompt
    }

    public enum Status: String, Codable, Sendable {
        case active, paused
    }

    public struct LastRun: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable {
            case ok, conditionMet, failed
        }

        public var at: Date
        public var outcome: Outcome
        public var summary: String
        /// The chat a prompt job last ran in.
        public var chatId: String?

        public init(at: Date, outcome: Outcome, summary: String, chatId: String? = nil) {
            self.at = at
            self.outcome = outcome
            self.summary = summary
            self.chatId = chatId
        }
    }

    public let id: String
    public var kind: Kind
    public var title: String
    public var url: String?
    public var prompt: String?
    public var targetPrice: Double?
    public var currency: String?
    public var intervalMinutes: Int?
    public var status: Status
    /// Nil once a one-shot job has run: the job stays listed but nothing is planned.
    public var nextRunAt: Date?
    public var lastRun: LastRun?

    public init(id: String,
                kind: Kind,
                title: String,
                url: String? = nil,
                prompt: String? = nil,
                targetPrice: Double? = nil,
                currency: String? = nil,
                intervalMinutes: Int? = nil,
                status: Status = .active,
                nextRunAt: Date? = nil,
                lastRun: LastRun? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.url = url
        self.prompt = prompt
        self.targetPrice = targetPrice
        self.currency = currency
        self.intervalMinutes = intervalMinutes
        self.status = status
        self.nextRunAt = nextRunAt
        self.lastRun = lastRun
    }
}

/// What the `scheduleTask` tool sends: a job before the agent gives it an id and a first run time.
public struct NewScheduledTask: Codable, Equatable, Sendable {
    public var kind: ScheduledTask.Kind
    public var title: String
    public var url: String?
    public var prompt: String?
    public var targetPrice: Double?
    public var currency: String?
    public var intervalMinutes: Int?
    public var notifyAt: Date?

    public init(kind: ScheduledTask.Kind,
                title: String,
                url: String? = nil,
                prompt: String? = nil,
                targetPrice: Double? = nil,
                currency: String? = nil,
                intervalMinutes: Int? = nil,
                notifyAt: Date? = nil) {
        self.kind = kind
        self.title = title
        self.url = url
        self.prompt = prompt
        self.targetPrice = targetPrice
        self.currency = currency
        self.intervalMinutes = intervalMinutes
        self.notifyAt = notifyAt
    }
}

public struct ScheduledTaskRunLogEntry: Codable, Equatable, Sendable {
    public var taskId: String
    /// What woke the agent: `launch`, `wake`, `timer`, `added`, `runNow` or `debug`.
    public var reason: String
    public var plannedAt: Date?
    public var actualAt: Date
    public var outcome: ScheduledTask.LastRun.Outcome
    public var summary: String

    public init(taskId: String, reason: String, plannedAt: Date?, actualAt: Date, outcome: ScheduledTask.LastRun.Outcome, summary: String) {
        self.taskId = taskId
        self.reason = reason
        self.plannedAt = plannedAt
        self.actualAt = actualAt
        self.outcome = outcome
        self.summary = summary
    }
}

public enum ScheduledTaskAction: String, Codable, Sendable {
    case pause, resume, runNow, delete
}

/// One XPC message from the browser to the agent. The agent is the only writer of the store.
public enum ScheduledTasksRequest: Codable, Equatable, Sendable {
    case list
    case add(NewScheduledTask)
    case update(taskId: String, action: ScheduledTaskAction)
    /// A prompt job ran in a chat in the browser.
    case recordRun(taskId: String, chatId: String)
    case runDue
    case runLog
}

public struct ScheduledTasksResponse: Codable, Equatable, Sendable {
    public var tasks: [ScheduledTask]
    public var addedTask: ScheduledTask?
    public var runLog: [ScheduledTaskRunLogEntry]?
    public var error: String?

    public init(tasks: [ScheduledTask], addedTask: ScheduledTask? = nil, runLog: [ScheduledTaskRunLogEntry]? = nil, error: String? = nil) {
        self.tasks = tasks
        self.addedTask = addedTask
        self.runLog = runLog
        self.error = error
    }
}

public enum ScheduledTaskCoding {
    /// ISO 8601 strings, which is how the Duck.ai page expects every date.
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
